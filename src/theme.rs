//! M3 visual theme: a small palette + style helpers.
//!
//! HARD CONSTRAINT: indexed terminal colors only — Loom must render on the
//! Linux console of a NixOS live ISO. No truecolor, no nerd-font glyphs, no
//! braille; the spinner stays ASCII. Rounded borders and ✓ ✗ ▶ ○ – need the
//! bundled console font (nixos-config installer/fonts/loom-console.psfu,
//! loaded by install.sh --loom via setfont): the stock kernel CP437 font —
//! and every kbd/terminus console font — lacks those glyphs. Accent cyan,
//! success green, warning yellow, danger red, hints dark gray; the footer
//! keybar is a light strip with dark text (the console attribute byte has
//! only 3 background bits, so a dark-gray strip would wrap to black).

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

/// Progress gauge label: uniform white on the default background. The label
/// is drawn over the gauge separately from `Gauge` (see `ui::render_gauge`):
/// the widget's built-in label inverts fg/bg on the cells inside the filled
/// part, so a label straddling the fill boundary renders one glyph brighter
/// (white on a cyan highlight) than its neighbours. The explicit `Reset`
/// background also clears the inverted centre cell `Gauge` leaves behind
/// when given an empty label.
pub fn gauge_label() -> Style {
    Style::default().fg(Color::White).bg(Color::Reset)
}

/// Footer keybar background: a light raised strip (console bg is 3 bits,
/// so only colors 0–7 work; Gray reads as the light bar of graphical TUIs).
pub const KEYBAR_BG: Color = Color::Gray;

/// Keycap in the footer bar: bold blue on the light strip.
pub fn key() -> Style {
    Style::default()
        .fg(Color::Blue)
        .bg(KEYBAR_BG)
        .add_modifier(Modifier::BOLD)
}

/// Footer label: dark text on the light strip (max console contrast).
pub fn key_label() -> Style {
    Style::default().fg(Color::Black).bg(KEYBAR_BG)
}

/// Bare strip cell (padding / separators).
pub fn keybar_pad() -> Style {
    Style::default().bg(KEYBAR_BG)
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
