//! Rendering. Pure function of `&App` — no state lives here.
//!
//! Layout: header (title + step) / body (screen widget) / error line / footer
//! (key hints). Text fields use tui-input's official scroll + cursor pattern.

use ratatui::Frame;
use ratatui::layout::{Alignment, Constraint, Layout, Rect};
use ratatui::style::{Color, Modifier, Style, Stylize};
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, Gauge, List, ListItem, ListState, Paragraph};
use tui_input::Input;

use crate::app::{App, PassPhase, Screen, StepStatus};

pub fn draw(frame: &mut Frame, app: &App) {
    let area = frame.area();
    let [header, body, err, footer] = Layout::vertical([
        Constraint::Length(1),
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
    let [left, right] =
        Layout::horizontal([Constraint::Min(0), Constraint::Length(12)]).areas(area);
    frame.render_widget(
        Paragraph::new(Line::from(vec!["Loom".bold(), " · NixOS installer".dim()])),
        left,
    );
    let step = if app.screen == Screen::Done {
        "done".to_string()
    } else if app.screen == Screen::Installing {
        if app.install_ok == Some(false) {
            "failed".to_string()
        } else {
            "installing".to_string()
        }
    } else {
        let (n, total) = app.step_number();
        format!("[{n}/{total}]")
    };
    frame.render_widget(
        Paragraph::new(step.dim()).alignment(Alignment::Right),
        right,
    );
}

fn render_body(frame: &mut Frame, area: Rect, app: &App) {
    match app.screen {
        Screen::Disk => render_disk(frame, area, app),
        Screen::Encrypt => render_toggle(
            frame,
            area,
            "Enable LUKS full-disk encryption? (recommended)",
            app.answers.encrypt,
        ),
        Screen::Mesh => render_toggle(
            frame,
            area,
            "Install mesh (mihomo + EasyTier)? Requires an age key",
            app.answers.mesh,
        ),
        Screen::Hostname => render_text(
            frame,
            area,
            "Hostname (also the flake host name)",
            &app.hostname_input,
            false,
            "hostname",
        ),
        Screen::AgeKey => render_text(
            frame,
            area,
            "Path to the age key (USB stick or mount point)",
            &app.age_input,
            false,
            "age key path",
        ),
        Screen::MeshIpv4 => render_text(
            frame,
            area,
            "EasyTier static IPv4 (CIDR; wujie14=.1, vm=.2, Arch=.3, new nodes from .4)",
            &app.ipv4_input,
            false,
            "IPv4 CIDR",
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
        Screen::Done => render_done(frame, area),
    }
}

fn question(area: Rect, text: &str) -> (Rect, Rect) {
    let [q, rest] = Layout::vertical([Constraint::Length(3), Constraint::Min(0)]).areas(area);
    let _ = text;
    (q, rest)
}

fn render_question(frame: &mut Frame, area: Rect, text: &str) {
    frame.render_widget(
        Paragraph::new(text)
            .block(Block::bordered().border_style(Style::default().fg(Color::DarkGray))),
        area,
    );
}

fn render_disk(frame: &mut Frame, area: Rect, app: &App) {
    let (q, list_area) = question(area, "");
    render_question(
        frame,
        q,
        "Select the target disk (the WHOLE disk will be erased)",
    );

    if let Some(e) = &app.disk_list_error {
        frame.render_widget(
            Paragraph::new(format!("failed to list disks: {e}").red()).block(Block::bordered()),
            list_area,
        );
        return;
    }
    if app.disks.is_empty() {
        frame.render_widget(
            Paragraph::new("no usable target disk (live boot disk / zram / dm excluded)")
                .block(Block::bordered()),
            list_area,
        );
        return;
    }

    let items: Vec<ListItem> = app
        .disks
        .iter()
        .map(|d| {
            ListItem::new(vec![
                Line::from(format!("{}  {}  ({})", d.model, d.size, d.serial)),
                Line::from(d.path.clone()).dim(),
            ])
        })
        .collect();
    let list = List::new(items)
        .block(Block::bordered())
        .highlight_style(
            Style::default()
                .bg(Color::DarkGray)
                .add_modifier(Modifier::BOLD),
        )
        .highlight_symbol("> ");
    let mut state = ListState::default().with_selected(Some(app.disk_sel));
    frame.render_stateful_widget(list, list_area, &mut state);
}

fn render_toggle(frame: &mut Frame, area: Rect, text: &str, value: bool) {
    let (q, rest) = question(area, "");
    render_question(frame, q, text);
    let [choice, _] = Layout::vertical([Constraint::Length(3), Constraint::Min(0)]).areas(rest);
    let yes = if value {
        " yes ".bold().on_dark_gray()
    } else {
        " yes ".dim()
    };
    let no = if value {
        " no ".dim()
    } else {
        " no ".bold().on_dark_gray()
    };
    frame.render_widget(
        Paragraph::new(Line::from(vec![yes, "   ".into(), no]))
            .block(Block::bordered().border_style(Style::default().fg(Color::DarkGray))),
        choice,
    );
}

fn render_text(
    frame: &mut Frame,
    area: Rect,
    text: &str,
    input: &Input,
    masked: bool,
    title: &str,
) {
    let (q, rest) = question(area, "");
    render_question(frame, q, text);
    let [input_area, _] = Layout::vertical([Constraint::Length(3), Constraint::Min(0)]).areas(rest);
    render_input(frame, input_area, input, masked, title);
}

fn render_password(frame: &mut Frame, area: Rect, text: &str, app: &App) {
    let (q, rest) = question(area, "");
    let suffix = if app.pass_phase == PassPhase::Repeat {
        " (repeat)"
    } else {
        ""
    };
    render_question(frame, q, &format!("{text}{suffix}"));
    let [input_area, _] = Layout::vertical([Constraint::Length(3), Constraint::Min(0)]).areas(rest);
    let active = if app.pass_phase == PassPhase::First {
        &app.pass_first
    } else {
        &app.pass_repeat
    };
    render_input(frame, input_area, active, true, "password");
}

/// tui-input's official rendering: horizontal scroll + explicit cursor.
fn render_input(frame: &mut Frame, area: Rect, input: &Input, masked: bool, title: &str) {
    let width = area.width.max(3) - 3;
    let scroll = input.visual_scroll(width as usize);
    let value = if masked {
        "*".repeat(input.value().chars().count())
    } else {
        input.value().to_string()
    };
    let para = Paragraph::new(value)
        .scroll((0, scroll as u16))
        .block(Block::bordered().title(title));
    frame.render_widget(para, area);
    let cursor = if masked {
        input.value().chars().count()
    } else {
        input.visual_cursor()
    };
    let x = cursor.max(scroll) - scroll + 1;
    frame.set_cursor_position((area.x + x as u16, area.y + 1));
}

fn render_summary(frame: &mut Frame, area: Rect, app: &App) {
    let a = &app.answers;
    let profile = if a.mesh { "desktop + mesh" } else { "desktop" };
    let mut lines = vec![
        Line::from(format!("Target disk: {}", a.disk)),
        Line::from(format!("LUKS encryption: {}", a.encrypt)),
        Line::from(format!("Hostname: {}", a.hostname)),
        Line::from(format!("Profile: {profile}")),
    ];
    if a.mesh {
        lines.push(Line::from(format!("mesh IPv4: {}", a.mesh_ipv4)));
        lines.push(Line::from(format!("age key: {}", a.age_key)));
    }
    lines.push(Line::from(""));
    if let Some(report) = &app.validation {
        if report.ok {
            lines.push(Line::from("validation: ok".green()));
        } else {
            lines.push(Line::from(
                "validation errors (Esc to go back and fix):".red(),
            ));
            for e in &report.errors {
                lines.push(Line::from(format!("  [{}] {}", e.field, e.msg).red()));
            }
        }
    }

    let [info, confirm] = Layout::vertical([Constraint::Min(0), Constraint::Length(3)]).areas(area);
    frame.render_widget(
        Paragraph::new(lines).block(Block::bordered().title("Summary — review before wiping")),
        info,
    );
    render_input(
        frame,
        confirm,
        &app.erase_input,
        false,
        "type ERASE to confirm",
    );
}

fn render_install(frame: &mut Frame, area: Rect, app: &App) {
    let resolved = app
        .steps
        .iter()
        .filter(|s| matches!(s.status, StepStatus::Done | StepStatus::Skipped))
        .count();
    let total = app.steps.len().max(1);
    let [steps_area, gauge_area, log_area] = Layout::vertical([
        Constraint::Length(app.steps.len() as u16 + 2),
        Constraint::Length(1),
        Constraint::Min(0),
    ])
    .areas(area);

    let lines: Vec<Line> = app
        .steps
        .iter()
        .map(|s| {
            let (sym, style) = match s.status {
                StepStatus::Done => ("✓", Style::default().green()),
                StepStatus::Running => ("▶", Style::default().yellow()),
                StepStatus::Skipped => ("–", Style::default().dark_gray()),
                StepStatus::Failed => ("✗", Style::default().red()),
                StepStatus::Pending => ("○", Style::default().dark_gray()),
            };
            Line::from(vec![
                Span::styled(format!("{sym} "), style),
                Span::styled(s.label.clone(), style),
            ])
        })
        .collect();
    frame.render_widget(
        Paragraph::new(lines)
            .block(Block::bordered().title(format!(" Installing {} ", app.answers.hostname))),
        steps_area,
    );

    let gauge = Gauge::default()
        .ratio(resolved as f64 / total as f64)
        .gauge_style(Style::default().fg(Color::Green))
        .label(format!("{resolved}/{total}"));
    frame.render_widget(gauge, gauge_area);

    let height = log_area.height.saturating_sub(2) as usize;
    let start = app.install_log.len().saturating_sub(height);
    let log_lines: Vec<Line> = app.install_log[start..]
        .iter()
        .map(|l| Line::from(l.clone().dim()))
        .collect();
    frame.render_widget(
        Paragraph::new(log_lines).block(Block::bordered().title(" Log ")),
        log_area,
    );
}

fn render_done(frame: &mut Frame, area: Rect) {
    // Only reached on success; failures stay on the progress panel for review.
    let card = area.centered(Constraint::Length(60), Constraint::Length(5));
    frame.render_widget(
        Paragraph::new(vec![
            Line::from(""),
            Line::from(Span::styled(
                "Installation complete. Reboot into the new system?",
                Style::default().green(),
            )),
            Line::from(""),
            Line::from("Enter: reboot    Esc/q: quit".dim()),
        ])
        .alignment(Alignment::Center)
        .block(Block::bordered().title(" Loom ")),
        card,
    );
}

fn render_error(frame: &mut Frame, area: Rect, app: &App) {
    if let Some(e) = &app.error {
        frame.render_widget(
            Paragraph::new(e.as_str().red()).alignment(Alignment::Center),
            area,
        );
    }
}

fn render_footer(frame: &mut Frame, area: Rect, app: &App) {
    let hint = match app.screen {
        Screen::Disk => "↑/↓ select · Enter confirm · Esc quit",
        Screen::Encrypt | Screen::Mesh => "←/→/space toggle · y/n · Enter next · Esc back",
        Screen::Hostname | Screen::AgeKey | Screen::MeshIpv4 => {
            "type value · Enter next · Esc back"
        }
        Screen::LuksPass | Screen::WzyPass | Screen::RootPass => {
            "type password · Enter next · Esc back"
        }
        Screen::Summary => "type ERASE · Enter install · Esc back",
        Screen::Installing => {
            if app.install_ok == Some(false) {
                "installation failed — review the log · Esc/q quit"
            } else {
                "installing… please wait (quit disabled until finished)"
            }
        }
        Screen::Done => "Enter reboot · Esc/q quit",
    };
    frame.render_widget(
        Paragraph::new(Line::from(vec![hint.dim(), "   Ctrl-C quit".dim()]))
            .alignment(Alignment::Center),
        area,
    );
}
