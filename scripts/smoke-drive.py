#!/usr/bin/env python3
"""Headless end-to-end smoke test for Loom (no real disk operations).

Drives the full wizard under a PTY against scripts/smoke-fake-backend.sh:
  success run: wizard -> Installing panel (steps/gauge/log) -> Done -> q
  --fail run:  install fails at disko -> panel stays up with error log -> q

Asserts milestone strings in the escape-stripped capture + clean exit 0.
Usage: cargo build && python3 scripts/smoke-drive.py [--fail]
"""
import os, pty, time, fcntl, termios, struct, select, re, sys, tempfile

FAIL = "--fail" in sys.argv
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

drain(0.8)                      # Disk screen
send("\r")                      # select /dev/vda -> Encrypt
send("\r")                      # keep encrypt=true -> Hostname
send("\r")                      # accept wujie14 -> Mesh
send("\r")                      # keep mesh=false -> LuksPass
for _ in range(3):              # Luks / Wzy / Root passwords
    send("testpw\r", 0.15)
    send("testpw\r", 0.2)
send("ERASE\r", 0.5)            # Summary -> install starts
drain(1.0)                      # mid-install frames
send("q", 0.2)                  # must be IGNORED while installing
drain(2.5)                      # let the install finish
send("q", 0.5)                  # Done (success) / failed panel -> quit
drain(0.5)
try:
    _, status = os.waitpid(pid, os.WNOHANG)
    if _ == 0:
        time.sleep(1.0)
        _, status = os.waitpid(pid, 0)
except ChildProcessError:
    status = 0

txt = re.sub(rb"\x1b\[[0-9;?]*[a-zA-Z]|\x1b[()][0-9A-B]|\x1b[=>]", b"", buf).decode(errors="replace")
flat = re.sub(r"\s+", "", txt)
exit_code = os.waitstatus_to_exitcode(status)

if FAIL:
    keywords = ["Installing", "disko", "ERROR", "fake diskofailure",
                "installationfailed", "reviewthelog"]
else:
    # Gauge ratio: any n/11 frame proves live updates (the final 11/11 frame
    # may be skipped when export-skip + Finished land in one drain batch).
    keywords = ["Installing", "preflight", r"re:\d+/11", "Log", "doingdisko",
                "Installationcomplete", "Rebootintothenewsystem"]

ok = exit_code == 0
print("exit:", exit_code)
for kw in keywords:
    if kw.startswith("re:"):
        hit = re.search(kw[3:], flat) is not None
    else:
        hit = re.sub(r"\s+", "", kw) in flat
    print("OK  " if hit else "MISS", kw)
    ok = ok and hit
sys.exit(0 if ok else 1)
