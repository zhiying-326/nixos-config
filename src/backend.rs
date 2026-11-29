//! Backend protocol client (v0).
//!
//! A backend is any executable that speaks the Loom protocol:
//!
//! ```text
//! <backend> list-disks --json        -> Vec<Disk>
//! <backend> validate --config FILE   -> ValidationReport
//! <backend> --config FILE --yes-erase --progress
//!                                    -> install, streaming JSONL events on stdout
//! ```
//!
//! Passwords are NEVER part of the config JSON: they travel via
//! `INSTALLER_*_PASSWORD` environment variables only, and are zeroized on drop.
//!
//! The backend is `nixos-config/installer/backend.sh`; new features are
//! developed front- and back-end together in that repo.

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
    pub mesh: bool,
    pub mesh_ipv4: Option<String>,
    pub age_key: Option<String>,
    /// Must be "ERASE" (or the disk basename) to confirm wiping.
    pub confirm: String,
}

/// One row of `list-disks --json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Disk {
    /// Stable path, e.g. /dev/disk/by-id/nvme-...
    pub path: String,
    pub size: String,
    pub model: String,
    pub serial: String,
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
    Done {
        ok: bool,
        #[serde(default)]
        msg: String,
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
pub fn spawn_install_progress(
    backend: &Path,
    config: &InstallConfig,
    pw: &Passwords,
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
            .arg("--progress")
            .env("INSTALLER_LUKS_PASSWORD", luks.as_str())
            .env("INSTALLER_WZY_PASSWORD", wzy.as_str())
            .env("INSTALLER_ROOT_PASSWORD", root.as_str())
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        let mut child = match cmd.spawn() {
            Ok(c) => c,
            Err(e) => {
                let _ = tx.send(InstallMsg::Error(format!("spawn backend: {e}")));
                let _ = std::fs::remove_file(&path);
                return;
            }
        };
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
        let json = r#"{"disk":"/dev/disk/by-id/nvme-EXAMPLE","encrypt":true,"hostname":"wujie14","mesh":false,"meshIpv4":null,"ageKey":null,"confirm":"ERASE"}"#;
        let cfg: InstallConfig = serde_json::from_str(json).unwrap();
        assert_eq!(cfg.hostname, "wujie14");
        assert!(cfg.encrypt);
        let back = serde_json::to_value(&cfg).unwrap();
        assert_eq!(
            back,
            serde_json::from_str::<serde_json::Value>(json).unwrap()
        );
    }

    #[test]
    fn validation_report_parses() {
        let json = r#"{"ok":false,"errors":[{"field":"disk","msg":"nope"}]}"#;
        let r: ValidationReport = serde_json::from_str(json).unwrap();
        assert!(!r.ok);
        assert_eq!(r.errors[0].field, "disk");
    }
}
