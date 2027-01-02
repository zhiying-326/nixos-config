//! `loom --config FILE ...`: NixOS install orchestration. Emits protocol v1.5
//! JSONL on stdout with `--progress`; without it, streams the same output as
//! human-readable text.
//!
//! Passwords travel via `INSTALLER_*_PASSWORD` env vars (or a TTY prompt),
//! are removed from the environment immediately, and never enter argv/logs.

use std::collections::VecDeque;
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufRead, BufReader, BufWriter, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::{Arc, Mutex, mpsc};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use zeroize::Zeroizing;

use crate::backend_cmd::{
    check_age_key, command_exists, hostname_valid, ipv4_valid, network_check, normalize_proxy_env,
    read_mem_total_kib, run_stdout, src_dir, validate_disk,
};
use crate::mesh;
use crate::relay::{Relay, timestamp};

const RUN_DIR: &str = "/run/nixos-installer";
const LUKS_KEYFILE: &str = "/run/nixos-installer/luks.key";
const AGE_KEYFILE: &str = "/run/nixos-installer/age.key";
const MESH_AGE_KEYFILE: &str = "/run/nixos-installer/mesh-age.key";
const LOCK_FILE: &str = "/run/nixos-installer.lock";
const DEFAULT_LOG: &str = "/tmp/nixos-installer.log";

/// `loom --config ...` entry point. Parse/startup failures also emit a
/// protocol `done:false` event when `--progress` is present, like backend.sh.
pub fn main<I: Iterator<Item = String>>(args: I) -> Result<()> {
    normalize_proxy_env();
    let args: Vec<String> = args.collect();
    let progress = args.iter().any(|a| a == "--progress");
    let answers = match Answers::parse(&args) {
        Ok(a) => a,
        Err(e) => startup_failure(progress, &e),
    };
    let mut installer = match Installer::new(answers) {
        Ok(i) => i,
        Err(e) => startup_failure(progress, &e),
    };
    match installer.run() {
        Ok(()) => Ok(()),
        Err(e) => {
            installer.on_error(&e);
            // Run destructors explicitly: process::exit skips them, and the
            // LUKS/age key files and password buffers must not outlive us.
            drop(installer);
            std::process::exit(1);
        }
    }
}

fn startup_failure(progress: bool, err: &anyhow::Error) -> ! {
    eprintln!("error: {err:#}");
    let log = std::env::var("INSTALLER_LOG").unwrap_or_else(|_| DEFAULT_LOG.to_string());
    if let Ok(mut file) = open_log_file(Path::new(&log)) {
        let _ = writeln!(file, "error: {err:#}");
    }
    if progress {
        println!(
            "{}",
            json!({"type": "done", "ok": false, "msg": err.to_string()})
        );
    }
    std::process::exit(1);
}

#[derive(Debug, Clone)]
struct Answers {
    disk: String,
    encrypt: bool,
    hostname: String,
    profile: String,
    virtualisation: bool,
    mesh: bool,
    mesh_ipv4: String,
    age_key: String,
    mesh_age_key: String,
    confirm: String,
    dry_run: bool,
    progress: bool,
    yes_erase: bool,
    log: PathBuf,
    src: PathBuf,
    export_home: bool,
}

impl Answers {
    fn parse(args: &[String]) -> Result<Self> {
        let mut config = None;
        let mut disk = None;
        let mut hostname = None;
        let mut encrypt = None;
        let mut profile = None;
        let mut virtualisation = None;
        let mut mesh = None;
        let mut mesh_ipv4 = None;
        let mut age_key = None;
        let mut mesh_age_key = None;
        let mut dry_run = false;
        let mut progress = false;
        let mut yes_erase = false;

        let mut it = args.iter();
        while let Some(arg) = it.next() {
            match arg.as_str() {
                "--config" => config = Some(PathBuf::from(next_value(&mut it, "--config")?)),
                "--dry-run" => dry_run = true,
                "--progress" => progress = true,
                "--yes-erase" => yes_erase = true,
                "--disk" => disk = Some(next_value(&mut it, "--disk")?),
                "--hostname" => hostname = Some(next_value(&mut it, "--hostname")?),
                "--encrypt" => {
                    let value = next_value(&mut it, "--encrypt")?;
                    encrypt = Some(norm_bool(value)?);
                }
                "--profile" => profile = Some(next_value(&mut it, "--profile")?),
                "--virtualisation" => {
                    let value = next_value(&mut it, "--virtualisation")?;
                    virtualisation = Some(norm_bool(value)?);
                }
                "--mesh" => {
                    let value = next_value(&mut it, "--mesh")?;
                    mesh = Some(norm_bool(value)?);
                }
                "--mesh-ipv4" => mesh_ipv4 = Some(next_value(&mut it, "--mesh-ipv4")?),
                "--age-key" => age_key = Some(next_value(&mut it, "--age-key")?),
                "--mesh-age-key" => mesh_age_key = Some(next_value(&mut it, "--mesh-age-key")?),
                "-h" | "--help" => {
                    print_help();
                    std::process::exit(0);
                }
                other => bail!("unknown argument: {other} (see --help)"),
            }
        }

        let mut answers = Self {
            disk: String::new(),
            encrypt: true,
            hostname: "wujie".to_string(),
            profile: "desktop".to_string(),
            virtualisation: false,
            mesh: false,
            mesh_ipv4: String::new(),
            age_key: String::new(),
            mesh_age_key: String::new(),
            confirm: String::new(),
            dry_run,
            progress,
            yes_erase,
            log: std::env::var_os("INSTALLER_LOG")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from(DEFAULT_LOG)),
            src: src_dir()?,
            export_home: std::env::var("INSTALLER_EXPORT_HOME").as_deref() != Ok("0"),
        };

        if let Some(path) = config {
            let text = fs::read_to_string(&path)
                .with_context(|| format!("cannot read config: {}", path.display()))?;
            let value: Value =
                serde_json::from_str(&text).context("config must be a JSON object")?;
            if !value.is_object() {
                bail!("config must be a JSON object");
            }
            answers.disk = field(&value, "disk").unwrap_or_default();
            answers.hostname = field(&value, "hostname").unwrap_or_else(|| "wujie".to_string());
            answers.encrypt = match value.get("encrypt") {
                Some(v) => norm_bool(&jq_string(v))?,
                None => true,
            };
            answers.profile = field(&value, "profile").unwrap_or_else(|| "desktop".to_string());
            answers.virtualisation = match value.get("virtualisation") {
                Some(v) => norm_bool(&jq_string(v))?,
                None => false,
            };
            answers.mesh = match value.get("mesh") {
                Some(v) => norm_bool(&jq_string(v))?,
                None => false,
            };
            answers.mesh_ipv4 = field(&value, "meshIpv4").unwrap_or_default();
            answers.age_key = field(&value, "ageKey").unwrap_or_default();
            answers.mesh_age_key = field(&value, "meshAgeKey").unwrap_or_default();
            answers.confirm = field(&value, "confirm").unwrap_or_default();
        }

        if let Some(v) = disk {
            answers.disk = v.to_string();
        }
        if let Some(v) = hostname {
            answers.hostname = v.to_string();
        }
        if let Some(v) = encrypt {
            answers.encrypt = v;
        }
        if let Some(v) = profile {
            answers.profile = v.to_string();
        }
        if let Some(v) = virtualisation {
            answers.virtualisation = v;
        }
        if let Some(v) = mesh {
            answers.mesh = v;
        }
        if let Some(v) = mesh_ipv4 {
            answers.mesh_ipv4 = v.to_string();
        }
        if let Some(v) = age_key {
            answers.age_key = v.to_string();
        }
        if let Some(v) = mesh_age_key {
            answers.mesh_age_key = v.to_string();
        }

        // Never wipe without an explicit confirmation (Loom passes --yes-erase).
        if !answers.dry_run && !answers.yes_erase && answers.confirm != "ERASE" {
            bail!(
                "must explicitly confirm wiping: --yes-erase or \"confirm\": \"ERASE\" in config"
            );
        }
        Ok(answers)
    }
}

fn profile_content(profile: &str, virtualisation: bool) -> Result<String> {
    let target = match profile {
        "desktop" => "../../profiles/desktop.nix",
        "headless" => "../../profiles/headless.nix",
        other => bail!("invalid profile: {other} (expected desktop or headless)"),
    };
    let imports = if virtualisation {
        format!("[\n    {target}\n    ../../profiles/virtualisation.nix\n  ]")
    } else {
        format!("[ {target} ]")
    };
    Ok(format!(
        "# 由 NixOS 交互式安装器生成（{}）。\n# 静态导入配置档；与 settings.nix 的 installer.profile 保持一致。\n{{ ... }}:\n{{\n  imports = {imports};\n}}\n",
        rfc3339_now(),
    ))
}

/// Escape a Rust string for a Nix double-quoted string literal.
fn nix_string(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    let mut chars = value.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '$' if chars.peek() == Some(&'{') => out.push_str("\\$"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c => out.push(c),
        }
    }
    out
}

fn settings_content(a: &Answers, with_keyfile: bool) -> String {
    let mesh_import = if a.mesh {
        "  imports = [ ../../profiles/mesh.nix ];\n\n"
    } else {
        ""
    };
    let mesh_ipv4 = if a.mesh {
        format!("\n    meshIpv4 = \"{}\";", nix_string(&a.mesh_ipv4))
    } else {
        String::new()
    };
    let keyfile = if with_keyfile && a.encrypt {
        format!("\n    luksKeyFile = \"{}\";", nix_string(LUKS_KEYFILE))
    } else {
        String::new()
    };
    format!(
        "# 由 NixOS 交互式安装器生成（{}）。不含密码与 age key 内容。
# 重新安装会覆盖；日常修改请直接编辑本文件后 nixos-rebuild。
{{ ... }}:
{{
{mesh_import}  networking.hostName = \"{}\";

  installer = {{
    disk = \"{}\";
    encrypt = {};
    profile = \"{}\";
    mesh = {};{mesh_ipv4}{keyfile}
  }};
}}
",
        rfc3339_now(),
        nix_string(&a.hostname),
        nix_string(&a.disk),
        a.encrypt,
        nix_string(&a.profile),
        a.mesh
    )
}

fn next_value<'a>(it: &mut std::slice::Iter<'a, String>, flag: &str) -> Result<&'a str> {
    it.next()
        .map(String::as_str)
        .with_context(|| format!("{flag} needs a value"))
}

fn norm_bool(value: &str) -> Result<bool> {
    match value {
        "true" | "yes" | "1" => Ok(true),
        "false" | "no" | "0" => Ok(false),
        other => bail!("boolean must be true/false: {other}"),
    }
}

/// `jq -r` stringification: strings bare, everything else compact JSON.
fn jq_string(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

/// `jq -r '.field // empty'`: null and false count as empty.
fn field(config: &Value, key: &str) -> Option<String> {
    config
        .get(key)
        .filter(|v| !matches!(v, Value::Null | Value::Bool(false)))
        .map(jq_string)
}

#[derive(Debug, Default)]
struct Passwords {
    luks: Zeroizing<String>,
    wzy: Zeroizing<String>,
    root: Zeroizing<String>,
}

/// Reject secrets that break chpasswd line input or the LUKS keyfile.
fn validate_password(label: &str, value: &str) -> Result<()> {
    if value.is_empty() {
        bail!("{label} must not be empty");
    }
    if value.contains('\n') || value.contains('\r') || value.contains('\0') {
        bail!("{label} must not contain newline, carriage return, or NUL");
    }
    Ok(())
}

impl Passwords {
    fn new(answers: &Answers) -> Result<Self> {
        let luks = std::env::var("INSTALLER_LUKS_PASSWORD").ok();
        let wzy = std::env::var("INSTALLER_WZY_PASSWORD").ok();
        let root = std::env::var("INSTALLER_ROOT_PASSWORD").ok();
        // SAFETY: no other threads exist yet, and the secrets must not leak
        // into any child process environment.
        unsafe {
            std::env::remove_var("INSTALLER_LUKS_PASSWORD");
            std::env::remove_var("INSTALLER_WZY_PASSWORD");
            std::env::remove_var("INSTALLER_ROOT_PASSWORD");
        }

        for (label, value) in [
            ("LUKS passphrase", luks.as_deref()),
            ("wzy user password", wzy.as_deref()),
            ("root password", root.as_deref()),
        ] {
            if let Some(value) = value {
                validate_password(label, value)?;
            }
        }

        if answers.dry_run {
            return Ok(Self {
                luks: Zeroizing::new(luks.unwrap_or_else(|| "dry-run".into())),
                wzy: Zeroizing::new(wzy.unwrap_or_else(|| "dry-run".into())),
                root: Zeroizing::new(root.unwrap_or_else(|| "dry-run".into())),
            });
        }

        let tty_ok = unsafe { libc::isatty(0) == 1 };
        let need =
            |value: Option<String>, missing: &str, label: &str| -> Result<Zeroizing<String>> {
                if let Some(v) = value {
                    validate_password(label, &v)?;
                    return Ok(Zeroizing::new(v));
                }
                if answers.progress || !tty_ok {
                    bail!("{missing}");
                }
                prompt_secret_twice(label)
            };

        let luks = match (answers.encrypt, luks) {
            (true, None) => need(
                None,
                "missing LUKS password: set INSTALLER_LUKS_PASSWORD or run in a TTY",
                "LUKS passphrase",
            )?,
            (_, value) => Zeroizing::new(value.unwrap_or_default()),
        };
        let wzy = need(
            wzy,
            "missing wzy password: set INSTALLER_WZY_PASSWORD or run in a TTY",
            "wzy user password",
        )?;
        let root = need(
            root,
            "missing root password: set INSTALLER_ROOT_PASSWORD or run in a TTY",
            "root password",
        )?;
        Ok(Self { luks, wzy, root })
    }
}

/// Prompt twice with echo disabled on /dev/tty (bash `read -s` equivalent).
fn prompt_secret_twice(label: &str) -> Result<Zeroizing<String>> {
    let tty = OpenOptions::new()
        .read(true)
        .write(true)
        .open("/dev/tty")
        .context("cannot open /dev/tty")?;
    let fd = tty.as_raw_fd();
    let mut old: libc::termios = unsafe { std::mem::zeroed() };
    // SAFETY: tcgetattr fills `old` for the open tty fd.
    if unsafe { libc::tcgetattr(fd, &mut old) } != 0 {
        bail!("tcgetattr: {}", io::Error::last_os_error());
    }
    struct EchoGuard {
        fd: i32,
        old: libc::termios,
    }
    impl Drop for EchoGuard {
        fn drop(&mut self) {
            // SAFETY: restores the termios captured from the same fd.
            unsafe { libc::tcsetattr(self.fd, libc::TCSANOW, &self.old) };
        }
    }
    let _guard = EchoGuard { fd, old };
    let mut quiet = old;
    quiet.c_lflag &= !libc::ECHO;
    // SAFETY: `quiet` is a valid termios for the same fd.
    if unsafe { libc::tcsetattr(fd, libc::TCSANOW, &quiet) } != 0 {
        bail!("tcsetattr: {}", io::Error::last_os_error());
    }

    loop {
        let mut tty_write = &tty;
        write!(tty_write, "{label}: ")?;
        tty_write.flush()?;
        let first = read_secret_line(&tty)?;
        write!(tty_write, "\n{label} (repeat): ")?;
        tty_write.flush()?;
        let second = read_secret_line(&tty)?;
        writeln!(tty_write)?;
        if !first.is_empty() && *first == *second {
            validate_password(label, &first)?;
            return Ok(first);
        }
        writeln!(tty_write, "password empty or mismatch; try again")?;
    }
}

fn read_secret_line(tty: &File) -> Result<Zeroizing<String>> {
    let mut reader = BufReader::new(tty);
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 {
        bail!("cannot read password from /dev/tty");
    }
    while line.ends_with(['\n', '\r']) {
        line.pop();
    }
    Ok(Zeroizing::new(line))
}

struct Installer {
    answers: Answers,
    passwords: Passwords,
    ui: Ui,
    nix_config: String,
    workdir: Option<PathBuf>,
    command_failed: bool,
    _lock: Option<File>,
    _cleanup: CleanupKeys,
}

/// Remove cached secrets created by *this* installer on exit, including error
/// paths. Only tracked paths are removed, so a second instance that fails to
/// acquire the lock never deletes the active installer's files.
#[derive(Default)]
struct CleanupKeys {
    paths: Vec<PathBuf>,
}

impl CleanupKeys {
    fn track(&mut self, path: impl Into<PathBuf>) {
        let path = path.into();
        if !self.paths.contains(&path) {
            self.paths.push(path);
        }
    }
}

impl Drop for CleanupKeys {
    fn drop(&mut self) {
        for path in &self.paths {
            let _ = fs::remove_file(path);
        }
    }
}

impl Installer {
    fn new(answers: Answers) -> Result<Self> {
        let ui = Ui::new(answers.progress, &answers.log)?;
        let passwords = Passwords::new(&answers)?;
        let nix_config = build_nix_config();
        Ok(Self {
            answers,
            passwords,
            ui,
            nix_config,
            workdir: None,
            command_failed: false,
            _lock: None,
            _cleanup: CleanupKeys::default(),
        })
    }

    fn run(&mut self) -> Result<()> {
        if unsafe { libc::geteuid() } != 0 {
            bail!("need root; run with sudo");
        }
        // Serialize before preflight/validation side effects (zram, proxy,
        // cached age keys). CleanupKeys only tracks files this instance wrote.
        self.take_lock()?;

        self.step_start("preflight", "Preflight checks")?;
        self.preflight()?;
        self.step_done("preflight")?;

        self.step_start("validate", "Validate answers")?;
        self.validate_answers()?;
        self.step_done("validate")?;

        self.step_start("prepare", "Prepare configuration")?;
        let workdir = self.make_workdir()?;
        self.ui
            .log(&format!("workdir (tmpfs): {}", workdir.display()))?;
        self.copy_src()?;
        let host_dir = workdir.join("hosts").join(&self.answers.hostname);
        self.make_host_dir(&host_dir)?;
        self.write_profile(&host_dir.join("profile.nix"))?;
        self.write_settings(&host_dir.join("settings.nix"), true)?;
        self.step_done("prepare")?;

        self.step_start("facter", "Detect hardware (nixos-facter)")?;
        self.run_cmd(
            "nixos-facter",
            &[
                "-o".into(),
                path_str(&host_dir.join("hardware-report.json")),
            ],
        )?;
        self.step_done("facter")?;

        self.step_start("eval", "Pre-wipe evaluation")?;
        self.ui.log(&format!(
            "pre-wipe eval check (nixosConfigurations.{})",
            self.answers.hostname
        ))?;
        // Prefetch flake.lock inputs in parallel (4 workers) before eval:
        // on a fresh live ISO nix unpacks them sequentially during eval
        // (~85s of the 2026-12 wujie run: 9 github tarballs + the nixpkgs
        // channel tarball). We reserve the last progress slot for the eval
        // itself so the gauge does not jump to 100% before eval runs.
        let eval_inputs = fs::read_to_string(workdir.join("flake.lock"))
            .map(|lock| flake_input_refs(&lock).len() as u64)
            .unwrap_or(0);
        let eval_total = eval_inputs + 1;
        if eval_inputs > 0 {
            self.ui.emit(json!({
                "type": "progress", "id": "eval", "phase": "fetch",
                "done": 0, "total": eval_total
            }))?;
            self.prefetch_flake_inputs(&workdir, eval_total)?;
        }
        let mut args: Vec<String> = vec!["eval".into(), "--raw".into()];
        if self.answers.progress {
            // internal-json: relay turns leftover unpack/fetch events into
            // activity rows instead of an opaque freeze.
            args.extend(["--log-format".into(), "internal-json".into(), "-v".into()]);
        }
        args.push(format!(
            "{}#nixosConfigurations.{}.config.system.build.toplevel.drvPath",
            workdir.display(),
            self.answers.hostname
        ));
        self.run_cmd("nix", &args)?;
        if eval_inputs > 0 {
            self.ui.emit(json!({
                "type": "progress", "id": "eval", "phase": "fetch",
                "done": eval_total, "total": eval_total
            }))?;
        }
        self.step_done("eval")?;

        if self.answers.dry_run {
            self.dry_run(&workdir)?;
            return Ok(());
        }

        self.step_start("disko", "Partition & format (disko)")?;
        self.write_luks_keyfile()?;
        self.run_cmd(
            "disko",
            &[
                "--flake".into(),
                format!("{}#{}", workdir.display(), self.answers.hostname),
                "--mode".into(),
                "destroy,format,mount".into(),
                "--yes-wipe-all-disks".into(),
            ],
        )?;
        // disko 只在格式化/打开 LUKS 时需要 keyfile；完成后立即删除，
        // 不再保留到 nixos-install/chpasswd/export 全程。
        let _ = fs::remove_file(LUKS_KEYFILE);
        self.step_done("disko")?;

        self.step_start("target", "Copy config to target")?;
        self.run_cmd(
            "install",
            &[
                "-d".into(),
                "-m".into(),
                "755".into(),
                "/mnt/etc/nixos".into(),
            ],
        )?;
        self.run_cmd(
            "cp",
            &[
                "-a".into(),
                format!("{}/.", workdir.display()),
                "/mnt/etc/nixos/".into(),
            ],
        )?;
        self.write_settings(
            Path::new(&format!(
                "/mnt/etc/nixos/hosts/{}/settings.nix",
                self.answers.hostname
            )),
            false,
        )?;
        self.step_done("target")?;

        self.step_start(
            "agekey",
            if self.answers.mesh {
                "Copy age keys"
            } else {
                "Copy age key"
            },
        )?;
        self.copy_age_keys()?;
        self.step_done("agekey")?;

        self.step_start("install", "Install system (nixos-install)")?;
        // nixos-install 有两段无输出的静默期：求值 + derivation 实例化（每次
        // ~10s+，不被 eval 缓存），以及向 substituter 查询缺失路径的 narinfo
        // （/mnt 的 store 为空，查询走网络）。镜像慢时会卡更久，提示用户不是
        // 卡死，避免误以为安装挂起而中断。
        self.ui
            .log("nixos-install may be silent for tens of seconds (normal).")?;
        self.ui
            .log("eval + substituter checks run first; copy progress follows.")?;
        self.run_cmd(
            "nixos-install",
            &[
                "--flake".into(),
                format!("/mnt/etc/nixos#{}", self.answers.hostname),
                "--no-root-passwd".into(),
                // v1.5: nix 机器可读事件流（nom 同源）。nixos-install 把
                // --log-format/-v 转发给 nix build；relay 自动按行识别
                // `@nix {…}`，构建器输出/FOD 字节进度/活动面板都从这里来。
                "--log-format".into(),
                "internal-json".into(),
                "-v".into(),
                // 纯 flake 系统（nix.channel.enable = false）：不拷贝 live ISO 的
                // channel 进目标，否则 pre-switch 检查每次激活都警告
                // "... exists, but channels have been disabled"。
                // 注意：现行旗标是 --no-channel-copy（旧名 --no-channel-add 已废）。
                "--no-channel-copy".into(),
            ],
        )?;
        self.step_done("install")?;

        self.step_start("passwords", "Set user passwords")?;
        self.ui
            .log("setting wzy / root passwords (nixos-enter + chpasswd)")?;
        let input = Zeroizing::new(format!(
            "wzy:{}\nroot:{}\n",
            self.passwords.wzy.as_str(),
            self.passwords.root.as_str()
        ));
        self.run_with_input(
            "nixos-enter",
            &[
                "--root".into(),
                "/mnt".into(),
                "-c".into(),
                "chpasswd".into(),
            ],
            input.as_bytes(),
        )?;
        self.step_done("passwords")?;

        if self.answers.export_home {
            self.step_start("export", "Export config repo")?;
            self.export_home_repo()?;
            self.step_done("export")?;
        } else {
            self.step_skip("export", "Export config repo")?;
        }

        self.step_start("cleanup", "Unmount & finish")?;
        self.run_cmd("sync", &[])?;
        self.run_cmd("umount", &["-R".into(), "/mnt".into()])?;
        if self.answers.encrypt && !self.close_cryptroot() {
            self.ui
                .warn("failed to close cryptroot (may still be in use); reboot will clean up");
        }
        self.step_done("cleanup")?;

        self.ui.log(&format!(
            "installation complete: hostname={}, LUKS={}, mesh={}",
            self.answers.hostname, self.answers.encrypt, self.answers.mesh
        ))?;
        self.ui.log(&format!(
            "install-time config kept in /etc/nixos/hosts/{}; repo exported to /home/wzy/nixos-config (flake attr: {})",
            self.answers.hostname, self.answers.hostname
        ))?;
        self.ui.log(&format!(
            "future upgrades: cd ~/nixos-config && nh os switch (or sudo nixos-rebuild switch --flake /home/wzy/nixos-config#{})",
            self.answers.hostname
        ))?;
        if self.answers.mesh {
            self.ui.log(&format!(
                "first boot auto-decrypts secrets and starts mihomo / EasyTier (IP {})",
                self.answers.mesh_ipv4
            ))?;
        }
        // `done` is the terminal protocol event; keep all logs before it.
        self.ui.done(true, "")?;
        Ok(())
    }

    fn dry_run(&mut self, workdir: &Path) -> Result<()> {
        let out = match capture_stdout(
            &self.nix_config,
            "disko",
            &[
                "--dry-run".into(),
                "--flake".into(),
                format!("{}#{}", workdir.display(), self.answers.hostname),
                "--mode".into(),
                "destroy,format,mount".into(),
            ],
        ) {
            Ok(out) => out,
            Err(e) => {
                self.command_failed = true;
                return Err(e);
            }
        };
        let cmd = out.lines().last().unwrap_or("").trim();
        self.ui.log(&format!("dry-run: disko would run {cmd}"))?;
        let mut script =
            File::open(cmd).with_context(|| format!("disko did not write a script: {cmd}"))?;
        let mut text = String::new();
        script.read_to_string(&mut text)?;
        self.ui.append_log(&text)?;
        self.ui
            .log("dry-run: full script written to the log; no disk changes made.")?;
        self.ui
            .log("real install next steps: disko destroy,format,mount -> copy to /mnt/etc/nixos")?;
        self.ui.log(
            "  -> copy age key (mesh) -> nixos-install -> chpasswd -> export ~/nixos-config -> umount",
        )?;
        self.ui.done(true, "dry-run complete")
    }

    fn preflight(&mut self) -> Result<()> {
        if unsafe { libc::geteuid() } != 0 {
            bail!("need root; run with sudo");
        }
        if std::env::consts::ARCH != "x86_64" {
            bail!("x86_64 only");
        }
        if !Path::new("/sys/firmware/efi").exists() {
            bail!("UEFI only; boot the live ISO in UEFI mode");
        }
        let fstype = run_stdout("findmnt", &["-nro", "FSTYPE", "/"]).unwrap_or_default();
        match fstype.as_str() {
            "overlay" | "squashfs" | "iso9660" | "tmpfs" | "ramfs" => {}
            _ if std::env::var("INSTALLER_ALLOW_INSTALLED").as_deref() == Ok("1") => {
                self.ui.warn(
                    "INSTALLER_ALLOW_INSTALLED=1: running on an installed system (testing/dry-run only)",
                );
            }
            _ => bail!("/ is {fstype}, not a live environment; boot the official NixOS live ISO"),
        }
        if !self.answers.dry_run && is_mounted("/mnt") {
            bail!("/mnt is mounted; umount -R /mnt first");
        }
        for cmd in [
            "nix",
            "curl",
            "lsblk",
            "findmnt",
            "mountpoint",
            "jq",
            "nixos-facter",
            "disko",
            "nixos-install",
            "nixos-enter",
            "cryptsetup",
            "tar",
        ] {
            require_cmd(cmd)?;
        }
        if self.answers.mesh {
            require_cmd("age")?;
            require_cmd("age-keygen")?;
        }
        // Unconditional since 0.8.0: local parallel builds (glibc, patched kernel
        // sources, C++ projects such as xdg-desktop-portal-umbriel) OOM the live
        // ISO on 8 GiB+ hosts too — its writable store is a RAM-backed tmpfs with
        // no swap. See docs/install-real-hardware.md.
        if self.answers.dry_run {
            self.ui.warn(
                "a real install would auto-set-up zram swap + a larger /nix/.rw-store (dry-run skips)",
            );
        } else {
            self.setup_live_memory();
        }
        let (net_ok, _) = network_check();
        if !net_ok {
            bail!("no network; run nmtui to connect first");
        }
        self.inherit_proxy_to_nix_daemon()?;
        self.ui.log(&format!(
            "preflight passed (live={fstype}, UEFI, x86_64, network OK)"
        ))
    }

    /// live ISO 的 nix 是 daemon 模式：固定输出下载（被墙的 FOD 等）发生在
    /// nix-daemon 的环境里，客户端的 https_proxy 传不进去。把代理写入 0600
    /// 的 systemd drop-in 并重启 nix-daemon，fetchurl 的 impureEnvVars 才拿得到。
    /// 不经 argv/systemctl set-environment，避免带认证代理的凭据进入日志、JSONL
    /// 或 /proc/<pid>/cmdline。单用户模式直接继承客户端环境，无需处理。
    fn inherit_proxy_to_nix_daemon(&mut self) -> Result<()> {
        let https = std::env::var("https_proxy").unwrap_or_default();
        if https.is_empty() {
            return Ok(());
        }
        let daemon_active = Command::new("systemctl")
            .args(["is-active", "--quiet", "nix-daemon.service"])
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if !daemon_active {
            return Ok(());
        }
        let http = std::env::var("http_proxy").unwrap_or_else(|_| https.clone());
        let dropin_dir = Path::new("/run/systemd/system/nix-daemon.service.d");
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o755)
            .create(dropin_dir)?;
        let dropin = dropin_dir.join("10-installer-proxy.conf");
        let mut content = String::from("[Service]\n");
        for (name, value) in [
            ("http_proxy", http.as_str()),
            ("https_proxy", https.as_str()),
            ("HTTP_PROXY", http.as_str()),
            ("HTTPS_PROXY", https.as_str()),
        ] {
            content.push_str(&format!(
                "Environment=\"{name}={}\"\n",
                systemd_env_escape(value)
            ));
        }
        if let Ok(no_proxy) = std::env::var("no_proxy") {
            content.push_str(&format!(
                "Environment=\"no_proxy={}\"\n",
                systemd_env_escape(&no_proxy)
            ));
        }
        let mut file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&dropin)?;
        file.set_permissions(fs::Permissions::from_mode(0o600))?;
        file.write_all(content.as_bytes())?;
        self.ui.log(
            "configuring nix-daemon proxy via /run systemd drop-in (credentials not logged)",
        )?;
        self.run_cmd("systemctl", &["daemon-reload".into()])?;
        self.run_cmd(
            "systemctl",
            &["restart".into(), "nix-daemon.service".into()],
        )?;
        self.ui
            .log("nix-daemon restarted with proxy environment (FOD downloads use the proxy)")?;
        Ok(())
    }

    /// Live ISO memory mitigation (unconditional since 0.8.0): the writable
    /// store is a ~50%RAM tmpfs with no swap, so a desktop closure OOMs
    /// mid-install. The old `RAM < 8 GiB` gate missed the 2026-12 wujie real
    /// install: a >= 8 GiB host got SIGKILL (exit 137) on nix while building
    /// 592 local derivations in parallel, including the C++ project
    /// xdg-desktop-portal-umbriel, glibc 2.44 and patched kernel sources.
    /// Automates the manual workaround from docs/install-real-hardware.md:
    /// zram swap (skipped when any swap is already active) + grow
    /// /nix/.rw-store to 10G. Best-effort: failures only warn, matching the
    /// non-fatal severity of the preflight memory check itself.
    fn setup_live_memory(&mut self) {
        let gib = read_mem_total_kib().unwrap_or(0) / 1024 / 1024;
        let _ = self.ui.log(&format!(
            "setting up zram swap + a larger /nix/.rw-store ({gib} GiB RAM)"
        ));
        let swap_active = run_stdout("swapon", &["--show=NAME", "--noheadings"])
            .map(|s| !s.trim().is_empty())
            .unwrap_or(false);
        if swap_active {
            let _ = self.ui.log("swap already active; skipping zram setup");
        } else {
            // modprobe fails harmlessly when zram is built in (/dev/zram0 exists).
            if !Path::new("/dev/zram0").exists() {
                let _ = self.try_cmd("modprobe", &["zram"]);
            }
            let sized = fs::read_to_string("/sys/block/zram0/disksize")
                .map(|s| s.trim() != "0")
                .unwrap_or(false);
            let ok = (sized
                || self.try_cmd(
                    "zramctl",
                    &["/dev/zram0", "--algorithm", "zstd", "--size", "8G"],
                ))
                && self.try_cmd("mkswap", &["/dev/zram0"])
                && self.try_cmd("swapon", &["/dev/zram0"]);
            if ok {
                let _ = self.ui.log("zram swap active (8G zstd)");
            } else {
                self.ui
                    .warn("zram swap setup failed; install may OOM — add RAM or swap manually");
            }
        }
        if is_mounted("/nix/.rw-store") {
            if self.try_cmd("mount", &["-o", "remount,size=10G", "/nix/.rw-store"]) {
                let _ = self.ui.log("/nix/.rw-store remounted with size=10G");
            } else {
                self.ui
                    .warn("could not grow /nix/.rw-store; install may OOM");
            }
        }
    }

    /// Prefetch flake.lock inputs in parallel before `nix eval`.
    /// On a fresh live ISO nix fetches inputs sequentially during eval
    /// (~85s in the 2026-12 wujie run: 9 github tarballs + the nixpkgs
    /// channel tarball). `nix flake prefetch` populates the same Git/tarball
    /// cache, so 4 workers cut that to ~20-30s; eval then reuses the cache.
    /// Emits progress (done/total reserved for the eval itself) and activity
    /// rows so the gauge moves during the wait. Best-effort: failures only
    /// warn, eval falls back to fetching normally.
    fn prefetch_flake_inputs(&mut self, workdir: &Path, total: u64) -> Result<()> {
        let Ok(lock) = fs::read_to_string(workdir.join("flake.lock")) else {
            return Ok(());
        };
        let inputs = flake_input_refs(&lock);
        if inputs.is_empty() {
            return Ok(());
        }
        let count = inputs.len();
        let _ = self.ui.log(&format!(
            "prefetching {count} flake inputs (4 parallel workers)"
        ));
        // Activity ids live in the high bit range so they never collide with
        // nix's own activity ids (heap pointers from the child process).
        let jobs: Vec<(u64, String, String)> = inputs
            .into_iter()
            .enumerate()
            .map(|(i, (label, r))| ((1u64 << 62) + i as u64, label, r))
            .collect();
        let queue = Arc::new(Mutex::new(VecDeque::from(jobs)));
        let (tx, rx) = mpsc::channel::<PrefetchMsg>();
        let workers = count.min(4);
        for _ in 0..workers {
            let queue = Arc::clone(&queue);
            let tx = tx.clone();
            let nix_config = self.nix_config.clone();
            thread::spawn(move || {
                loop {
                    let job = queue.lock().ok().and_then(|mut q| q.pop_front());
                    let Some((id, label, r)) = job else { break };
                    let _ = tx.send(PrefetchMsg::Started {
                        id,
                        label: label.clone(),
                    });
                    let out = Command::new("nix")
                        .args(["flake", "prefetch", "--json", &r])
                        .env("NIX_CONFIG", &nix_config)
                        .stdin(Stdio::null())
                        .output();
                    let (ok, detail) = match out {
                        Ok(o) if o.status.success() => (true, String::new()),
                        Ok(o) => (
                            false,
                            String::from_utf8_lossy(&o.stderr)
                                .lines()
                                .last()
                                .unwrap_or("prefetch failed")
                                .to_string(),
                        ),
                        Err(e) => (false, e.to_string()),
                    };
                    let _ = tx.send(PrefetchMsg::Finished {
                        id,
                        label,
                        ok,
                        detail,
                    });
                }
            });
        }
        drop(tx);
        let mut done = 0u64;
        while let Ok(msg) = rx.recv() {
            match msg {
                PrefetchMsg::Started { id, label } => {
                    self.ui.emit(json!({
                        "type": "activity", "id": id, "kind": "download",
                        "name": label, "state": "start", "done": 0, "total": 0
                    }))?;
                }
                PrefetchMsg::Finished {
                    id,
                    label,
                    ok,
                    detail,
                } => {
                    self.ui.emit(json!({
                        "type": "activity", "id": id, "kind": "download",
                        "name": "", "state": "stop", "done": 0, "total": 0
                    }))?;
                    done += 1;
                    if ok {
                        let _ = self
                            .ui
                            .log(&format!("flake input ready: {label} ({done}/{count})"));
                    } else {
                        self.ui.warn(&format!("prefetch {label} failed: {detail}"));
                        let _ = self.ui.log(&format!(
                            "warning: prefetch {label} failed: {detail}; eval will fetch it"
                        ));
                    }
                    self.ui.emit(json!({
                        "type": "progress", "id": "eval", "phase": "fetch",
                        "done": done, "total": total
                    }))?;
                }
            }
        }
        Ok(())
    }

    /// Best-effort command for environment mitigations / log rescue: output
    /// goes to the install log only, and a failure never fails the install.
    fn try_cmd(&mut self, program: &str, args: &[&str]) -> bool {
        let _ = self.ui.log(&format!("$ {} {}", program, args.join(" ")));
        match Command::new(program).args(args).output() {
            Ok(out) => {
                let _ = self.ui.append_bytes(&out.stdout);
                let _ = self.ui.append_bytes(&out.stderr);
                if !out.status.success() {
                    self.ui
                        .warn(&format!("{program} exited with {}", out.status));
                }
                out.status.success()
            }
            Err(e) => {
                self.ui.warn(&format!("{program}: {e}"));
                false
            }
        }
    }

    /// Failure rescue: the live ISO's /tmp log dies on reboot. Copy it to a
    /// writable USB stick mount (docs convention: /tmp/usb, the age-key
    /// stick) so the log survives for post-mortem. Best-effort — never
    /// changes the install outcome. Read-only mounts are remounted rw for
    /// the copy and restored afterwards; the live ISO's own iso9660 medium
    /// is filtered out, and a stick that refuses rw is skipped.
    fn copy_log_to_usb(&mut self) {
        let _ = self.ui.log.flush();
        let log = self.answers.log.clone();
        if !log.exists() {
            return;
        }
        let mounts = fs::read_to_string("/proc/mounts").unwrap_or_default();
        let mut candidates: Vec<UsbMount> = usb_mount_candidates(&mounts)
            .into_iter()
            .filter(|m| usb_backed(&m.source))
            .collect();
        // /tmp/usb (docs convention) first, remaining mounts in order.
        candidates.sort_by_key(|m| m.target != "/tmp/usb");
        if candidates.is_empty() {
            let _ = self
                .ui
                .log("no USB mount found; log stays in the live environment only");
            return;
        }
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
        for m in candidates {
            let remounted = m.read_only && self.try_cmd("mount", &["-o", "remount,rw", &m.target]);
            if m.read_only && !remounted {
                continue;
            }
            let dest = Path::new(&m.target).join(format!(
                "loom-install-{}-{stamp}.log",
                self.answers.hostname
            ));
            let copied = fs::copy(&log, &dest).is_ok();
            let _ = self.try_cmd("sync", &[]);
            if remounted {
                let _ = self.try_cmd("mount", &["-o", "remount,ro", &m.target]);
            }
            if copied {
                let _ = self
                    .ui
                    .log(&format!("install log copied to {}", dest.display()));
                return;
            }
            self.ui
                .warn(&format!("could not write log to {}", m.target));
        }
    }

    fn validate_answers(&mut self) -> Result<()> {
        let hostname = self.answers.hostname.clone();
        let disk = self.answers.disk.clone();
        let profile = self.answers.profile.clone();
        let mesh = self.answers.mesh;
        let mesh_ipv4 = self.answers.mesh_ipv4.clone();
        let encrypt = self.answers.encrypt;
        if !hostname_valid(&hostname) {
            bail!("invalid hostname: {hostname}");
        }
        if !matches!(profile.as_str(), "desktop" | "headless") {
            bail!("invalid profile: {profile} (expected desktop or headless)");
        }
        if let Err(msg) = validate_disk(Some(&disk)) {
            bail!("{msg}");
        }
        // 基础 age key 所有主机都需要：modules/secrets.nix 的 GitHub token
        // 随 mkHost 声明，没有 key 时 activation 解密会失败。
        let base_key = self.answers.age_key.clone();
        self.answers.age_key = self.cache_age_key(
            &base_key,
            AGE_KEYFILE,
            "base age key",
            &["github-token.age"],
        )?;
        if mesh {
            if mesh_ipv4.is_empty() {
                bail!("mesh requires an EasyTier static IPv4 (CIDR)");
            }
            if !ipv4_valid(&mesh_ipv4) {
                bail!("invalid mesh IPv4 (need a usable host address in CIDR form): {mesh_ipv4}");
            }
            if let Some(owner) = mesh::reserved_owner(&mesh_ipv4)
                && hostname != owner
            {
                self.ui.warn(&format!(
                    "mesh IPv4 {mesh_ipv4} may clash with existing nodes (convention: {})",
                    mesh::convention_hint()
                ));
            }
            let mesh_key = self.answers.mesh_age_key.clone();
            self.answers.mesh_age_key = self.cache_age_key(
                &mesh_key,
                MESH_AGE_KEYFILE,
                "mesh age key",
                &["mihomo-config.yaml.age", "easytier-network.env.age"],
            )?;
        }
        if mesh && !encrypt {
            self.ui.warn(
                "mesh=true with LUKS disabled: the age keys and mesh secrets will be stored unencrypted on disk",
            );
        }
        Ok(())
    }

    /// Validate an age identity against its secrets, then cache it on tmpfs
    /// before the disk is wiped. Returns the cached path stored in Answers.
    fn cache_age_key(
        &mut self,
        source: &str,
        dest: &str,
        label: &str,
        secrets: &[&str],
    ) -> Result<String> {
        check_age_key(Some(source), secrets).map_err(anyhow::Error::msg)?;
        let pubkey = run_stdout("age-keygen", &["-y", source])
            .ok_or_else(|| anyhow::anyhow!("cannot read age public key"))?;
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(RUN_DIR)?;
        fs::set_permissions(RUN_DIR, PermissionsExt::from_mode(0o700))?;
        self._cleanup.track(dest);
        fs::copy(source, dest)?;
        fs::set_permissions(dest, PermissionsExt::from_mode(0o600))?;
        self.ui.log(&format!(
            "{label} verified (pub {pubkey}); cached in {dest}"
        ))?;
        Ok(dest.to_string())
    }

    fn take_lock(&mut self) -> Result<()> {
        let file = OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(false)
            .open(LOCK_FILE)?;
        // SAFETY: flock on a valid open fd; the lock is released when the
        // process exits and the file is closed.
        if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
            bail!("another installer instance is running ({LOCK_FILE})");
        }
        self._lock = Some(file);
        Ok(())
    }

    fn make_workdir(&mut self) -> Result<PathBuf> {
        for attempt in 0..100u64 {
            let nanos = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.subsec_nanos() as u64)
                .unwrap_or(0);
            let path = PathBuf::from(format!(
                "/run/nixos-installer.{:x}{:x}",
                std::process::id(),
                nanos ^ attempt
            ));
            match fs::DirBuilder::new().mode(0o700).create(&path) {
                Ok(()) => {
                    self.workdir = Some(path.clone());
                    return Ok(path);
                }
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e).context("create workdir"),
            }
        }
        bail!("cannot create a work directory under /run")
    }

    fn copy_src(&mut self) -> Result<()> {
        let src = &self.answers.src;
        if !src.join("flake.nix").is_file() {
            bail!(
                "{} is not the config repo (missing flake.nix)",
                src.display()
            );
        }
        let workdir = self.workdir()?;
        let status = Command::new("cp")
            .arg("-a")
            .arg(src.join("."))
            .arg(workdir)
            .status()?;
        if !status.success() {
            bail!("failed to copy {} to {}", src.display(), workdir.display());
        }
        for dir in [".git", ".direnv", "result"] {
            let path = workdir.join(dir);
            if path.is_dir() {
                let _ = fs::remove_dir_all(&path);
            } else {
                let _ = fs::remove_file(&path);
            }
        }
        Ok(())
    }

    fn make_host_dir(&mut self, dest: &Path) -> Result<()> {
        let template = self.workdir()?.join("hosts/0_template");
        if !template.is_dir() {
            bail!("installer template missing: {}", template.display());
        }
        if dest == template {
            return Ok(());
        }
        let _ = fs::remove_dir_all(dest);
        fs::create_dir_all(dest)?;
        for name in ["default.nix", "hardware.nix", "disk.nix", "profile.nix"] {
            let status = Command::new("cp")
                .arg("-a")
                .arg(template.join(name))
                .arg(dest)
                .status()?;
            if !status.success() {
                bail!("failed to copy template {}", template.join(name).display());
            }
        }
        Ok(())
    }

    /// 生成静态 profile 导入（不做 config 依赖的条件 import，避免求值递归）。
    fn write_profile(&self, dest: &Path) -> Result<()> {
        let content = profile_content(&self.answers.profile, self.answers.virtualisation)?;
        if let Some(parent) = dest.parent() {
            fs::create_dir_all(parent)?;
        }
        fs::write(dest, content).with_context(|| format!("write {}", dest.display()))
    }

    fn write_settings(&self, dest: &Path, with_keyfile: bool) -> Result<()> {
        let content = settings_content(&self.answers, with_keyfile);
        if let Some(parent) = dest.parent() {
            fs::create_dir_all(parent)?;
        }
        fs::write(dest, content).with_context(|| format!("write {}", dest.display()))
    }

    fn write_luks_keyfile(&mut self) -> Result<()> {
        if !self.answers.encrypt {
            return Ok(());
        }
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(RUN_DIR)?;
        fs::set_permissions(RUN_DIR, PermissionsExt::from_mode(0o700))?;
        self._cleanup.track(LUKS_KEYFILE);
        let mut file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(LUKS_KEYFILE)?;
        // mode() only applies at creation; enforce 0600 for a pre-existing file.
        file.set_permissions(fs::Permissions::from_mode(0o600))?;
        file.write_all(self.passwords.luks.as_bytes())?;
        Ok(())
    }

    fn copy_age_keys(&mut self) -> Result<()> {
        self.run_cmd(
            "install",
            &[
                "-d".into(),
                "-m".into(),
                "700".into(),
                "-o".into(),
                "root".into(),
                "-g".into(),
                "root".into(),
                "/mnt/var/lib/age".into(),
            ],
        )?;
        let mut keys = vec![(self.answers.age_key.clone(), "keys.txt")];
        if self.answers.mesh {
            keys.push((self.answers.mesh_age_key.clone(), "mesh-keys.txt"));
        }
        for (src, name) in &keys {
            self.run_cmd(
                "install",
                &[
                    "-m".into(),
                    "600".into(),
                    "-o".into(),
                    "root".into(),
                    "-g".into(),
                    "root".into(),
                    src.clone(),
                    format!("/mnt/var/lib/age/{name}"),
                ],
            )?;
        }
        self.ui.log(&format!(
            "age key(s) copied to /mnt/var/lib/age (0600 root:root): {}",
            keys.iter()
                .map(|(_, name)| *name)
                .collect::<Vec<_>>()
                .join(", ")
        ))
    }

    fn export_home_repo(&mut self) -> Result<()> {
        let dst = Path::new("/mnt/home/wzy/nixos-config");
        let src_host = Path::new("/mnt/etc/nixos/hosts").join(&self.answers.hostname);
        if !src_host.is_dir() {
            self.ui.warn(&format!(
                "generated host dir missing: {}",
                src_host.display()
            ));
            return Ok(());
        }
        if let Err(e) = self.run_cmd(
            "install",
            &[
                "-d".into(),
                "-m".into(),
                "755".into(),
                "/mnt/home/wzy".into(),
            ],
        ) {
            self.ui.warn(&format!("{e:#}"));
            return Ok(());
        }
        if dst.join("flake.nix").exists() {
            self.ui.warn(&format!(
                "{} already exists; only updating hosts/{}",
                dst.display(),
                self.answers.hostname
            ));
        } else {
            if let Err(e) = self.run_cmd(
                "install",
                &["-d".into(), "-m".into(), "755".into(), path_str(dst)],
            ) {
                self.ui.warn(&format!("{e:#}"));
                return Ok(());
            }
            let src = self.answers.src.join(".");
            if let Err(e) = self.run_cmd("cp", &["-a".into(), path_str(&src), path_str(dst)]) {
                self.ui.warn(&format!(
                    "failed to copy repo to {}; generated host remains in {}: {e:#}",
                    dst.display(),
                    src_host.display()
                ));
                return Ok(());
            }
        }
        if let Err(e) = self.run_cmd(
            "install",
            &[
                "-d".into(),
                "-m".into(),
                "755".into(),
                path_str(&dst.join("hosts")),
            ],
        ) {
            self.ui.warn(&format!("{e:#}"));
            return Ok(());
        }
        let target_host = dst.join("hosts").join(&self.answers.hostname);
        let _ = fs::remove_dir_all(&target_host);
        if let Err(e) = self.run_cmd(
            "cp",
            &["-a".into(), path_str(&src_host), path_str(&target_host)],
        ) {
            self.ui.warn(&format!("{e:#}"));
            return Ok(());
        }

        let status = Command::new("nixos-enter")
            .args([
                "--root",
                "/mnt",
                "-c",
                "chown wzy:users /home/wzy && chown -R wzy:users /home/wzy/nixos-config",
            ])
            .output();
        let ok = status
            .as_ref()
            .map(|out| out.status.success())
            .unwrap_or(false);
        if let Ok(out) = status {
            let _ = self.ui.append_bytes(&out.stdout);
            let _ = self.ui.append_bytes(&out.stderr);
        }
        if !ok {
            self.ui.warn(
                "failed to chown /home/wzy/nixos-config; run: sudo chown -R wzy /home/wzy/nixos-config",
            );
        }
        self.ui.log(&format!(
            "repo copied to /home/wzy/nixos-config with hosts/{} (review and git commit/push)",
            self.answers.hostname
        ))
    }

    fn close_cryptroot(&mut self) -> bool {
        let out = Command::new("cryptsetup")
            .args(["close", "cryptroot"])
            .output();
        let ok = out.as_ref().map(|o| o.status.success()).unwrap_or(false);
        if let Ok(out) = out {
            let _ = self.ui.append_bytes(&out.stdout);
            let _ = self.ui.append_bytes(&out.stderr);
        }
        ok
    }

    fn run_cmd(&mut self, program: &str, args: &[String]) -> Result<()> {
        let result = self.run_cmd_inner(program, args);
        if result.is_err() {
            self.command_failed = true;
        }
        result
    }

    fn run_cmd_inner(&mut self, program: &str, args: &[String]) -> Result<()> {
        self.ui.log(&format!(
            "$ {}{}",
            program,
            if args.is_empty() {
                String::new()
            } else {
                format!(" {}", args.join(" "))
            }
        ))?;
        let mut cmd = Command::new(program);
        cmd.args(args).env("NIX_CONFIG", &self.nix_config);
        let (mut child, mut reader) = spawn_merged(cmd)?;
        let step = self.ui.current_step.clone();
        let Ui { out, log, .. } = &mut self.ui;
        if self.answers.progress {
            let mut relay = Relay::new(step);
            relay.stream(&mut reader, out, log)?;
        } else {
            stream_raw(&mut reader, out, log)?;
        }
        let status = child.wait()?;
        check_status(program, status)
    }

    fn run_with_input(&mut self, program: &str, args: &[String], input: &[u8]) -> Result<()> {
        let result = self.run_with_input_inner(program, args, input);
        if result.is_err() {
            self.command_failed = true;
        }
        result
    }

    fn run_with_input_inner(&mut self, program: &str, args: &[String], input: &[u8]) -> Result<()> {
        let mut cmd = Command::new(program);
        cmd.args(args)
            .env("NIX_CONFIG", &self.nix_config)
            .stdin(Stdio::piped());
        let (mut child, mut reader) = spawn_merged(cmd)?;
        if let Some(mut stdin) = child.stdin.take() {
            stdin.write_all(input)?;
        }
        let step = self.ui.current_step.clone();
        let Ui { out, log, .. } = &mut self.ui;
        if self.answers.progress {
            let mut relay = Relay::new(step);
            relay.stream(&mut reader, out, log)?;
        } else {
            stream_raw(&mut reader, out, log)?;
        }
        let status = child.wait()?;
        check_status(program, status)
    }

    fn workdir(&self) -> Result<&Path> {
        self.workdir.as_deref().context("workdir not created yet")
    }

    fn step_start(&mut self, id: &str, label: &str) -> Result<()> {
        self.ui.step_start(id, label)
    }

    fn step_done(&mut self, id: &str) -> Result<()> {
        self.ui.step_done(id)
    }

    fn step_skip(&mut self, id: &str, label: &str) -> Result<()> {
        self.ui.step_skip(id, label)
    }

    fn on_error(&mut self, err: &anyhow::Error) {
        let log = self.answers.log.display();
        // Explicit `die`-style failures (validation/preflight) surface their
        // message; a failed external command gets the generic scene text,
        // matching backend.sh's ERR trap.
        let msg = if self.command_failed {
            let _ = writeln!(
                io::stderr(),
                "\nInstallation failed (exit code 1). Log: {log}"
            );
            let workdir = self
                .workdir
                .as_ref()
                .map(|p| p.display().to_string())
                .unwrap_or_else(|| "<not created>".to_string());
            let _ = writeln!(
                io::stderr(),
                "Scene preserved: /mnt not auto-umounted, workdir {workdir} kept."
            );
            let _ = writeln!(
                io::stderr(),
                "After investigating, clean up manually: umount -R /mnt; cryptsetup close cryptroot"
            );
            let _ = writeln!(
                io::stderr(),
                "Do NOT reboot directly; fix the issue and re-run the installer."
            );
            format!("installation failed (exit 1); log: {log}")
        } else {
            format!("{err:#}")
        };
        let _ = writeln!(io::stderr(), "error: {err:#}");
        let _ = writeln!(self.ui.log, "[{}] error: {err:#}", timestamp());
        let _ = self.ui.log.flush();
        // Rescue the log to a USB stick before `done` so the TUI failure
        // panel (and the JSONL stream) shows where it landed.
        self.copy_log_to_usb();
        let _ = self.ui.done(false, &msg);
    }
}

struct Ui {
    progress: bool,
    current_step: String,
    out: BufWriter<io::Stdout>,
    log: BufWriter<File>,
}

fn systemd_env_escape(value: &str) -> String {
    value
        .replace('\\', "\\\\")
        .replace('"', "\\\"")
        .replace('\n', "\\n")
        .replace('\r', "\\r")
}

/// Open the installer log with private permissions and without following
/// symlinks (the default path is under /tmp).
fn open_log_file(path: &Path) -> io::Result<File> {
    let file = OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path)?;
    file.set_permissions(fs::Permissions::from_mode(0o600))?;
    Ok(file)
}

impl Ui {
    fn new(progress: bool, log_path: &Path) -> Result<Self> {
        let log =
            open_log_file(log_path).with_context(|| format!("open log {}", log_path.display()))?;
        Ok(Self {
            progress,
            current_step: String::new(),
            out: BufWriter::new(io::stdout()),
            log: BufWriter::new(log),
        })
    }

    fn log(&mut self, msg: &str) -> Result<()> {
        let line = format!("[{}] {msg}", timestamp());
        writeln!(self.log, "{line}")?;
        self.log.flush()?;
        if self.progress {
            writeln!(self.out, "{}", json!({"type": "log", "line": line}))?;
        } else {
            writeln!(self.out, "{line}")?;
        }
        self.out.flush()?;
        Ok(())
    }

    fn warn(&mut self, msg: &str) {
        let line = format!("[{}] warning: {msg}", timestamp());
        let _ = writeln!(self.log, "{line}");
        let _ = self.log.flush();
        if self.progress {
            let _ = writeln!(self.out, "{}", json!({"type": "log", "line": line}));
            let _ = self.out.flush();
        } else {
            eprintln!("warning: {msg}");
        }
    }

    fn append_log(&mut self, text: &str) -> Result<()> {
        write!(self.log, "{text}")?;
        self.log.flush()?;
        Ok(())
    }

    fn append_bytes(&mut self, bytes: &[u8]) -> Result<()> {
        self.log.write_all(bytes)?;
        self.log.flush()?;
        Ok(())
    }

    fn step_start(&mut self, id: &str, label: &str) -> Result<()> {
        self.current_step = id.to_string();
        self.emit(json!({"type": "step", "id": id, "label": label, "state": "start"}))
    }

    fn step_done(&mut self, id: &str) -> Result<()> {
        self.current_step.clear();
        self.emit(json!({"type": "step", "id": id, "state": "done"}))
    }

    fn step_skip(&mut self, id: &str, label: &str) -> Result<()> {
        self.emit(json!({"type": "step", "id": id, "label": label, "state": "skip"}))
    }

    fn done(&mut self, ok: bool, msg: &str) -> Result<()> {
        self.emit(json!({"type": "done", "ok": ok, "msg": msg}))
    }

    fn emit(&mut self, event: Value) -> Result<()> {
        if !self.progress {
            return Ok(());
        }
        writeln!(self.out, "{}", serde_json::to_string(&event)?)?;
        self.out.flush()?;
        Ok(())
    }
}

/// Spawn with stdout+stderr merged into one pipe (bash `2>&1 | ...`).
fn spawn_merged(mut cmd: Command) -> Result<(Child, File)> {
    let mut fds = [0i32; 2];
    // SAFETY: pipe2 writes exactly two fds; O_CLOEXEC keeps copies from
    // leaking into grandchildren and delaying EOF.
    if unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC) } != 0 {
        bail!("pipe: {}", io::Error::last_os_error());
    }
    let (read_fd, write_fd) = (fds[0], fds[1]);
    // SAFETY: dup a valid fd; the duplicate is handed to Stdio.
    let write2 = unsafe { libc::dup(write_fd) };
    if write2 < 0 {
        // SAFETY: both fds were created above.
        unsafe { libc::close(read_fd) };
        unsafe { libc::close(write_fd) };
        bail!("dup: {}", io::Error::last_os_error());
    }
    // SAFETY: ownership of both write fds moves into Stdio.
    cmd.stdout(unsafe { Stdio::from_raw_fd(write_fd) })
        .stderr(unsafe { Stdio::from_raw_fd(write2) });
    match cmd.spawn() {
        Ok(child) => {
            // The Command keeps its Stdio fds open in the parent; drop it so
            // the read end sees EOF once the child (and its children) exit.
            drop(cmd);
            // SAFETY: read_fd is valid and now owned by File.
            Ok((child, unsafe { File::from_raw_fd(read_fd) }))
        }
        Err(e) => {
            // SAFETY: read_fd is still open; the Stdio fds are dropped with
            // the command configuration.
            unsafe { libc::close(read_fd) };
            Err(e).context("spawn command")
        }
    }
}

fn stream_raw<R: Read, O: Write, L: Write>(reader: &mut R, out: &mut O, log: &mut L) -> Result<()> {
    let mut buf = [0u8; 8192];
    loop {
        let n = reader.read(&mut buf)?;
        if n == 0 {
            return Ok(());
        }
        out.write_all(&buf[..n])?;
        log.write_all(&buf[..n])?;
        out.flush()?;
        log.flush()?;
    }
}

fn check_status(program: &str, status: ExitStatus) -> Result<()> {
    if status.success() {
        Ok(())
    } else {
        bail!("{program} failed ({status})")
    }
}

fn capture_stdout(nix_config: &str, program: &str, args: &[String]) -> Result<String> {
    let out = Command::new(program)
        .args(args)
        .env("NIX_CONFIG", nix_config)
        .output()
        .with_context(|| format!("run {program}"))?;
    if !out.status.success() {
        bail!(
            "{program} failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

fn require_cmd(name: &str) -> Result<()> {
    if command_exists(name) {
        Ok(())
    } else {
        bail!("missing {name}; run inside 'nix develop .#installer'")
    }
}

fn is_mounted(path: &str) -> bool {
    Command::new("mountpoint")
        .arg("-q")
        .arg(path)
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// A real block-device mount that could be a USB stick (USB backing is
/// checked separately via sysfs).
struct UsbMount {
    source: String,
    target: String,
    read_only: bool,
}

/// Parse /proc/mounts into USB-stick candidates: real /dev sources only,
/// skipping the live medium's read-only filesystems (iso9660/squashfs/
/// overlay), swap, and the installer's own mount points (/ , /mnt*, /nix*,
/// /iso*) — writing the rescue log into the install target would defeat the
/// point. Mount targets unescape \040 (space) as the kernel writes it.
fn usb_mount_candidates(mounts: &str) -> Vec<UsbMount> {
    mounts
        .lines()
        .filter_map(|line| {
            let mut f = line.split_whitespace();
            let source = f.next()?;
            let target = f.next()?.replace("\\040", " ");
            let fstype = f.next()?;
            let opts = f.next()?;
            if !source.starts_with("/dev/") {
                return None;
            }
            if matches!(fstype, "iso9660" | "squashfs" | "overlay" | "swap") {
                return None;
            }
            if target == "/"
                || target.starts_with("/mnt")
                || target.starts_with("/nix")
                || target.starts_with("/iso")
            {
                return None;
            }
            Some(UsbMount {
                source: source.to_string(),
                read_only: opts.split(',').any(|o| o == "ro"),
                target,
            })
        })
        .collect()
}

/// True when the mount source resolves to a block device whose sysfs path
/// goes through a USB bus (works for partitions, whole disks and by-*
/// symlinks alike). Device-mapper devices are resolved through their
/// `slaves`: Ventoy exposes its exfat data partition as `VentoyPart`
/// (`/dev/mapper/VentoyPart`, dm-linear over sda1), whose own sysfs path is
/// `/sys/devices/virtual/block/dm-N` and never contains `/usb` — without
/// this the 2026-12 wujie real install mounted at /tmp/usb was reported as
/// "no USB mount found" and the rescue log stayed in the live env.
fn usb_backed(source: &str) -> bool {
    let Ok(dev) = fs::canonicalize(source) else {
        return false;
    };
    let Some(name) = dev.file_name().and_then(|n| n.to_str()) else {
        return false;
    };
    block_dev_usb_backed(name, Path::new("/sys/class/block"), 0)
}

/// `depth` bounds the dm-slave walk (dm over dm is already unusual).
fn block_dev_usb_backed(name: &str, sys_class_block: &Path, depth: usize) -> bool {
    if depth > 4 {
        return false;
    }
    let link = sys_class_block.join(name);
    let Ok(path) = fs::canonicalize(&link) else {
        return false;
    };
    if path.to_string_lossy().contains("/usb") {
        return true;
    }
    let Ok(slaves) = fs::read_dir(link.join("slaves")) else {
        return false;
    };
    slaves.flatten().any(|entry| {
        entry
            .file_name()
            .to_str()
            .map(|slave| block_dev_usb_backed(slave, sys_class_block, depth + 1))
            .unwrap_or(false)
    })
}

/// Public keys for the caches the system config relies on (modules/system.nix +
/// modules/desktop.nix). `trusted-public-keys` replaces Nix's built-in default,
/// so cache.nixos.org-1 must be repeated here.
const INSTALLER_PUBLIC_KEYS: &str = concat!(
    "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= ",
    "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ= ",
    "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
);

fn build_nix_config() -> String {
    let existing = std::env::var("NIX_CONFIG").unwrap_or_default();
    let extra = std::env::var("INSTALLER_EXTRA_SUBSTITUTERS").unwrap_or_default();
    nix_config(&existing, &extra)
}

fn nix_config(existing: &str, extra_substituters: &str) -> String {
    // INSTALLER_EXTRA_SUBSTITUTERS 排在最前：如 U 盘离线缓存
    // file:///tmp/usb/nix-cache（离线提供被墙的 FOD 下载）。
    let extra = extra_substituters.trim();
    // 顺序：TUNA → SJTUG → CQUPT → cache.nixos.org → CachyOS 内核缓存 →
    // Umbriel/cachix → USTC 兜底。NJU 在 2027-01 真机安装时大量 “Timeout was
    // reached / less than 1 bytes/sec”，不再使用；USTC 并发请求容易被 429
    // 限流（安装日志 164 次），放最后且 http-connections 降到 4。
    // noctalia.cachix.org + cache.lantian.pub/lantian 必须带上，否则 Umbriel
    // （xdg-desktop-portal-umbriel C++）与 CachyOS 内核（linux-src-patched +
    // 两份内核）会在 live 环境从源码编译（2026-12 wujie 真机 OOM 的诱因）。
    let substituters = format!(
        "{}https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store https://mirror.sjtu.edu.cn/nix-channels/store https://mirrors.cqupt.edu.cn/nix-channels/store https://cache.nixos.org https://cache.lantian.pub/lantian https://noctalia.cachix.org https://mirrors.ustc.edu.cn/nix-channels/store",
        if extra.is_empty() {
            String::new()
        } else {
            format!("{extra} ")
        }
    );
    format!(
        "{existing}
experimental-features = nix-command flakes
substituters = {substituters}
trusted-public-keys = {INSTALLER_PUBLIC_KEYS}
http-connections = 4
connect-timeout = 5
stalled-download-timeout = 30
download-attempts = 3"
    )
}

enum PrefetchMsg {
    Started {
        id: u64,
        label: String,
    },
    Finished {
        id: u64,
        label: String,
        ok: bool,
        detail: String,
    },
}

/// Extract prefetchable inputs from flake.lock: locked `github` and `tarball`
/// nodes with a narHash (all inputs of this repo). `nix flake prefetch` on
/// these refs populates the same Git/tarball cache `nix eval` reads.
fn flake_input_refs(lock: &str) -> Vec<(String, String)> {
    let Ok(v) = serde_json::from_str::<Value>(lock) else {
        return Vec::new();
    };
    let Some(nodes) = v["nodes"].as_object() else {
        return Vec::new();
    };
    let mut out: Vec<(String, String)> = Vec::new();
    for (name, node) in nodes {
        let l = &node["locked"];
        let Some(nar) = l["narHash"].as_str() else {
            continue;
        };
        let hash = percent_encode(nar);
        let r = match l["type"].as_str().unwrap_or("") {
            "github" => {
                let (Some(owner), Some(repo), Some(rev)) =
                    (l["owner"].as_str(), l["repo"].as_str(), l["rev"].as_str())
                else {
                    continue;
                };
                format!("github:{owner}/{repo}/{rev}?narHash={hash}")
            }
            "tarball" => {
                let Some(url) = l["url"].as_str() else {
                    continue;
                };
                format!("{url}?narHash={hash}")
            }
            _ => continue,
        };
        if !out.iter().any(|(_, existing)| existing == &r) {
            out.push((name.clone(), r));
        }
    }
    out.sort_by(|a, b| a.0.cmp(&b.0));
    out
}

fn percent_encode(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn path_str(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}

/// `date -Is`: local time with numeric offset.
fn rfc3339_now() -> String {
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0) as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    // SAFETY: localtime_r writes into `tm`; secs is a valid time_t.
    unsafe { libc::localtime_r(&secs, &mut tm) };
    let offset = tm.tm_gmtoff;
    let sign = if offset < 0 { '-' } else { '+' };
    let offset = offset.abs();
    format!(
        "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}{}{:02}:{:02}",
        tm.tm_year + 1900,
        tm.tm_mon + 1,
        tm.tm_mday,
        tm.tm_hour,
        tm.tm_min,
        tm.tm_sec,
        sign,
        offset / 3600,
        (offset % 3600) / 60
    )
}

fn print_help() {
    println!("usage: loom [--backend PATH]");
    println!("       loom list-disks|preflight|validate|plan ...");
    println!("       loom --config FILE [--dry-run] [--progress] [--yes-erase] ...");
    println!("  --backend PATH  TUI backend executable (default: $LOOM_BACKEND or");
    println!("                  ~/nixos-config/installer/bin/loom)");
    println!("  --config FILE   unattended install (see installer/example-config.json)");
    println!("  --profile NAME  desktop (default) or headless");
    println!("  --virtualisation true|false  install libvirt + virt-manager (default: false)");
    println!("  --age-key PATH  base age identity (required on every host)");
    println!("  --mesh-age-key PATH  mesh age identity (required with mesh=true)");
    println!("  --dry-run       evaluate only; no disk changes");
    println!("  --progress      emit JSONL events on stdout");
    println!("  -V, --version   print version");
    println!("env: HTTPS_PROXY / INSTALLER_PROXY  optional proxy for downloads");
    println!("     INSTALLER_EXTRA_SUBSTITUTERS  extra binary caches, e.g. a USB");
    println!("     file:///tmp/usb/nix-cache seeding downloads offline");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn norm_bool_matches_backend_parser() {
        for (value, want) in [
            ("true", true),
            ("yes", true),
            ("1", true),
            ("false", false),
            ("no", false),
            ("0", false),
        ] {
            assert_eq!(norm_bool(value).unwrap(), want, "{value}");
        }
        assert!(norm_bool("maybe").is_err());
    }

    #[test]
    fn generated_settings_and_profile_track_profile() {
        let a = Answers {
            disk: "/dev/disk/by-id/nvme-TEST".into(),
            encrypt: true,
            hostname: "host".into(),
            profile: "headless".into(),
            virtualisation: false,
            mesh: true,
            mesh_ipv4: "10.0.0.9/24".into(),
            age_key: "/run/nixos-installer/age.key".into(),
            mesh_age_key: "/run/nixos-installer/mesh-age.key".into(),
            confirm: "ERASE".into(),
            dry_run: true,
            progress: false,
            yes_erase: true,
            log: PathBuf::from("/tmp/loom.log"),
            src: PathBuf::from("/tmp/src"),
            export_home: false,
        };
        let settings = settings_content(&a, false);
        assert!(settings.contains("profile = \"headless\";"), "{settings}");
        assert!(
            settings.contains("imports = [ ../../profiles/mesh.nix ];"),
            "{settings}"
        );
        let profile = profile_content(&a.profile, a.virtualisation).unwrap();
        assert!(profile.contains("../../profiles/headless.nix"), "{profile}");
        assert!(
            !profile.contains("virtualisation.nix"),
            "virtualisation must be opt-in: {profile}"
        );
        let virt = profile_content("desktop", true).unwrap();
        assert!(
            virt.contains("../../profiles/desktop.nix")
                && virt.contains("../../profiles/virtualisation.nix"),
            "{virt}"
        );
        assert!(profile_content("bogus", false).is_err());
    }

    #[test]
    fn nix_string_escapes_special_literals() {
        assert_eq!(nix_string("plain"), "plain");
        assert_eq!(nix_string("a\"b\\c${d}\n"), "a\\\"b\\\\c\\${d}\\n");
    }

    #[test]
    fn password_validation_rejects_empty_and_line_breaks() {
        assert!(validate_password("pw", "ok123").is_ok());
        assert!(validate_password("pw", "").is_err());
        assert!(validate_password("pw", "a\nb").is_err());
        assert!(validate_password("pw", "a\rb").is_err());
        assert!(validate_password("pw", "a\0b").is_err());
    }

    #[test]
    fn field_defaults_like_jq() {
        let config = json!({"disk": false, "hostname": null, "meshIpv4": "10.0.0.2/24"});
        assert_eq!(field(&config, "disk"), None);
        assert_eq!(field(&config, "hostname"), None);
        assert_eq!(field(&config, "meshIpv4").as_deref(), Some("10.0.0.2/24"));
    }

    #[test]
    fn merged_output_keeps_stdout_and_stderr() {
        let mut cmd = Command::new("bash");
        cmd.args(["-c", "echo out; echo err >&2"]);
        let (mut child, mut reader) = spawn_merged(cmd).unwrap();
        let mut merged = String::new();
        reader.read_to_string(&mut merged).unwrap();
        assert!(child.wait().unwrap().success());
        assert!(merged.contains("out"), "{merged}");
        assert!(merged.contains("err"), "{merged}");
    }

    #[test]
    fn rfc3339_has_offset() {
        let now = rfc3339_now();
        assert_eq!(now.len(), 25, "{now}");
        assert!(matches!(&now[19..20], "+" | "-"), "{now}");
        assert_eq!(&now[22..23], ":");
    }

    #[test]
    fn usb_candidates_filter_and_unescape() {
        let mounts = concat!(
            "/dev/sda1 /tmp/usb vfat ro,relatime 0 0\n", // docs convention, ro
            "/dev/sdb1 /run/media/KEY exfat rw,relatime 0 0\n",
            "/dev/sda /iso iso9660 ro 0 0\n", // live medium: skip
            "/dev/loop0 /nix/.ro-store squashfs ro 0 0\n", // skip
            "/dev/nvme0n1p2 /mnt btrfs rw 0 0\n", // install target: skip
            "/dev/zram0 [SWAP] swap defaults 0 0\n", // swap: skip
            "tmpfs /tmp tmpfs rw 0 0\n",      // not a device: skip
            "/dev/sdc1 /media/My\\040Stick ext4 rw 0 0\n", // space unescaped
            "rootfs / rootfs rw 0 0\n",       // / : skip
        );
        let got = usb_mount_candidates(mounts);
        let targets: Vec<&str> = got.iter().map(|m| m.target.as_str()).collect();
        assert_eq!(targets, ["/tmp/usb", "/run/media/KEY", "/media/My Stick"]);
        assert!(got[0].read_only);
        assert!(!got[1].read_only);
        assert_eq!(got[0].source, "/dev/sda1");
    }

    #[test]
    fn usb_backed_follows_dm_slaves() {
        // Fake sysfs: Ventoy's /dev/mapper/VentoyPart is dm-N over a USB sda1,
        // while the install target's dm-N sits on an NVMe disk (no /usb).
        use std::os::unix::fs::symlink;
        let root = std::env::temp_dir().join(format!("loom-sysfs-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let class = root.join("class/block");
        let usb_real = root.join("devices/pci0000:00/0000:00:14.0/usb1/1-2/block/sda/sda1");
        let nvme_real =
            root.join("devices/pci0000:00/0000:00:01.0/nvme/nvme0/block/nvme0n1/nvme0n1p2");
        let ventoy_real = root.join("devices/virtual/block/dm-0");
        let target_real = root.join("devices/virtual/block/dm-1");
        for dir in [
            &usb_real,
            &nvme_real,
            &class,
            &ventoy_real.join("slaves"),
            &target_real.join("slaves"),
        ] {
            fs::create_dir_all(dir).unwrap();
        }
        symlink(&usb_real, class.join("sda1")).unwrap();
        symlink(&nvme_real, class.join("nvme0n1p2")).unwrap();
        symlink(&ventoy_real, class.join("dm-0")).unwrap();
        symlink(&target_real, class.join("dm-1")).unwrap();
        symlink("../../../sda1", ventoy_real.join("slaves/sda1")).unwrap();
        symlink("../../../nvme0n1p2", target_real.join("slaves/nvme0n1p2")).unwrap();

        assert!(block_dev_usb_backed("sda1", &class, 0));
        assert!(block_dev_usb_backed("dm-0", &class, 0));
        assert!(!block_dev_usb_backed("nvme0n1p2", &class, 0));
        assert!(!block_dev_usb_backed("dm-1", &class, 0));
        assert!(!block_dev_usb_backed("missing", &class, 0));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn nix_config_has_all_caches_and_keys() {
        let cfg = nix_config("extra-setting = 1", "file:///tmp/usb/nix-cache");
        assert!(cfg.contains("extra-setting = 1"), "{cfg}");
        // U 盘离线缓存排最前，USTC 限流镜像排最后。
        let line = cfg
            .lines()
            .find(|l| l.starts_with("substituters = "))
            .unwrap();
        let order = [
            "file:///tmp/usb/nix-cache",
            "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store",
            "https://mirror.sjtu.edu.cn/nix-channels/store",
            "https://mirrors.cqupt.edu.cn/nix-channels/store",
            "https://cache.nixos.org",
            "https://cache.lantian.pub/lantian",
            "https://noctalia.cachix.org",
            "https://mirrors.ustc.edu.cn/nix-channels/store",
        ];
        let mut last = 0;
        for url in order {
            let pos = line
                .find(url)
                .unwrap_or_else(|| panic!("{url} missing: {cfg}"));
            assert!(pos >= last, "{url} out of order: {line}");
            last = pos;
        }
        // 三个公钥都要在（trusted-public-keys 会覆盖默认值）：
        // cache.nixos.org、CachyOS 内核（lantian）、Umbriel（noctalia cachix）。
        for key in [
            "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=",
            "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ=",
            "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4=",
        ] {
            assert!(cfg.contains(key), "{key} missing: {cfg}");
            // 公钥必须是合法 base64（32 字节 Ed25519 = 44 字符含 padding）；
            // 少一个字符时 nix 直接 fatal: error: public key is not valid。
            let b64 = key.split_once(':').unwrap().1;
            assert_eq!(b64.len(), 44, "bad key {key}");
            assert!(b64.ends_with('='), "bad key {key}");
        }
        assert!(cfg.contains("http-connections = 4"), "{cfg}");
        assert!(!cfg.contains("mirror.nju.edu.cn"), "NJU gone: {cfg}");
    }

    #[test]
    fn flake_input_refs_cover_github_and_tarball() {
        let lock = r#"{
          "nodes": {
            "root": { "inputs": { "nixpkgs": "nixpkgs" } },
            "nixpkgs": { "locked": {
              "type": "github", "owner": "NixOS", "repo": "nixpkgs",
              "rev": "4b0c9d97a80e7f2b77b09b974e8c5786f2ad193e",
              "narHash": "sha256-WoCT6R+ZPkAmOsc++v7YO1b3BDWU8MNtbJvmJP8fqOg=" } },
            "nixpkgs_3": { "locked": {
              "type": "tarball",
              "url": "https://releases.nixos.org/nixos/unstable/nixos-27.05pre/nixexprs.tar.xz",
              "narHash": "sha256-ejmD5mC0S2N2E7mJDaY4AW9CZSJ1CThjysHPc/swVrg=" } },
            "broken": { "locked": { "type": "github", "owner": "a", "repo": "b" } }
          }
        }"#;
        let got = flake_input_refs(lock);
        let labels: Vec<&str> = got.iter().map(|(l, _)| l.as_str()).collect();
        assert_eq!(labels, ["nixpkgs", "nixpkgs_3"]);
        assert_eq!(
            got[0].1,
            "github:NixOS/nixpkgs/4b0c9d97a80e7f2b77b09b974e8c5786f2ad193e?narHash=sha256-WoCT6R%2BZPkAmOsc%2B%2Bv7YO1b3BDWU8MNtbJvmJP8fqOg%3D"
        );
        assert_eq!(
            got[1].1,
            "https://releases.nixos.org/nixos/unstable/nixos-27.05pre/nixexprs.tar.xz?narHash=sha256-ejmD5mC0S2N2E7mJDaY4AW9CZSJ1CThjysHPc%2FswVrg%3D"
        );
        assert!(flake_input_refs("not json").is_empty());
    }
}
