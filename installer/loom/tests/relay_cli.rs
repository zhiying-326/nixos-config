//! CLI regression for `loom relay`: CR/LF framing, log file, fetch/build
//! progress events. Replaces the old scripts/test-relay.sh.

use std::io::Write;
use std::process::{Command, Stdio};

#[test]
fn relay_emits_log_and_progress() {
    let bin = env!("CARGO_BIN_EXE_loom");
    let dir = std::env::temp_dir().join(format!(
        "loom-relay-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let log = dir.join("log");
    let input = "\
these 2 paths will be fetched
copying path '/nix/store/aaaa-hello-1.0' from 'https://cache.nixos.org'...
this path will be fetched
copying path '/nix/store/aaaa-world-1.0' to 'local'
these 1 derivations will be built
building '/nix/store/bbbb-marker-1.0.drv'...
";
    let mut child = Command::new(bin)
        .args(["relay", "--step", "install", "--log"])
        .arg(&log)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("spawn loom relay");
    child
        .stdin
        .take()
        .unwrap()
        .write_all(input.as_bytes())
        .unwrap();
    let out = child.wait_with_output().unwrap();
    assert!(out.status.success(), "relay exit: {:?}", out.status);

    let events: Vec<serde_json::Value> = String::from_utf8(out.stdout)
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    let progress: Vec<String> = events
        .iter()
        .filter(|e| e["type"] == "progress")
        .map(|e| {
            format!(
                "{}:{}/{}",
                e["phase"].as_str().unwrap(),
                e["done"].as_u64().unwrap(),
                e["total"].as_u64().unwrap()
            )
        })
        .collect();
    assert_eq!(
        progress,
        [
            "fetch:0/2",
            "fetch:1/2",
            "fetch:1/3",
            "fetch:2/3",
            "build:0/1",
            "build:1/1"
        ]
    );
    assert_eq!(
        events.iter().filter(|e| e["type"] == "log").count(),
        6,
        "log events: {events:?}"
    );

    let logged = std::fs::read_to_string(&log).unwrap();
    assert_eq!(logged.lines().count(), 6);
    assert!(logged.lines().all(|l| l.starts_with('[')));
    assert!(logged.contains("these 2 paths will be fetched"));
    let _ = std::fs::remove_dir_all(&dir);
}
