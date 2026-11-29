//! Wizard state machine (M1): a linear, conditional question flow that mirrors
//! the gum `tui.sh`, then hands the terminal to the backend for the install.
//!
//! Screens: Disk -> Encrypt -> Hostname -> Mesh -> [AgeKey -> MeshIpv4] ->
//! [LuksPass] -> WzyPass -> RootPass -> Summary -> (install) -> Done.
//!
//! The frontend does format-level validation (hostname/CIDR shape, non-empty,
//! password match); the backend `validate` is authoritative for environment
//! checks (disk mounted/live/size, age key validity) and runs on entering Summary.

use std::path::PathBuf;
use std::sync::mpsc::Receiver;

use anyhow::Result;
use ratatui::crossterm::event::{Event, KeyCode, KeyEventKind, KeyModifiers};
use tui_input::Input;
use tui_input::backend::crossterm::to_input_request;
use zeroize::Zeroizing;

use crate::backend::{
    self, Disk, InstallConfig, InstallMsg, Passwords, ProgressEvent, ValidationReport,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Screen {
    Disk,
    Encrypt,
    Hostname,
    Mesh,
    AgeKey,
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

/// Everything the user has answered. Passwords live only in memory (zeroized).
#[derive(Debug)]
pub struct Answers {
    pub disk: String,
    pub encrypt: bool,
    pub hostname: String,
    pub mesh: bool,
    pub mesh_ipv4: String,
    pub age_key: String,
    pub luks_pass: Zeroizing<String>,
    pub wzy_pass: Zeroizing<String>,
    pub root_pass: Zeroizing<String>,
}

impl Default for Answers {
    fn default() -> Self {
        Self {
            disk: String::new(),
            encrypt: true,
            hostname: "wujie14".into(),
            mesh: false,
            mesh_ipv4: String::new(),
            age_key: String::new(),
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
    pub ipv4_input: Input,
    pub erase_input: Input,
    pub pass_first: Input,
    pub pass_repeat: Input,
    pub pass_phase: PassPhase,
    pub error: Option<String>,
    pub validation: Option<ValidationReport>,
    pub steps: Vec<StepView>,
    pub install_log: Vec<String>,
    pub install_rx: Option<Receiver<InstallMsg>>,
    pub install_ok: Option<bool>,
}

impl App {
    pub fn new(backend: PathBuf) -> Self {
        let (disks, disk_list_error) = match backend::list_disks(&backend) {
            Ok(d) => (d, None),
            Err(e) => (Vec::new(), Some(format!("{e:#}"))),
        };
        Self {
            should_quit: false,
            screen: Screen::Disk,
            backend,
            disks,
            disk_sel: 0,
            disk_list_error,
            answers: Answers::default(),
            hostname_input: Input::new("wujie14".into()),
            age_input: Input::default(),
            ipv4_input: Input::default(),
            erase_input: Input::default(),
            pass_first: Input::default(),
            pass_repeat: Input::default(),
            pass_phase: PassPhase::First,
            error: None,
            validation: None,
            steps: Vec::new(),
            install_log: Vec::new(),
            install_rx: None,
            install_ok: None,
        }
    }

    /// Visible screens given the current answers (conditional steps included).
    fn visible_screens(&self) -> Vec<Screen> {
        use Screen::*;
        let mut v = vec![Disk, Encrypt, Hostname, Mesh];
        if self.answers.mesh {
            v.push(AgeKey);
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
            Screen::MeshIpv4 => {
                if self.answers.mesh_ipv4.is_empty() {
                    self.answers.mesh_ipv4 = default_ipv4(&self.answers.hostname);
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
                self.validation = match backend::validate(&self.backend, &self.build_config()) {
                    Ok(r) => Some(r),
                    Err(e) => {
                        self.error = Some(format!("validate failed: {e:#}"));
                        None
                    }
                };
            }
            _ => {}
        }
    }

    pub fn build_config(&self) -> InstallConfig {
        let a = &self.answers;
        InstallConfig {
            disk: a.disk.clone(),
            encrypt: a.encrypt,
            hostname: a.hostname.clone(),
            mesh: a.mesh,
            mesh_ipv4: if a.mesh {
                Some(a.mesh_ipv4.clone())
            } else {
                None
            },
            age_key: if a.mesh {
                Some(a.age_key.clone())
            } else {
                None
            },
            confirm: "ERASE".into(),
        }
    }

    /// Canonical install step checklist (mirrors backend run_install phases).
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
            ids.push(("agekey", "Copy age key"));
        }
        ids.push(("install", "Install system"));
        ids.push(("passwords", "Set user passwords"));
        ids.push(("export", "Export config repo"));
        ids.push(("cleanup", "Unmount & finish"));
        ids.into_iter()
            .map(|(id, label)| StepView {
                id: id.into(),
                label: label.into(),
                status: StepStatus::Pending,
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
                }
            }
            InstallMsg::Event(ProgressEvent::Log { line }) => {
                self.install_log.push(line);
                if self.install_log.len() > 500 {
                    self.install_log.remove(0);
                }
            }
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
        // Ctrl-C quits, except during an active install (quitting mid-wipe is
        // unsafe; the backend child must finish). A finished-but-failed
        // install keeps the panel up for review and may be quit.
        if key.code == KeyCode::Char('c') && key.modifiers.contains(KeyModifiers::CONTROL) {
            if self.screen != Screen::Installing || self.install_rx.is_none() {
                self.should_quit = true;
            }
            return Ok(());
        }
        self.error = None;
        match self.screen {
            Screen::Disk => self.on_disk(key.code),
            Screen::Encrypt => self.on_toggle(key.code, ToggleTarget::Encrypt),
            Screen::Mesh => self.on_toggle(key.code, ToggleTarget::Mesh),
            Screen::Hostname | Screen::AgeKey | Screen::MeshIpv4 => self.on_text(key),
            Screen::LuksPass | Screen::WzyPass | Screen::RootPass => self.on_password(key),
            Screen::Summary => self.on_summary(key),
            Screen::Installing => {
                // Ignore keys while the backend runs; once finished (failed),
                // allow quitting after reviewing the log.
                if self.install_rx.is_none() {
                    match key.code {
                        KeyCode::Esc | KeyCode::Char('q') => self.should_quit = true,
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
            KeyCode::Esc => self.should_quit = true,
            _ => {}
        }
    }

    fn on_toggle(&mut self, code: KeyCode, target: ToggleTarget) {
        let val = match target {
            ToggleTarget::Encrypt => &mut self.answers.encrypt,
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

    fn on_text(&mut self, key: ratatui::crossterm::event::KeyEvent) {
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
            Screen::MeshIpv4 => {
                let v = self.ipv4_input.value().to_string();
                if !cidr_shape_valid(&v) {
                    self.error = Some("invalid IPv4 CIDR (e.g. 10.126.126.4/24)".into());
                    return;
                }
                self.answers.mesh_ipv4 = v;
                self.goto_next();
            }
            _ => {}
        }
    }

    fn on_password(&mut self, key: ratatui::crossterm::event::KeyEvent) {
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

    fn on_summary(&mut self, key: ratatui::crossterm::event::KeyEvent) {
        match key.code {
            KeyCode::Enter => {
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
                if !self.validation.as_ref().map(|r| r.ok).unwrap_or(false) {
                    self.error = Some("fix the validation errors first (Esc to go back)".into());
                    return;
                }
                let config = self.build_config();
                let passwords = Passwords {
                    luks: self.answers.luks_pass.clone(),
                    wzy: self.answers.wzy_pass.clone(),
                    root: self.answers.root_pass.clone(),
                };
                self.steps = self.init_steps();
                self.install_log.clear();
                match backend::spawn_install_progress(&self.backend, &config, &passwords) {
                    Ok(rx) => {
                        self.install_rx = Some(rx);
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
                if self.install_ok == Some(true) {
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
    Mesh,
}

/// Convention: wujie14=.1, vm=.2, Arch=.3, new nodes from .4.
fn default_ipv4(hostname: &str) -> String {
    let last = match hostname {
        "wujie14" => "1",
        "vm" => "2",
        "Arch" => "3",
        _ => "4",
    };
    format!("10.126.126.{last}/24")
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
        assert!(hostname_valid("wujie14"));
        assert!(hostname_valid("a"));
        assert!(hostname_valid("new-node-2"));
        assert!(!hostname_valid("1bad"));
        assert!(!hostname_valid(""));
        assert!(!hostname_valid("bad-"));
        assert!(!hostname_valid("has space"));
    }

    #[test]
    fn cidr_shape() {
        assert!(cidr_shape_valid("10.126.126.4/24"));
        assert!(cidr_shape_valid("0.0.0.0/0"));
        assert!(!cidr_shape_valid("10.126.126.4"));
        assert!(!cidr_shape_valid("10.126.126.256/24"));
        assert!(!cidr_shape_valid("10.126.126.4/33"));
    }

    #[test]
    fn ipv4_convention() {
        assert_eq!(default_ipv4("wujie14"), "10.126.126.1/24");
        assert_eq!(default_ipv4("vm"), "10.126.126.2/24");
        assert_eq!(default_ipv4("Arch"), "10.126.126.3/24");
        assert_eq!(default_ipv4("newnode"), "10.126.126.4/24");
    }
}
