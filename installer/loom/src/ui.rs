//! Rendering (M3). Pure function of `&App` — no state lives here.
//!
//! Layout: 2-line header (brand + stage breadcrumb) / body (screen widget) /
//! error line / footer (key hints). All cards use rounded borders and the
//! indexed-color palette from `theme` (Linux-console safe). Text fields use
//! tui-input's official scroll + cursor pattern.

use ratatui::Frame;
use ratatui::layout::{Alignment, Constraint, Layout, Rect};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, Paragraph, Wrap};
use tui_input::Input;

use crate::app::{
    App, PassPhase, Screen, Stage, StepStatus, StepView, Strength, password_strength,
    repeat_matches,
};
use crate::backend::{Disk, EnvCheck};
use crate::mesh;
use crate::theme;

/// Minimum usable terminal; below this only a centered warning is drawn.
const MIN_WIDTH: u16 = 60;
const MIN_HEIGHT: u16 = 20;

pub fn draw(frame: &mut Frame, app: &App) {
    let area = frame.area();
    if area.width < MIN_WIDTH || area.height < MIN_HEIGHT {
        let msg = format!("terminal too small — need at least {MIN_WIDTH}×{MIN_HEIGHT}");
        let rect = area.centered(
            Constraint::Length(msg.chars().count() as u16),
            Constraint::Length(1),
        );
        frame.render_widget(
            Paragraph::new(Span::styled(msg, theme::warn())).alignment(Alignment::Center),
            rect,
        );
        return;
    }
    let [header, body, err, footer] = Layout::vertical([
        Constraint::Length(2),
        Constraint::Min(0),
        Constraint::Length(2),
        Constraint::Length(1),
    ])
    .areas(area);

    render_header(frame, header, app);
    render_body(frame, body, app);
    render_error(frame, err, app);
    render_footer(frame, footer, app);
}

fn render_header(frame: &mut Frame, area: Rect, app: &App) {
    let [line1, line2] =
        Layout::vertical([Constraint::Length(1), Constraint::Length(1)]).areas(area);

    // Line 1: brand left, version right.
    let [brand, version] =
        Layout::horizontal([Constraint::Min(0), Constraint::Length(8)]).areas(line1);
    frame.render_widget(
        Paragraph::new(Line::from(vec![
            Span::styled("LOOM", theme::accent_bold()),
            Span::styled(" · weave your system", theme::hint()),
        ])),
        brand,
    );
    frame.render_widget(
        Paragraph::new(Span::styled(
            concat!("v", env!("CARGO_PKG_VERSION")),
            theme::hint(),
        ))
        .alignment(Alignment::Right),
        version,
    );

    // Line 2: stage breadcrumb (wizard) or status line (installing/done).
    let [crumb, step] =
        Layout::horizontal([Constraint::Min(0), Constraint::Length(8)]).areas(line2);
    if let Some(current) = app.stage() {
        let mut spans = Vec::new();
        for (i, s) in Stage::ALL.iter().enumerate() {
            if i > 0 {
                spans.push(Span::styled(" ─ ", theme::hint()));
            }
            let style = if s.index() < current.index() {
                theme::past()
            } else if *s == current {
                theme::accent_bold()
            } else {
                theme::hint()
            };
            spans.push(Span::styled(s.name(), style));
        }
        frame.render_widget(Paragraph::new(Line::from(spans)), crumb);
        let (n, total) = app.step_number();
        frame.render_widget(
            Paragraph::new(Span::styled(format!("[{n}/{total}]"), theme::hint()))
                .alignment(Alignment::Right),
            step,
        );
    } else {
        let (text, style) = match app.screen {
            Screen::Installing => {
                if app.install_ok == Some(false) {
                    ("Installation failed".to_string(), theme::danger_bold())
                } else {
                    (
                        format!("Installing {} …", app.answers.hostname),
                        theme::accent(),
                    )
                }
            }
            Screen::Done => {
                if app.dry_run {
                    ("Dry run complete".to_string(), theme::accent_bold())
                } else {
                    ("✓ System woven".to_string(), theme::ok_bold())
                }
            }
            _ => (String::new(), theme::hint()),
        };
        frame.render_widget(Paragraph::new(Span::styled(text, style)), crumb);
    }
}

fn render_body(frame: &mut Frame, area: Rect, app: &App) {
    match app.screen {
        Screen::Disk => render_disk(frame, area, app),
        Screen::Encrypt => render_toggle(
            frame,
            area,
            "Enable LUKS full-disk encryption? (recommended)",
            app.answers.encrypt,
            [
                "A passphrase is typed at every boot to unlock the disk.",
                "Recommended — protects your data if the machine is lost.",
            ],
        ),
        Screen::Profile => render_toggle(
            frame,
            area,
            "Install the desktop environment?",
            app.answers.desktop,
            [
                "Desktop: Umbriel + Noctalia + input method + GUI apps.",
                "Headless: CLI/ops base only; no graphical session.",
            ],
        ),
        Screen::Virtualisation => render_toggle(
            frame,
            area,
            "Install virtualisation (libvirt + virt-manager)?",
            app.answers.virtualisation,
            [
                "Optional: run KVM/QEMU virtual machines on this host.",
                "Only enable it on machines that will actually host VMs.",
            ],
        ),
        Screen::Mesh => render_toggle(
            frame,
            area,
            "Install mesh (mihomo + EasyTier)?",
            app.answers.mesh,
            [
                "Mesh networking between your nodes (mihomo + EasyTier).",
                "Requires the base and mesh age keys on a USB stick (asked next).",
            ],
        ),
        Screen::Hostname => render_text(
            frame,
            area,
            "Hostname (also the flake host name)",
            "letters, digits, hyphen; must start with a letter — e.g. t14",
            &app.hostname_input,
        ),
        Screen::AgeKey => render_text(
            frame,
            area,
            "Path to the base age key (GitHub token)",
            "required on every host — default /tmp/usb/keys.txt, edit if mounted elsewhere",
            &app.age_input,
        ),
        Screen::MeshAgeKey => render_text(
            frame,
            area,
            "Path to the mesh age key (mihomo + EasyTier)",
            "required for mesh — default /tmp/usb/mesh-keys.txt, edit if mounted elsewhere",
            &app.mesh_age_input,
        ),
        Screen::MeshIpv4 => render_text(
            frame,
            area,
            "EasyTier static IPv4 (CIDR)",
            &format!("e.g. 10.0.0.2/24 — {}", mesh::convention_hint()),
            &app.ipv4_input,
        ),
        Screen::LuksPass => {
            render_password(frame, area, "LUKS passphrase (typed at every boot)", app)
        }
        Screen::WzyPass => render_password(
            frame,
            area,
            "wzy user password (login / sudo / keyring)",
            app,
        ),
        Screen::RootPass => render_password(frame, area, "root password", app),
        Screen::Summary => render_summary(frame, area, app),
        Screen::Installing => render_install(frame, area, app),
        Screen::Done => render_done(frame, area, app),
    }
}

// --- Disk -----------------------------------------------------------------

/// Height of one disk card: border + model line + size bar + path line + border.
const DISK_CARD_H: u16 = 5;

fn render_disk(frame: &mut Frame, area: Rect, app: &App) {
    let [q, cards] = Layout::vertical([Constraint::Length(3), Constraint::Min(0)]).areas(area);
    frame.render_widget(
        Paragraph::new("Select the target disk — the WHOLE disk will be erased")
            .block(theme::card_inner()),
        q,
    );

    if let Some(e) = &app.disk_list_error {
        frame.render_widget(
            Paragraph::new(Span::styled(
                format!("failed to list disks: {e}"),
                theme::danger(),
            ))
            .block(theme::card_styled(theme::danger())),
            cards,
        );
        return;
    }
    if app.disks.is_empty() {
        frame.render_widget(
            Paragraph::new("no usable target disk (live boot disk / zram / dm excluded)")
                .block(theme::card_inner()),
            cards,
        );
        return;
    }

    // Window the cards around the selection (pure; no scroll state needed).
    let visible = (cards.height / DISK_CARD_H).max(1) as usize;
    let start = window_start(app.disk_sel, app.disks.len(), visible);
    let max_bytes = app
        .disks
        .iter()
        .filter_map(|d| d.size_bytes())
        .max()
        .unwrap_or(0);
    let mut y = cards.y;
    for (i, d) in app.disks.iter().enumerate().skip(start).take(visible) {
        let rect = Rect::new(cards.x, y, cards.width, DISK_CARD_H);
        render_disk_card(frame, rect, d, i == app.disk_sel, max_bytes);
        y += DISK_CARD_H;
    }
}

fn window_start(sel: usize, len: usize, visible: usize) -> usize {
    if len <= visible {
        return 0;
    }
    sel.saturating_sub(visible / 2).min(len - visible)
}

fn render_disk_card(frame: &mut Frame, area: Rect, d: &Disk, selected: bool, max_bytes: u64) {
    let border = if selected {
        theme::accent()
    } else {
        theme::hint()
    };
    let block = theme::card().border_style(border);
    let marker = if selected {
        Span::styled("▶ ", theme::accent_bold())
    } else {
        Span::styled("○ ", theme::hint())
    };
    let bold_white = Style::default()
        .fg(Color::White)
        .add_modifier(Modifier::BOLD);
    // lsblk 的 model/serial 可能带尾部空格，空 model 给个兜底显示。
    let model = match d.model.trim() {
        "" => "unknown".to_string(),
        m => m.to_string(),
    };
    let serial = d.serial.trim();
    let mut line1 = vec![marker, Span::styled(model, bold_white)];
    match d.tran.to_ascii_lowercase().as_str() {
        "nvme" => line1.push(Span::styled(" [NVMe]", theme::accent())),
        "sata" => line1.push(Span::styled(" [SATA]", Style::default().fg(theme::INFO))),
        "usb" => line1.push(Span::styled(" [USB]", theme::warn())),
        "" => {}
        other => line1.push(Span::styled(
            format!(" [{}]", other.to_ascii_uppercase()),
            theme::hint(),
        )),
    }
    line1.push(Span::styled(format!("  {}", d.size), bold_white));

    let bar = size_bar(d, max_bytes, selected);

    let mut line3 = vec![Span::styled(
        if serial.is_empty() {
            d.path.clone()
        } else {
            format!("{} · {serial}", d.path)
        },
        theme::hint(),
    )];
    if d.tran.eq_ignore_ascii_case("usb") {
        line3.push(Span::styled("  removable — double-check", theme::warn()));
    }
    frame.render_widget(
        Paragraph::new(vec![Line::from(line1), bar, Line::from(line3)]).block(block),
        area,
    );
}

/// Visual size comparison: a 20-cell bar relative to the largest disk.
fn size_bar(d: &Disk, max_bytes: u64, selected: bool) -> Line<'static> {
    const W: usize = 20;
    match (d.size_bytes(), max_bytes) {
        (Some(b), m) if m > 0 => {
            let filled = (((b as f64 / m as f64) * W as f64).round() as usize).clamp(1, W);
            let fill_style = if selected {
                theme::accent()
            } else {
                Style::default().fg(Color::Gray)
            };
            Line::from(vec![
                Span::styled("█".repeat(filled), fill_style),
                Span::styled("░".repeat(W - filled), theme::hint()),
            ])
        }
        _ => Line::from(Span::styled("size unknown", theme::hint())),
    }
}

// --- Toggles ---------------------------------------------------------------

fn render_toggle(frame: &mut Frame, area: Rect, title: &str, value: bool, explain: [&str; 2]) {
    let [q, choice, desc, _] = Layout::vertical([
        Constraint::Length(3),
        Constraint::Length(1),
        Constraint::Length(2),
        Constraint::Min(0),
    ])
    .areas(area);
    frame.render_widget(Paragraph::new(title).block(theme::card_inner()), q);
    let (yes, no) = if value {
        (
            Span::styled("[ yes ]", theme::segment_on()),
            Span::styled("[ no ]", theme::segment_off()),
        )
    } else {
        (
            Span::styled("[ yes ]", theme::segment_off()),
            Span::styled("[ no ]", theme::segment_on()),
        )
    };
    frame.render_widget(
        Paragraph::new(Line::from(vec![yes, Span::raw("   "), no])),
        choice,
    );
    frame.render_widget(
        Paragraph::new(vec![
            Line::from(Span::styled(explain[0], theme::hint())),
            Line::from(Span::styled(explain[1], theme::hint())),
        ]),
        desc,
    );
}

// --- Text inputs -----------------------------------------------------------

fn render_text(frame: &mut Frame, area: Rect, title: &str, hint: &str, input: &Input) {
    let [input_area, hint_area, _] = Layout::vertical([
        Constraint::Length(3),
        Constraint::Length(2),
        Constraint::Min(0),
    ])
    .areas(area);
    render_input(
        frame,
        input_area,
        input,
        false,
        Span::styled(format!(" {title} "), theme::hint()),
        theme::card(),
    );
    frame.render_widget(
        Paragraph::new(Span::styled(hint, theme::hint())).wrap(Wrap { trim: true }),
        hint_area,
    );
}

// --- Passwords -------------------------------------------------------------

fn render_password(frame: &mut Frame, area: Rect, title: &str, app: &App) {
    let phase = match app.pass_phase {
        PassPhase::First => "enter (1/2)",
        PassPhase::Repeat => "repeat (2/2)",
    };
    let [input_area, meter, match_area, _] = Layout::vertical([
        Constraint::Length(3),
        Constraint::Length(1),
        Constraint::Length(1),
        Constraint::Min(0),
    ])
    .areas(area);
    let active = if app.pass_phase == PassPhase::First {
        &app.pass_first
    } else {
        &app.pass_repeat
    };
    render_input(
        frame,
        input_area,
        active,
        true,
        Span::styled(format!(" {title} — {phase} "), theme::hint()),
        theme::card(),
    );
    let first = app.pass_first.value();
    frame.render_widget(Paragraph::new(strength_line(first)), meter);
    if app.pass_phase == PassPhase::Repeat {
        let repeat = app.pass_repeat.value();
        frame.render_widget(Paragraph::new(repeat_hint_line(first, repeat)), match_area);
    }
}

/// Live repeat-phase hint. "✓ matches" only on an exact match; a proper
/// prefix is "matches so far" (keep typing), anything else differs.
fn repeat_hint_line(first: &str, repeat: &str) -> Line<'static> {
    if repeat.is_empty() {
        Line::from(Span::styled("type it again to confirm", theme::hint()))
    } else if repeat == first {
        Line::from(Span::styled("✓ matches — press Enter", theme::ok()))
    } else if repeat_matches(first, repeat) {
        Line::from(Span::styled(
            "… matches so far — keep typing",
            theme::warn(),
        ))
    } else {
        Line::from(Span::styled("✗ differs so far", theme::danger()))
    }
}

/// Small colored strength bar (red/yellow/green) + label; never the password.
fn strength_line(first: &str) -> Line<'static> {
    const W: usize = 10;
    if first.is_empty() {
        return Line::from(vec![
            Span::styled("strength ", theme::hint()),
            Span::styled("░".repeat(W), theme::hint()),
        ]);
    }
    let strength = password_strength(first);
    let (filled, style) = match strength {
        Strength::Weak => (3, theme::danger()),
        Strength::Fair => (6, theme::warn()),
        Strength::Strong => (W, theme::ok()),
    };
    Line::from(vec![
        Span::styled("strength ", theme::hint()),
        Span::styled("█".repeat(filled), style),
        Span::styled("░".repeat(W - filled), theme::hint()),
        Span::styled(format!(" {}", strength.label()), style),
    ])
}

/// tui-input's official rendering: horizontal scroll + explicit cursor.
fn render_input(
    frame: &mut Frame,
    area: Rect,
    input: &Input,
    masked: bool,
    title: Span<'static>,
    block: Block<'static>,
) {
    let width = area.width.max(3) - 3;
    let scroll = input.visual_scroll(width as usize);
    let value = if masked {
        "*".repeat(input.value().chars().count())
    } else {
        input.value().to_string()
    };
    let para = Paragraph::new(value)
        .scroll((0, scroll as u16))
        .block(block.title(title));
    frame.render_widget(para, area);
    let cursor = if masked {
        input.value().chars().count()
    } else {
        input.visual_cursor()
    };
    let x = cursor.max(scroll) - scroll + 1;
    frame.set_cursor_position((area.x + x as u16, area.y + 1));
}

// --- Summary ---------------------------------------------------------------

fn render_summary(frame: &mut Frame, area: Rect, app: &App) {
    let a = &app.answers;

    // Review card: one line per section, then validation status.
    let profile = match (a.desktop, a.mesh) {
        (true, true) => "desktop + mesh",
        (true, false) => "desktop",
        (false, true) => "headless + mesh",
        (false, false) => "headless",
    };
    let value = Style::default().fg(Color::White);
    let section = |label: &str, text: String| {
        Line::from(vec![
            Span::styled(format!("{label:<10}"), theme::hint()),
            Span::styled(text, value),
        ])
    };
    let mut lines = vec![
        section(
            "Target",
            format!("{} · LUKS {}", a.disk, if a.encrypt { "on" } else { "off" }),
        ),
        section("System", format!("{} · {}", a.hostname, profile)),
        section("Age key", a.age_key.clone()),
        section(
            "Mesh",
            if a.mesh {
                format!("{} · mesh key {}", a.mesh_ipv4, a.mesh_age_key)
            } else {
                "off".into()
            },
        ),
        section(
            "VMs",
            if a.virtualisation {
                "libvirt + virt-manager".into()
            } else {
                "off".into()
            },
        ),
        Line::from(vec![
            Span::styled(format!("{:<10}", "Security"), theme::hint()),
            Span::styled("passwords set ", value),
            Span::styled("✓", theme::ok()),
        ]),
        Line::from(""),
    ];
    if let Some(report) = &app.validation {
        if report.ok {
            lines.push(Line::from(Span::styled("validation: ok ✓", theme::ok())));
        } else {
            lines.push(Line::from(Span::styled(
                "validation errors (Esc to go back and fix):",
                theme::danger(),
            )));
            for e in &report.errors {
                lines.push(Line::from(Span::styled(
                    format!("  [{}] {}", e.field, e.msg),
                    theme::danger(),
                )));
            }
        }
    }

    // 终端高度不够时把环境面板压缩成一行，优先保住 Review/校验/确认框。
    let confirm_h = if app.dry_run { 1 } else { 3 };
    let full_env_h = match &app.env_checks {
        Some(checks) => checks.len() as u16 + 2,
        None => 3,
    };
    let review_h = lines.len() as u16 + 2;
    let compact_env = area.height < review_h + full_env_h + 1 + confirm_h;
    let env_h = if compact_env { 1 } else { full_env_h };
    let [review, env, dry, confirm] = Layout::vertical([
        Constraint::Min(review_h),
        Constraint::Length(env_h),
        Constraint::Length(1),
        Constraint::Length(confirm_h),
    ])
    .areas(area);

    frame.render_widget(
        Paragraph::new(lines).block(theme::card_inner().title(Span::styled(
            " Summary — review before wiping ",
            theme::hint(),
        ))),
        review,
    );

    // Environment panel (background preflight worker).
    if compact_env {
        frame.render_widget(Paragraph::new(compact_env_line(app)), env);
    } else {
        let env_lines: Vec<Line> = if let Some(checks) = &app.env_checks {
            checks.iter().map(env_line).collect()
        } else if let Some(e) = &app.env_error {
            vec![Line::from(Span::styled(
                format!("environment check failed: {e}"),
                theme::danger(),
            ))]
        } else {
            vec![Line::from(Span::styled(
                "environment: checking…",
                theme::hint(),
            ))]
        };
        frame.render_widget(
            Paragraph::new(env_lines)
                .block(theme::card_inner().title(Span::styled(" Environment ", theme::hint()))),
            env,
        );
    }

    // Dry-run toggle row.
    let dry_line = if app.dry_run {
        Line::from(Span::styled(
            "Dry run: ON — evaluate only, no disk changes",
            theme::accent_bold(),
        ))
    } else {
        Line::from(Span::styled(
            "Dry run: OFF — press d for an evaluate-only pass",
            theme::hint(),
        ))
    };
    frame.render_widget(Paragraph::new(dry_line), dry);

    // Confirm: red danger input, or a plain hint when dry-running.
    if app.dry_run {
        frame.render_widget(
            Paragraph::new(Line::from(Span::styled(
                "Enter starts the dry run — no ERASE confirmation needed",
                theme::hint(),
            ))),
            confirm,
        );
    } else {
        let base = a.disk.rsplit('/').next().unwrap_or("");
        render_input(
            frame,
            confirm,
            &app.erase_input,
            false,
            Span::styled(
                format!(" type ERASE (or {base}) to confirm "),
                theme::danger_bold(),
            ),
            theme::card_styled(theme::danger()),
        );
    }
}

/// 高度不足时的一行环境摘要：全过显示绿字，否则列出第一个失败项。
fn compact_env_line(app: &App) -> Line<'static> {
    if let Some(checks) = &app.env_checks {
        let failed: Vec<&EnvCheck> = checks.iter().filter(|c| !c.ok).collect();
        if failed.is_empty() {
            return Line::from(Span::styled(
                format!("✓ Environment: all {} checks passed", checks.len()),
                theme::ok(),
            ));
        }
        let first = failed[0];
        let style = if first.fatal {
            theme::danger()
        } else {
            theme::warn()
        };
        let mut text = format!("✗ Environment: {}", first.label);
        if !first.detail.is_empty() {
            text.push_str(&format!(" — {}", first.detail));
        }
        if failed.len() > 1 {
            text.push_str(&format!(" (+{} more)", failed.len() - 1));
        }
        Line::from(Span::styled(text, style))
    } else if let Some(e) = &app.env_error {
        Line::from(Span::styled(
            format!("✗ Environment check failed: {e}"),
            theme::danger(),
        ))
    } else {
        Line::from(Span::styled("environment: checking…", theme::hint()))
    }
}

fn env_line(c: &EnvCheck) -> Line<'static> {
    let (sym, style) = if c.ok {
        ("✓", theme::ok())
    } else if c.fatal {
        ("✗", theme::danger())
    } else {
        ("✗", theme::warn())
    };
    let label_style = if c.ok {
        Style::default().fg(Color::Gray)
    } else {
        style
    };
    let mut spans = vec![
        Span::styled(format!("{sym} "), style),
        Span::styled(c.label.clone(), label_style),
    ];
    if !c.detail.is_empty() {
        spans.push(Span::styled(format!(" — {}", c.detail), theme::hint()));
    }
    Line::from(spans)
}

// --- Installing ------------------------------------------------------------

fn render_install(frame: &mut Frame, area: Rect, app: &App) {
    let failed = app.install_ok == Some(false);
    // M3.1: under the Running install step, show the package being copied.
    let install_running = app
        .steps
        .iter()
        .any(|s| s.id == "install" && s.status == StepStatus::Running);
    let current_pkg = if install_running {
        latest_package(&app.install_log)
    } else {
        None
    };
    // v1.5: nom-style dynamic activity panel (live copies/builds/downloads
    // from nix internal-json). Hidden when nothing is running.
    let act_rows = app.activities.len().min(4);
    let act_h = if act_rows == 0 {
        0
    } else {
        act_rows as u16 + 2 + u16::from(app.activities.len() > 4)
    };
    let [banner, steps_area, gauge_area, act_area, log_area] = Layout::vertical([
        Constraint::Length(if failed { 1 } else { 0 }),
        Constraint::Length(app.steps.len() as u16 + 2 + u16::from(current_pkg.is_some())),
        Constraint::Length(1),
        Constraint::Length(act_h),
        Constraint::Min(0),
    ])
    .areas(area);

    if failed {
        let text = match app.failed_step() {
            Some(label) => format!("Installation failed at {label}"),
            None => "Installation failed".to_string(),
        };
        frame.render_widget(
            Paragraph::new(Span::styled(text, theme::danger_bold())),
            banner,
        );
    }

    let mut lines: Vec<Line> = Vec::new();
    for s in &app.steps {
        lines.push(step_line(s, app.spinner_frame));
        if s.id == "install"
            && s.status == StepStatus::Running
            && let Some(pkg) = current_pkg
        {
            lines.push(Line::from(Span::styled(
                format!("    {pkg}"),
                theme::hint(),
            )));
        }
    }
    let elapsed = app
        .install_elapsed()
        .map(fmt_elapsed)
        .unwrap_or_else(|| "00:00".into());
    let title = format!(" Installing {} · {elapsed} ", app.answers.hostname);
    let title_style = if failed {
        theme::danger()
    } else {
        theme::accent()
    };
    frame.render_widget(
        Paragraph::new(lines).block(theme::card_inner().title(Span::styled(title, title_style))),
        steps_area,
    );

    // M3.1: the gauge advances continuously — resolved steps plus the batch
    // fraction of the running step. The label keeps the step count and appends
    // the current batch (done/total) while one is determinate.
    let resolved = app
        .steps
        .iter()
        .filter(|s| matches!(s.status, StepStatus::Done | StepStatus::Skipped))
        .count();
    let total = app.steps.len().max(1);
    let ratio = app.overall_ratio();
    let percent = (ratio * 100.0).round() as u32;
    let mut label = format!("{percent}% · {resolved}/{total}");
    label.push_str(&app.batch_suffix());
    render_gauge(frame, gauge_area, ratio, label);

    if act_h > 0 {
        let mut act_lines: Vec<Line> = Vec::new();
        // Longest-running first: a slow FOD download (the row worth watching)
        // must not be pushed out by a flurry of sub-second copies.
        let mut shown: Vec<&crate::app::Activity> = app.activities.iter().collect();
        shown.sort_by_key(|a| a.started);
        for a in shown.into_iter().take(4) {
            let tag = match a.kind.as_str() {
                "build" => "build",
                "download" => "dl",
                _ => "copy",
            };
            let mut spans = vec![
                Span::styled(format!("{tag:<5} "), theme::hint()),
                Span::styled(a.name.clone(), theme::accent()),
            ];
            // Downloads (FODs: VSCode, etc.) are slow and know
            // their byte size: nom-style 1/8-cell glyph bar + exact MB
            // numbers. Copies/builds flash by — elapsed time only (nom
            // likewise only times builds >1s).
            if a.kind == "download" {
                if a.total > 0 {
                    let (fill, track) = download_bar(a.done, a.total);
                    spans.push(Span::styled(format!(" {fill}"), theme::ok()));
                    spans.push(Span::styled(track, theme::hint()));
                    spans.push(Span::styled(
                        format!(" {}/{}", fmt_bytes(a.done), fmt_bytes(a.total)),
                        theme::hint(),
                    ));
                } else if a.done > 0 {
                    spans.push(Span::styled(
                        format!(" {}", fmt_bytes(a.done)),
                        theme::hint(),
                    ));
                }
            }
            spans.push(Span::styled(
                format!(" · {}", fmt_duration(a.started.elapsed())),
                theme::hint(),
            ));
            act_lines.push(Line::from(spans));
        }
        if app.activities.len() > 4 {
            act_lines.push(Line::from(Span::styled(
                format!("+{} more", app.activities.len() - 4),
                theme::hint(),
            )));
        }
        frame.render_widget(
            Paragraph::new(act_lines)
                .block(theme::card_inner().title(Span::styled(" Activity ", theme::hint()))),
            act_area,
        );
    }

    // Log tail auto-scrolls; after failure log_scroll moves the window up.
    let height = log_area.height.saturating_sub(2) as usize;
    let tail = app.install_log.len().saturating_sub(height);
    let start = tail.saturating_sub(app.log_scroll);
    let log_lines: Vec<Line> = app.install_log[start..]
        .iter()
        .map(|l| log_line(l))
        .collect();
    let log_title = if failed {
        " Log — ↑/↓ scroll "
    } else {
        " Log "
    };
    frame.render_widget(
        Paragraph::new(log_lines)
            .block(theme::card_inner().title(Span::styled(log_title, theme::hint()))),
        log_area,
    );
}

/// Fill bar + centred label. The bar is painted as a background colour (not
/// block glyphs) so it stays visible *under* the label: the label sets only
/// the foreground, and every glyph is the same white regardless of where the
/// fill boundary falls. `Gauge`'s built-in label instead swaps fg/bg for
/// cells inside the filled part, which made one glyph brighter; painting
/// blocks ourselves and erasing the bar under the text would be worse.
fn render_gauge(frame: &mut Frame, area: Rect, ratio: f64, label: String) {
    let color = if ratio >= 1.0 {
        theme::OK
    } else {
        theme::ACCENT
    };
    let filled = (f64::from(area.width) * ratio).round() as u16;
    let filled = filled.min(area.width);
    let bar = Line::from(vec![
        Span::styled(" ".repeat(filled as usize), Style::default().bg(color)),
        Span::styled(" ".repeat((area.width - filled) as usize), Style::default()),
    ]);
    frame.render_widget(Paragraph::new(bar), area);
    frame.render_widget(
        Paragraph::new(Span::styled(label, theme::gauge_label())).alignment(Alignment::Center),
        area,
    );
}

fn step_line(s: &StepView, spinner_frame: usize) -> Line<'static> {
    match s.status {
        StepStatus::Running => Line::from(vec![
            Span::styled(
                format!("{} ", theme::SPINNER[spinner_frame % theme::SPINNER.len()]),
                theme::warn(),
            ),
            Span::styled(s.label.clone(), theme::warn()),
        ]),
        StepStatus::Done => {
            let mut spans = vec![
                Span::styled("✓ ", theme::ok()),
                Span::styled(s.label.clone(), theme::ok()),
            ];
            if let Some(d) = s.took {
                spans.push(Span::styled(
                    format!(" ({})", fmt_duration(d)),
                    theme::past(),
                ));
            }
            Line::from(spans)
        }
        StepStatus::Skipped => Line::from(Span::styled(format!("– {}", s.label), theme::hint())),
        StepStatus::Failed => Line::from(Span::styled(format!("✗ {}", s.label), theme::danger())),
        StepStatus::Pending => Line::from(Span::styled(format!("○ {}", s.label), theme::hint())),
    }
}

fn log_line(l: &str) -> Line<'static> {
    let lower = l.to_ascii_lowercase();
    if l.contains("ERROR") || lower.contains("error:") {
        return Line::from(Span::styled(l.to_string(), theme::danger()));
    }
    if lower.contains("warn") {
        return Line::from(Span::styled(l.to_string(), theme::warn()));
    }
    // M3.1: make package names readable — dim the prefix/hash, bold the
    // name-version of a /nix/store/<hash>-<name> reference.
    if let Some((start, end)) = store_name_span(l) {
        let name_style = Style::default()
            .fg(Color::White)
            .add_modifier(Modifier::BOLD);
        return Line::from(vec![
            Span::styled(l[..start].to_string(), theme::hint()),
            Span::styled(l[start..end].to_string(), name_style),
            Span::styled(l[end..].to_string(), theme::hint()),
        ]);
    }
    Line::from(Span::styled(l.to_string(), theme::hint()))
}

/// Byte span of `<name>-<version>` in a `/nix/store/<hash>-<name>` reference.
/// The hash is a run of alphanumerics followed by '-'; the name ends at
/// whitespace or a quote (nix output wraps paths in single quotes).
fn store_name_span(l: &str) -> Option<(usize, usize)> {
    const PREFIX: &str = "/nix/store/";
    let start = l.find(PREFIX)? + PREFIX.len();
    let rest = &l[start..];
    let hash_len = rest.bytes().take_while(u8::is_ascii_alphanumeric).count();
    if hash_len == 0 || rest.as_bytes().get(hash_len) != Some(&b'-') {
        return None;
    }
    let name_start = start + hash_len + 1;
    let name_len = l[name_start..]
        .bytes()
        .take_while(|&b| !(b.is_ascii_whitespace() || b == b'\'' || b == b'"'))
        .count();
    if name_len == 0 {
        None
    } else {
        Some((name_start, name_start + name_len))
    }
}

/// The package most recently mentioned in a `copying path` or `building`
/// log line (scanned from the tail of the ring buffer); derivation names
/// lose their `.drv` suffix so the build phase shows what is compiling.
fn latest_package(log: &[String]) -> Option<&str> {
    log.iter()
        .rev()
        .filter(|l| l.contains("copying path") || l.contains("building '"))
        .find_map(|l| {
            let (s, e) = store_name_span(l)?;
            let name = &l[s..e];
            Some(name.strip_suffix(".drv").unwrap_or(name))
        })
}

fn fmt_elapsed(d: std::time::Duration) -> String {
    let s = d.as_secs();
    format!("{:02}:{:02}", s / 60, s % 60)
}

fn fmt_duration(d: std::time::Duration) -> String {
    let s = d.as_secs();
    if s < 60 {
        format!("{s}s")
    } else {
        format!("{}m{:02}s", s / 60, s % 60)
    }
}

/// Human byte size for the download row: exact numbers carry the precision,
/// the bar only carries the glance.
fn fmt_bytes(n: u64) -> String {
    const M: u64 = 1024 * 1024;
    const G: u64 = 1024 * M;
    if n >= G {
        format!("{:.2}G", n as f64 / G as f64)
    } else if n >= M {
        format!("{:.1}M", n as f64 / M as f64)
    } else if n >= 1024 {
        format!("{}K", n / 1024)
    } else {
        format!("{n}B")
    }
}

/// 8-cell download bar with 1/8-cell precision (▏▎▍▌▋▊▉█ over a ░ track).
/// All glyphs are in installer/fonts/loom-console*.psfu (verified unicode
/// tables) — no Nerd Font needed, works on the live TTY. Returns
/// (filled part, empty track) so they can be styled separately.
fn download_bar(done: u64, total: u64) -> (String, String) {
    const CELLS: u64 = 8;
    let eighths = done
        .saturating_mul(CELLS * 8)
        .checked_div(total)
        .unwrap_or(0)
        .min(CELLS * 8);
    let full = (eighths / 8) as usize;
    let frac = (eighths % 8) as usize;
    let mut fill = "█".repeat(full);
    if frac > 0 && full < CELLS as usize {
        fill.push(['▏', '▎', '▍', '▌', '▋', '▊', '▉'][frac - 1]);
    }
    let empty = CELLS as usize - full - usize::from(frac > 0);
    (fill, "░".repeat(empty))
}

// --- Done ------------------------------------------------------------------

fn render_done(frame: &mut Frame, area: Rect, app: &App) {
    // Only reached on success; failures stay on the progress panel for review.
    if app.dry_run {
        let card = area.centered(Constraint::Length(60), Constraint::Length(6));
        frame.render_widget(
            Paragraph::new(vec![
                Line::from(""),
                Line::from(Span::styled(
                    "Dry run complete — no disk changes were made.",
                    theme::accent_bold(),
                )),
                Line::from(""),
                Line::from(Span::styled("Esc/q: quit", theme::hint())),
            ])
            .alignment(Alignment::Center)
            .block(theme::card_styled(theme::accent())),
            card,
        );
    } else {
        let card = area.centered(Constraint::Length(60), Constraint::Length(11));
        let step = Style::default().fg(Color::Gray);
        frame.render_widget(
            Paragraph::new(vec![
                Line::from(""),
                Line::from(Span::styled("✓ System woven.", theme::ok_bold())),
                Line::from(Span::styled(
                    app.answers.hostname.clone(),
                    theme::accent_soft(),
                )),
                Line::from(""),
                Line::from(Span::styled("1. reboot", step)),
                Line::from(Span::styled("2. remove the install USB", step)),
                Line::from(Span::styled("3. log in as wzy", step)),
                Line::from(""),
                Line::from(Span::styled("Enter: reboot · Esc/q: quit", theme::hint())),
            ])
            .alignment(Alignment::Center)
            .block(theme::card_styled(theme::ok()).title(Span::styled(" Loom ", theme::ok()))),
            card,
        );
    }
}

// --- Error + footer ----------------------------------------------------------

fn render_error(frame: &mut Frame, area: Rect, app: &App) {
    if let Some(e) = &app.error {
        frame.render_widget(
            Paragraph::new(Span::styled(e.as_str(), theme::danger())).alignment(Alignment::Center),
            area,
        );
    } else if let Some(n) = &app.notice {
        frame.render_widget(
            Paragraph::new(Span::styled(n.as_str(), theme::ok())).alignment(Alignment::Center),
            area,
        );
    }
}

fn render_footer(frame: &mut Frame, area: Rect, app: &App) {
    // Raised keybar, graphical-TUI style but 16-color safe: a DarkGray strip
    // with bold-accent keycaps and white labels (contrast bump over the old
    // dim one-liner). The widget style paints the strip across the full width
    // (Paragraph resets cells its spans don't cover).
    let mut spans = vec![Span::styled(" ", theme::keybar_pad())];
    if app.screen == Screen::Installing && app.install_rx.is_some() {
        // Quit is disabled mid-install (the backend child must finish).
        spans.push(Span::styled(
            "installing… please wait (quit disabled until finished)",
            theme::key_label(),
        ));
    } else {
        let tokens: Vec<(&str, &str)> = match app.screen {
            Screen::Disk => vec![("↑/↓", "select"), ("Enter", "confirm"), ("r", "refresh")],
            Screen::Encrypt | Screen::Profile | Screen::Virtualisation | Screen::Mesh => {
                vec![
                    ("←/→", "toggle"),
                    ("y/n", "set"),
                    ("Enter", "next"),
                    ("Esc", "back"),
                ]
            }
            Screen::Hostname
            | Screen::AgeKey
            | Screen::MeshAgeKey
            | Screen::MeshIpv4
            | Screen::LuksPass
            | Screen::WzyPass
            | Screen::RootPass => vec![("Enter", "next"), ("Esc", "back")],
            Screen::Summary => {
                if app.dry_run {
                    vec![
                        ("d", "dry-run off"),
                        ("r", "re-check"),
                        ("e", "export"),
                        ("Enter", "start"),
                        ("Esc", "back"),
                    ]
                } else {
                    vec![
                        ("d", "dry-run"),
                        ("r", "re-check"),
                        ("e", "export"),
                        ("Enter", "install"),
                        ("Esc", "back"),
                    ]
                }
            }
            Screen::Installing => vec![("↑/↓", "scroll log"), ("Esc/q", "quit")],
            Screen::Done => {
                if app.dry_run {
                    vec![("Esc/q", "quit")]
                } else {
                    vec![("Enter", "reboot"), ("Esc/q", "quit")]
                }
            }
        };
        for (i, (key, label)) in tokens.iter().enumerate() {
            if i > 0 {
                spans.push(Span::styled("   ", theme::keybar_pad()));
            }
            spans.push(Span::styled(key.to_string(), theme::key()));
            spans.push(Span::styled(format!(" {label}"), theme::key_label()));
        }
        // Ctrl-Q is the quit key; Ctrl-C reads as interrupt and stays unbound.
        spans.push(Span::styled("   ", theme::keybar_pad()));
        spans.push(Span::styled("Ctrl-Q", theme::key()));
        spans.push(Span::styled(" quit", theme::key_label()));
    }
    frame.render_widget(
        Paragraph::new(Line::from(spans)).style(theme::keybar_pad()),
        area,
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn repeat_hint_only_confirms_exact_match() {
        let text =
            |l: Line<'static>| -> String { l.spans.iter().map(|s| s.content.as_ref()).collect() };
        assert!(text(repeat_hint_line("hunter2", "")).contains("type it again"));
        // Proper prefix must NOT show the green confirmation.
        let partial = repeat_hint_line("hunter2", "hunt");
        assert!(text(partial.clone()).contains("keep typing"));
        assert!(!text(partial.clone()).contains('✓'));
        assert_eq!(partial.spans[0].style, theme::warn());
        // Exact match confirms.
        let full = repeat_hint_line("hunter2", "hunter2");
        assert!(text(full.clone()).contains('✓'));
        assert_eq!(full.spans[0].style, theme::ok());
        // Diverging or overlong input differs.
        assert!(text(repeat_hint_line("hunter2", "hunter3")).contains('✗'));
        assert!(text(repeat_hint_line("hunter2", "hunter22")).contains('✗'));
    }

    #[test]
    fn store_name_span_extracts_name_version() {
        let l = "[00:00:01] copying path '/nix/store/aaaa-hello-2.12.3' to 'local'...";
        let (s, e) = store_name_span(l).unwrap();
        assert_eq!(&l[s..e], "hello-2.12.3");
        // Real 32-char store hash.
        let l =
            "copying path '/nix/store/0123456789abcdef0123456789abcdef-coreutils-9.5' to 'local'";
        let (s, e) = store_name_span(l).unwrap();
        assert_eq!(&l[s..e], "coreutils-9.5");
        // Unquoted, end of line.
        let l = "fetching /nix/store/abcd-bash-5.2p32";
        let (s, e) = store_name_span(l).unwrap();
        assert_eq!(&l[s..e], "bash-5.2p32");
        // No store path / malformed hash separator.
        assert!(store_name_span("doing disko").is_none());
        assert!(store_name_span("/nix/store/").is_none());
        assert!(store_name_span("/nix/store/-noname").is_none());
        assert!(store_name_span("/nix/store/aaaa-").is_none());
    }

    #[test]
    fn latest_package_picks_last_copying_line() {
        let log: Vec<String> = vec![
            "[00:00:00] doing install".into(),
            "[00:00:01] copying path '/nix/store/aaaa-hello-2.12.3' to 'local'...".into(),
            "[00:00:02] copying path '/nix/store/aaaa-world-1.0' to 'local'...".into(),
            "[00:00:03] some other line".into(),
        ];
        assert_eq!(latest_package(&log), Some("world-1.0"));
        assert_eq!(latest_package(&[]), None);
        // Building lines show the derivation being compiled, without .drv.
        let log: Vec<String> = vec![
            "copying path '/nix/store/aaaa-hello-2.12.3' from 'https://x'...".into(),
            "building '/nix/store/bbbb-loom-marker-1.0.drv'...".into(),
        ];
        assert_eq!(latest_package(&log), Some("loom-marker-1.0"));
        // Non-copying store references do not count.
        let log: Vec<String> = vec!["built /nix/store/aaaa-foo-1.0".into()];
        assert_eq!(latest_package(&log), None);
    }

    #[test]
    fn activity_panel_renders_live_rows() {
        use ratatui::Terminal;
        use ratatui::backend::TestBackend;

        let mut app = crate::app::App::new(std::path::PathBuf::from("/nonexistent-loom"));
        app.screen = crate::app::Screen::Installing;
        app.activities = vec![
            crate::app::Activity {
                id: 1,
                kind: "build".into(),
                name: "loom-marker-1.0".into(),
                started: std::time::Instant::now() - std::time::Duration::from_secs(5),
                done: 0,
                total: 0,
            },
            crate::app::Activity {
                id: 2,
                kind: "download".into(),
                name: "source.tar.gz".into(),
                started: std::time::Instant::now(),
                done: 51,
                total: 100,
            },
        ];
        let mut terminal = Terminal::new(TestBackend::new(80, 24)).unwrap();
        terminal
            .draw(|f| render_install(f, f.area(), &app))
            .unwrap();
        let buf = terminal.backend().buffer();
        let text: String = (0..buf.area.height)
            .map(|y| {
                (0..buf.area.width)
                    .map(|x| buf[(x, y)].symbol())
                    .collect::<String>()
            })
            .collect::<Vec<_>>()
            .join("\n");
        assert!(text.contains("Activity"), "{text}");
        assert!(text.contains("build"));
        assert!(text.contains("loom-marker-1.0"));
        assert!(text.contains("dl"));
        // Download row: glyph bar + exact byte numbers (51/100 B).
        assert!(text.contains("51B/100B"), "{text}");
        assert!(text.contains('░'), "bar track rendered: {text}");
        // Longest-running first: the 5s-old build precedes the fresh download.
        assert!(text.find("loom-marker-1.0").unwrap() < text.find("source.tar.gz").unwrap());
    }

    #[test]
    fn bytes_and_bar_formats() {
        assert_eq!(fmt_bytes(51), "51B");
        assert_eq!(fmt_bytes(2048), "2K");
        assert_eq!(fmt_bytes(12_900_000), "12.3M");
        assert_eq!(fmt_bytes(430_000_000), "410.1M");
        assert_eq!(fmt_bytes(2_000_000_000), "1.86G");
        // 0%, 50% (4 full cells), 100%, and a 1/8 boundary.
        assert_eq!(download_bar(0, 100), ("".into(), "░░░░░░░░".into()));
        assert_eq!(download_bar(50, 100), ("████".into(), "░░░░".into()));
        assert_eq!(download_bar(100, 100), ("████████".into(), "".into()));
        assert_eq!(download_bar(1, 64), ("▏".into(), "░░░░░░░".into()));
        assert_eq!(download_bar(9, 64), ("█▏".into(), "░░░░░░".into()));
        // Overshoot clamps; indeterminate total renders empty.
        assert_eq!(download_bar(200, 100), ("████████".into(), "".into()));
        assert_eq!(download_bar(5, 0), ("".into(), "░░░░░░░░".into()));
    }

    #[test]
    fn gauge_label_is_uniform_and_keeps_the_bar_behind_it() {
        use ratatui::Terminal;
        use ratatui::backend::TestBackend;
        // 52% fill puts the boundary inside the centred label. The label must
        // keep a uniform white foreground everywhere, while the bar keeps
        // showing through as the background on the filled side — no glyph
        // brighter than its neighbours and no black gap in the bar.
        let label = "52% · 7/11 · fetch 900/1000".to_string();
        let mut terminal = Terminal::new(TestBackend::new(80, 1)).unwrap();
        terminal
            .draw(|f| render_gauge(f, f.area(), 0.52, label.clone()))
            .unwrap();
        let buf = terminal.backend().buffer();
        let filled = (80.0_f64 * 0.52).round() as u16;
        let lw = label.chars().count() as u16;
        let start = (0..=buf.area.width.saturating_sub(lw))
            .find(|&x| {
                label
                    .chars()
                    .enumerate()
                    .all(|(i, ch)| buf[(x + i as u16, 0)].symbol().chars().eq([ch]))
            })
            .expect("label is rendered");
        let mut over_bar = 0;
        for x in start..start + lw {
            let cell = &buf[(x, 0)];
            assert_eq!(cell.fg, Color::White, "cell {x} ({:?}) fg", cell.symbol());
            let want_bg = if x < filled {
                over_bar += 1;
                theme::ACCENT
            } else {
                Color::Reset
            };
            assert_eq!(cell.bg, want_bg, "cell {x} ({:?}) bg", cell.symbol());
        }
        assert!(
            over_bar > 0,
            "label must overlap the filled bar in this test"
        );
    }

    #[test]
    fn summary_compacts_env_on_short_terminals_keeping_review_visible() {
        use crate::backend::{EnvCheck, ValidationReport};
        use ratatui::Terminal;
        use ratatui::backend::TestBackend;

        let mut app = crate::app::App::new(std::path::PathBuf::from("/nonexistent-loom"));
        app.screen = crate::app::Screen::Summary;
        app.answers.disk = "/dev/disk/by-id/nvme-TEST".into();
        app.validation = Some(ValidationReport {
            ok: true,
            errors: Vec::new(),
        });
        app.env_checks = Some(
            (0..8)
                .map(|i| EnvCheck {
                    id: format!("c{i}"),
                    label: format!("Check {i}"),
                    ok: true,
                    detail: "detail".into(),
                    fatal: true,
                })
                .collect(),
        );
        let mut terminal = Terminal::new(TestBackend::new(80, 24)).unwrap();
        terminal.draw(|f| draw(f, &app)).unwrap();
        let buf = terminal.backend().buffer();
        let text: String = (0..buf.area.height)
            .map(|y| {
                (0..buf.area.width)
                    .map(|x| buf[(x, y)].symbol())
                    .collect::<String>()
            })
            .collect::<Vec<_>>()
            .join("\n");
        // 80x24 放不下完整环境面板，压成一行后 Review/校验/确认框都还在。
        assert!(text.contains("all 8 checks passed"), "{text}");
        assert!(text.contains("Security"), "{text}");
        assert!(text.contains("validation: ok"), "{text}");
        assert!(text.contains("type ERASE"), "{text}");
        assert!(
            !text.contains("Check 7"),
            "full env list should be compacted: {text}"
        );
    }

    #[test]
    fn log_line_keeps_error_warning_colors_and_bold_package() {
        let err = log_line("ERROR: fake disko failure");
        assert_eq!(err.spans.len(), 1);
        assert_eq!(err.spans[0].style, theme::danger());
        // nix 自己的小写 error: 也要标红。
        let nix_err = log_line("error: public key is not valid");
        assert_eq!(nix_err.spans[0].style, theme::danger());
        let warn = log_line("[00:00:00] warning: low memory");
        assert_eq!(warn.spans[0].style, theme::warn());
        let pkg = log_line("copying path '/nix/store/aaaa-hello-2.12.3' to 'local'...");
        assert_eq!(pkg.spans.len(), 3);
        assert_eq!(pkg.spans[0].style, theme::hint());
        assert_eq!(pkg.spans[1].content, "hello-2.12.3");
        assert!(pkg.spans[1].style.add_modifier.contains(Modifier::BOLD));
        assert_eq!(pkg.spans[2].style, theme::hint());
    }
}
