mod app;
mod backend;
mod backend_cmd;
mod install_cmd;
mod mesh;
mod nixjson;
mod relay;
mod theme;
mod ui;

use std::io::{self, Stdout};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use anyhow::{Context, Result, bail};
use ratatui::Terminal;
use ratatui::backend::CrosstermBackend;
use ratatui::crossterm::event::{self};
use ratatui::crossterm::execute;
use ratatui::crossterm::terminal::{
    EnterAlternateScreen, LeaveAlternateScreen, disable_raw_mode, enable_raw_mode,
};

use crate::app::{App, Screen};

type Tui = Terminal<CrosstermBackend<Stdout>>;

fn main() -> Result<()> {
    // Non-TUI modes used by the installer: `backend`/query aliases and the
    // install flags (`--config ...`) that turn this same binary into the
    // backend executable.
    let args: Vec<String> = std::env::args().skip(1).collect();
    let first = args.first().map(String::as_str);
    if first == Some("backend") {
        return backend_cmd::main(args.into_iter().skip(1));
    }
    if matches!(
        first,
        Some("list-disks" | "preflight" | "validate" | "plan")
    ) {
        return backend_cmd::main(args.into_iter());
    }
    if args.iter().any(|a| is_install_flag(a)) {
        return install_cmd::main(args.into_iter());
    }
    let backend = backend_path_from_args(args)?;
    // On a Linux VT the stock kernel font lacks ╭╮╰╯/✓/✗. install.sh loads
    // the bundled font for the curl|bash entry point, but Loom is also run
    // directly (`nix develop -c loom --backend …`); do it here too, while the
    // normal screen is still active. `setfont` fails harmlessly on a pty
    // (graphical terminal / ssh), so a failed attempt stays silent.
    load_console_font(&backend);
    // Load disks before entering the TUI so any backend stderr lands on the
    // normal screen, not the alternate screen.
    let app = App::new(backend);
    let mut terminal = init_terminal().context("failed to initialize terminal")?;
    let result = run(&mut terminal, app);
    // Always restore the terminal, even if the app errored.
    restore_terminal(&mut terminal).ok();
    result
}

/// True for flags that select the unattended install backend mode.
fn is_install_flag(arg: &str) -> bool {
    matches!(
        arg,
        "--config"
            | "--dry-run"
            | "--progress"
            | "--yes-erase"
            | "--disk"
            | "--hostname"
            | "--encrypt"
            | "--profile"
            | "--virtualisation"
            | "--mesh"
            | "--mesh-ipv4"
            | "--age-key"
            | "--mesh-age-key"
    )
}

/// Backend location: --backend PATH > $LOOM_BACKEND > ~/nixos-config/installer/bin/loom.
fn backend_path_from_args(args: Vec<String>) -> Result<PathBuf> {
    let mut args = args.into_iter();
    let mut backend = None;
    while let Some(a) = args.next() {
        match a.as_str() {
            "--backend" => {
                backend = Some(PathBuf::from(
                    args.next().context("--backend needs a path")?,
                ));
            }
            "-V" | "--version" => {
                println!("loom {}", env!("CARGO_PKG_VERSION"));
                std::process::exit(0);
            }
            "-h" | "--help" => {
                println!("loom — weave your system (ratatui installer frontend)");
                println!("usage: loom [--backend PATH]");
                println!("  --backend PATH  backend executable (default: $LOOM_BACKEND or");
                println!("                  ~/nixos-config/installer/bin/loom)");
                println!("  -V, --version   print version");
                println!("  LOOM_CONSOLE_FONT  console font loaded on a Linux VT (default:");
                println!("                  <backend dir>/fonts/loom-console.psfu)");
                println!("  LOOM_FONT_SCALE    1/2: force console font size (default: auto —");
                println!("                  native 16x32 font on framebuffers >= 1200px tall)");
                std::process::exit(0);
            }
            other => bail!("unknown argument: {other} (see --help)"),
        }
    }
    if let Some(b) = backend {
        return Ok(b);
    }
    if let Ok(b) = std::env::var("LOOM_BACKEND") {
        return Ok(PathBuf::from(b));
    }
    let home = std::env::var("HOME").context("HOME not set; pass --backend")?;
    Ok(PathBuf::from(home).join("nixos-config/installer/bin/loom"))
}

/// Default console fonts: `installer/fonts/loom-console.psfu` (8x16) and
/// `loom-console-16x32.psfu` (native Spleen 16x32 for HiDPI — smooth arcs,
/// no `setfont -d` pixel doubling). The backend is `installer/bin/loom`
/// (or `installer/backend.sh` for older checkouts), so step out of `bin/`
/// when present.
fn default_console_font_path(backend: &Path, scale: u32) -> PathBuf {
    let dir = backend.parent().unwrap_or_else(|| Path::new("."));
    let dir = if dir.file_name().and_then(|n| n.to_str()) == Some("bin") {
        dir.parent().unwrap_or(dir)
    } else {
        dir
    };
    let name = if scale == 2 {
        "loom-console-16x32.psfu"
    } else {
        "loom-console.psfu"
    };
    dir.join("fonts").join(name)
}

fn console_font_path(backend: &Path, scale: u32) -> PathBuf {
    match std::env::var_os("LOOM_CONSOLE_FONT") {
        Some(path) => PathBuf::from(path),
        None => default_console_font_path(backend, scale),
    }
}

/// Pixel height of the primary framebuffer (EFI/simpledrm fbcon on the live
/// ISO), e.g. "2560,1600" in /sys/class/graphics/fb0/virtual_size.
fn framebuffer_height() -> Option<u32> {
    let text = std::fs::read_to_string("/sys/class/graphics/fb0/virtual_size").ok()?;
    text.trim()
        .split_once(',')
        .and_then(|(_, h)| h.trim().parse().ok())
}

/// The bundled font is 8x16: fine on 1080p, but physically tiny on HiDPI
/// laptop panels (2560x1600 -> 320x100 cells). Switch to the native 16x32
/// variant once the framebuffer is >= 1200px tall; 4K at 16x32 still gives
/// 240x67 cells, the classic 1080p layout.
fn scale_for_height(height: Option<u32>) -> u32 {
    match height {
        Some(h) if h >= 1200 => 2,
        _ => 1,
    }
}

/// LOOM_FONT_SCALE=1/2 forces the scale; otherwise auto-detect.
fn font_scale() -> u32 {
    match std::env::var("LOOM_FONT_SCALE").as_deref() {
        Ok("1") => 1,
        Ok("2") => 2,
        _ => scale_for_height(framebuffer_height()),
    }
}

/// Load the console font when the process is attached to a real VT. On a
/// pty `setfont` cannot open the console and exits non-zero; that is the
/// normal case for a graphical terminal or ssh, so both streams are nulled
/// and the status ignored. Missing font or missing `setfont` is a no-op.
fn load_console_font(backend: &Path) {
    let scale = font_scale();
    let mut path = console_font_path(backend, scale);
    // Old checkout without the 16x32 variant: fall back to the 8x16 font
    // (small but correct glyphs) instead of failing.
    if scale == 2 && !path.exists() {
        path = console_font_path(backend, 1);
    }
    // canonicalize also resolves a relative backend/font path against the
    // current directory; a missing font is a no-op.
    let Ok(font) = path.canonicalize() else {
        return;
    };
    // PATH normally has setfont (nix develop keeps the live ISO's system
    // path); the absolute fallbacks cover a devShell that drops it.
    let setfonts = [
        "setfont",
        "/run/current-system/sw/bin/setfont",
        "/usr/bin/setfont",
        "/bin/setfont",
    ];
    for exe in setfonts {
        let ok = std::process::Command::new(exe)
            .arg(&font)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .is_ok_and(|status| status.success());
        if ok {
            break;
        }
    }
}

fn init_terminal() -> Result<Tui> {
    enable_raw_mode()?;
    let mut stdout = io::stdout();
    execute!(stdout, EnterAlternateScreen)?;
    // Restore the terminal before the default panic hook prints, so a panic
    // never leaves the user's shell in raw mode / alternate screen.
    let default_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let _ = disable_raw_mode();
        let _ = execute!(io::stdout(), LeaveAlternateScreen);
        default_hook(info);
    }));
    Ok(Terminal::new(CrosstermBackend::new(stdout))?)
}

fn restore_terminal(terminal: &mut Tui) -> Result<()> {
    disable_raw_mode()?;
    execute!(terminal.backend_mut(), LeaveAlternateScreen)?;
    terminal.show_cursor()?;
    Ok(())
}

fn run(terminal: &mut Tui, mut app: App) -> Result<()> {
    loop {
        terminal.draw(|frame| ui::draw(frame, &app))?;

        // Advance spinner/elapsed animation even without key events.
        app.tick();
        // While installing, drain progress events from the backend worker
        // thread and keep rendering the progress panel (the TUI stays up).
        if app.screen == Screen::Installing {
            app.drain_install();
        }
        // Env-check worker result (Summary preflight), same pattern.
        app.drain_env();

        if event::poll(Duration::from_millis(250))? {
            let ev = event::read()?;
            app.handle_event(ev)?;
        }
        if app.should_quit {
            break;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hidpi_framebuffer_doubles_the_font() {
        assert_eq!(scale_for_height(Some(1600)), 2);
        assert_eq!(scale_for_height(Some(1440)), 2);
        assert_eq!(scale_for_height(Some(2160)), 2);
        assert_eq!(scale_for_height(Some(1200)), 2);
        assert_eq!(scale_for_height(Some(1080)), 1);
        assert_eq!(scale_for_height(Some(768)), 1);
        assert_eq!(scale_for_height(None), 1);
    }

    #[test]
    fn console_font_sits_next_to_the_backend() {
        assert_eq!(
            default_console_font_path(Path::new("/repo/installer/backend.sh"), 1),
            PathBuf::from("/repo/installer/fonts/loom-console.psfu")
        );
        assert_eq!(
            default_console_font_path(Path::new("/repo/installer/bin/loom"), 1),
            PathBuf::from("/repo/installer/fonts/loom-console.psfu")
        );
        assert_eq!(
            default_console_font_path(Path::new("/repo/installer/bin/loom"), 2),
            PathBuf::from("/repo/installer/fonts/loom-console-16x32.psfu")
        );
        assert_eq!(
            default_console_font_path(Path::new("backend.sh"), 1),
            PathBuf::from("fonts/loom-console.psfu")
        );
    }
}
