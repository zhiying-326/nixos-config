//! `loom backend`: installer backend commands (migration from installer/backend.sh).
//!
//! Phase 1 moves the `plan` query into Rust; the bash backend still owns the
//! install orchestration. backend.sh probes `loom backend plan --help` and
//! delegates when available, keeping the old bash plan as a fallback.

use std::path::PathBuf;

use anyhow::{Context, Result, bail};
use serde_json::{Value, json};

pub const PROTOCOL: &str = "1.4";

pub fn main<I: Iterator<Item = String>>(mut args: I) -> Result<()> {
    let Some(command) = args.next() else {
        bail!("loom backend needs a subcommand (plan; see --help)");
    };
    match command.as_str() {
        "plan" => plan_cmd(args),
        "-h" | "--help" => {
            println!("loom backend — installer backend commands");
            println!("usage: loom backend <subcommand> ...");
            println!(
                "  plan --config FILE [--dry-run] --json  install step plan (protocol {PROTOCOL})"
            );
            Ok(())
        }
        other => bail!("unknown backend subcommand: {other} (see --help)"),
    }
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
    if mesh {
        steps.push(step("agekey", "Copy age key", 1));
    }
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
        assert_eq!(weights, [1, 1, 2, 4, 10, 6, 1, 66, 1, 4, 3]);
    }
}
