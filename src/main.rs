mod app;
mod backend;
mod theme;
mod ui;

use std::io::{self, Stdout};
use std::path::PathBuf;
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
    let backend = backend_path_from_args()?;
    // Load disks before entering the TUI so any backend stderr lands on the
    // normal screen, not the alternate screen.
    let app = App::new(backend);
    let mut terminal = init_terminal().context("failed to initialize terminal")?;
    let result = run(&mut terminal, app);
    // Always restore the terminal, even if the app errored.
    restore_terminal(&mut terminal).ok();
    result
}

/// Backend location: --backend PATH > $LOOM_BACKEND > ~/nixos-config/installer/backend.sh.
fn backend_path_from_args() -> Result<PathBuf> {
    let mut args = std::env::args().skip(1);
    let mut backend = None;
    while let Some(a) = args.next() {
        match a.as_str() {
            "--backend" => {
                backend = Some(PathBuf::from(
                    args.next().context("--backend needs a path")?,
                ));
            }
            "-h" | "--help" => {
                println!("loom — weave your system (ratatui installer frontend)");
                println!("usage: loom [--backend PATH]");
                println!("  --backend PATH  backend executable (default: $LOOM_BACKEND or");
                println!("                  ~/nixos-config/installer/backend.sh)");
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
    Ok(PathBuf::from(home).join("nixos-config/installer/backend.sh"))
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
