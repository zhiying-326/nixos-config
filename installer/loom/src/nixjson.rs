//! Parser for nix's `--log-format internal-json` event stream (the same
//! machine-readable feed nix-output-monitor consumes; we render it ourselves
//! so the static binary stays self-contained on the live ISO).
//!
//! Lines look like `@nix {"action":...}`. We mirror the v1.3 text-parser
//! semantics exactly — batch headers (`these N paths will be fetched`) set
//! totals, `actCopyPath`/`actBuild` starts count done — so the gauge protocol
//! is unchanged. On top of that we emit additive `activity` events (v1.5)
//! for the nom-style dynamic panel: which packages are copying/building and
//! which fixed-output downloads are running, with byte progress.
//!
//! Reference: nix src/libutil/include/nix/util/logging.hh
//!   ActivityType: 100 copyPath, 101 fileTransfer, 102 realise, 103 copyPaths,
//!                 104 builds, 105 build, 108 substitute, 109 queryPathInfo
//!   ResultType:   101 buildLogLine, 104 setPhase, 105 progress
//!                 ([done, total, running, failed]), 107 postBuildLogLine

use std::collections::{HashMap, HashSet};
use std::io::Write;

use anyhow::Result;
use serde_json::{Value, json};

use crate::relay::{header_count, timestamp};

/// internal-json state for one running command (counters reset per command,
/// like the text parser).
pub(crate) struct NixJson {
    step: String,
    fetch_done: u64,
    fetch_total: u64,
    build_done: u64,
    build_total: u64,
    copies: HashSet<u64>,
    builds: HashMap<u64, String>,
    transfers: HashMap<u64, Transfer>,
    unpacks: HashSet<u64>,
}

struct Transfer {
    /// Last emitted 1/400 fraction step, to throttle byte-progress events
    /// (finer than the 8-cell bar's 1/64 resolution, cheap: ≤400 events).
    last_step: u64,
}

impl NixJson {
    pub(crate) fn new(step: String) -> Self {
        Self {
            step,
            fetch_done: 0,
            fetch_total: 0,
            build_done: 0,
            build_total: 0,
            copies: HashSet::new(),
            builds: HashMap::new(),
            transfers: HashMap::new(),
            unpacks: HashSet::new(),
        }
    }

    /// Handle one `@nix ` payload (prefix already stripped). Malformed JSON
    /// degrades to a plain log line instead of losing output.
    pub(crate) fn line<O: Write, L: Write>(
        &mut self,
        payload: &str,
        out: &mut O,
        log: &mut L,
    ) -> Result<()> {
        let Ok(e) = serde_json::from_str::<Value>(payload) else {
            return self.log_line(payload, out, log);
        };
        let id = e["id"].as_u64().unwrap_or(0);
        match e["action"].as_str().unwrap_or("") {
            "msg" => {
                // Verbosity levels: 0 error … 3 info, 4+ talkative/chatty
                // noise ("evaluating file …"). Keep info and above.
                if e["level"].as_u64().unwrap_or(0) <= 3 {
                    let text = e["raw_msg"]
                        .as_str()
                        .or_else(|| e["msg"].as_str())
                        .unwrap_or("");
                    for line in text.lines() {
                        if line.is_empty() {
                            continue;
                        }
                        self.log_line(line, out, log)?;
                        if let Some(ev) = self.header(line) {
                            emit(out, &ev)?;
                        }
                    }
                }
            }
            "start" => match e["type"].as_u64().unwrap_or(0) {
                // type 0: generic progress activity. During `nix eval` the
                // flake-input fetcher reports "unpacking 'github:…' into the
                // Git cache" — surface it as a copy row so the wait is visible.
                0 => {
                    if let Some(text) = e["text"].as_str()
                        && text.starts_with("unpacking ")
                    {
                        self.log_line(text, out, log)?;
                        self.unpacks.insert(id);
                        emit(
                            out,
                            &activity(id, "copy", &input_label(text), "start", 0, 0),
                        )?;
                    }
                }
                // actCopyPath: network fetch and local store→target copy
                // alike (v1.3 counted both into fetch).
                100 => {
                    self.copies.insert(id);
                    let path = field_str(&e, 0);
                    let text = e["text"]
                        .as_str()
                        .filter(|s| !s.is_empty())
                        .map(str::to_string)
                        .unwrap_or_else(|| {
                            format!("copying path '{path}' from '{}'", field_str(&e, 1))
                        });
                    self.log_line(&text, out, log)?;
                    self.fetch_done += 1;
                    emit(out, &self.progress("fetch"))?;
                    emit(out, &activity(id, "copy", &pkg_name(&path), "start", 0, 0))?;
                }
                // actBuild: local derivation build.
                105 => {
                    let drv = field_str(&e, 0);
                    self.builds.insert(id, pkg_name(&drv));
                    let text = e["text"]
                        .as_str()
                        .filter(|s| !s.is_empty())
                        .map(str::to_string)
                        .unwrap_or_else(|| format!("building '{drv}'"));
                    self.log_line(&text, out, log)?;
                    self.build_done += 1;
                    emit(out, &self.progress("build"))?;
                    emit(out, &activity(id, "build", &pkg_name(&drv), "start", 0, 0))?;
                }
                // actFileTransfer: skip narinfo queries (thousands of them);
                // real downloads (FODs, tarballs) get the dynamic panel.
                101 => {
                    let url = field_str(&e, 0);
                    if url.ends_with(".narinfo") {
                        return Ok(());
                    }
                    self.transfers.insert(id, Transfer { last_step: 401 });
                    self.log_line(&format!("downloading '{url}'"), out, log)?;
                    emit(
                        out,
                        &activity(id, "download", &url_name(&url), "start", 0, 0),
                    )?;
                }
                _ => {}
            },
            "stop" => {
                let was_copy = self.copies.remove(&id);
                let was_build = self.builds.remove(&id).is_some();
                let was_dl = self.transfers.remove(&id).is_some();
                let was_unpack = self.unpacks.remove(&id);
                if was_copy || was_build || was_dl || was_unpack {
                    let kind = if was_copy || was_unpack {
                        "copy"
                    } else if was_build && !was_dl {
                        "build"
                    } else {
                        "download"
                    };
                    emit(out, &activity(id, kind, "", "stop", 0, 0))?;
                }
            }
            "result" => match e["type"].as_u64().unwrap_or(0) {
                // resBuildLogLine / resPostBuildLogLine: live builder output.
                101 | 107 => {
                    if let Some(line) = e["fields"][0].as_str() {
                        self.log_line(line, out, log)?;
                        // pkgs.fetchurl FODs (VSCode, etc.) download
                        // via a curl builder: byte progress arrives as curl's
                        // progress-meter lines, not actFileTransfer. Turn them
                        // into download activity on the owning build row.
                        if let Some(name) = self.builds.get(&id).cloned()
                            && let Some((done, total)) = curl_meter(line)
                        {
                            let t = self
                                .transfers
                                .entry(id)
                                .or_insert(Transfer { last_step: 401 });
                            let step = done.saturating_mul(400).checked_div(total).unwrap_or(0);
                            if step != t.last_step {
                                t.last_step = step;
                                emit(
                                    out,
                                    &activity(id, "download", &name, "progress", done, total),
                                )?;
                            }
                        }
                    }
                }
                // resProgress on a tracked download: [done, total, …] bytes.
                105 => {
                    if let Some(t) = self.transfers.get_mut(&id) {
                        let done = e["fields"][0].as_u64().unwrap_or(0);
                        let total = e["fields"][1].as_u64().unwrap_or(0);
                        let step = done.saturating_mul(400).checked_div(total).unwrap_or(0);
                        if step != t.last_step {
                            t.last_step = step;
                            emit(out, &activity(id, "download", "", "progress", done, total))?;
                        }
                    }
                }
                _ => {}
            },
            _ => {}
        }
        Ok(())
    }

    /// Batch headers inside msg events, same rules as the text parser.
    fn header(&mut self, line: &str) -> Option<Value> {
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
        } else {
            return None;
        };
        Some(self.progress(phase))
    }

    fn progress(&mut self, phase: &str) -> Value {
        let (done, total) = match phase {
            "fetch" => (&mut self.fetch_done, &mut self.fetch_total),
            _ => (&mut self.build_done, &mut self.build_total),
        };
        if *total > 0 && *done > *total {
            *done = *total;
        }
        json!({"type": "progress", "id": &self.step, "phase": phase, "done": *done, "total": *total})
    }

    fn log_line<O: Write, L: Write>(&self, line: &str, out: &mut O, log: &mut L) -> Result<()> {
        // JSON payloads bypass the text path's control-byte filter, and nix
        // embeds ANSI styling even in raw_msg / builder output: sanitize here.
        let clean = sanitize(line);
        let stamped = format!("[{}] {}", timestamp(), clean);
        writeln!(log, "{stamped}")?;
        emit(out, &json!({"type": "log", "line": stamped}))
    }
}

/// Drop ANSI escape sequences and non-printable control bytes (keep tabs),
/// mirroring the text path's `keep_byte` filter.
fn sanitize(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\x1b' {
            // CSI: ESC [ … final byte in @..~; also tolerate ESC ( / ESC =.
            if chars.peek() == Some(&'[') {
                chars.next();
                for c2 in chars.by_ref() {
                    if ('@'..='~').contains(&c2) {
                        break;
                    }
                }
            } else {
                chars.next();
            }
            continue;
        }
        if c == '\t' || (c >= ' ' && c != '\x7f') {
            out.push(c);
        }
    }
    out
}

/// `unpacking 'github:nix-community/home-manager/74d0…?narHash=…' into the Git
/// cache` → `home-manager`; tarball URLs → last path segment.
fn input_label(text: &str) -> String {
    let Some((_, rest)) = text.split_once('\'') else {
        return String::new();
    };
    let Some((iref, _)) = rest.split_once('\'') else {
        return String::new();
    };
    if let Some(r) = iref.strip_prefix("github:") {
        let parts: Vec<&str> = r.split('/').collect();
        if parts.len() >= 2 {
            return parts[1].to_string();
        }
    }
    let base = iref.split('?').next().unwrap_or(iref);
    base.rsplit('/').next().unwrap_or(base).to_string()
}

fn activity(id: u64, kind: &str, name: &str, state: &str, done: u64, total: u64) -> Value {
    json!({"type": "activity", "id": id, "kind": kind, "name": name, "state": state,
           "done": done, "total": total})
}

fn emit<W: Write>(out: &mut W, event: &Value) -> Result<()> {
    writeln!(out, "{}", serde_json::to_string(event)?)?;
    out.flush()?;
    Ok(())
}

fn field_str(e: &Value, i: usize) -> String {
    e["fields"][i].as_str().unwrap_or("").to_string()
}

/// `/nix/store/<hash>-name-version[.drv]` → `name-version`.
fn pkg_name(path: &str) -> String {
    let base = path.rsplit('/').next().unwrap_or(path);
    let base = base.strip_suffix(".drv").unwrap_or(base);
    match base.split_once('-') {
        Some((_, name)) if !name.is_empty() => name.to_string(),
        _ => base.to_string(),
    }
}

/// Last URL path segment (query stripped) for the download panel row.
fn url_name(url: &str) -> String {
    let path = url.split(['?', '#']).next().unwrap_or(url);
    path.rsplit('/').next().unwrap_or(path).to_string()
}

/// curl progress-meter line → (received bytes, total bytes):
/// ` 19 143.7M  19 28.03M   0      0 25.21M      0   00:05 …`
/// (percent-total, total, percent-received, received, xferd, upload, speed…).
/// Header/zero lines fail the numeric checks and return None.
fn curl_meter(line: &str) -> Option<(u64, u64)> {
    let f: Vec<&str> = line.split_whitespace().collect();
    if f.len() < 8 {
        return None;
    }
    let pct_t: u64 = f[0].parse().ok()?;
    let pct_d: u64 = f[2].parse().ok()?;
    if pct_t > 100 || pct_d > 100 || pct_d > pct_t {
        return None;
    }
    let total = curl_size(f[1])?;
    let done = curl_size(f[3])?;
    if total == 0 || done > total {
        return None;
    }
    f[4].parse::<u64>().ok()?;
    f[5].parse::<u64>().ok()?;
    Some((done, total))
}

/// curl size suffixes are 1024-based: `143.7M`, `61.00M`, `512k`, `900`.
fn curl_size(s: &str) -> Option<u64> {
    let (num, mult) = match s.chars().last()? {
        'k' | 'K' => (&s[..s.len() - 1], 1024u64),
        'M' => (&s[..s.len() - 1], 1024 * 1024),
        'G' => (&s[..s.len() - 1], 1024 * 1024 * 1024),
        '0'..='9' => (s, 1),
        _ => return None,
    };
    let v: f64 = num.parse().ok()?;
    Some((v * mult as f64) as u64)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Feed a fixture through NixJson; return (events, log text).
    fn run(fixture: &str) -> (Vec<Value>, String) {
        let mut nj = NixJson::new("install".into());
        let mut out = Vec::new();
        let mut log = Vec::new();
        for line in fixture.lines() {
            if let Some(payload) = line.strip_prefix("@nix ") {
                nj.line(payload, &mut out, &mut log).unwrap();
            }
        }
        let events = String::from_utf8(out)
            .unwrap()
            .lines()
            .map(|l| serde_json::from_str(l).unwrap())
            .collect();
        (events, String::from_utf8(log).unwrap())
    }

    fn last_progress(events: &[Value], phase: &str) -> (u64, u64) {
        events
            .iter()
            .rfind(|e| e["type"] == "progress" && e["phase"] == phase)
            .map(|e| (e["done"].as_u64().unwrap(), e["total"].as_u64().unwrap()))
            .unwrap_or((0, 0))
    }

    #[test]
    fn hello_fetch_counts_one_copy() {
        let (events, log) = run(include_str!("../tests/fixtures/hello-fetch.jsonl"));
        assert_eq!(last_progress(&events, "fetch"), (1, 1));
        assert!(log.contains("copying path"), "{log}");
        assert!(log.contains("hello-2.12.3"));
        let starts: Vec<&Value> = events
            .iter()
            .filter(|e| e["type"] == "activity" && e["state"] == "start")
            .collect();
        assert!(
            starts
                .iter()
                .any(|e| e["kind"] == "copy" && e["name"] == "hello-2.12.3"),
            "{starts:?}"
        );
        // Every start has a matching stop.
        let stops = events
            .iter()
            .filter(|e| e["type"] == "activity" && e["state"] == "stop")
            .count();
        assert_eq!(stops, starts.len());
    }

    #[test]
    fn local_build_streams_builder_output() {
        let (events, log) = run(include_str!("../tests/fixtures/local-build.jsonl"));
        assert_eq!(last_progress(&events, "build"), (1, 1));
        assert!(log.contains("fixture-build-line-1"), "{log}");
        assert!(log.contains("fixture-build-line-2"));
        assert!(events.iter().any(|e| e["type"] == "activity"
            && e["kind"] == "build"
            && e["name"] == "loom-fixture-build"
            && e["state"] == "start"));
    }

    #[test]
    fn copy_to_store_counts_five() {
        let (events, _) = run(include_str!("../tests/fixtures/copy-to-store.jsonl"));
        assert_eq!(last_progress(&events, "fetch"), (5, 5));
        assert_eq!(last_progress(&events, "build"), (0, 0));
    }

    #[test]
    fn fod_download_reports_bytes_and_error() {
        let (events, log) = run(include_str!("../tests/fixtures/fod-download.jsonl"));
        let dl: Vec<&Value> = events
            .iter()
            .filter(|e| e["type"] == "activity" && e["kind"] == "download")
            .collect();
        assert!(
            dl.iter()
                .any(|e| e["state"] == "start" && e["name"] == "nix-cache-info"),
            "{dl:?}"
        );
        assert!(
            dl.iter()
                .any(|e| e["state"] == "progress" && e["done"] == 51 && e["total"] == 51),
            "{dl:?}"
        );
        assert!(dl.iter().any(|e| e["state"] == "stop"));
        // The hash-mismatch error (level 0) must reach the log, ANSI-free.
        assert!(log.contains("hash mismatch"), "{log}");
        assert!(!log.contains('\x1b'), "{log}");
        // narinfo queries are not downloads for the panel.
        assert!(!log.contains(".narinfo"), "{log}");
    }

    #[test]
    fn curl_fetchurl_meter_becomes_download_progress() {
        let (events, log) = run(include_str!("../tests/fixtures/curl-fetchurl.jsonl"));
        let dl: Vec<&Value> = events
            .iter()
            .filter(|e| e["type"] == "activity" && e["kind"] == "download")
            .collect();
        assert!(
            dl.iter().any(|e| e["state"] == "progress"
                && e["name"].as_str().unwrap_or("").contains("alpine")
                && e["total"].as_u64().unwrap() > 60_000_000
                && e["done"].as_u64().unwrap() > 0),
            "{dl:?}"
        );
        // The meter lines stay in the human log too.
        assert!(log.contains("143") || log.contains("61.00M"), "{log}");
        // Build row switches to download and is removed on stop.
        assert!(dl.iter().any(|e| e["state"] == "stop"));
    }

    #[test]
    fn curl_meter_parsing_edges() {
        assert_eq!(
            curl_meter(
                " 19 143.7M  19 28.03M   0      0 25.21M      0   00:05   00:01   00:04 27.85M"
            ),
            Some((29391585, 150680371))
        );
        assert_eq!(
            curl_meter("  % Total    % Received % Xferd  Average Speed"),
            None
        );
        assert_eq!(
            curl_meter("  0      0   0      0   0      0      0      0"),
            None
        );
        assert_eq!(
            curl_meter("100 61.00M 100 61.00M   0      0 35.73M      0"),
            Some((63963136, 63963136))
        );
        assert_eq!(
            curl_meter("make[2]: Entering directory '/build/glibc'"),
            None
        );
        assert_eq!(curl_size("512k"), Some(524288));
        assert_eq!(curl_size("900"), Some(900));
        assert_eq!(curl_size("abc"), None);
    }

    #[test]
    fn malformed_json_degrades_to_log_line() {
        let mut nj = NixJson::new("install".into());
        let mut out = Vec::new();
        let mut log = Vec::new();
        nj.line("{not json", &mut out, &mut log).unwrap();
        assert!(String::from_utf8(log).unwrap().contains("{not json"));
    }

    #[test]
    fn pkg_and_url_names() {
        assert_eq!(
            pkg_name("/nix/store/aaaa1111bbbb2222cccc3333dddd4444-hello-2.12.3"),
            "hello-2.12.3"
        );
        assert_eq!(
            pkg_name("/nix/store/aaaa1111bbbb2222cccc3333dddd4444-foo-1.0.drv"),
            "foo-1.0"
        );
        assert_eq!(
            url_name("https://example.com/dl/source.tar.gz?x=1"),
            "source.tar.gz"
        );
    }

    #[test]
    fn eval_unpacking_becomes_copy_activity() {
        let fixture = concat!(
            "@nix {\"action\":\"start\",\"id\":42,\"type\":0,\"text\":\"unpacking 'github:nix-community/home-manager/74d0?narHash=sha256-xx' into the Git cache\"}\n",
            "@nix {\"action\":\"stop\",\"id\":42}\n",
            "@nix {\"action\":\"start\",\"id\":43,\"type\":0,\"text\":\"unpacking 'https://releases.nixos.org/nixos/unstable/nixos-27.05pre/nixexprs.tar.xz' into the Git cache\"}\n",
            "@nix {\"action\":\"stop\",\"id\":43}\n",
        );
        let (events, log) = run(fixture);
        assert!(
            log.contains("unpacking 'github:nix-community/home-manager"),
            "{log}"
        );
        let starts: Vec<&Value> = events
            .iter()
            .filter(|e| e["type"] == "activity" && e["state"] == "start")
            .collect();
        assert_eq!(starts.len(), 2, "{starts:?}");
        assert_eq!(starts[0]["kind"], "copy");
        assert_eq!(starts[0]["name"], "home-manager");
        assert_eq!(starts[1]["name"], "nixexprs.tar.xz");
        let stops = events
            .iter()
            .filter(|e| e["type"] == "activity" && e["state"] == "stop")
            .count();
        assert_eq!(stops, 2);
    }
}
