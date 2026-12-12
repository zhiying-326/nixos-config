//! `loom backend`: installer backend commands (migration from installer/backend.sh).
//!
//! The query commands (`plan`, `list-disks`, `preflight`) live in Rust; the
//! bash backend still owns validate and the install orchestration. backend.sh
//! probes `loom backend <cmd> --help` and delegates when available, keeping
//! the old bash implementations as a fallback.

use std::os::unix::fs::FileTypeExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;

use anyhow::{Context, Result, bail};
use serde::Deserialize;
use serde_json::{Value, json};

use crate::backend::Disk;

pub const PROTOCOL: &str = "1.5";

pub fn main<I: Iterator<Item = String>>(mut args: I) -> Result<()> {
    normalize_proxy_env();
    let Some(command) = args.next() else {
        bail!("loom backend needs a subcommand (list-disks|preflight|plan; see --help)");
    };
    match command.as_str() {
        "list-disks" => list_disks_cmd(args),
        "preflight" => preflight_cmd(args),
        "validate" => validate_cmd(args),
        "plan" => plan_cmd(args),
        "-h" | "--help" => {
            println!("loom backend — installer backend commands");
            println!("usage: loom backend <subcommand> ...");
            println!(
                "  list-disks --json              candidate disks (path/size/model/serial/tran)"
            );
            println!(
                "  preflight --json [--profile P] environment checks (no root needed; P=desktop|headless)"
            );
            println!(
                "  validate --config FILE         field-level answers validation {{ok, errors}}"
            );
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

/// `preflight --json [--profile desktop|headless]`: environment report; never
/// fails because a check failed. Headless skips the claude-code CDN check
/// because the headless profile does not install AI tools.
fn preflight_cmd<I: Iterator<Item = String>>(mut args: I) -> Result<()> {
    let mut profile = "desktop".to_string();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--json" => {}
            "--profile" => {
                profile = args.next().context("--profile needs desktop|headless")?;
            }
            "-h" | "--help" => {
                println!("usage: loom backend preflight --json [--profile desktop|headless]");
                std::process::exit(0);
            }
            other => bail!("unknown argument: {other} (see --help)"),
        }
    }
    if !matches!(profile.as_str(), "desktop" | "headless") {
        bail!("invalid profile: {profile} (expected desktop or headless)");
    }
    let checks = preflight_checks(&profile);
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

/// `validate --config FILE`: the authoritative field-level checks used by the
/// install path. Always emits a JSON report, even when the checks fail.
fn validate_cmd<I: Iterator<Item = String>>(mut args: I) -> Result<()> {
    let mut config = None;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--config" => {
                config = Some(PathBuf::from(args.next().context("--config needs a file")?));
            }
            "-h" | "--help" => {
                println!("usage: loom backend validate --config FILE");
                return Ok(());
            }
            other => bail!("unknown argument: {other} (see --help)"),
        }
    }
    let config = config.context("validate needs --config FILE")?;
    let report = match read_config_object(&config) {
        Some(value) => {
            require_command("lsblk")?;
            require_command("findmnt")?;
            validate_config(&value)?
        }
        None => json!({
            "ok": false,
            "errors": [{
                "field": "config",
                "msg": "cannot read config or not a JSON object",
            }],
        }),
    };
    println!("{}", serde_json::to_string(&report)?);
    Ok(())
}

fn read_config_object(path: &Path) -> Option<Value> {
    let data = std::fs::read(path).ok()?;
    let value: Value = serde_json::from_slice(&data).ok()?;
    value.is_object().then_some(value)
}

/// Mirrors backend.sh cmd_validate() (installer/lib/settings.sh semantics).
fn validate_config(config: &Value) -> Result<Value> {
    let disk = jq_field(config, "disk");
    let hostname = jq_field(config, "hostname").unwrap_or_else(|| "wujie14".to_string());
    let encrypt = match config.get("encrypt") {
        Some(value) => jq_string(value),
        None => "true".to_string(),
    };
    let mesh = match config.get("mesh") {
        Some(value) => jq_string(value),
        None => "false".to_string(),
    };
    let profile = jq_field(config, "profile").unwrap_or_else(|| "desktop".to_string());
    let virtualisation = match config.get("virtualisation") {
        Some(value) => jq_string(value),
        None => "false".to_string(),
    };
    let mesh_ipv4 = jq_field(config, "meshIpv4");
    let age_key = jq_field(config, "ageKey");
    let mesh_age_key = jq_field(config, "meshAgeKey");

    let mut errors = Vec::new();
    if !hostname_valid(&hostname) {
        errors.push(validation_error(
            "hostname",
            "invalid hostname (start with a letter; letters, digits, hyphen)",
        ));
    }
    if !matches!(encrypt.as_str(), "true" | "false") {
        errors.push(validation_error("encrypt", "must be true/false"));
    }
    if !matches!(mesh.as_str(), "true" | "false") {
        errors.push(validation_error("mesh", "must be true/false"));
    }
    if !matches!(virtualisation.as_str(), "true" | "false") {
        errors.push(validation_error("virtualisation", "must be true/false"));
    }
    if !matches!(profile.as_str(), "desktop" | "headless") {
        errors.push(validation_error("profile", "must be desktop or headless"));
    }
    if let Err(msg) = validate_disk(disk.as_deref()) {
        errors.push(validation_error("disk", &msg));
    }
    if let Some(key) = age_key.as_deref()
        && let Err(msg) = check_age_key(Some(key), BASE_SECRETS)
    {
        errors.push(validation_error("ageKey", &msg));
    }
    if mesh == "true" {
        for cmd in ["age", "age-keygen", "nix"] {
            require_command(cmd)?;
        }
        match mesh_ipv4.as_deref() {
            None => errors.push(validation_error(
                "meshIpv4",
                "mesh requires an EasyTier static IPv4 (CIDR)",
            )),
            Some(cidr) if !ipv4_valid(cidr) => errors.push(validation_error(
                "meshIpv4",
                "invalid IPv4 (need a usable host address in CIDR form)",
            )),
            Some(_) => {}
        }
        if age_key.is_none() {
            errors.push(validation_error(
                "ageKey",
                "every host needs the base age key (GitHub token)",
            ));
        }
        match mesh_age_key.as_deref() {
            None => errors.push(validation_error(
                "meshAgeKey",
                "mesh requires the mesh age key (mihomo/EasyTier secrets)",
            )),
            Some(key) => {
                if let Err(msg) = check_age_key(Some(key), MESH_SECRETS) {
                    errors.push(validation_error("meshAgeKey", &msg));
                }
            }
        }
    }
    Ok(json!({"ok": errors.is_empty(), "errors": errors}))
}

const BASE_SECRETS: &[&str] = &["github-token.age"];
const MESH_SECRETS: &[&str] = &["mihomo-config.yaml.age", "easytier-network.env.age"];

fn validation_error(field: &str, msg: &str) -> Value {
    json!({"field": field, "msg": msg})
}

/// `jq -r` stringification: strings bare, everything else compact JSON.
fn jq_string(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

/// `jq -r '.field // empty'`: null and false count as empty.
fn jq_field(config: &Value, key: &str) -> Option<String> {
    config
        .get(key)
        .filter(|v| !matches!(v, Value::Null | Value::Bool(false)))
        .map(jq_string)
}

/// `^[a-zA-Z]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$`
pub(crate) fn hostname_valid(name: &str) -> bool {
    let bytes = name.as_bytes();
    if !bytes.first().is_some_and(u8::is_ascii_alphabetic) || bytes.len() > 63 {
        return false;
    }
    if bytes.len() == 1 {
        return true;
    }
    let Some((last, rest)) = bytes.split_last() else {
        return false;
    };
    last.is_ascii_alphanumeric()
        && rest[1..]
            .iter()
            .all(|b| b.is_ascii_alphanumeric() || *b == b'-')
}

const MIN_DISK_BYTES: u64 = 20 * 1024 * 1024 * 1024;

/// Mirrors installer/lib/disks.sh validate_disk(); first failure only.
pub(crate) fn validate_disk(disk: Option<&str>) -> Result<(), String> {
    let disk = disk.ok_or_else(|| "no target disk selected".to_string())?;
    if !(disk.starts_with("/dev/disk/by-id/") || disk.starts_with("/dev/disk/by-path/")) {
        return Err(format!(
            "target disk must use a /dev/disk/by-id/ or by-path/ path: {disk}"
        ));
    }
    let is_block = std::fs::metadata(disk)
        .map(|m| m.file_type().is_block_device())
        .unwrap_or(false);
    if !is_block {
        return Err(format!(
            "target disk does not exist or is not a block device: {disk}"
        ));
    }
    let real = std::fs::canonicalize(disk)
        .map(|p| p.to_string_lossy().into_owned())
        .map_err(|_| format!("target disk does not exist or is not a block device: {disk}"))?;
    let kind = run_stdout("lsblk", &["-dnro", "TYPE", &real]).unwrap_or_default();
    if kind != "disk" {
        return Err(format!(
            "not a whole disk (whole-disk install only): {disk}"
        ));
    }
    if run_stdout("lsblk", &["-dnro", "RO", &real]).as_deref() == Some("1") {
        return Err(format!("device is read-only: {disk}"));
    }
    let Ok(size) = run_stdout("lsblk", &["-bdnro", "SIZE", &real])
        .unwrap_or_default()
        .parse::<u64>()
    else {
        return Err(format!("cannot determine target disk size: {disk}"));
    };
    if size < MIN_DISK_BYTES {
        return Err(format!(
            "target disk is too small (need at least 20 GiB for the desktop closure): {disk} ({} GiB)",
            size / 1024 / 1024 / 1024
        ));
    }
    if let Some(live) = live_disk() {
        let live_real = std::fs::canonicalize(&live)
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_else(|_| live.clone());
        if real == live_real {
            return Err(format!("target is the live boot disk; refusing: {live}"));
        }
    }
    if disk_has_mounts(&real) {
        return Err(format!(
            "target has mounted partitions (incl. swap); umount first: {disk}"
        ));
    }
    Ok(())
}

fn disk_has_mounts(real: &str) -> bool {
    run_stdout("lsblk", &["-nro", "MOUNTPOINTS", real]).is_some_and(|out| !out.trim().is_empty())
}

/// Mirrors installer/lib/settings.sh ipv4_valid(): CIDR shape, octets <= 255,
/// prefix <= 32, and (prefix < 31) a usable host address.
pub(crate) fn ipv4_valid(cidr: &str) -> bool {
    let Some((ip, prefix)) = cidr.split_once('/') else {
        return false;
    };
    if prefix.is_empty() || prefix.len() > 2 || !prefix.bytes().all(|b| b.is_ascii_digit()) {
        return false;
    }
    let Ok(prefix) = prefix.parse::<u8>() else {
        return false;
    };
    if prefix > 32 {
        return false;
    }
    let prefix = u32::from(prefix);
    let mut octets = [0u32; 4];
    let parts: Vec<&str> = ip.split('.').collect();
    if parts.len() != 4 {
        return false;
    }
    for (octet, part) in octets.iter_mut().zip(parts) {
        if part.is_empty() || part.len() > 3 || !part.bytes().all(|b| b.is_ascii_digit()) {
            return false;
        }
        let Ok(value) = part.parse::<u16>() else {
            return false;
        };
        if value > 255 {
            return false;
        }
        *octet = u32::from(value);
    }
    if prefix < 31 {
        let ipint = (octets[0] << 24) | (octets[1] << 16) | (octets[2] << 8) | octets[3];
        let mask: u32 = if prefix == 0 {
            0
        } else {
            u32::MAX << (32 - prefix)
        };
        let host = ipint & !mask;
        host != 0 && host != !mask
    } else {
        true
    }
}

/// Validate an age identity and prove it decrypts the given repo secrets.
/// `secrets` are filenames under `secrets/` (base key → github-token,
/// mesh key → mihomo/EasyTier); no caching side effects.
pub(crate) fn check_age_key(age_key: Option<&str>, secrets: &[&str]) -> Result<(), String> {
    let key = age_key.ok_or_else(|| "missing age key path".to_string())?;
    if std::fs::File::open(key).is_err() {
        return Err(format!("age key missing or unreadable: {key}"));
    }
    let pubkey = run_stdout("age-keygen", &["-y", key])
        .ok_or_else(|| format!("{key} is not a valid age identity"))?;
    let src = src_dir().map_err(|_| "cannot read secrets/agenix-rules.nix".to_string())?;
    let rules = src.join("secrets/agenix-rules.nix");
    let Some(rules) = rules.to_str() else {
        return Err("cannot read secrets/agenix-rules.nix".to_string());
    };
    // Same expression as the bash implementation; keep the two in sync.
    const APPLY: &str = "r: builtins.concatStringsSep \"\\n\" (builtins.concatLists (map (s: s.publicKeys) (builtins.attrValues r)))";
    let recipients = run_stdout("nix", &["eval", "--raw", "-f", rules, "--apply", APPLY])
        .ok_or_else(|| "cannot read secrets/agenix-rules.nix".to_string())?;
    if !recipients.lines().any(|line| line == pubkey) {
        return Err(format!(
            "age key public key does not match agenix-rules.nix recipients: {pubkey}"
        ));
    }
    for secret in secrets {
        let path = src.join("secrets").join(secret);
        let ok = Command::new("age")
            .args(["-d", "-i", key])
            .arg(&path)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .is_ok_and(|status| status.success());
        if !ok {
            return Err(format!(
                "age key cannot decrypt secrets/{secret} (key/secrets mismatch)"
            ));
        }
    }
    Ok(())
}

/// Repo root for secrets/agenix-rules.nix: INSTALLER_SRC_DIR, the bundled
/// `installer/bin/loom` layout, or the nearest ancestor of the cwd.
pub(crate) fn src_dir() -> Result<PathBuf> {
    if let Some(dir) = std::env::var_os("INSTALLER_SRC_DIR") {
        return Ok(PathBuf::from(dir));
    }
    if let Ok(exe) = std::env::current_exe()
        && let Some(repo) = exe.parent().and_then(Path::parent).and_then(Path::parent)
        && repo.join("secrets/agenix-rules.nix").is_file()
    {
        return Ok(repo.to_path_buf());
    }
    let cwd = std::env::current_dir().context("cannot determine current directory")?;
    if let Some(repo) = find_repo_root(&cwd) {
        return Ok(repo);
    }
    bail!("cannot locate repo root; set INSTALLER_SRC_DIR")
}

fn find_repo_root(start: &Path) -> Option<PathBuf> {
    start.ancestors().find_map(|dir| {
        (dir.join("flake.nix").is_file() && dir.join("secrets/agenix-rules.nix").is_file())
            .then(|| dir.to_path_buf())
    })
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
fn preflight_checks(profile: &str) -> Vec<Value> {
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

    if profile == "desktop" {
        let (claude_ok, claude_detail) = claude_cdn_check();
        checks.push(check(
            "claude",
            "Claude Code CDN reachable",
            claude_ok,
            true,
            &claude_detail,
        ));
    }

    let mem_kib = read_mem_total_kib();
    match mem_kib {
        Some(kib) if kib < 8 * 1024 * 1024 => checks.push(check(
            "memory",
            "RAM >= 8 GiB",
            false,
            false,
            &format!(
                "RAM < 8 GiB ({kib} KiB): a real install auto-sets-up zram swap + a larger /nix/.rw-store (dry-run skips)"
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

/// claude-code（nixpkgs 原版）只能从 downloads.claude.ai 下载，无国内镜像：
/// 中国大陆直连 403，且 Anthropic 封锁 HK 出口节点（JP/US/SG 实测 200）。
/// 旁路由需放行 anthropic 域名并走非 HK 出口（OpenClash 自定义规则见
/// docs/install-real-hardware.md）。必须在擦盘前探测，否则 nixos-install
/// 会在 disko 清盘之后才失败。INSTALLER_SKIP_CLAUDE_CHECK=1 可跳过。
/// 诊断信息带 remote_ip 与 curl 错误：可区分出口被封（403）、DNS/IPv6
/// 绕过（连接失败）与 fake-ip（198.18.x.x）。
pub(crate) fn claude_cdn_check() -> (bool, String) {
    if std::env::var("INSTALLER_SKIP_CLAUDE_CHECK").as_deref() == Ok("1") {
        return (true, "skipped (INSTALLER_SKIP_CLAUDE_CHECK=1)".into());
    }
    let out = Command::new("curl")
        .args([
            "-sS",
            "-o",
            "/dev/null",
            "-w",
            "%{http_code} %{remote_ip}",
            "--max-time",
            "8",
            "-I",
            "https://downloads.claude.ai/claude-code-releases/stable",
        ])
        .output();
    let (code, ip, err) = match out {
        Ok(o) => {
            let text = String::from_utf8_lossy(&o.stdout).trim().to_string();
            let (code, ip) = text.split_once(' ').unwrap_or((text.as_str(), ""));
            let err = String::from_utf8_lossy(&o.stderr).trim().to_string();
            (code.to_string(), ip.to_string(), err)
        }
        Err(e) => (String::new(), String::new(), format!("curl: {e}")),
    };
    let ip_note = if ip.is_empty() {
        String::new()
    } else {
        format!(" (remote_ip={ip})")
    };
    match code.as_str() {
        "200" => (true, format!("downloads.claude.ai reachable{ip_note}")),
        "403" | "451" => (
            false,
            format!(
                "downloads.claude.ai returned {code}{ip_note} (region-blocked). claude-code needs this CDN: route claude.ai/anthropic.com through a JP/US/SG proxy exit (HK exits are blocked by Anthropic), or set HTTPS_PROXY; see docs/install-real-hardware.md. INSTALLER_SKIP_CLAUDE_CHECK=1 to override"
            ),
        ),
        "" | "000" => {
            let detail = if err.is_empty() {
                "timeout".to_string()
            } else {
                err
            };
            (
                false,
                format!(
                    "downloads.claude.ai unreachable{ip_note}: {detail}. claude-code needs this CDN — check the proxy/side-router (IPv6 may bypass it), or set HTTPS_PROXY; see docs/install-real-hardware.md"
                ),
            )
        }
        other => (
            false,
            format!(
                "downloads.claude.ai returned HTTP {other}{ip_note}; claude-code download may fail"
            ),
        ),
    }
}

/// 代理环境变量规范化：INSTALLER_PROXY（安装器别名）→ http(s)_proxy，并补齐
/// 大小写变体（curl 读小写、部分工具读大写），https 缺省时借用 http。
/// nix-daemon 侧的注入另见 install_cmd::Installer::inherit_proxy_to_nix_daemon。
///
/// SAFETY: 只在进程入口（任何线程启动前）调用，set_var 无并发读写。
pub(crate) fn normalize_proxy_env() {
    let get = |names: &[&str]| {
        names
            .iter()
            .find_map(|n| std::env::var(n).ok().filter(|v| !v.is_empty()))
    };
    if let Some(p) = get(&["INSTALLER_PROXY"]) {
        unsafe {
            std::env::set_var("http_proxy", &p);
            std::env::set_var("https_proxy", &p);
        }
    }
    let http = get(&["http_proxy", "HTTP_PROXY"]);
    let Some(https) = get(&["https_proxy", "HTTPS_PROXY"]).or_else(|| http.clone()) else {
        return;
    };
    let http = http.unwrap_or_else(|| https.clone());
    unsafe {
        std::env::set_var("http_proxy", &http);
        std::env::set_var("HTTP_PROXY", &http);
        std::env::set_var("https_proxy", &https);
        std::env::set_var("HTTPS_PROXY", &https);
    }
}

/// Two mirrors in parallel, 6s cap each (same as checks.sh).
pub(crate) fn network_check() -> (bool, &'static str) {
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

pub(crate) fn read_mem_total_kib() -> Option<u64> {
    let text = std::fs::read_to_string("/proc/meminfo").ok()?;
    text.lines().find_map(|line| {
        let rest = line.strip_prefix("MemTotal:")?;
        rest.split_whitespace().next()?.parse().ok()
    })
}

pub(crate) fn run_stdout(program: &str, args: &[&str]) -> Option<String> {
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

pub(crate) fn command_exists(name: &str) -> bool {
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
    steps.push(step(
        "agekey",
        if mesh {
            "Copy age keys"
        } else {
            "Copy age key"
        },
        1,
    ));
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
                "agekey",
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
        assert_eq!(weights, [1, 1, 2, 4, 10, 6, 1, 1, 66, 1, 4, 3]);
    }

    #[test]
    fn finds_repo_root_from_nested_dir() {
        let root = std::env::temp_dir().join(format!("loom-src-{}", std::process::id()));
        let nested = root.join("installer/loom");
        std::fs::create_dir_all(root.join("secrets")).unwrap();
        std::fs::create_dir_all(&nested).unwrap();
        std::fs::write(root.join("flake.nix"), "{}").unwrap();
        std::fs::write(root.join("secrets/agenix-rules.nix"), "{}").unwrap();
        assert_eq!(find_repo_root(&nested), Some(root.clone()));
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn hostname_rules_match_bash_regex() {
        for name in ["a", "wujie14", "x1", "a-b", "A9-z"] {
            assert!(hostname_valid(name), "{name}");
        }
        for name in ["", "1abc", "-abc", "abc-", "a_b", "a.b", "ünicode"] {
            assert!(!hostname_valid(name), "{name}");
        }
        assert!(hostname_valid(&"a".repeat(63)));
        assert!(!hostname_valid(&"a".repeat(64)));
    }

    #[test]
    fn ipv4_rules_match_bash_validator() {
        for cidr in [
            "10.0.0.5/24",
            "192.168.1.1/24",
            "010.000.000.005/24",
            "10.0.0.0/31",
            "10.0.0.7/32",
            "0.0.0.1/0",
        ] {
            assert!(ipv4_valid(cidr), "{cidr}");
        }
        for cidr in [
            "",
            "10.0.0.5",
            "10.0.0.5/",
            "10.0.0.5/24/1",
            "10.0.0/24",
            "10.0.0.256/24",
            "10.0.0.5/33",
            "10.0.0.5/024",
            "10.0.0.0/24",
            "10.0.0.255/24",
        ] {
            assert!(!ipv4_valid(cidr), "{cidr}");
        }
    }

    #[test]
    fn jq_field_treats_null_and_false_as_empty() {
        let config = json!({
            "disk": false,
            "hostname": null,
            "meshIpv4": "10.0.0.5/24",
            "count": 3,
            "flag": true,
        });
        assert_eq!(jq_field(&config, "disk"), None);
        assert_eq!(jq_field(&config, "hostname"), None);
        assert_eq!(
            jq_field(&config, "meshIpv4").as_deref(),
            Some("10.0.0.5/24")
        );
        assert_eq!(jq_field(&config, "count").as_deref(), Some("3"));
        assert_eq!(jq_field(&config, "flag").as_deref(), Some("true"));
        assert_eq!(jq_field(&config, "missing"), None);
    }

    #[test]
    fn validate_config_reports_fields_in_bash_order() {
        let report = validate_config(&json!({
            "hostname": "1bad",
            "encrypt": "yes",
            "mesh": "maybe",
        }))
        .unwrap();
        let errors = report["errors"].as_array().unwrap();
        let fields: Vec<&str> = errors
            .iter()
            .map(|e| e["field"].as_str().unwrap())
            .collect();
        assert_eq!(fields, ["hostname", "encrypt", "mesh", "disk"]);
        assert_eq!(
            errors[0]["msg"],
            "invalid hostname (start with a letter; letters, digits, hyphen)"
        );
        assert_eq!(errors[1]["msg"], "must be true/false");
        assert_eq!(errors[2]["msg"], "must be true/false");
        assert_eq!(errors[3]["msg"], "no target disk selected");
        assert_eq!(report["ok"], false);
    }

    #[test]
    fn validate_config_defaults() {
        let report = validate_config(&json!({})).unwrap();
        let errors = report["errors"].as_array().unwrap();
        assert_eq!(errors.len(), 1);
        assert_eq!(errors[0]["field"], "disk");
        assert_eq!(errors[0]["msg"], "no target disk selected");
        assert_eq!(report["ok"], false);
    }
}
