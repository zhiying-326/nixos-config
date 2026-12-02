//! `loom backend`: installer backend commands (migration from installer/backend.sh).
//!
//! The query commands (`plan`, `list-disks`, `preflight`) live in Rust; the
//! bash backend still owns validate and the install orchestration. backend.sh
//! probes `loom backend <cmd> --help` and delegates when available, keeping
//! the old bash implementations as a fallback.

use std::path::{Path, PathBuf};
use std::process::Command;
use std::thread;

use anyhow::{Context, Result, bail};
use serde::Deserialize;
use serde_json::{Value, json};

use crate::backend::Disk;

pub const PROTOCOL: &str = "1.4";

pub fn main<I: Iterator<Item = String>>(mut args: I) -> Result<()> {
    let Some(command) = args.next() else {
        bail!("loom backend needs a subcommand (list-disks|preflight|plan; see --help)");
    };
    match command.as_str() {
        "list-disks" => list_disks_cmd(args),
        "preflight" => preflight_cmd(args),
        "plan" => plan_cmd(args),
        "-h" | "--help" => {
            println!("loom backend — installer backend commands");
            println!("usage: loom backend <subcommand> ...");
            println!(
                "  list-disks --json              candidate disks (path/size/model/serial/tran)"
            );
            println!("  preflight --json               environment checks (no root needed)");
            println!(
                "  plan --config FILE [--dry-run] --json  install step plan (protocol {PROTOCOL})"
            );
            Ok(())
        }
        other => bail!("unknown backend subcommand: {other} (see --help)"),
    }
}

/// `list-disks --json`: whole disks minus live/zram/dm/loop and /iso mounts.
fn list_disks_cmd<I: Iterator<Item = String>>(args: I) -> Result<()> {
    parse_json_only(args, "usage: loom backend list-disks --json")?;
    require_command("lsblk")?;
    let disks = list_disks()?;
    println!("{}", serde_json::to_string(&disks)?);
    Ok(())
}

/// `preflight --json`: environment report; never fails because a check failed.
fn preflight_cmd<I: Iterator<Item = String>>(args: I) -> Result<()> {
    parse_json_only(args, "usage: loom backend preflight --json")?;
    let checks = preflight_checks();
    println!("{}", serde_json::to_string(&json!({"checks": checks}))?);
    Ok(())
}

/// Quiet `--json` parser shared by the query commands.
fn parse_json_only<I: Iterator<Item = String>>(args: I, help: &str) -> Result<()> {
    for arg in args {
        match arg.as_str() {
            "--json" => {}
            "-h" | "--help" => {
                println!("{help}");
                std::process::exit(0);
            }
            other => bail!("unknown argument: {other} (see --help)"),
        }
    }
    Ok(())
}

#[derive(Debug, Deserialize)]
struct Lsblk {
    blockdevices: Vec<LsblkDevice>,
}

#[derive(Debug, Deserialize)]
struct LsblkDevice {
    path: String,
    #[serde(rename = "type")]
    kind: String,
    #[serde(default)]
    size: Option<String>,
    #[serde(default)]
    model: Option<String>,
    #[serde(default)]
    serial: Option<String>,
    #[serde(default)]
    tran: Option<String>,
    #[serde(default)]
    mountpoints: Option<Vec<Option<String>>>,
    #[serde(default)]
    children: Vec<LsblkDevice>,
}

impl LsblkDevice {
    fn has_iso_mount(&self) -> bool {
        self.mountpoints
            .iter()
            .flatten()
            .flatten()
            .any(|m| m == "/iso" || m == "/ventoy")
            || self.children.iter().any(LsblkDevice::has_iso_mount)
    }
}

/// Candidate whole disks, mirroring installer/lib/disks.sh list_disks().
fn list_disks() -> Result<Vec<Disk>> {
    let live = live_disk();
    let live_canon = live.as_deref().and_then(|p| std::fs::canonicalize(p).ok());
    let out = Command::new("lsblk")
        .args([
            "--json",
            "-o",
            "PATH,TYPE,SIZE,MODEL,SERIAL,TRAN,MOUNTPOINTS",
        ])
        .output()
        .context("run lsblk")?;
    if !out.status.success() {
        bail!(
            "lsblk failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    let table: Lsblk =
        serde_json::from_slice(&out.stdout).context("lsblk returned invalid JSON")?;
    let mut disks = Vec::new();
    for dev in table.blockdevices {
        if dev.kind != "disk" || is_virtual(&dev.path) || dev.has_iso_mount() {
            continue;
        }
        if let (Some(live), Ok(canon)) = (&live_canon, std::fs::canonicalize(&dev.path))
            && canon == *live
        {
            continue;
        }
        let Some(stable) = stable_path(&dev.path) else {
            eprintln!(
                "warning: no by-id/by-path stable path, skipped: {}",
                dev.path
            );
            continue;
        };
        let model = dev.model.unwrap_or_default();
        disks.push(Disk {
            path: stable,
            size: dev.size.unwrap_or_default(),
            model: if model.is_empty() {
                "unknown".to_string()
            } else {
                model
            },
            serial: dev.serial.unwrap_or_default(),
            tran: dev.tran.unwrap_or_default(),
        });
    }
    Ok(disks)
}

fn is_virtual(path: &str) -> bool {
    path.starts_with("/dev/zram") || path.starts_with("/dev/dm-") || path.starts_with("/dev/loop")
}

/// First /dev/disk/by-id, then by-path link resolving to the device.
fn stable_path(dev: &str) -> Option<String> {
    let canon = std::fs::canonicalize(dev).ok()?;
    for dir in ["/dev/disk/by-id", "/dev/disk/by-path"] {
        let Ok(entries) = std::fs::read_dir(dir) else {
            continue;
        };
        let mut paths: Vec<PathBuf> = entries.filter_map(|e| e.ok()).map(|e| e.path()).collect();
        paths.sort();
        for link in paths {
            if std::fs::canonicalize(&link).ok().as_ref() == Some(&canon) {
                return Some(link.to_string_lossy().into_owned());
            }
        }
    }
    None
}

/// Live boot disk: /iso source, else the first iso9660 partition; resolve
/// loop-backed and partitioned sources up to their whole disk.
fn live_disk() -> Option<String> {
    let src = run_stdout("findmnt", &["-nro", "SOURCE", "/iso"])
        .filter(|s| !s.is_empty())
        .or_else(|| {
            run_stdout("lsblk", &["-nro", "PATH,FSTYPE"]).and_then(|out| {
                out.lines().find_map(|line| {
                    let mut it = line.split_whitespace();
                    let path = it.next()?;
                    let fstype = it.next()?;
                    (fstype == "iso9660").then(|| path.to_string())
                })
            })
        })?;
    parent_disk(&src)
}

fn parent_disk(dev: &str) -> Option<String> {
    let mut dev = dev.split('[').next().unwrap_or(dev).to_string();
    if run_stdout("lsblk", &["-dnro", "TYPE", &dev]).as_deref() == Some("loop")
        && command_exists("losetup")
        && let Some(backing) =
            run_stdout("losetup", &["-n", "-O", "BACK-FILE", &dev]).filter(|s| !s.is_empty())
        && let Some(host) =
            run_stdout("findmnt", &["-nro", "SOURCE", "-T", &backing]).filter(|s| !s.is_empty())
    {
        dev = host.split('[').next().unwrap_or(host.as_str()).to_string();
    }
    run_stdout("lsblk", &["-snro", "NAME,TYPE", &dev]).and_then(|out| {
        out.lines().find_map(|line| {
            let mut it = line.split_whitespace();
            let name = it.next()?;
            let kind = it.next()?;
            (kind == "disk").then(|| format!("/dev/{name}"))
        })
    })
}

/// Environment checks, mirroring installer/lib/checks.sh preflight_report().
fn preflight_checks() -> Vec<Value> {
    let mut checks = Vec::new();

    let euid = unsafe { libc::geteuid() };
    if euid == 0 {
        checks.push(check("root", "Running as root", true, true, "uid 0"));
    } else {
        checks.push(check(
            "root",
            "Running as root",
            false,
            true,
            &format!("uid {euid} (run with sudo)"),
        ));
    }

    let arch = std::env::consts::ARCH;
    if arch == "x86_64" {
        checks.push(check("arch", "x86_64 architecture", true, true, arch));
    } else {
        checks.push(check(
            "arch",
            "x86_64 architecture",
            false,
            true,
            &format!("{arch} (x86_64 only)"),
        ));
    }

    let uefi = Path::new("/sys/firmware/efi").exists();
    checks.push(check(
        "uefi",
        "UEFI firmware",
        uefi,
        true,
        if uefi {
            "/sys/firmware/efi present"
        } else {
            "no /sys/firmware/efi; boot the live ISO in UEFI mode"
        },
    ));

    let fstype = run_stdout("findmnt", &["-nro", "FSTYPE", "/"]).unwrap_or_default();
    match fstype.as_str() {
        "overlay" | "squashfs" | "iso9660" | "tmpfs" | "ramfs" => {
            checks.push(check(
                "live",
                "NixOS live environment",
                true,
                true,
                &format!("/ is {fstype}"),
            ));
        }
        _ if std::env::var("INSTALLER_ALLOW_INSTALLED").as_deref() == Ok("1") => {
            checks.push(check(
                "live",
                "NixOS live environment",
                true,
                true,
                &format!(
                    "/ is {}; INSTALLER_ALLOW_INSTALLED=1 override (testing/dry-run only)",
                    default_unknown(&fstype)
                ),
            ));
        }
        _ => {
            checks.push(check(
                "live",
                "NixOS live environment",
                false,
                true,
                &format!(
                    "/ is {}, not a live environment; boot the official NixOS live ISO",
                    default_unknown(&fstype)
                ),
            ));
        }
    }

    let mnt_mounted = Command::new("mountpoint")
        .arg("-q")
        .arg("/mnt")
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    if mnt_mounted {
        checks.push(check(
            "mnt",
            "/mnt not mounted",
            false,
            true,
            "umount -R /mnt first",
        ));
    } else {
        checks.push(check(
            "mnt",
            "/mnt not mounted",
            true,
            true,
            "/mnt is not a mountpoint",
        ));
    }

    let (net_ok, net_detail) = network_check();
    checks.push(check(
        "network",
        "Network (Nix cache reachable)",
        net_ok,
        true,
        net_detail,
    ));

    let mem_kib = read_mem_total_kib();
    match mem_kib {
        Some(kib) if kib < 8 * 1024 * 1024 => checks.push(check(
            "memory",
            "RAM >= 8 GiB",
            false,
            false,
            &format!(
                "RAM < 8 GiB ({kib} KiB): the live /nix tmpfs may OOM; see docs/install-real-hardware.md for the zram workaround"
            ),
        )),
        Some(kib) => checks.push(check(
            "memory",
            "RAM >= 8 GiB",
            true,
            false,
            &format!("{} GiB RAM", kib / 1024 / 1024),
        )),
        None => checks.push(check(
            "memory",
            "RAM >= 8 GiB",
            true,
            false,
            "MemTotal unavailable",
        )),
    }

    let required = [
        "nix",
        "curl",
        "lsblk",
        "findmnt",
        "jq",
        "nixos-facter",
        "disko",
        "nixos-install",
        "nixos-enter",
        "cryptsetup",
        "tar",
    ];
    let missing: Vec<&str> = required
        .iter()
        .copied()
        .filter(|cmd| !command_exists(cmd))
        .collect();
    if missing.is_empty() {
        checks.push(check(
            "tools",
            "Required tools available",
            true,
            true,
            "all required commands present",
        ));
    } else {
        checks.push(check(
            "tools",
            "Required tools available",
            false,
            true,
            &format!("missing: {}", missing.join(", ")),
        ));
    }

    checks
}

fn check(id: &str, label: &str, ok: bool, fatal: bool, detail: &str) -> Value {
    json!({"id": id, "label": label, "ok": ok, "detail": detail, "fatal": fatal})
}

fn default_unknown(s: &str) -> &str {
    if s.is_empty() { "unknown" } else { s }
}

/// Two mirrors in parallel, 6s cap each (same as checks.sh).
fn network_check() -> (bool, &'static str) {
    let mirrors = [
        "https://cache.nixos.org/nix-cache-info",
        "https://mirrors.ustc.edu.cn/nix-channels/store/nix-cache-info",
    ];
    let handles: Vec<_> = mirrors
        .iter()
        .map(|url| {
            let url = *url;
            thread::spawn(move || {
                Command::new("curl")
                    .args(["-fsS", "--max-time", "6", url])
                    .output()
                    .map(|out| out.status.success())
                    .unwrap_or(false)
            })
        })
        .collect();
    let mut joined = handles.into_iter().map(|h| h.join().unwrap_or(false));
    let ok1 = joined.next().unwrap_or(false);
    let ok2 = joined.next().unwrap_or(false);
    if ok1 {
        (true, "cache.nixos.org reachable")
    } else if ok2 {
        (true, "mirrors.ustc.edu.cn reachable")
    } else {
        (false, "no network; run nmtui to connect first")
    }
}

fn read_mem_total_kib() -> Option<u64> {
    let text = std::fs::read_to_string("/proc/meminfo").ok()?;
    text.lines().find_map(|line| {
        let rest = line.strip_prefix("MemTotal:")?;
        rest.split_whitespace().next()?.parse().ok()
    })
}

fn run_stdout(program: &str, args: &[&str]) -> Option<String> {
    let out = Command::new(program).args(args).output().ok()?;
    if !out.status.success() {
        return None;
    }
    Some(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

fn require_command(name: &str) -> Result<()> {
    if command_exists(name) {
        Ok(())
    } else {
        bail!("missing {name}; run inside 'nix develop .#installer'")
    }
}

fn command_exists(name: &str) -> bool {
    use std::os::unix::fs::PermissionsExt;
    let Some(path) = std::env::var_os("PATH") else {
        return false;
    };
    std::env::split_paths(&path).any(|dir| {
        let candidate = dir.join(name);
        candidate
            .metadata()
            .map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
            .unwrap_or(false)
    })
}

fn plan_cmd<I: Iterator<Item = String>>(mut args: I) -> Result<()> {
    let mut config = None;
    let mut dry_run = false;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--config" => {
                config = Some(PathBuf::from(args.next().context("--config needs a file")?));
            }
            "--dry-run" => dry_run = true,
            "--json" => {}
            "-h" | "--help" => {
                println!("usage: loom backend plan --config FILE [--dry-run] --json");
                return Ok(());
            }
            other => bail!("unknown plan argument: {other} (see --help)"),
        }
    }

    let mesh = match &config {
        Some(path) => {
            let text = std::fs::read_to_string(path)
                .with_context(|| format!("cannot read config: {}", path.display()))?;
            let value: Value = serde_json::from_str(&text).context("config is not valid JSON")?;
            let object = value.as_object().context("config must be a JSON object")?;
            match object.get("mesh") {
                Some(mesh) => mesh.as_bool().context("config.mesh must be true/false")?,
                None => false,
            }
        }
        None => false,
    };

    let plan = json!({
        "protocol": PROTOCOL,
        "dryRun": dry_run,
        "steps": plan_steps(dry_run, mesh),
        "phases": {"fetch": 0.45, "build": 0.55},
    });
    println!("{}", serde_json::to_string(&plan)?);
    Ok(())
}

fn step(id: &str, label: &str, weight: u64) -> Value {
    json!({"id": id, "label": label, "weight": weight})
}

/// Canonical step plan; must stay in sync with run_install's step events.
pub fn plan_steps(dry_run: bool, mesh: bool) -> Vec<Value> {
    let mut steps = vec![
        step("preflight", "Preflight checks", 1),
        step("validate", "Validate answers", 1),
        step("prepare", "Prepare configuration", 2),
        step("facter", "Detect hardware (nixos-facter)", 4),
        step("eval", "Pre-wipe evaluation", 10),
    ];
    if dry_run {
        return steps;
    }
    steps.push(step("disko", "Partition & format (disko)", 6));
    steps.push(step("target", "Copy config to target", 1));
    if mesh {
        steps.push(step("agekey", "Copy age key", 1));
    }
    steps.push(step("install", "Install system (nixos-install)", 66));
    steps.push(step("passwords", "Set user passwords", 1));
    steps.push(step("export", "Export config repo", 4));
    steps.push(step("cleanup", "Unmount & finish", 3));
    steps
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ids(steps: &[Value]) -> Vec<&str> {
        steps.iter().map(|s| s["id"].as_str().unwrap()).collect()
    }

    #[test]
    fn filters_virtual_and_iso_mounted_disks() {
        for path in ["/dev/zram0", "/dev/dm-0", "/dev/loop3"] {
            assert!(is_virtual(path), "{path}");
        }
        for path in ["/dev/nvme0n1", "/dev/sda"] {
            assert!(!is_virtual(path), "{path}");
        }
        let dev: LsblkDevice = serde_json::from_value(serde_json::json!({
            "path": "/dev/sda",
            "type": "disk",
            "mountpoints": [null],
            "children": [
                {"path": "/dev/sda1", "type": "part", "mountpoints": ["/iso"]}
            ]
        }))
        .unwrap();
        assert!(dev.has_iso_mount());
        let dev: LsblkDevice = serde_json::from_value(serde_json::json!({
            "path": "/dev/sdb",
            "type": "disk",
            "mountpoints": [null],
            "children": []
        }))
        .unwrap();
        assert!(!dev.has_iso_mount());
        assert_eq!(default_unknown(""), "unknown");
        assert_eq!(default_unknown("ext4"), "ext4");
    }

    #[test]
    fn plan_steps_default_mesh_dry_run() {
        assert_eq!(
            ids(&plan_steps(false, false)),
            [
                "preflight",
                "validate",
                "prepare",
                "facter",
                "eval",
                "disko",
                "target",
                "install",
                "passwords",
                "export",
                "cleanup"
            ]
        );
        assert_eq!(
            ids(&plan_steps(false, true)),
            [
                "preflight",
                "validate",
                "prepare",
                "facter",
                "eval",
                "disko",
                "target",
                "agekey",
                "install",
                "passwords",
                "export",
                "cleanup"
            ]
        );
        assert_eq!(
            ids(&plan_steps(true, true)),
            ["preflight", "validate", "prepare", "facter", "eval"]
        );
        let weights: Vec<u64> = plan_steps(false, false)
            .iter()
            .map(|s| s["weight"].as_u64().unwrap())
            .collect();
        assert_eq!(weights, [1, 1, 2, 4, 10, 6, 1, 66, 1, 4, 3]);
    }
}
