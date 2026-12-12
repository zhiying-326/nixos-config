//! Backend protocol client (v1.4).
//!
//! A backend is any executable that speaks the Loom protocol:
//!
//! ```text
//! <backend> list-disks --json        -> Vec<Disk> (tran added in v1.1, defaulted)
//! <backend> preflight --json         -> environment checks (v1.1, runs without root)
//! <backend> validate --config FILE   -> ValidationReport
//! <backend> plan --config FILE [--dry-run] --json
//!                                    -> step checklist/weights (v1.4)
//! <backend> --config FILE --yes-erase --progress [--dry-run]
//!                                    -> install, streaming JSONL events on stdout
//! ```
//!
//! v1.2 adds `{type:progress,id,done,total}` events inside a running step
//! (paths copied / paths to fetch for the current batch; total 0 means
//! indeterminate) and streams live command output as `log` lines, so the
//! gauge advances continuously and the log shows which package is copying.
//! v1.3 adds the `phase` field (fetch/build) and phase-blended progress;
//! v1.4 moves the ordered step list, labels, gauge weights and phase weights
//! into the backend's `plan` output. Older backends without `plan` keep
//! working through the built-in fallback checklist.
//!
//! `--dry-run` (v1.1) runs only preflight/validate/prepare/facter/eval and
//! changes no disks; passwords may still be passed (the backend ignores them).
//!
//! Passwords are NEVER part of the config JSON: they travel via
//! `INSTALLER_*_PASSWORD` environment variables only, and are zeroized on drop.
//!
//! The backend is `nixos-config/installer/backend.sh`; front- and back-end
//! live in the same repository now (installer/loom + installer/backend.sh).

use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::thread;

use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

/// Answers collected by the wizard.
/// Mirrors `nixos-config/installer/example-config.json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InstallConfig {
    pub disk: String,
    pub encrypt: bool,
    pub hostname: String,
    /// "desktop" or "headless"; old configs default to desktop.
    #[serde(default = "default_profile")]
    pub profile: String,
    /// Optional host capability: libvirt + virt-manager.
    #[serde(default)]
    pub virtualisation: bool,
    pub mesh: bool,
    pub mesh_ipv4: Option<String>,
    /// Base age identity (GitHub token); required on every host.
    pub age_key: Option<String>,
    /// Mesh-only age identity (mihomo/EasyTier); required when mesh=true.
    pub mesh_age_key: Option<String>,
    /// Must be "ERASE" (or the disk basename) to confirm wiping.
    pub confirm: String,
}

fn default_profile() -> String {
    "desktop".to_string()
}

/// One row of `list-disks --json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Disk {
    /// Stable path, e.g. /dev/disk/by-id/nvme-...
    pub path: String,
    pub size: String,
    pub model: String,
    pub serial: String,
    /// Transport (v1.1): "nvme", "sata", "usb", …; defaulted so pre-v1.1
    /// backends (no `tran` field) still parse.
    #[serde(default)]
    pub tran: String,
}

impl Disk {
    /// Parse the human-readable size ("10 GiB", "512M", "1.8 TiB") into bytes
    /// for the visual size bar. K/M/G/T mean 1024-based (lsblk convention);
    /// KB/MB/GB/TB are 1000-based. Returns None for unparseable sizes.
    pub fn size_bytes(&self) -> Option<u64> {
        let s = self.size.trim();
        // Split the leading number from the unit; lsblk writes "512M" with
        // no space, other tools write "10 GiB".
        let end = s
            .find(|c: char| !(c.is_ascii_digit() || c == '.'))
            .unwrap_or(s.len());
        let (num_s, unit) = s.split_at(end);
        let num: f64 = num_s.parse().ok()?;
        if !num.is_finite() || num < 0.0 {
            return None;
        }
        let mult: f64 = match unit.trim() {
            "B" | "" => 1.0,
            "K" | "KiB" => 1024.0,
            "M" | "MiB" => 1024.0 * 1024.0,
            "G" | "GiB" => 1024.0 * 1024.0 * 1024.0,
            "T" | "TiB" => 1024.0 * 1024.0 * 1024.0 * 1024.0,
            "KB" => 1e3,
            "MB" => 1e6,
            "GB" => 1e9,
            "TB" => 1e12,
            _ => return None,
        };
        Some((num * mult) as u64)
    }
}

/// One environment check from `preflight --json` (v1.1).
///
/// Ids: root, arch, uefi, live, mnt, network, memory, tools. All checks are
/// fatal except `memory` (warning only); a fatal failure blocks the install.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EnvCheck {
    pub id: String,
    pub label: String,
    pub ok: bool,
    #[serde(default)]
    pub detail: String,
    /// Missing `fatal` defaults to true: unknown failures must block wiping.
    #[serde(default = "fatal_default")]
    pub fatal: bool,
}

fn fatal_default() -> bool {
    true
}

/// Envelope of `preflight --json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PreflightReport {
    pub checks: Vec<EnvCheck>,
}

/// One field-level validation error from `validate`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct FieldError {
    pub field: String,
    pub msg: String,
}

/// Result of `validate --config`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ValidationReport {
    pub ok: bool,
    pub errors: Vec<FieldError>,
}

/// Protocol major version this frontend speaks. The backend's `plan` reports
/// its version; a mismatch is a hard error instead of silently rendering the
/// wrong checklist.
pub const SUPPORTED_PROTOCOL_MAJOR: u64 = 1;

/// One step of the install plan (protocol v1.4).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PlanStep {
    pub id: String,
    pub label: String,
    pub weight: f64,
}

/// Phase weights for the running install step (fetch/build blend).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct PlanPhases {
    pub fetch: f64,
    pub build: f64,
}

impl Default for PlanPhases {
    fn default() -> Self {
        Self {
            fetch: 0.45,
            build: 0.55,
        }
    }
}

/// Result of `plan --config FILE [--dry-run] --json` (protocol v1.4).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Plan {
    pub protocol: String,
    #[serde(default)]
    pub dry_run: bool,
    pub steps: Vec<PlanStep>,
    #[serde(default)]
    pub phases: Option<PlanPhases>,
}

impl Plan {
    /// Fail loudly when the backend speaks a different protocol major.
    pub fn check_protocol(&self) -> Result<()> {
        let major: u64 = self
            .protocol
            .split('.')
            .next()
            .and_then(|s| s.parse().ok())
            .with_context(|| format!("invalid backend protocol version: {}", self.protocol))?;
        if major != SUPPORTED_PROTOCOL_MAJOR {
            bail!(
                "backend protocol {} is not supported (Loom supports {}.x)",
                self.protocol,
                SUPPORTED_PROTOCOL_MAJOR
            );
        }
        Ok(())
    }
}

/// Secrets handed to the install child via environment only. Zeroized on drop.
#[derive(Debug, Default)]
pub struct Passwords {
    pub luks: Zeroizing<String>,
    pub wzy: Zeroizing<String>,
    pub root: Zeroizing<String>,
}

/// Query the backend for candidate target disks (live disk already excluded
/// by the backend).
pub fn list_disks(backend: &Path) -> Result<Vec<Disk>> {
    let out = Command::new(backend)
        .args(["list-disks", "--json"])
        .output()
        .with_context(|| format!("failed to run backend: {}", backend.display()))?;
    if !out.status.success() {
        bail!(
            "backend list-disks failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    serde_json::from_slice(&out.stdout).context("backend list-disks returned invalid JSON")
}

/// Environment checks via `preflight --json` (v1.1). Runs without root;
/// failing checks come back as `ok:false` rather than a non-zero exit.
/// `profile` lets the backend skip checks that do not apply (headless does
/// not install claude-code, so its CDN check is skipped).
pub fn preflight(backend: &Path, profile: &str) -> Result<Vec<EnvCheck>> {
    let out = Command::new(backend)
        .args(["preflight", "--json", "--profile", profile])
        .output()
        .with_context(|| format!("failed to run backend: {}", backend.display()))?;
    if !out.status.success() {
        bail!(
            "backend preflight failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    let report: PreflightReport =
        serde_json::from_slice(&out.stdout).context("backend preflight returned invalid JSON")?;
    Ok(report.checks)
}

/// Authoritative validation via the backend (reuses the install validators).
pub fn validate(backend: &Path, config: &InstallConfig) -> Result<ValidationReport> {
    let path = write_temp_config(config)?;
    let out = Command::new(backend)
        .arg("validate")
        .arg("--config")
        .arg(&path)
        .output();
    let _ = std::fs::remove_file(&path);
    let out = out.with_context(|| format!("failed to run backend: {}", backend.display()))?;
    if !out.status.success() {
        bail!(
            "backend validate failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    serde_json::from_slice(&out.stdout).context("backend validate returned invalid JSON")
}

/// Fetch the install step plan (protocol v1.4). Older backends have no
/// `plan` subcommand; the caller falls back to its built-in checklist.
pub fn plan(backend: &Path, config: &InstallConfig, dry_run: bool) -> Result<Plan> {
    let path = write_temp_config(config)?;
    let mut cmd = Command::new(backend);
    cmd.arg("plan").arg("--config").arg(&path).arg("--json");
    if dry_run {
        cmd.arg("--dry-run");
    }
    let out = cmd.output();
    let _ = std::fs::remove_file(&path);
    let out = out.with_context(|| format!("failed to run backend: {}", backend.display()))?;
    if !out.status.success() {
        bail!(
            "backend plan failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    serde_json::from_slice(&out.stdout).context("backend plan returned invalid JSON")
}

/// A progress event emitted by `backend.sh --progress` (JSONL).
#[derive(Debug, Clone, Deserialize)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum ProgressEvent {
    Step {
        id: String,
        #[serde(default)]
        label: String,
        state: String,
    },
    Log {
        line: String,
    },
    /// v1.2: intra-step batch progress. `done`/`total` = paths copied so far /
    /// paths to fetch for the current batch; `total` may be 0 (indeterminate).
    /// v1.3 adds `phase` (fetch/build/copy): per-phase counters inside the
    /// install step; absent on legacy v1.2 backends.
    Progress {
        id: String,
        done: u64,
        total: u64,
        #[serde(default)]
        phase: Option<String>,
    },
    Done {
        ok: bool,
        #[serde(default)]
        msg: String,
    },
    /// v1.5 (additive): nom-style dynamic panel feed from nix internal-json.
    /// `state` = start (kind/name set) / progress (done/total bytes) / stop.
    /// Older frontends ignore unknown event types.
    Activity {
        id: u64,
        #[serde(default)]
        kind: String,
        #[serde(default)]
        name: String,
        state: String,
        #[serde(default)]
        done: u64,
        #[serde(default)]
        total: u64,
    },
}

/// Messages from the install worker thread to the UI loop.
pub enum InstallMsg {
    Event(ProgressEvent),
    Finished(bool),
    Error(String),
}

/// Spawn the install in a worker thread, streaming JSONL progress events back
/// over a channel so the UI keeps rendering while the backend runs. Passwords
/// go via environment only; stdout is piped (parsed), stderr/stdin discarded.
/// With `dry_run`, `--dry-run` is appended and the backend only evaluates
/// (preflight/validate/prepare/facter/eval) — no disk changes.
pub fn spawn_install_progress(
    backend: &Path,
    config: &InstallConfig,
    pw: &Passwords,
    dry_run: bool,
) -> Result<Receiver<InstallMsg>> {
    let path = write_temp_config(config)?;
    let backend = backend.to_path_buf();
    let (luks, wzy, root) = (pw.luks.clone(), pw.wzy.clone(), pw.root.clone());
    let (tx, rx) = mpsc::channel();
    thread::spawn(move || {
        let mut cmd = Command::new(&backend);
        cmd.arg("--config")
            .arg(&path)
            .arg("--yes-erase")
            .arg("--progress");
        if dry_run {
            cmd.arg("--dry-run");
        }
        cmd.env("INSTALLER_LUKS_PASSWORD", luks.as_str())
            .env("INSTALLER_WZY_PASSWORD", wzy.as_str())
            .env("INSTALLER_ROOT_PASSWORD", root.as_str())
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        let mut child = match cmd.spawn() {
            Ok(c) => c,
            Err(e) => {
                let _ = tx.send(InstallMsg::Error(format!("spawn backend: {e}")));
                let _ = std::fs::remove_file(&path);
                return;
            }
        };
        // Drain stderr concurrently and surface it as log lines. The backend
        // turns command output into JSON log events, but a bash-level failure
        // (syntax error, missing command before the first step) only reaches
        // stderr; without this the UI would show "installation failed" with
        // an empty log. Read it in a thread so neither pipe can fill up.
        let stderr_thread = child.stderr.take().map(|stderr| {
            let tx = tx.clone();
            thread::spawn(move || {
                for line in BufReader::new(stderr).lines() {
                    let Ok(line) = line else { break };
                    if !line.is_empty()
                        && tx
                            .send(InstallMsg::Event(ProgressEvent::Log { line }))
                            .is_err()
                    {
                        break;
                    }
                }
            })
        });
        if let Some(stdout) = child.stdout.take() {
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                if let Ok(ev) = serde_json::from_str::<ProgressEvent>(&line)
                    && tx.send(InstallMsg::Event(ev)).is_err()
                {
                    break;
                }
            }
        }
        let ok = child.wait().map(|s| s.success()).unwrap_or(false);
        if let Some(thread) = stderr_thread {
            let _ = thread.join();
        }
        let _ = std::fs::remove_file(&path);
        let _ = tx.send(InstallMsg::Finished(ok));
    });
    Ok(rx)
}

fn write_temp_config(config: &InstallConfig) -> Result<PathBuf> {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .context("system clock before UNIX epoch")?
        .as_nanos();
    let path = std::env::temp_dir().join(format!("loom-{}-{nanos}.json", std::process::id()));
    let json = serde_json::to_vec_pretty(config).context("serialize config")?;
    std::fs::write(&path, json).with_context(|| format!("write {}", path.display()))?;
    Ok(path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn config_roundtrip_matches_backend_example() {
        let json = r#"{"disk":"/dev/disk/by-id/nvme-EXAMPLE","encrypt":true,"hostname":"wujie14","profile":"desktop","virtualisation":false,"mesh":false,"meshIpv4":null,"ageKey":null,"meshAgeKey":null,"confirm":"ERASE"}"#;
        let cfg: InstallConfig = serde_json::from_str(json).unwrap();
        assert_eq!(cfg.hostname, "wujie14");
        assert!(cfg.encrypt);
        let back = serde_json::to_value(&cfg).unwrap();
        assert_eq!(
            back,
            serde_json::from_str::<serde_json::Value>(json).unwrap()
        );

        // Pre-profile configs keep working and default to desktop.
        let legacy = r#"{"disk":"/dev/vda","encrypt":false,"hostname":"old","mesh":false,"confirm":"ERASE"}"#;
        let cfg: InstallConfig = serde_json::from_str(legacy).unwrap();
        assert_eq!(cfg.profile, "desktop");
        assert!(!cfg.virtualisation);
        assert!(cfg.mesh_age_key.is_none());
    }

    #[test]
    fn validation_report_parses() {
        let json = r#"{"ok":false,"errors":[{"field":"disk","msg":"nope"}]}"#;
        let r: ValidationReport = serde_json::from_str(json).unwrap();
        assert!(!r.ok);
        assert_eq!(r.errors[0].field, "disk");
    }

    #[test]
    fn disk_tran_defaults_for_old_backends() {
        // Pre-v1.1 backend: no tran field at all.
        let old = r#"{"path":"/dev/vda","size":"10 GiB","model":"FAKE","serial":"S1"}"#;
        let d: Disk = serde_json::from_str(old).unwrap();
        assert_eq!(d.tran, "");
        // v1.1 backend: tran present.
        let new =
            r#"{"path":"/dev/nvme0n1","size":"500 GiB","model":"SSD","serial":"S2","tran":"nvme"}"#;
        let d: Disk = serde_json::from_str(new).unwrap();
        assert_eq!(d.tran, "nvme");
    }

    #[test]
    fn disk_size_bytes_parses_units() {
        let d = |size: &str| Disk {
            path: String::new(),
            size: size.into(),
            model: String::new(),
            serial: String::new(),
            tran: String::new(),
        };
        assert_eq!(d("10 GiB").size_bytes(), Some(10 * 1024 * 1024 * 1024));
        assert_eq!(d("512M").size_bytes(), Some(512 * 1024 * 1024));
        assert_eq!(
            d("1.8 TiB").size_bytes(),
            Some((1.8 * 1024f64.powi(4)) as u64)
        );
        assert_eq!(d("2 TB").size_bytes(), Some(2_000_000_000_000));
        assert_eq!(d("bogus").size_bytes(), None);
        assert_eq!(d("10 XiB").size_bytes(), None);
    }

    #[test]
    fn progress_event_parses_v13_phase() {
        let ev: ProgressEvent = serde_json::from_str(
            r#"{"type":"progress","id":"install","phase":"build","done":2,"total":5}"#,
        )
        .unwrap();
        match ev {
            ProgressEvent::Progress {
                id,
                done,
                total,
                phase,
            } => {
                assert_eq!(id, "install");
                assert_eq!((done, total), (2, 5));
                assert_eq!(phase.as_deref(), Some("build"));
            }
            other => panic!("expected progress, got {other:?}"),
        }
    }

    #[test]
    fn progress_event_parses_including_indeterminate() {
        let ev: ProgressEvent =
            serde_json::from_str(r#"{"type":"progress","id":"install","done":3,"total":8}"#)
                .unwrap();
        match ev {
            ProgressEvent::Progress {
                id,
                done,
                total,
                phase,
            } => {
                assert_eq!(id, "install");
                assert_eq!(done, 3);
                assert_eq!(total, 8);
                assert_eq!(phase, None); // legacy v1.2 event
            }
            other => panic!("expected progress event, got {other:?}"),
        }
        // total=0: indeterminate batch (fraction must stay 0 in the UI).
        let ev: ProgressEvent =
            serde_json::from_str(r#"{"type":"progress","id":"install","done":0,"total":0}"#)
                .unwrap();
        match ev {
            ProgressEvent::Progress { done, total, .. } => {
                assert_eq!(done, 0);
                assert_eq!(total, 0);
            }
            other => panic!("expected progress event, got {other:?}"),
        }
        // v1.1 events are unchanged.
        assert!(matches!(
            serde_json::from_str::<ProgressEvent>(
                r#"{"type":"step","id":"install","state":"start"}"#
            )
            .unwrap(),
            ProgressEvent::Step { .. }
        ));
        assert!(matches!(
            serde_json::from_str::<ProgressEvent>(r#"{"type":"log","line":"x"}"#).unwrap(),
            ProgressEvent::Log { .. }
        ));
        assert!(matches!(
            serde_json::from_str::<ProgressEvent>(r#"{"type":"done","ok":true}"#).unwrap(),
            ProgressEvent::Done { .. }
        ));
    }

    #[cfg(unix)]
    #[test]
    fn install_streams_backend_stderr_as_log_lines() {
        use std::io::Write;
        use std::os::unix::fs::PermissionsExt;

        let dir = std::env::temp_dir().join(format!("loom-stderr-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let backend = dir.join("fake-backend.sh");
        // Use the bash found on PATH as the shebang: Nix's build sandbox has
        // no /usr/bin/env (or /bin), so "#!/usr/bin/env bash" cannot spawn.
        let bash = std::env::var_os("PATH")
            .and_then(|paths| {
                std::env::split_paths(&paths)
                    .map(|p| p.join("bash"))
                    .find(|p| p.is_file())
            })
            .expect("bash on PATH");
        let mut f = std::fs::File::create(&backend).unwrap();
        writeln!(f, "#!{}", bash.display()).unwrap();
        writeln!(f, "echo '{{\"type\":\"log\",\"line\":\"from stdout\"}}'").unwrap();
        writeln!(f, "echo 'bash crash detail' >&2").unwrap();
        drop(f);
        std::fs::set_permissions(&backend, std::fs::Permissions::from_mode(0o755)).unwrap();

        let cfg = InstallConfig {
            disk: "/dev/vda".into(),
            encrypt: false,
            hostname: "test".into(),
            profile: "desktop".into(),
            virtualisation: false,
            mesh: false,
            mesh_ipv4: None,
            age_key: None,
            mesh_age_key: None,
            confirm: "ERASE".into(),
        };
        let rx = spawn_install_progress(&backend, &cfg, &Passwords::default(), false).unwrap();
        let mut logs = Vec::new();
        let mut finished = None;
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(10);
        while finished.is_none() {
            assert!(
                std::time::Instant::now() < deadline,
                "backend did not finish"
            );
            match rx.recv_timeout(std::time::Duration::from_millis(500)) {
                Ok(InstallMsg::Event(ProgressEvent::Log { line })) => logs.push(line),
                Ok(InstallMsg::Finished(ok)) => finished = Some(ok),
                Ok(_) => {}
                Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {}
                Err(e) => panic!("install channel: {e}"),
            }
        }
        assert_eq!(finished, Some(true));
        assert!(logs.iter().any(|l| l == "from stdout"), "logs: {logs:?}");
        assert!(
            logs.iter().any(|l| l == "bash crash detail"),
            "stderr line missing from logs: {logs:?}"
        );
        let _ = std::fs::remove_file(&backend);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn plan_parses_and_checks_protocol() {
        let json = r#"{
            "protocol": "1.4",
            "dryRun": false,
            "steps": [
                {"id": "preflight", "label": "Preflight checks", "weight": 1},
                {"id": "install", "label": "Install system", "weight": 66}
            ],
            "phases": {"fetch": 0.45, "build": 0.55}
        }"#;
        let p: Plan = serde_json::from_str(json).unwrap();
        assert_eq!(p.protocol, "1.4");
        assert!(!p.dry_run);
        assert_eq!(p.steps[1].id, "install");
        assert_eq!(p.steps[1].weight, 66.0);
        assert_eq!(p.phases.unwrap().fetch, 0.45);
        p.check_protocol().unwrap();
        // phases are optional; protocol major must parse.
        let p: Plan = serde_json::from_str(r#"{"protocol": "1.4", "steps": []}"#).unwrap();
        assert!(p.phases.is_none());
        p.check_protocol().unwrap();
        let p: Plan = serde_json::from_str(r#"{"protocol": "2.0", "steps": []}"#).unwrap();
        assert!(p.check_protocol().is_err());
        let p: Plan = serde_json::from_str(r#"{"protocol": "beta", "steps": []}"#).unwrap();
        assert!(p.check_protocol().is_err());
    }

    #[test]
    fn env_check_parses_preflight_report() {
        let json = r#"{"checks":[
            {"id":"root","label":"Running as root","ok":true,"detail":"uid 0","fatal":true},
            {"id":"memory","label":"Enough memory","ok":false,"detail":"1.8 GiB","fatal":false}
        ]}"#;
        let r: PreflightReport = serde_json::from_str(json).unwrap();
        assert_eq!(r.checks.len(), 2);
        assert!(r.checks[0].ok);
        assert!(r.checks[0].fatal);
        assert_eq!(r.checks[0].detail, "uid 0");
        assert!(!r.checks[1].ok);
        assert!(!r.checks[1].fatal);
        // Minimal check: detail/fatal defaulted (fatal=true is the safe default).
        let min: EnvCheck =
            serde_json::from_str(r#"{"id":"uefi","label":"UEFI","ok":false}"#).unwrap();
        assert_eq!(min.detail, "");
        assert!(min.fatal);
    }
}
