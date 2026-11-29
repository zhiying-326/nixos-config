//! M3 visual theme: a small palette + style helpers.
//!
//! HARD CONSTRAINT: indexed terminal colors only — Loom must render on the
//! Linux console of a NixOS live ISO. No truecolor, no nerd-font glyphs, no
//! braille. The symbols ✓ ✗ ▶ ○ – are console-proven (M2); the spinner stays
//! ASCII. Rounded borders everywhere; accent cyan, success green, warning
//! yellow, danger red, hints dark gray.

use ratatui::style::{Color, Modifier, Style};
use ratatui::widgets::{Block, BorderType, Borders, Padding};

/// Brand / selection / current stage.
pub const ACCENT: Color = Color::Cyan;
/// Softer accent for secondary highlights.
pub const ACCENT_SOFT: Color = Color::LightCyan;
/// Success.
pub const OK: Color = Color::Green;
/// Non-fatal warnings.
pub const WARN: Color = Color::Yellow;
/// Fatal errors / destructive actions.
pub const DANGER: Color = Color::Red;
/// Hints, borders, future stages.
pub const HINT: Color = Color::DarkGray;
/// Informational badge (SATA).
pub const INFO: Color = Color::Blue;

/// ASCII spinner frames (console-safe; never braille/unicode spinners).
pub const SPINNER: [&str; 4] = ["|", "/", "-", "\\"];

pub fn accent() -> Style {
    Style::default().fg(ACCENT)
}

pub fn accent_bold() -> Style {
    accent().add_modifier(Modifier::BOLD)
}

/// Softer accent for secondary highlights (e.g. the woven hostname).
pub fn accent_soft() -> Style {
    Style::default().fg(ACCENT_SOFT)
}

pub fn ok() -> Style {
    Style::default().fg(OK)
}

pub fn ok_bold() -> Style {
    ok().add_modifier(Modifier::BOLD)
}

pub fn warn() -> Style {
    Style::default().fg(WARN)
}

pub fn danger() -> Style {
    Style::default().fg(DANGER)
}

pub fn danger_bold() -> Style {
    danger().add_modifier(Modifier::BOLD)
}

pub fn hint() -> Style {
    Style::default().fg(HINT)
}

/// Past-stage green, softened.
pub fn past() -> Style {
    ok().add_modifier(Modifier::DIM)
}

/// Selected segment of a toggle: black on cyan, bold.
pub fn segment_on() -> Style {
    Style::default()
        .fg(Color::Black)
        .bg(ACCENT)
        .add_modifier(Modifier::BOLD)
}

/// Unselected segment / de-emphasized text.
pub fn segment_off() -> Style {
    Style::default().fg(Color::Gray).add_modifier(Modifier::DIM)
}

/// Rounded card with a dim border — the base container for every panel.
pub fn card() -> Block<'static> {
    Block::new()
        .borders(Borders::ALL)
        .border_type(BorderType::Rounded)
        .border_style(hint())
}

/// Rounded card whose border + title carry a style (e.g. red danger confirm).
pub fn card_styled(style: Style) -> Block<'static> {
    Block::new()
        .borders(Borders::ALL)
        .border_type(BorderType::Rounded)
        .border_style(style)
        .title_style(style)
}

/// Card for plain text content: one cell of horizontal breathing room.
/// (Input cards stay unpadded — the cursor math assumes text at x+1.)
pub fn card_inner() -> Block<'static> {
    card().padding(Padding::horizontal(1))
}
