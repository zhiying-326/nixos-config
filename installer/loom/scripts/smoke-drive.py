#!/usr/bin/env python3
"""Headless end-to-end smoke test for Loom (no real disk operations).

Drives the full wizard under a PTY against scripts/smoke-fake-backend.sh:
  success run:  wizard -> Summary (env panel, r re-check) -> ERASE ->
                Installing panel (steps/gauge/log) -> Done card -> q
  --fail run:   install fails at disko -> panel stays up, red banner,
                error log -> q
  --dry-run run: Summary 'd' toggle -> Enter starts WITHOUT ERASE ->
                5 evaluate-only steps -> dry-run Done card -> q

M3.1 (success run): also asserts a gauge frame whose percent lies strictly
between two step boundaries (intra-step progress events) and a package name
from the copying-path log.

Asserts milestone strings in the escape-stripped capture + clean exit 0.
Usage: cargo build && python3 scripts/smoke-drive.py [--fail|--dry-run]
"""
import os, pty, time, fcntl, termios, struct, select, re, sys, tempfile, json

FAIL = "--fail" in sys.argv
DRY = "--dry-run" in sys.argv
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN = os.environ.get("LOOM_BIN", os.path.join(ROOT, "target/debug/loom"))
BACKEND = os.path.join(ROOT, "scripts", "smoke-fake-backend.sh")

if FAIL:
    # loom passes fixed args, so append --fail via a wrapper script.
    w = tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False)
    w.write(f'#!/usr/bin/env bash\nexec "{BACKEND}" "$@" --fail\n')
    w.close()
    os.chmod(w.name, 0o755)
    BACKEND = w.name

pid, fd = pty.fork()
if pid == 0:
    os.execv(BIN, ["loom", "--backend", BACKEND])

fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 100, 0, 0))
buf = b""

def drain(t=0.25):
    global buf
    end = time.time() + t
    while time.time() < end:
        if select.select([fd], [], [], 0.05)[0]:
            try:
                buf += os.read(fd, 65536)
            except OSError:
                return

def send(keys, wait=0.25):
    os.write(fd, keys.encode())
    drain(wait)

drain(0.8)                      # Disk screen (cards + transport badges)
send("\r")                      # select /dev/vda -> Encrypt
send("\r")                      # keep encrypt=true -> Profile
send("\r")                      # keep desktop=true -> Virtualisation
send("\r")                      # keep virtualisation=false -> Hostname
send("\r")                      # accept wujie -> Mesh
send("\r")                      # keep mesh=false -> AgeKey
send("\r")                      # accept prefilled /tmp/usb/keys.txt -> LuksPass
for _ in range(3):              # Luks / Wzy / Root passwords
    send("testpw\r", 0.15)
    send("testpw\r", 0.2)
# Summary: env panel (preflight worker) + validation have landed by now.
if DRY:
    send("e", 0.4)              # export answers JSON (notice, no passwords)
    send("d", 0.4)              # toggle dry-run ON (no ERASE needed)
    send("\r", 0.5)             # start the dry run immediately
else:
    if not FAIL:
        send("r", 0.4)          # re-run validate + env checks
    send("ERASE\r", 0.5)        # Summary -> install starts
drain(1.0)                      # mid-install frames
send("q", 0.2)                  # must be IGNORED while installing
drain(2.5)                      # let the install finish
send("q", 0.5)                  # Done card / failed panel -> quit
drain(0.5)
try:
    _, status = os.waitpid(pid, os.WNOHANG)
    if _ == 0:
        time.sleep(1.0)
        _, status = os.waitpid(pid, 0)
except ChildProcessError:
    status = 0

class Screen:
    """Reconstruct pty rows from ratatui's incremental output.

    Ratatui only prints the cells that changed between frames, so a plain
    ANSI strip loses unchanged cells inside a run (e.g. the spaces/slashes
    of the gauge label). Tracking MoveTo + text rebuilds each row; snapshot
    a row whenever a text run ends, so assertions see complete lines.
    Only the sequences crossterm emits here are handled (CSI H/m/h/l).
    """
    def __init__(self, width, height):
        self.w, self.h = width, height
        self.lines = []
        self.grid = [[" "] * width for _ in range(height)]
        self.x = self.y = 0

    def feed(self, data):
        s = data.decode(errors="replace")
        dirty = False
        i = 0

        def snapshot():
            if dirty and 0 <= self.y < self.h:
                line = "".join(self.grid[self.y]).rstrip()
                if not self.lines or self.lines[-1] != line:
                    self.lines.append(line)

        while i < len(s):
            if s[i] == "\x1b":
                snapshot()
                m = re.match(r"\x1b\[([0-9;?]*)([a-zA-Z])", s[i:])
                if m:
                    if m.group(2) == "H":
                        parts = m.group(1).split(";")
                        row = int(parts[0]) if parts[0] else 1
                        col = int(parts[1]) if len(parts) > 1 and parts[1] else 1
                        self.y, self.x = row - 1, col - 1
                    i += m.end()
                    continue
                m = re.match(r"\x1b[()][0-9A-B]|\x1b[=>]", s[i:])
                i += m.end() if m else 1
                continue
            ch = s[i]
            if ch == "\r":
                self.x = 0
            elif ch == "\n":
                self.y += 1
            elif 0 <= self.y < self.h and 0 <= self.x < self.w:
                self.grid[self.y][self.x] = ch
                self.x += 1
                dirty = True
            i += 1
        snapshot()


screen = Screen(100, 40)
screen.feed(buf)
txt = "\n".join(screen.lines)
flat = re.sub(r"\s+", "", txt)
exit_code = os.waitstatus_to_exitcode(status)

# M3 UI milestones (whitespace-insensitive; ratatui diff rendering concatenates
# words after escape stripping, so compare against the flattened capture).
wizard = ["LOOM", "weaveyoursystem", "FAKE-VIRTIO", "[NVMe]", "removable",
          "Review", "Environment", "lowmemory", "Dryrun", "/tmp/usb/keys.txt"]
if FAIL:
    keywords = wizard + ["Installing", "disko", "ERROR", "fakediskofailure",
                         "Installationfailedat", "scrolllog"]
elif DRY:
    # Gauge ratio n/5 proves the 5-step dry-run checklist ran.
    keywords = wizard + ["Installing", "evaluateonly", r"re:\d+/5",
                         "Dryruncomplete", "nodiskchangesweremade",
                         "answersexported"]
else:
    # Gauge ratio: any n/12 frame proves live updates (the final 12/12 frame
    # may be skipped when export-skip + Finished land in one drain batch).
    keywords = wizard + ["Installing", "preflight", r"re:\d+/12", "Log",
                         "doingdisko", "copyingpath", "Systemwoven",
                         "removetheinstallUSB", "loginaswzy",
                         "Activity", "dlfixture-source.tar.gz", "M/391.0M"]

ok = exit_code == 0
print("exit:", exit_code)
for kw in keywords:
    if kw.startswith("re:"):
        hit = re.search(kw[3:], flat) is not None
    else:
        hit = re.sub(r"\s+", "", kw) in flat
    print("OK  " if hit else "MISS", kw)
    ok = ok and hit
if DRY:
    # The dry run must never reach the disko step.
    absent = "doingdisko" not in flat
    print("OK  " if absent else "MISS", "no disko in dry run")
    ok = ok and absent
    # 'e' exported a --config-shaped JSON next to the CWD, without passwords.
    exported = os.path.join(os.getcwd(), "loom-answers-wujie.json")
    hit = False
    if os.path.exists(exported):
        with open(exported) as f:
            data = json.load(f)
        hit = (data.get("hostname") == "wujie"
               and data.get("confirm") == "ERASE"
               and data.get("ageKey") == "/tmp/usb/keys.txt"
               and not any("pass" in k.lower() for k in data))
        os.remove(exported)
    print("OK  " if hit else "MISS", "answers JSON exported (no passwords)")
    ok = ok and hit
if not (FAIL or DRY):
    # M3.3 (a): continuous gauge — a frame whose percent lies strictly
    # between two weighted step boundaries proves intra-step progress events
    # moved the gauge (v1.3 phases: fetch/build/copy). While install runs,
    # resolved=8; the label is "NN% · 8/12 · <phase> done/total".
    weights = [1, 1, 2, 4, 10, 6, 1, 1, 66, 1, 4, 3]  # sum 100
    bounds, acc = set(), 0
    for w in weights:
        acc += w
        bounds.add(round(acc * 100 / sum(weights)))
    frames = [int(p) for p in re.findall(
        r"(\d+)%·8/12(?:·(?:fetch|build|copy) \d+/\d+)?", flat)]
    intra = [p for p in frames if p not in bounds]
    hit = bool(intra)
    print("OK  " if hit else "MISS",
          f"fractional gauge frame between step boundaries: {intra}")
    ok = ok and hit
    # M3.3 (b): the build phase must visibly move the gauge (old 73% stall).
    hit = "build1/4" in flat or "build2/4" in flat or "build3/4" in flat
    print("OK  " if hit else "MISS", "build phase batch in gauge label")
    ok = ok and hit
    # M3.1 (b): package log — a copying-path package name is readable.
    hit = "hello-2.12.3" in flat
    print("OK  " if hit else "MISS", "package name in log (hello-2.12.3)")
    ok = ok and hit
sys.exit(0 if ok else 1)
