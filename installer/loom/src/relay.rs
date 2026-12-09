//! In-process relay for install command output.
//!
//! The installer runs long commands (disko/nixos-install) and, in
//! `--progress` mode, feeds their merged stdout+stderr here: CR and LF both
//! split lines, control bytes are dropped, every line is logged with a local
//! timestamp, and nix's fetch/build headers and counters become progress
//! events (including clamping to the batch total).

use std::io::{Read, Write};
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::Result;

use crate::nixjson::NixJson;

/// Progress state and parsers for one running step.
pub(crate) struct Relay {
    step: String,
    fetch_done: u64,
    fetch_total: u64,
    build_done: u64,
    build_total: u64,
    /// nix `--log-format internal-json` state (auto-detected per line).
    nix: NixJson,
}

impl Relay {
    pub(crate) fn new(step: String) -> Self {
        Self {
            nix: NixJson::new(step.clone()),
            step,
            fetch_done: 0,
            fetch_total: 0,
            build_done: 0,
            build_total: 0,
        }
    }

    pub(crate) fn stream<R: Read, O: Write, L: Write>(
        &mut self,
        input: &mut R,
        out: &mut O,
        log: &mut L,
    ) -> Result<()> {
        let mut buf = [0u8; 8192];
        let mut line = Vec::new();
        loop {
            let n = input.read(&mut buf)?;
            if n == 0 {
                break;
            }
            for &byte in &buf[..n] {
                if byte == b'\r' || byte == b'\n' {
                    self.line(&line, out, log)?;
                    line.clear();
                } else if keep_byte(byte) {
                    line.push(byte);
                }
            }
        }
        self.line(&line, out, log)?;
        Ok(())
    }

    pub(crate) fn line<O: Write, L: Write>(
        &mut self,
        raw: &[u8],
        out: &mut O,
        log: &mut L,
    ) -> Result<()> {
        if raw.is_empty() {
            return Ok(());
        }
        let line = String::from_utf8_lossy(raw);
        // nix internal-json mode: `@nix {…}` events carry structured
        // activities/progress; everything else (disko, bash) stays text.
        if let Some(payload) = line.strip_prefix("@nix ") {
            return self.nix.line(payload, out, log);
        }
        let stamped = format!("[{}] {}", timestamp(), line);
        writeln!(log, "{stamped}")?;
        let mut events = vec![serde_json::json!({"type": "log", "line": stamped})];
        if let Some(progress) = self.progress(&line) {
            events.push(progress);
        }
        for event in events {
            writeln!(out, "{}", serde_json::to_string(&event)?)?;
        }
        out.flush()?;
        Ok(())
    }

    /// Parse one nix output line; `None` when it is not a progress line.
    fn progress(&mut self, line: &str) -> Option<serde_json::Value> {
        let phase = if let Some(n) = header_count(line, " paths will be fetched") {
            self.fetch_total += n;
            "fetch"
        } else if line.starts_with("this path will be fetched") {
            self.fetch_total += 1;
            "fetch"
        } else if let Some(n) = header_count(line, " derivations will be built") {
            self.build_total += n;
            "build"
        } else if line.starts_with("this derivation will be built") {
            self.build_total += 1;
            "build"
        } else if line.starts_with("copying path '") && line.contains(" from 'http") {
            self.fetch_done += 1;
            "fetch"
        } else if line.starts_with("building '") {
            self.build_done += 1;
            "build"
        } else if line.starts_with("copying path '") && line.contains(" to '") {
            self.fetch_done += 1;
            "fetch"
        } else {
            return None;
        };
        let (done, total) = match phase {
            "fetch" => (&mut self.fetch_done, &mut self.fetch_total),
            _ => (&mut self.build_done, &mut self.build_total),
        };
        if *total > 0 && *done > *total {
            *done = *total;
        }
        Some(serde_json::json!({
            "type": "progress",
            "id": &self.step,
            "phase": phase,
            "done": *done,
            "total": *total,
        }))
    }
}

/// `these N <suffix>` -> N.
pub(crate) fn header_count(line: &str, suffix: &str) -> Option<u64> {
    let rest = line.strip_prefix("these ")?;
    let idx = rest.find(suffix)?;
    rest[..idx].parse().ok()
}

/// Keep tabs and printable/UTF-8 bytes; drop other control bytes (the bash
/// pipeline's `tr -d '\000-\010\013\014\016-\037\177'`).
fn keep_byte(byte: u8) -> bool {
    byte == b'\t' || (byte >= 0x20 && byte != 0x7f)
}

/// Local HH:MM:SS for the log lines (matches the backend's `%H:%M:%S`).
pub(crate) fn timestamp() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0) as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    // SAFETY: localtime_r writes into `tm`; `secs` is a valid time_t.
    unsafe { libc::localtime_r(&secs, &mut tm) };
    format!("{:02}:{:02}:{:02}", tm.tm_hour, tm.tm_min, tm.tm_sec)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_nix_progress_and_clamps() {
        let mut r = Relay::new("install".into());
        let p = r.progress("these 2 paths will be fetched").unwrap();
        assert_eq!(p["phase"], "fetch");
        assert_eq!(p["done"], 0);
        assert_eq!(p["total"], 2);
        let p = r.progress("this path will be fetched").unwrap();
        assert_eq!(p["done"], 0);
        assert_eq!(p["total"], 3);
        let p = r
            .progress("copying path '/nix/store/aaaa-hello-1.0' from 'https://cache.nixos.org'...")
            .unwrap();
        assert_eq!(p["done"], 1);
        assert_eq!(p["total"], 3);
        let p = r
            .progress("copying path '/nix/store/aaaa-world-1.0' to 'local'")
            .unwrap();
        assert_eq!(p["done"], 2);
        assert_eq!(p["total"], 3);
        // A line that is neither a header nor a counted copy.
        assert!(r.progress("doing install").is_none());
        let p = r.progress("these 1 derivations will be built").unwrap();
        assert_eq!(p["phase"], "build");
        assert_eq!(p["done"], 0);
        assert_eq!(p["total"], 1);
        let p = r.progress("building '/nix/store/bbbb-foo.drv'...").unwrap();
        assert_eq!(p["done"], 1);
        assert_eq!(p["total"], 1);
        // done is clamped to total (an extra copy does not overshoot).
        let p = r
            .progress("copying path '/nix/store/aaaa-extra-1.0' to 'local'")
            .unwrap();
        assert_eq!(p["done"], 3);
        assert_eq!(p["total"], 3);
        let p = r
            .progress("copying path '/nix/store/aaaa-extra2-1.0' to 'local'")
            .unwrap();
        assert_eq!(p["done"], 3);
        assert_eq!(p["total"], 3);
    }

    #[test]
    fn stream_splits_cr_lf_and_drops_controls() {
        let mut r = Relay::new("install".into());
        let mut out = Vec::new();
        let mut log = Vec::new();
        let mut input = &b"alpha\rbeta\x01\n\ngamma"[..];
        r.stream(&mut input, &mut out, &mut log).unwrap();
        let events: Vec<serde_json::Value> = String::from_utf8(out)
            .unwrap()
            .lines()
            .map(|l| serde_json::from_str(l).unwrap())
            .collect();
        assert_eq!(events.len(), 3);
        assert!(events.iter().all(|e| e["type"] == "log"));
        let logged = String::from_utf8(log).unwrap();
        for expected in ["alpha", "beta", "gamma"] {
            assert!(
                logged.contains(expected),
                "log missing {expected}: {logged}"
            );
        }
        assert!(!logged.contains('\x01'));
        assert!(logged.lines().all(|l| l.starts_with('[')));
    }

    #[test]
    fn line_emits_log_then_progress() {
        let mut r = Relay::new("install".into());
        let mut out = Vec::new();
        let mut log = Vec::new();
        let mut input = &b"these 1 paths will be fetched\n"[..];
        r.stream(&mut input, &mut out, &mut log).unwrap();
        let events: Vec<serde_json::Value> = String::from_utf8(out)
            .unwrap()
            .lines()
            .map(|l| serde_json::from_str(l).unwrap())
            .collect();
        assert_eq!(events.len(), 2);
        assert_eq!(events[0]["type"], "log");
        assert_eq!(events[1]["type"], "progress");
        assert_eq!(events[1]["id"], "install");
        assert_eq!(events[1]["phase"], "fetch");
        assert_eq!(events[1]["total"], 1);
    }

    #[test]
    fn json_and_text_lines_coexist_in_one_stream() {
        // nixos-install emits internal-json, while the surrounding bash and
        // disko stay plain text: the relay auto-detects per line.
        let mut r = Relay::new("install".into());
        let mut out = Vec::new();
        let mut log = Vec::new();
        let input = b"@nix {\"action\":\"msg\",\"level\":3,\"raw_msg\":\"these 2 paths will be fetched\"}\nplain disko line\n";
        r.stream(&mut &input[..], &mut out, &mut log).unwrap();
        let s = String::from_utf8(out).unwrap();
        assert!(s.contains("\"total\":2"), "{s}");
        assert!(s.contains("plain disko line"), "{s}");
    }
}
