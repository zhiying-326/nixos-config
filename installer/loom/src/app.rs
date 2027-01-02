//! Wizard state machine: a linear, conditional question flow that mirrors
//! the gum `tui.sh`, then hands the terminal to the backend for the install.
//!
//! Screens: Disk -> Encrypt -> Profile -> Virtualisation -> Hostname -> Mesh ->
//! AgeKey -> [MeshAgeKey -> MeshIpv4] -> [LuksPass] -> WzyPass -> RootPass ->
//! Summary -> (install) -> Done.
//!
//! The frontend does format-level validation (hostname/CIDR shape, non-empty,
//! password match); the backend `validate` is authoritative for environment
//! checks (disk mounted/live/size, age key validity) and runs on entering
//! Summary. M3 adds: stage breadcrumbs, password strength scoring, a dry-run
//! mode, and a background `preflight` environment panel on Summary.

use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, Receiver, TryRecvError};
use std::thread;
use std::time::{Duration, Instant};

use anyhow::Result;
use ratatui::crossterm::event::{Event, KeyCode, KeyEvent, KeyEventKind, KeyModifiers};
use tui_input::Input;
use tui_input::backend::crossterm::to_input_request;
use zeroize::Zeroizing;

use crate::backend::{
    self, Disk, EnvCheck, InstallConfig, InstallMsg, Passwords, Plan, PlanPhases, ProgressEvent,
    ValidationReport,
};
use crate::mesh;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Screen {
    Disk,
    Encrypt,
    Profile,
    Virtualisation,
    Hostname,
    Mesh,
    AgeKey,
    MeshAgeKey,
    MeshIpv4,
    LuksPass,
    WzyPass,
    RootPass,
    Summary,
    Installing,
    Done,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PassPhase {
    First,
    Repeat,
}

/// Coarse wizard stage for the header breadcrumb (M3).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stage {
    Disk,
    Options,
    Identity,
    Security,
    Review,
}

impl Stage {
    pub const ALL: [Stage; 5] = [
        Stage::Disk,
        Stage::Options,
        Stage::Identity,
        Stage::Security,
        Stage::Review,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Stage::Disk => "Disk",
            Stage::Options => "Options",
            Stage::Identity => "Identity",
            Stage::Security => "Security",
            Stage::Review => "Review",
        }
    }

    pub fn index(self) -> usize {
        Self::ALL.iter().position(|&s| s == self).unwrap_or(0)
    }
}

/// Screen -> breadcrumb stage; Installing/Done have no stage (status line).
pub fn stage_of(screen: Screen) -> Option<Stage> {
    match screen {
        Screen::Disk => Some(Stage::Disk),
        Screen::Encrypt | Screen::Profile | Screen::Virtualisation | Screen::Mesh => {
            Some(Stage::Options)
        }
        Screen::Hostname | Screen::AgeKey | Screen::MeshAgeKey | Screen::MeshIpv4 => {
            Some(Stage::Identity)
        }
        Screen::LuksPass | Screen::WzyPass | Screen::RootPass => Some(Stage::Security),
        Screen::Summary => Some(Stage::Review),
        Screen::Installing | Screen::Done => None,
    }
}

/// Password strength bucket for the meter (never shown/logged: the password).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Strength {
    Weak,
    Fair,
    Strong,
}

impl Strength {
    pub fn label(self) -> &'static str {
        match self {
            Strength::Weak => "weak",
            Strength::Fair => "fair",
            Strength::Strong => "strong",
        }
    }
}

/// Score one point each for: length >= 8, length >= 12, mixed case, a digit,
/// a symbol (max 5). 0-1 = weak, 2-3 = fair, 4-5 = strong.
pub fn password_strength(s: &str) -> Strength {
    let len = s.chars().count();
    let mut score = 0;
    if len >= 8 {
        score += 1;
    }
    if len >= 12 {
        score += 1;
    }
    let lower = s.chars().any(|c| c.is_ascii_lowercase());
    let upper = s.chars().any(|c| c.is_ascii_uppercase());
    if lower && upper {
        score += 1;
    }
    if s.chars().any(|c| c.is_ascii_digit()) {
        score += 1;
    }
    if s.chars().any(|c| !c.is_ascii_alphanumeric()) {
        score += 1;
    }
    match score {
        0..=1 => Strength::Weak,
        2..=3 => Strength::Fair,
        _ => Strength::Strong,
    }
}

/// Live repeat-phase hint: the repeat input must stay a prefix of the first.
pub fn repeat_matches(first: &str, repeat: &str) -> bool {
    first.starts_with(repeat)
}

/// 默认 age 密钥路径（U 盘按 docs 约定挂载在 /tmp/usb）。
pub const DEFAULT_AGE_KEY: &str = "/tmp/usb/keys.txt";
/// 默认 mesh age 密钥路径。
pub const DEFAULT_MESH_AGE_KEY: &str = "/tmp/usb/mesh-keys.txt";

/// Everything the user has answered. Passwords live only in memory (zeroized).
#[derive(Debug)]
pub struct Answers {
    pub disk: String,
    pub encrypt: bool,
    /// true = desktop profile, false = headless.
    pub desktop: bool,
    /// Optional host capability: libvirt + virt-manager (installer.virtualisation).
    pub virtualisation: bool,
    pub hostname: String,
    pub mesh: bool,
    pub mesh_ipv4: String,
    /// Base age identity (GitHub token); required on every host.
    pub age_key: String,
    /// Mesh-only age identity (mihomo/EasyTier secrets).
    pub mesh_age_key: String,
    pub luks_pass: Zeroizing<String>,
    pub wzy_pass: Zeroizing<String>,
    pub root_pass: Zeroizing<String>,
}

impl Default for Answers {
    fn default() -> Self {
        Self {
            disk: String::new(),
            encrypt: true,
            desktop: true,
            virtualisation: false,
            hostname: "wujie".into(),
            mesh: false,
            mesh_ipv4: String::new(),
            age_key: DEFAULT_AGE_KEY.into(),
            mesh_age_key: DEFAULT_MESH_AGE_KEY.into(),
            luks_pass: Zeroizing::new(String::new()),
            wzy_pass: Zeroizing::new(String::new()),
            root_pass: Zeroizing::new(String::new()),
        }
    }
}

/// Status of one install step in the progress checklist.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StepStatus {
    Pending,
    Running,
    Done,
    Skipped,
    Failed,
}

/// One install step shown in the progress panel.
#[derive(Debug, Clone)]
pub struct StepView {
    pub id: String,
    pub label: String,
    pub status: StepStatus,
    /// When the backend reported `start` (for per-step durations).
    pub started_at: Option<Instant>,
    /// How long the step took once it finished (done/skip/fail).
    pub took: Option<Duration>,
    /// M3.1 (protocol v1.2): legacy batch progress from phase-less `progress`
    /// events — (done, total). None until the first event; a total of 0 means
    /// indeterminate. Reset when the step (re)starts.
    pub progress: Option<(u64, u64)>,
    /// v1.3: per-phase counters (fetch/build/copy) from phased `progress`
    /// events; takes precedence over `progress` once present.
    pub phases: Option<Phases>,
    /// Monotonic floor for the fraction (batch totals can grow mid-step);
    /// reset when the step (re)starts.
    pub frac_floor: f64,
    /// Gauge weight (protocol v1.4 plan; fallback: `step_weight(id)`).
    pub weight: f64,
}

/// v1.3 intra-step phase counters: (done, total) per phase.
/// fetch = prebuilt paths acquired (network download + local-store copy,
/// nix counts both in the fetch batch header); build = local compilation.
#[derive(Debug, Clone, Default)]
pub struct Phases {
    pub fetch: (u64, u64),
    pub build: (u64, u64),
}

/// v1.5: one live nix activity for the nom-style dynamic panel.
/// `done`/`total` are bytes for downloads, 0 otherwise; elapsed time is
/// computed at render from `started`.
#[derive(Debug, Clone)]
pub struct Activity {
    pub id: u64,
    pub kind: String,
    pub name: String,
    pub started: Instant,
    pub done: u64,
    pub total: u64,
}

fn ratio_of((done, total): (u64, u64)) -> f64 {
    if total > 0 {
        (done as f64 / total as f64).clamp(0.0, 1.0)
    } else {
        0.0
    }
}

/// v1.3: blend the two install phases — fetch 45%, build 55%. nix emits
/// the build header BEFORE the fetch header: while build is running and
/// fetch hasn't appeared, fetch's weight stays reserved (fetch_f=0) — a
/// pre-completed fallback would inflate the monotonic floor and swallow
/// the fetch ramp. Nothing-to-build flow: fetch alone carries the step
/// once its batch completes.
fn phase_fraction(p: &Phases, w: &PlanPhases) -> f64 {
    let b_seen = p.build.1 > 0 || p.build.0 > 0;
    let b_done = p.build.1 > 0 && p.build.0 >= p.build.1;
    let f_seen = p.fetch.1 > 0 || p.fetch.0 > 0;
    let fetch_f = if f_seen {
        ratio_of(p.fetch)
    } else if b_done {
        1.0 // nothing to fetch: build alone carries the step
    } else {
        0.0
    };
    if b_seen {
        w.fetch * fetch_f + w.build * ratio_of(p.build)
    } else if p.fetch.1 > 0 && p.fetch.0 >= p.fetch.1 {
        1.0 // nothing to build: fetch alone carries the step
    } else {
        w.fetch * fetch_f
    }
}

/// v1.3: step weights for the overall gauge — quick steps stay small, the
/// install (fetch+build+copy) dominates. Sum ≈ 100.
pub fn step_weight(id: &str) -> f64 {
    match id {
        "preflight" | "validate" | "target" | "agekey" | "passwords" => 1.0,
        "prepare" => 2.0,
        "cleanup" => 3.0,
        "facter" | "export" => 4.0,
        "disko" => 6.0,
        "eval" => 10.0,
        "install" => 66.0,
        _ => 1.0,
    }
}

/// Protocol v1.4: render the checklist from the backend plan.
fn steps_from_plan(plan: &Plan) -> Vec<StepView> {
    plan.steps
        .iter()
        .map(|s| StepView {
            id: s.id.clone(),
            label: s.label.clone(),
            status: StepStatus::Pending,
            started_at: None,
            took: None,
            progress: None,
            phases: None,
            frac_floor: 0.0,
            weight: s.weight,
        })
        .collect()
}

impl StepView {
    /// Raw fraction (no floor): phased blend when v1.3 events arrived,
    /// legacy batch otherwise. Indeterminate contributes 0.
    pub fn raw_fraction(&self, weights: &PlanPhases) -> f64 {
        match &self.phases {
            Some(p) => phase_fraction(p, weights),
            None => match self.progress {
                Some(pt) => ratio_of(pt),
                None => 0.0,
            },
        }
    }

    /// Fraction used by the gauge: never goes backwards within a step.
    pub fn fraction(&self, weights: &PlanPhases) -> f64 {
        self.raw_fraction(weights).max(self.frac_floor)
    }
}

pub struct App {
    pub should_quit: bool,
    pub screen: Screen,
    pub backend: PathBuf,
    pub disks: Vec<Disk>,
    pub disk_sel: usize,
    pub disk_list_error: Option<String>,
    pub answers: Answers,
    pub hostname_input: Input,
    pub age_input: Input,
    pub mesh_age_input: Input,
    pub ipv4_input: Input,
    pub erase_input: Input,
    pub pass_first: Input,
    pub pass_repeat: Input,
    pub pass_phase: PassPhase,
    pub error: Option<String>,
    /// One-shot success notice (green, same slot as error); cleared on the
    /// next key event like `error`.
    pub notice: Option<String>,
    pub validation: Option<ValidationReport>,
    /// M3: evaluate-only mode (backend `--dry-run`, no disk changes).
    pub dry_run: bool,
    /// M3: environment panel state (preflight worker, drained like install).
    pub env_checks: Option<Vec<EnvCheck>>,
    pub env_error: Option<String>,
    pub env_rx: Option<Receiver<Result<Vec<EnvCheck>, String>>>,
    pub steps: Vec<StepView>,
    /// Protocol v1.4: fetch/build weights from the backend plan (45/55 default).
    pub phase_weights: PlanPhases,
    pub install_log: Vec<String>,
    /// v1.5: live nix activities (copy/build/download) for the dynamic
    /// panel; start order, removed on stop.
    pub activities: Vec<Activity>,
    pub install_rx: Option<Receiver<InstallMsg>>,
    pub install_ok: Option<bool>,
    /// M3: install clock for the elapsed mm:ss panel title.
    pub install_started: Option<Instant>,
    /// M3: ASCII spinner frame counter, advanced by `tick()`.
    pub spinner_frame: usize,
    /// M3: log scroll offset (lines above the tail) after a failed install.
    pub log_scroll: usize,
}

impl App {
    pub fn new(backend: PathBuf) -> Self {
        let (disks, disk_list_error) = match backend::list_disks(&backend) {
            Ok(d) => (d, None),
            Err(e) => (Vec::new(), Some(format!("{e:#}"))),
        };
        let answers = Answers::default();
        Self {
            should_quit: false,
            screen: Screen::Disk,
            backend,
            disks,
            disk_sel: 0,
            disk_list_error,
            hostname_input: Input::new(answers.hostname.clone()),
            age_input: Input::new(answers.age_key.clone()),
            mesh_age_input: Input::new(answers.mesh_age_key.clone()),
            ipv4_input: Input::default(),
            erase_input: Input::default(),
            pass_first: Input::default(),
            pass_repeat: Input::default(),
            pass_phase: PassPhase::First,
            answers,
            error: None,
            notice: None,
            validation: None,
            dry_run: false,
            env_checks: None,
            env_error: None,
            env_rx: None,
            steps: Vec::new(),
            phase_weights: PlanPhases::default(),
            install_log: Vec::new(),
            activities: Vec::new(),
            install_rx: None,
            install_ok: None,
            install_started: None,
            spinner_frame: 0,
            log_scroll: 0,
        }
    }

    /// 重新读取候选磁盘（U 盘热插拔或后端初次失败后可重试）。
    fn reload_disks(&mut self) {
        match backend::list_disks(&self.backend) {
            Ok(d) => {
                self.disks = d;
                self.disk_list_error = None;
                if self.disks.is_empty() {
                    self.disk_sel = 0;
                } else {
                    self.disk_sel = self.disk_sel.min(self.disks.len() - 1);
                }
            }
            Err(e) => {
                self.disks.clear();
                self.disk_sel = 0;
                self.disk_list_error = Some(format!("{e:#}"));
            }
        }
    }

    /// Visible screens given the current answers (conditional steps included).
    fn visible_screens(&self) -> Vec<Screen> {
        use Screen::*;
        let mut v = vec![
            Disk,
            Encrypt,
            Profile,
            Virtualisation,
            Hostname,
            Mesh,
            AgeKey,
        ];
        if self.answers.mesh {
            v.push(MeshAgeKey);
            v.push(MeshIpv4);
        }
        if self.answers.encrypt {
            v.push(LuksPass);
        }
        v.push(WzyPass);
        v.push(RootPass);
        v.push(Summary);
        v
    }

    /// Position of the current screen among visible ones (1-based for display).
    pub fn step_number(&self) -> (usize, usize) {
        let v = self.visible_screens();
        let idx = v.iter().position(|&s| s == self.screen).unwrap_or(0);
        (idx + 1, v.len())
    }

    fn goto_next(&mut self) {
        let v = self.visible_screens();
        if let Some(idx) = v.iter().position(|&s| s == self.screen)
            && idx + 1 < v.len()
        {
            self.enter_screen(v[idx + 1]);
        }
    }

    fn go_back(&mut self) {
        let v = self.visible_screens();
        if let Some(idx) = v.iter().position(|&s| s == self.screen) {
            if idx == 0 {
                self.should_quit = true;
            } else {
                self.enter_screen(v[idx - 1]);
            }
        }
    }

    /// Enter a screen, (re)initializing its input state from the answers.
    fn enter_screen(&mut self, s: Screen) {
        self.screen = s;
        self.error = None;
        match s {
            Screen::Hostname => self.hostname_input = Input::new(self.answers.hostname.clone()),
            Screen::AgeKey => self.age_input = Input::new(self.answers.age_key.clone()),
            Screen::MeshAgeKey => {
                self.mesh_age_input = Input::new(self.answers.mesh_age_key.clone())
            }
            Screen::MeshIpv4 => {
                if self.answers.mesh_ipv4.is_empty() {
                    self.answers.mesh_ipv4 = mesh::default_ipv4(&self.answers.hostname);
                }
                self.ipv4_input = Input::new(self.answers.mesh_ipv4.clone());
            }
            Screen::LuksPass | Screen::WzyPass | Screen::RootPass => {
                self.pass_first.reset();
                self.pass_repeat.reset();
                self.pass_phase = PassPhase::First;
            }
            Screen::Summary => {
                self.erase_input.reset();
                self.refresh_checks();
            }
            _ => {}
        }
    }

    /// (Re)run authoritative validation + spawn the background preflight
    /// worker. Used on entering Summary and on the `r` re-check key.
    fn refresh_checks(&mut self) {
        self.validation = match backend::validate(&self.backend, &self.build_config()) {
            Ok(r) => Some(r),
            Err(e) => {
                self.error = Some(format!("validate failed: {e:#}"));
                None
            }
        };
        self.env_checks = None;
        self.env_error = None;
        let backend = self.backend.clone();
        let profile = if self.answers.desktop {
            "desktop"
        } else {
            "headless"
        };
        let (tx, rx) = mpsc::channel();
        self.env_rx = Some(rx);
        thread::spawn(move || {
            let result = backend::preflight(&backend, profile).map_err(|e| format!("{e:#}"));
            let _ = tx.send(result);
        });
    }

    /// Drain the env-check worker result (non-blocking), like install msgs.
    pub fn drain_env(&mut self) {
        let Some(rx) = &self.env_rx else { return };
        match rx.try_recv() {
            Ok(Ok(checks)) => {
                self.env_checks = Some(checks);
                self.env_rx = None;
            }
            Ok(Err(e)) => {
                self.env_error = Some(e);
                self.env_rx = None;
            }
            Err(TryRecvError::Empty) => {}
            Err(TryRecvError::Disconnected) => {
                self.env_error = Some("environment check worker stopped unexpectedly".into());
                self.env_rx = None;
            }
        }
    }

    /// Why the install must not start yet (None = environment is ready).
    /// Fatal preflight failures and a failed/missing preflight block; the
    /// memory warning (fatal=false) does not.
    pub fn env_block_reason(&self) -> Option<String> {
        if self.env_rx.is_some() {
            return Some("environment checks still running — wait a moment".into());
        }
        if let Some(e) = &self.env_error {
            return Some(format!("environment check failed: {e}"));
        }
        match &self.env_checks {
            Some(checks) => checks
                .iter()
                .find(|c| c.fatal && !c.ok)
                .map(|c| format!("environment not ready: {} ({})", c.label, c.detail)),
            None => Some("environment checks unavailable — press r to retry".into()),
        }
    }

    /// Advance time-based animation once per main-loop iteration, even when
    /// no key events arrive. Elapsed times are derived from Instants at render.
    pub fn tick(&mut self) {
        self.spinner_frame = self.spinner_frame.wrapping_add(1);
    }

    /// Current breadcrumb stage (None on Installing/Done).
    pub fn stage(&self) -> Option<Stage> {
        stage_of(self.screen)
    }

    /// Elapsed install time for the panel title.
    pub fn install_elapsed(&self) -> Option<Duration> {
        self.install_started.map(|t| t.elapsed())
    }

    /// Label of the failed step, for the red failure banner.
    pub fn failed_step(&self) -> Option<&str> {
        self.steps
            .iter()
            .find(|s| s.status == StepStatus::Failed)
            .map(|s| s.label.as_str())
    }

    /// v1.3: overall install progress for the gauge — weight-resolved steps
    /// (Done|Skipped) plus the weighted fraction of the Running step, over
    /// the total weight. A finished step counts as resolved, so its fraction
    /// is no longer added. Clamped to 0..=1; 0 when no steps.
    pub fn overall_ratio(&self) -> f64 {
        let weights = self.phase_weights;
        let total_w: f64 = self.steps.iter().map(|s| s.weight).sum();
        if total_w <= 0.0 {
            return 0.0;
        }
        let acc: f64 = self
            .steps
            .iter()
            .map(|s| match s.status {
                StepStatus::Done | StepStatus::Skipped => s.weight,
                StepStatus::Running => s.weight * s.fraction(&weights),
                _ => 0.0,
            })
            .sum();
        (acc / total_w).clamp(0.0, 1.0)
    }

    /// v1.3: batches of the Running step for the gauge label — every phase
    /// with data (fetch/build/copy interleave in real installs), in phase
    /// order; legacy phase-less events report "batch". Empty when no step
    /// runs or no phase has data yet.
    pub fn active_batches(&self) -> Vec<(&'static str, u64, u64)> {
        let Some(s) = self.steps.iter().find(|s| s.status == StepStatus::Running) else {
            return Vec::new();
        };
        if let Some(p) = &s.phases {
            let mut v = Vec::new();
            for (ph, (d, t)) in [("fetch", p.fetch), ("build", p.build)] {
                if d > 0 || t > 0 {
                    v.push((ph, d, t));
                }
            }
            return v;
        }
        s.progress
            .filter(|&(_, total)| total > 0)
            .map(|(done, total)| vec![("batch", done, total)])
            .unwrap_or_default()
    }

    /// Gauge label suffix: unfinished batches side by side
    /// (` · fetch 400/565 · build 51/329`). Completed phases drop out to keep
    /// the label narrow on small terminals; an indeterminate total (copies
    /// arriving before the fetch header) shows `?`.
    pub fn batch_suffix(&self) -> String {
        let mut out = String::new();
        for (ph, d, t) in self.active_batches() {
            if t > 0 && d >= t {
                continue;
            }
            if t > 0 {
                out.push_str(&format!(" · {ph} {d}/{t}"));
            } else {
                out.push_str(&format!(" · {ph} {d}/?"));
            }
        }
        out
    }

    pub fn build_config(&self) -> InstallConfig {
        let a = &self.answers;
        InstallConfig {
            disk: a.disk.clone(),
            encrypt: a.encrypt,
            hostname: a.hostname.clone(),
            profile: if a.desktop {
                "desktop".into()
            } else {
                "headless".into()
            },
            virtualisation: a.virtualisation,
            mesh: a.mesh,
            mesh_ipv4: if a.mesh {
                Some(a.mesh_ipv4.clone())
            } else {
                None
            },
            age_key: if a.age_key.is_empty() {
                None
            } else {
                Some(a.age_key.clone())
            },
            mesh_age_key: if a.mesh {
                Some(a.mesh_age_key.clone())
            } else {
                None
            },
            confirm: "ERASE".into(),
        }
    }

    /// Canonical install step checklist (mirrors backend run_install phases).
    /// Dry-run keeps only the five evaluate-only steps (protocol v1.1).
    fn init_steps(&self) -> Vec<StepView> {
        let mut ids: Vec<(&str, &str)> = vec![
            ("preflight", "Preflight checks"),
            ("validate", "Validate answers"),
            ("prepare", "Prepare configuration"),
            ("facter", "Detect hardware"),
            ("eval", "Pre-wipe evaluation"),
            ("disko", "Partition & format"),
            ("target", "Copy config to target"),
        ];
        if self.answers.mesh {
            ids.push(("agekey", "Copy age keys"));
        } else {
            ids.push(("agekey", "Copy age key"));
        }
        ids.push(("install", "Install system"));
        ids.push(("passwords", "Set user passwords"));
        ids.push(("export", "Export config repo"));
        ids.push(("cleanup", "Unmount & finish"));
        if self.dry_run {
            ids.truncate(5);
        }
        ids.into_iter()
            .map(|(id, label)| StepView {
                id: id.into(),
                label: label.into(),
                status: StepStatus::Pending,
                started_at: None,
                took: None,
                progress: None,
                phases: None,
                frac_floor: 0.0,
                weight: step_weight(id),
            })
            .collect()
    }

    /// Drain pending install messages from the worker thread (non-blocking).
    pub fn drain_install(&mut self) {
        let msgs: Vec<InstallMsg> = match &self.install_rx {
            Some(rx) => {
                let mut v = Vec::new();
                while let Ok(m) = rx.try_recv() {
                    v.push(m);
                }
                v
            }
            None => return,
        };
        for m in msgs {
            self.apply_install_msg(m);
        }
    }

    fn apply_install_msg(&mut self, msg: InstallMsg) {
        match msg {
            InstallMsg::Event(ProgressEvent::Step { id, label, state }) => {
                let status = match state.as_str() {
                    "start" => StepStatus::Running,
                    "done" => StepStatus::Done,
                    "skip" => StepStatus::Skipped,
                    "fail" => StepStatus::Failed,
                    _ => StepStatus::Pending,
                };
                if let Some(step) = self.steps.iter_mut().find(|s| s.id == id) {
                    step.status = status;
                    if !label.is_empty() {
                        step.label = label;
                    }
                    match status {
                        StepStatus::Running => {
                            step.started_at = Some(Instant::now());
                            step.took = None;
                            step.progress = None;
                            step.phases = None;
                            step.frac_floor = 0.0;
                        }
                        StepStatus::Done | StepStatus::Skipped | StepStatus::Failed => {
                            step.took = step.started_at.map(|t| t.elapsed());
                        }
                        StepStatus::Pending => {}
                    }
                }
            }
            InstallMsg::Event(ProgressEvent::Log { line }) => {
                self.install_log.push(line);
                if self.install_log.len() > 500 {
                    self.install_log.remove(0);
                }
            }
            InstallMsg::Event(ProgressEvent::Progress {
                id,
                done,
                total,
                phase,
            }) => {
                let weights = self.phase_weights;
                if let Some(step) = self.steps.iter_mut().find(|s| s.id == id) {
                    match phase.as_deref() {
                        Some(ph @ ("fetch" | "build")) => {
                            let p = step.phases.get_or_insert_with(Phases::default);
                            match ph {
                                "fetch" => p.fetch = (done, total),
                                _ => p.build = (done, total),
                            }
                        }
                        _ => step.progress = Some((done, total)),
                    }
                    step.frac_floor = step.frac_floor.max(step.raw_fraction(&weights));
                }
            }
            InstallMsg::Event(ProgressEvent::Activity {
                id,
                kind,
                name,
                state,
                done,
                total,
            }) => match state.as_str() {
                "start" => {
                    self.activities.push(Activity {
                        id,
                        kind,
                        name,
                        started: Instant::now(),
                        done,
                        total,
                    });
                    // Safety cap (parallel jobs are bounded, but be safe).
                    if self.activities.len() > 64 {
                        self.activities.remove(0);
                    }
                }
                "progress" => {
                    if let Some(a) = self.activities.iter_mut().find(|a| a.id == id) {
                        // A build row can turn into a download row mid-life
                        // (curl-builder FODs: meter lines arrive as build log).
                        if !kind.is_empty() {
                            a.kind = kind;
                        }
                        if !name.is_empty() {
                            a.name = name;
                        }
                        a.done = done;
                        a.total = total;
                    }
                }
                "stop" => self.activities.retain(|a| a.id != id),
                _ => {}
            },
            InstallMsg::Event(ProgressEvent::Done { ok, msg }) => {
                if !ok && !msg.is_empty() {
                    self.install_log.push(format!("ERROR: {msg}"));
                }
            }
            InstallMsg::Finished(ok) => {
                if !ok {
                    for s in &mut self.steps {
                        if s.status == StepStatus::Running {
                            s.status = StepStatus::Failed;
                        }
                    }
                }
                self.install_rx = None;
                self.install_ok = Some(ok);
                self.activities.clear();
                // On failure stay on the progress panel so the failed step
                // and the log remain visible; only success goes to Done.
                if ok {
                    self.screen = Screen::Done;
                }
            }
            InstallMsg::Error(e) => {
                self.install_log.push(format!("ERROR: {e}"));
                self.install_rx = None;
                self.install_ok = Some(false);
            }
        }
    }

    pub fn handle_event(&mut self, event: Event) -> Result<()> {
        let Event::Key(key) = event else {
            return Ok(());
        };
        if key.kind != KeyEventKind::Press {
            return Ok(());
        }
        // Ctrl-Q quits, except during an active install (quitting mid-wipe is
        // unsafe; the backend child must finish). A finished-but-failed
        // install keeps the panel up for review and may be quit.
        // Ctrl-C is deliberately unbound: it reads as "interrupt", not "quit".
        if key.code == KeyCode::Char('q') && key.modifiers.contains(KeyModifiers::CONTROL) {
            if self.screen != Screen::Installing || self.install_rx.is_none() {
                self.should_quit = true;
            }
            return Ok(());
        }
        self.error = None;
        self.notice = None;
        match self.screen {
            Screen::Disk => self.on_disk(key.code),
            Screen::Encrypt => self.on_toggle(key.code, ToggleTarget::Encrypt),
            Screen::Profile => self.on_toggle(key.code, ToggleTarget::Profile),
            Screen::Virtualisation => self.on_toggle(key.code, ToggleTarget::Virtualisation),
            Screen::Mesh => self.on_toggle(key.code, ToggleTarget::Mesh),
            Screen::Hostname | Screen::AgeKey | Screen::MeshAgeKey | Screen::MeshIpv4 => {
                self.on_text(key)
            }
            Screen::LuksPass | Screen::WzyPass | Screen::RootPass => self.on_password(key),
            Screen::Summary => self.on_summary(key),
            Screen::Installing => {
                // Ignore keys while the backend runs; once finished (failed),
                // allow scrolling the log and quitting after review.
                if self.install_rx.is_none() {
                    match key.code {
                        KeyCode::Esc | KeyCode::Char('q') => self.should_quit = true,
                        KeyCode::Up | KeyCode::Char('k') => {
                            self.log_scroll = (self.log_scroll + 1).min(self.install_log.len());
                        }
                        KeyCode::Down | KeyCode::Char('j') => {
                            self.log_scroll = self.log_scroll.saturating_sub(1);
                        }
                        _ => {}
                    }
                }
            }
            Screen::Done => self.on_done(key.code),
        }
        Ok(())
    }

    fn on_disk(&mut self, code: KeyCode) {
        match code {
            KeyCode::Up | KeyCode::Char('k') => {
                self.disk_sel = self.disk_sel.saturating_sub(1);
            }
            KeyCode::Down | KeyCode::Char('j') => {
                if !self.disks.is_empty() {
                    self.disk_sel = (self.disk_sel + 1).min(self.disks.len() - 1);
                }
            }
            KeyCode::Enter => {
                if self.disks.is_empty() {
                    self.error = Some("no usable target disk".into());
                    return;
                }
                self.answers.disk = self.disks[self.disk_sel].path.clone();
                // Authoritative disk check right after selection (like the gum flow).
                match backend::validate(&self.backend, &self.build_config()) {
                    Ok(r) => {
                        if let Some(e) = r.errors.iter().find(|e| e.field == "disk") {
                            self.error = Some(e.msg.clone());
                        } else {
                            self.goto_next();
                        }
                    }
                    Err(e) => self.error = Some(format!("validate failed: {e:#}")),
                }
            }
            // 'r' 重新扫描磁盘（热插拔 / 首次 list-disks 失败后重试）。
            KeyCode::Char('r') => self.reload_disks(),
            // Esc means "back"; the first screen has nowhere to go back to.
            // Quitting is the global Ctrl-Q, so Esc is a no-op here.
            KeyCode::Esc => {}
            _ => {}
        }
    }

    fn on_toggle(&mut self, code: KeyCode, target: ToggleTarget) {
        let val = match target {
            ToggleTarget::Encrypt => &mut self.answers.encrypt,
            ToggleTarget::Profile => &mut self.answers.desktop,
            ToggleTarget::Virtualisation => &mut self.answers.virtualisation,
            ToggleTarget::Mesh => &mut self.answers.mesh,
        };
        match code {
            KeyCode::Left | KeyCode::Right | KeyCode::Char(' ') => *val = !*val,
            KeyCode::Char('y') => *val = true,
            KeyCode::Char('n') => *val = false,
            KeyCode::Enter => self.goto_next(),
            KeyCode::Esc => self.go_back(),
            _ => {}
        }
    }

    fn on_text(&mut self, key: KeyEvent) {
        // Dispatch by screen to the right input field.
        let screen = self.screen;
        match key.code {
            KeyCode::Enter => self.advance_text(screen),
            KeyCode::Esc => self.go_back(),
            _ => {
                if let Some(req) = to_input_request(&Event::Key(key)) {
                    match screen {
                        Screen::Hostname => self.hostname_input.handle(req),
                        Screen::AgeKey => self.age_input.handle(req),
                        Screen::MeshAgeKey => self.mesh_age_input.handle(req),
                        Screen::MeshIpv4 => self.ipv4_input.handle(req),
                        _ => None,
                    };
                }
            }
        }
    }

    fn advance_text(&mut self, screen: Screen) {
        match screen {
            Screen::Hostname => {
                let v = self.hostname_input.value().to_string();
                if !hostname_valid(&v) {
                    self.error = Some(
                        "invalid hostname (start with a letter; letters, digits, hyphen)".into(),
                    );
                    return;
                }
                // hostname 变了且 mesh IPv4 还是自动默认值时，跟随新 hostname 重算；
                // 用户手动改过的地址保留不动。
                let old_default = mesh::default_ipv4(&self.answers.hostname);
                let new_default = mesh::default_ipv4(&v);
                if self.answers.mesh_ipv4.is_empty() || self.answers.mesh_ipv4 == old_default {
                    self.answers.mesh_ipv4 = new_default;
                }
                self.answers.hostname = v;
                self.goto_next();
            }
            Screen::AgeKey => {
                let v = self.age_input.value().to_string();
                if v.is_empty() {
                    self.error = Some("age key path must not be empty".into());
                    return;
                }
                self.answers.age_key = v;
                self.goto_next();
            }
            Screen::MeshAgeKey => {
                let v = self.mesh_age_input.value().to_string();
                if v.is_empty() {
                    self.error = Some("mesh age key path must not be empty".into());
                    return;
                }
                self.answers.mesh_age_key = v;
                self.goto_next();
            }
            Screen::MeshIpv4 => {
                let v = self.ipv4_input.value().to_string();
                if !cidr_shape_valid(&v) {
                    self.error = Some("invalid IPv4 CIDR (e.g. 10.0.0.2/24)".into());
                    return;
                }
                self.answers.mesh_ipv4 = v;
                self.goto_next();
            }
            _ => {}
        }
    }

    fn on_password(&mut self, key: KeyEvent) {
        match key.code {
            KeyCode::Enter => self.advance_password(),
            KeyCode::Esc => {
                if self.pass_phase == PassPhase::Repeat {
                    self.pass_phase = PassPhase::First;
                    self.pass_first.reset();
                    self.pass_repeat.reset();
                } else {
                    self.go_back();
                }
            }
            _ => {
                if let Some(req) = to_input_request(&Event::Key(key)) {
                    if self.pass_phase == PassPhase::First {
                        self.pass_first.handle(req);
                    } else {
                        self.pass_repeat.handle(req);
                    }
                }
            }
        }
    }

    fn advance_password(&mut self) {
        let first = self.pass_first.value().to_string();
        match self.pass_phase {
            PassPhase::First => {
                if first.is_empty() {
                    self.error = Some("password must not be empty".into());
                    return;
                }
                self.pass_phase = PassPhase::Repeat;
                self.pass_repeat.reset();
            }
            PassPhase::Repeat => {
                if self.pass_repeat.value() != first {
                    self.error = Some("passwords do not match, try again".into());
                    self.pass_phase = PassPhase::First;
                    self.pass_first.reset();
                    self.pass_repeat.reset();
                    return;
                }
                let secret = Zeroizing::new(first);
                match self.screen {
                    Screen::LuksPass => self.answers.luks_pass = secret,
                    Screen::WzyPass => self.answers.wzy_pass = secret,
                    Screen::RootPass => self.answers.root_pass = secret,
                    _ => {}
                }
                self.goto_next();
            }
        }
    }

    /// Export the wizard answers as an unattended `--config` JSON file
    /// (same shape as installer/example-config.json). Passwords are never
    /// part of the config — a re-run prompts for them (TTY or INSTALLER_*
    /// env). Overwrites any previous export for the same hostname.
    fn export_answers_to(&self, dir: &Path) -> Result<PathBuf> {
        let config = self.build_config();
        // The hostname may still be invalid mid-wizard; only use it in the
        // file name when it is filename-safe.
        let name = if !config.hostname.is_empty()
            && config
                .hostname
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '-')
        {
            config.hostname.clone()
        } else {
            "draft".into()
        };
        let path = dir.join(format!("loom-answers-{name}.json"));
        let mut json = serde_json::to_string_pretty(&config)?;
        json.push('\n');
        std::fs::write(&path, json)?;
        Ok(path)
    }

    fn on_summary(&mut self, key: KeyEvent) {
        match key.code {
            // Hotkeys only while the confirm input is empty, so disk basenames
            // containing 'd'/'r' (e.g. "vda") can still be typed as confirm.
            KeyCode::Char('d') if self.erase_input.value().is_empty() => {
                self.dry_run = !self.dry_run;
            }
            KeyCode::Char('r') if self.erase_input.value().is_empty() => {
                self.refresh_checks();
            }
            KeyCode::Char('e') if self.erase_input.value().is_empty() => {
                match self.export_answers_to(Path::new(".")) {
                    Ok(path) => {
                        self.notice = Some(format!(
                            "answers exported to {} (no passwords; re-run: loom --config {})",
                            path.display(),
                            path.display()
                        ));
                    }
                    Err(e) => self.error = Some(format!("export failed: {e:#}")),
                }
            }
            KeyCode::Enter => {
                if !self.dry_run {
                    let ans = self.erase_input.value();
                    let base = self
                        .answers
                        .disk
                        .rsplit('/')
                        .next()
                        .unwrap_or("")
                        .to_string();
                    if ans != "ERASE" && ans != base {
                        self.error = Some("type ERASE (or the disk name) to confirm".into());
                        return;
                    }
                }
                if !self.validation.as_ref().map(|r| r.ok).unwrap_or(false) {
                    self.error = Some("fix the validation errors first (Esc to go back)".into());
                    return;
                }
                // Fatal env failures block both real installs and dry runs.
                if let Some(reason) = self.env_block_reason() {
                    self.error = Some(reason);
                    return;
                }
                let config = self.build_config();
                // Protocol v1.4: the backend owns the step plan (order, labels,
                // weights, phase blend). Older backends have no `plan`
                // subcommand; fall back to the built-in checklist.
                let plan = backend::plan(&self.backend, &config, self.dry_run);
                if let Ok(p) = &plan
                    && let Err(e) = p.check_protocol()
                {
                    self.error = Some(format!("{e:#}"));
                    return;
                }
                let passwords = Passwords {
                    luks: self.answers.luks_pass.clone(),
                    wzy: self.answers.wzy_pass.clone(),
                    root: self.answers.root_pass.clone(),
                };
                self.steps = match plan {
                    Ok(p) if !p.steps.is_empty() => {
                        self.phase_weights = p.phases.unwrap_or_default();
                        steps_from_plan(&p)
                    }
                    _ => self.init_steps(),
                };
                self.install_log.clear();
                self.activities.clear();
                self.log_scroll = 0;
                self.spinner_frame = 0;
                match backend::spawn_install_progress(
                    &self.backend,
                    &config,
                    &passwords,
                    self.dry_run,
                ) {
                    Ok(rx) => {
                        self.install_rx = Some(rx);
                        self.install_started = Some(Instant::now());
                        self.screen = Screen::Installing;
                    }
                    Err(e) => self.error = Some(format!("failed to start install: {e:#}")),
                }
            }
            KeyCode::Esc => self.go_back(),
            _ => {
                if let Some(req) = to_input_request(&Event::Key(key)) {
                    self.erase_input.handle(req);
                }
            }
        }
    }

    fn on_done(&mut self, code: KeyCode) {
        match code {
            KeyCode::Enter => {
                // Dry-run success never reboots: nothing was installed.
                if self.install_ok == Some(true) && !self.dry_run {
                    // Reboot into the new system (best effort; needs root).
                    let _ = std::process::Command::new("reboot").status();
                }
                self.should_quit = true;
            }
            KeyCode::Esc | KeyCode::Char('q') => self.should_quit = true,
            _ => {}
        }
    }
}

enum ToggleTarget {
    Encrypt,
    Profile,
    Virtualisation,
    Mesh,
}

/// Same rule as the backend `hostname_valid` (flake attribute name).
fn hostname_valid(s: &str) -> bool {
    let b = s.as_bytes();
    if b.is_empty() || b.len() > 63 || !b[0].is_ascii_alphabetic() {
        return false;
    }
    if !b.last().unwrap().is_ascii_alphanumeric() {
        return false;
    }
    b.iter().all(|&c| c.is_ascii_alphanumeric() || c == b'-')
}

/// Lightweight CIDR shape check; the backend does the authoritative host-bit check.
fn cidr_shape_valid(s: &str) -> bool {
    let Some((ip, prefix)) = s.split_once('/') else {
        return false;
    };
    let Ok(prefix) = prefix.parse::<u32>() else {
        return false;
    };
    if prefix > 32 {
        return false;
    }
    let octets: Vec<&str> = ip.split('.').collect();
    if octets.len() != 4 {
        return false;
    }
    octets.iter().all(|o| {
        !o.is_empty() && o.len() <= 3 && o.bytes().all(|c| c.is_ascii_digit()) && {
            let Ok(n) = o.parse::<u32>() else {
                return false;
            };
            n <= 255
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hostname_rules() {
        assert!(hostname_valid("t14"));
        assert!(hostname_valid("a"));
        assert!(hostname_valid("new-node-2"));
        assert!(!hostname_valid("1bad"));
        assert!(!hostname_valid(""));
        assert!(!hostname_valid("bad-"));
        assert!(!hostname_valid("has space"));
    }

    #[test]
    fn cidr_shape() {
        assert!(cidr_shape_valid("10.0.0.2/24"));
        assert!(cidr_shape_valid("0.0.0.0/0"));
        assert!(!cidr_shape_valid("10.0.0.2"));
        assert!(!cidr_shape_valid("10.0.0.256/24"));
        assert!(!cidr_shape_valid("10.0.0.2/33"));
    }

    #[test]
    fn password_strength_scoring() {
        assert_eq!(password_strength(""), Strength::Weak);
        assert_eq!(password_strength("testpw"), Strength::Weak);
        assert_eq!(password_strength("testpw1"), Strength::Weak); // 7 chars + digit
        assert_eq!(password_strength("testpw12"), Strength::Fair); // len>=8 + digit
        assert_eq!(password_strength("Test1234"), Strength::Fair); // + mixed case
        assert_eq!(password_strength("abcdefghijklmnop"), Strength::Fair); // len>=12 only
        assert_eq!(password_strength("Str0ng!Passw0rd"), Strength::Strong); // all five
        assert_eq!(password_strength("Correct-Horse-9"), Strength::Strong);
    }

    #[test]
    fn repeat_match_is_prefix() {
        assert!(repeat_matches("hunter2", ""));
        assert!(repeat_matches("hunter2", "hunt"));
        assert!(repeat_matches("hunter2", "hunter2"));
        assert!(!repeat_matches("hunter2", "hunter3"));
        assert!(!repeat_matches("hunter2", "hunter22"));
    }

    #[test]
    fn stage_mapping() {
        assert_eq!(stage_of(Screen::Disk), Some(Stage::Disk));
        assert_eq!(stage_of(Screen::Encrypt), Some(Stage::Options));
        assert_eq!(stage_of(Screen::Profile), Some(Stage::Options));
        assert_eq!(stage_of(Screen::Virtualisation), Some(Stage::Options));
        assert_eq!(stage_of(Screen::Mesh), Some(Stage::Options));
        assert_eq!(stage_of(Screen::Hostname), Some(Stage::Identity));
        assert_eq!(stage_of(Screen::AgeKey), Some(Stage::Identity));
        assert_eq!(stage_of(Screen::MeshAgeKey), Some(Stage::Identity));
        assert_eq!(stage_of(Screen::MeshIpv4), Some(Stage::Identity));
        assert_eq!(stage_of(Screen::LuksPass), Some(Stage::Security));
        assert_eq!(stage_of(Screen::WzyPass), Some(Stage::Security));
        assert_eq!(stage_of(Screen::RootPass), Some(Stage::Security));
        assert_eq!(stage_of(Screen::Summary), Some(Stage::Review));
        assert_eq!(stage_of(Screen::Installing), None);
        assert_eq!(stage_of(Screen::Done), None);
        assert_eq!(Stage::Review.index(), 4);
    }

    #[test]
    fn dry_run_step_list_is_five() {
        // Nonexistent backend: App::new degrades to a disk-list error, which
        // is fine for exercising the pure step-list logic.
        let mut app = App::new(PathBuf::from("/nonexistent-loom-backend"));
        app.dry_run = true;
        let steps = app.init_steps();
        let ids: Vec<&str> = steps.iter().map(|s| s.id.as_str()).collect();
        assert_eq!(ids, ["preflight", "validate", "prepare", "facter", "eval"]);
        app.dry_run = false;
        assert_eq!(app.init_steps().len(), 12);
        app.answers.mesh = true;
        assert_eq!(app.init_steps().len(), 12);
    }

    // --- M3.1: continuous gauge math -------------------------------------

    /// App with the canonical 12-step checklist, no backend needed.
    fn gauge_app() -> App {
        let mut app = App::new(PathBuf::from("/nonexistent-loom-backend"));
        app.steps = app.init_steps();
        app
    }

    fn step_msg(id: &str, state: &str) -> InstallMsg {
        InstallMsg::Event(ProgressEvent::Step {
            id: id.into(),
            label: String::new(),
            state: state.into(),
        })
    }

    fn progress_msg(id: &str, done: u64, total: u64) -> InstallMsg {
        InstallMsg::Event(ProgressEvent::Progress {
            id: id.into(),
            done,
            total,
            phase: None,
        })
    }

    fn phased_msg(id: &str, phase: &str, done: u64, total: u64) -> InstallMsg {
        InstallMsg::Event(ProgressEvent::Progress {
            id: id.into(),
            done,
            total,
            phase: Some(phase.into()),
        })
    }

    // Weights (agekey always): 1+1+2+4+10+6+1+1+66+1+4+3 = 100.
    const W100: f64 = 100.0;

    fn assert_ratio(app: &App, expected: f64) {
        let r = app.overall_ratio();
        assert!(
            (r - expected).abs() < 1e-9,
            "ratio {r} != expected {expected}"
        );
    }

    #[test]
    fn gauge_math_at_boundaries_and_mid_step() {
        let mut app = gauge_app();
        assert_ratio(&app, 0.0);
        let ids: Vec<String> = app.steps.iter().map(|s| s.id.clone()).collect();
        // Resolve the first 6 steps -> weight 24/100.
        for id in ids.iter().take(6) {
            app.apply_install_msg(step_msg(id, "start"));
            app.apply_install_msg(step_msg(id, "done"));
        }
        assert_ratio(&app, 24.0 / W100);
        // target (weight 1) running, legacy batch 3/10.
        app.apply_install_msg(step_msg(&ids[6], "start"));
        assert_ratio(&app, 24.0 / W100); // no progress yet
        app.apply_install_msg(progress_msg(&ids[6], 3, 10));
        assert_ratio(&app, 24.3 / W100);
        assert_eq!(app.active_batches(), vec![("batch", 3, 10)]);
        // Finishing counts it as resolved; the fraction is not added.
        app.apply_install_msg(step_msg(&ids[6], "done"));
        assert_ratio(&app, 25.0 / W100);
        assert!(app.active_batches().is_empty());
        // Skipped counts as resolved too (install weight 66).
        app.apply_install_msg(step_msg(&ids[8], "skip"));
        assert_ratio(&app, 91.0 / W100);
    }

    #[test]
    fn gauge_math_indeterminate_and_clamped() {
        let mut app = gauge_app();
        let ids: Vec<String> = app.steps.iter().map(|s| s.id.clone()).collect();
        for id in ids.iter().take(8) {
            app.apply_install_msg(step_msg(id, "done"));
        }
        app.apply_install_msg(step_msg(&ids[8], "start")); // install
        // total=0 -> indeterminate, fraction 0.
        app.apply_install_msg(progress_msg(&ids[8], 5, 0));
        assert_ratio(&app, 26.0 / W100);
        assert!(app.active_batches().is_empty());
        // done > total clamps to 1 (never overshoot the step).
        app.apply_install_msg(progress_msg(&ids[8], 12, 8));
        assert_ratio(&app, 92.0 / W100);
        // Unknown step ids are ignored.
        app.apply_install_msg(progress_msg("no-such-step", 1, 2));
        assert_ratio(&app, 92.0 / W100);
        // Restarting a step clears stale batch progress.
        app.apply_install_msg(step_msg(&ids[8], "start"));
        assert_ratio(&app, 26.0 / W100);
    }

    #[test]
    fn gauge_math_monotonic_within_batch() {
        let mut app = gauge_app();
        let ids: Vec<String> = app.steps.iter().map(|s| s.id.clone()).collect();
        for id in ids.iter().take(8) {
            app.apply_install_msg(step_msg(id, "done"));
        }
        app.apply_install_msg(step_msg(&ids[8], "start")); // install
        let mut prev = app.overall_ratio();
        for done in 1..=8 {
            app.apply_install_msg(progress_msg(&ids[8], done, 8));
            let r = app.overall_ratio();
            assert!(r >= prev, "ratio went backwards: {r} < {prev}");
            prev = r;
        }
        // Full batch == the install-resolved boundary, no double counting.
        assert_ratio(&app, 92.0 / W100);
        app.apply_install_msg(step_msg(&ids[8], "done"));
        assert_ratio(&app, 92.0 / W100);
    }

    #[test]
    fn gauge_phases_build_moves_the_bar() {
        let mut app = gauge_app();
        let ids: Vec<String> = app.steps.iter().map(|s| s.id.clone()).collect();
        for id in ids.iter().take(8) {
            app.apply_install_msg(step_msg(id, "done"));
        }
        app.apply_install_msg(step_msg(&ids[8], "start"));
        // fetch ramp with build header already seen: both batches show.
        app.apply_install_msg(phased_msg(&ids[8], "build", 0, 4));
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 4, 8));
        assert_ratio(&app, (26.0 + 66.0 * 0.45 * 0.5) / W100);
        assert_eq!(app.batch_suffix(), " · fetch 4/8 · build 0/4");
        // fetch 8/8 -> 45% of install weight; completed fetch drops out.
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 8, 8));
        assert_ratio(&app, (26.0 + 66.0 * 0.45) / W100);
        assert_eq!(app.active_batches(), vec![("fetch", 8, 8), ("build", 0, 4)]);
        // build 1/4 -> the bar moves during the build (the old 73% stall).
        app.apply_install_msg(phased_msg(&ids[8], "build", 1, 4));
        let r = app.overall_ratio();
        assert!(r > (26.0 + 66.0 * 0.45) / W100);
        assert_ratio(&app, (26.0 + 66.0 * (0.45 + 0.55 * 0.25)) / W100);
        assert_eq!(app.batch_suffix(), " · build 1/4");
        // build complete -> install fully resolved; no suffix left.
        app.apply_install_msg(phased_msg(&ids[8], "build", 4, 4));
        assert_ratio(&app, 92.0 / W100);
        assert_eq!(app.batch_suffix(), "");
    }

    #[test]
    fn gauge_build_header_before_fetch_header_keeps_fetch_ramp() {
        // Real nix order: copy (local) lines, build header, THEN fetch header.
        // The fetch ramp must stay visible (floor must not lock the fallback).
        let mut app = gauge_app();
        let ids: Vec<String> = app.steps.iter().map(|s| s.id.clone()).collect();
        for id in ids.iter().take(8) {
            app.apply_install_msg(step_msg(id, "done"));
        }
        app.apply_install_msg(step_msg(&ids[8], "start"));
        app.apply_install_msg(phased_msg(&ids[8], "build", 0, 329));
        assert_ratio(&app, 26.0 / W100); // fetch weight reserved, not pre-completed
        app.apply_install_msg(phased_msg(&ids[8], "build", 100, 329));
        let mid = app.overall_ratio();
        assert_ratio(&app, (26.0 + 66.0 * 0.55 * (100.0 / 329.0)) / W100);
        // fetch header arrives: continuous at the switch, then ramp adds 45%.
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 0, 565));
        assert_ratio(&app, mid);
        assert_eq!(app.batch_suffix(), " · fetch 0/565 · build 100/329");
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 282, 565));
        assert_ratio(
            &app,
            (26.0 + 66.0 * (0.45 * (282.0 / 565.0) + 0.55 * (100.0 / 329.0))) / W100,
        );
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 565, 565));
        app.apply_install_msg(phased_msg(&ids[8], "build", 329, 329));
        assert_ratio(&app, 92.0 / W100);
        // No-fetch flow: build alone carries 55%, completion falls back to 100%.
        let mut app2 = gauge_app();
        for id in ids.iter().take(8) {
            app2.apply_install_msg(step_msg(id, "done"));
        }
        app2.apply_install_msg(step_msg(&ids[8], "start"));
        app2.apply_install_msg(phased_msg(&ids[8], "build", 2, 4));
        assert_ratio(&app2, (26.0 + 66.0 * 0.55 * 0.5) / W100);
        app2.apply_install_msg(phased_msg(&ids[8], "build", 4, 4));
        assert_ratio(&app2, 92.0 / W100);
    }

    #[test]
    fn gauge_local_copies_before_fetch_header() {
        // Local-store copies can arrive before the fetch header: fetch
        // done>0/total=0 renders `?`, then the header lands and the ramp
        // completes; build carries 55% throughout.
        let mut app = gauge_app();
        let ids: Vec<String> = app.steps.iter().map(|s| s.id.clone()).collect();
        for id in ids.iter().take(8) {
            app.apply_install_msg(step_msg(id, "done"));
        }
        app.apply_install_msg(step_msg(&ids[8], "start"));
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 3, 0));
        app.apply_install_msg(phased_msg(&ids[8], "build", 0, 4));
        assert_ratio(&app, 26.0 / W100);
        assert_eq!(app.batch_suffix(), " · fetch 3/? · build 0/4");
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 3, 5));
        assert_ratio(&app, (26.0 + 66.0 * 0.45 * (3.0 / 5.0)) / W100);
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 5, 5));
        app.apply_install_msg(phased_msg(&ids[8], "build", 4, 4));
        assert_ratio(&app, 92.0 / W100);
    }

    #[test]
    fn gauge_phases_no_build_redistributes_and_floor_holds() {
        let mut app = gauge_app();
        let ids: Vec<String> = app.steps.iter().map(|s| s.id.clone()).collect();
        for id in ids.iter().take(8) {
            app.apply_install_msg(step_msg(id, "done"));
        }
        app.apply_install_msg(step_msg(&ids[8], "start"));
        // Nothing to build: fetch ramps at 45%, then carries the whole step
        // once its batch completes.
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 4, 8));
        assert_ratio(&app, (26.0 + 66.0 * 0.45 * 0.5) / W100);
        app.apply_install_msg(phased_msg(&ids[8], "fetch", 8, 8));
        assert_ratio(&app, 92.0 / W100);
        // A second fetch batch growing the total must not move the bar back.
        let mut app2 = gauge_app();
        for id in ids.iter().take(8) {
            app2.apply_install_msg(step_msg(id, "done"));
        }
        app2.apply_install_msg(step_msg(&ids[8], "start"));
        app2.apply_install_msg(phased_msg(&ids[8], "fetch", 8, 8));
        let held = app2.overall_ratio();
        app2.apply_install_msg(phased_msg(&ids[8], "fetch", 8, 16));
        assert_ratio(&app2, held);
    }

    #[test]
    fn plan_drives_step_weights_and_phase_blend() {
        use crate::backend::PlanStep;

        let plan = Plan {
            protocol: "1.4".into(),
            dry_run: false,
            steps: vec![PlanStep {
                id: "install".into(),
                label: "Install".into(),
                weight: 10.0,
            }],
            phases: Some(PlanPhases {
                fetch: 0.5,
                build: 0.5,
            }),
        };
        plan.check_protocol().unwrap();
        let mut app = App::new(PathBuf::from("/nonexistent-loom-backend"));
        app.phase_weights = plan.phases.unwrap_or_default();
        app.steps = steps_from_plan(&plan);
        app.apply_install_msg(step_msg("install", "start"));
        app.apply_install_msg(phased_msg("install", "fetch", 1, 2));
        // step weight 10 is the only weight; fetch 1/2 at 50% phase weight.
        assert_ratio(&app, 0.25);
    }

    #[test]
    fn ctrl_q_quits_ctrl_c_unbound_esc_not_quit_on_disk() {
        let mut app = gauge_app();
        let ctrl = |c: char| Event::Key(KeyEvent::new(KeyCode::Char(c), KeyModifiers::CONTROL));
        app.handle_event(ctrl('c')).unwrap();
        assert!(
            !app.should_quit,
            "Ctrl-C must not quit (reads as interrupt)"
        );
        app.handle_event(Event::Key(KeyCode::Esc.into())).unwrap();
        assert!(!app.should_quit, "Esc on the first screen is a no-op");
        app.handle_event(ctrl('q')).unwrap();
        assert!(app.should_quit);
    }

    #[test]
    fn ctrl_q_disabled_while_install_runs() {
        let mut app = gauge_app();
        app.screen = Screen::Installing;
        let (_tx, rx) = std::sync::mpsc::channel();
        app.install_rx = Some(rx);
        let ev = Event::Key(KeyEvent::new(KeyCode::Char('q'), KeyModifiers::CONTROL));
        app.handle_event(ev).unwrap();
        assert!(!app.should_quit, "quitting mid-wipe is unsafe");
    }

    #[test]
    fn age_key_paths_default_to_usb_convention() {
        let app = App::new(PathBuf::from("/nonexistent-loom-backend"));
        assert_eq!(app.answers.age_key, DEFAULT_AGE_KEY);
        assert_eq!(app.answers.mesh_age_key, DEFAULT_MESH_AGE_KEY);
        assert_eq!(app.age_input.value(), DEFAULT_AGE_KEY);
        assert_eq!(app.mesh_age_input.value(), DEFAULT_MESH_AGE_KEY);

        // 进入对应屏幕时输入框直接带出默认路径。
        let mut app = gauge_app();
        app.enter_screen(Screen::AgeKey);
        assert_eq!(app.age_input.value(), "/tmp/usb/keys.txt");
        app.enter_screen(Screen::MeshAgeKey);
        assert_eq!(app.mesh_age_input.value(), "/tmp/usb/mesh-keys.txt");
    }

    #[test]
    fn hostname_change_recomputes_only_untouched_mesh_ipv4_default() {
        let mut app = gauge_app();
        app.screen = Screen::Hostname;
        app.answers.mesh_ipv4 = mesh::default_ipv4("wujie");
        app.hostname_input = Input::new("t14".into());
        app.advance_text(Screen::Hostname);
        assert_eq!(app.answers.hostname, "t14");
        assert_eq!(app.answers.mesh_ipv4, "10.0.0.3/24");

        // 用户手动改过的地址不跟着 hostname 覆盖。
        app.screen = Screen::Hostname;
        app.answers.mesh_ipv4 = "10.0.0.9/24".into();
        app.hostname_input = Input::new("nas".into());
        app.advance_text(Screen::Hostname);
        assert_eq!(app.answers.hostname, "nas");
        assert_eq!(app.answers.mesh_ipv4, "10.0.0.9/24");
    }

    #[test]
    fn export_answers_roundtrips_without_passwords() {
        let dir = std::env::temp_dir().join(format!("loom-export-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let mut app = gauge_app();
        app.answers.disk = "/dev/disk/by-id/nvme-TEST".into();
        app.answers.hostname = "vm".into();
        app.answers.encrypt = true;
        app.answers.mesh = true;
        app.answers.mesh_ipv4 = "10.0.0.9/24".into();
        app.answers.age_key = "/tmp/usb/keys.txt".into();
        app.answers.mesh_age_key = "/tmp/usb/mesh-keys.txt".into();
        app.answers.luks_pass = Zeroizing::new("secret-luks".into());
        app.answers.wzy_pass = Zeroizing::new("secret-wzy".into());
        app.answers.root_pass = Zeroizing::new("secret-root".into());
        let path = app.export_answers_to(&dir).unwrap();
        assert_eq!(path, dir.join("loom-answers-vm.json"));
        let text = std::fs::read_to_string(&path).unwrap();
        assert!(
            !text.contains("secret-"),
            "passwords must never be exported"
        );
        assert!(!text.to_lowercase().contains("pass"), "{text}");
        let parsed: crate::backend::InstallConfig = serde_json::from_str(&text).unwrap();
        assert_eq!(parsed, app.build_config());
        // Unsafe hostname mid-wizard falls back to a draft file name.
        app.answers.hostname = "../evil".into();
        let path = app.export_answers_to(&dir).unwrap();
        assert_eq!(path, dir.join("loom-answers-draft.json"));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn export_hotkey_only_while_confirm_input_empty() {
        let mut app = gauge_app();
        app.screen = Screen::Summary;
        // With confirm text started, 'e' is a typed character (disk basenames
        // may contain it), not the export hotkey.
        app.erase_input = Input::new("ERA".into());
        app.on_summary(KeyEvent::new(KeyCode::Char('e'), KeyModifiers::NONE));
        assert_eq!(app.erase_input.value(), "ERAe");
        assert!(app.notice.is_none());
    }

    #[test]
    fn activity_events_drive_the_live_panel_state() {
        use crate::backend::{InstallMsg, ProgressEvent};
        let mut app = gauge_app();
        let ev = |state: &str, done, total| {
            InstallMsg::Event(ProgressEvent::Activity {
                id: 7,
                kind: "download".into(),
                name: "source.tar.gz".into(),
                state: state.into(),
                done,
                total,
            })
        };
        app.apply_install_msg(ev("start", 0, 100));
        assert_eq!(app.activities.len(), 1);
        assert_eq!(app.activities[0].name, "source.tar.gz");
        app.apply_install_msg(ev("progress", 51, 100));
        assert_eq!(app.activities[0].done, 51);
        // A build row switches to download when curl-meter progress arrives.
        app.activities[0].kind = "build".into();
        app.apply_install_msg(InstallMsg::Event(ProgressEvent::Activity {
            id: 7,
            kind: "download".into(),
            name: "archive.zst".into(),
            state: "progress".into(),
            done: 29_391_585,
            total: 150_680_371,
        }));
        assert_eq!(app.activities[0].kind, "download");
        assert_eq!(app.activities[0].name, "archive.zst");
        assert_eq!(app.activities[0].total, 150_680_371);
        app.apply_install_msg(ev("stop", 0, 0));
        assert!(app.activities.is_empty());
        // Finished clears any leftovers.
        app.apply_install_msg(ev("start", 0, 0));
        app.apply_install_msg(InstallMsg::Finished(true));
        assert!(app.activities.is_empty());
    }
}
