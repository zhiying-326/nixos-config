#!/usr/bin/env python3
"""Drive install.sh inside loom-test VM over ssh -tt under a host PTY.
Modes: --dry (Loom dry-run via 'd'), --real (ERASE + real install),
       --gum (escape hatch renders), --loom (no-op note + Loom), --quit (default renders).
"""
import os, pty, time, fcntl, termios, struct, select, re, sys

MODE = next((a for a in sys.argv[1:] if a.startswith("--")), "--quit")
FLAGS = {"--dry": "", "--real": "", "--gum": "--gum", "--loom": "--loom", "--quit": ""}[MODE]
REMOTE = f"INSTALLER_REPO=/root/cfg bash /root/cfg/install.sh {FLAGS}".strip()
SSH = ["ssh", "-tt", "-p", "2222", "-o", "PubkeyAuthentication=no",
       "-o", "PreferredAuthentications=password", "-o", "StrictHostKeyChecking=no",
       "-o", "UserKnownHostsFile=/dev/null", "-o", "NumberOfPasswordPrompts=1",
       "root@127.0.0.1", REMOTE]

pid, fd = pty.fork()
if pid == 0:
    os.environ.update(SSH_ASKPASS="/tmp/vm-askpass.sh", SSH_ASKPASS_REQUIRE="force",
                      DISPLAY=":0", TERM="xterm-256color")
    os.execvp(SSH[0], SSH)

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

def wait_for(pattern, timeout, label):
    global buf
    end = time.time() + timeout
    while time.time() < end:
        drain(0.5)
        flat = re.sub(r"\s+", "", re.sub(rb"\x1b\[[0-9;?]*[a-zA-Z]|\x1b[()][0-9A-B]|\x1b[=>]", b"", buf).decode(errors="replace"))
        if re.search(pattern, flat):
            print(f"reached: {label} ({time.time():.0f})")
            return True
    print(f"TIMEOUT waiting for {label}")
    return False

drain(3.0)  # ssh auth + bootstrap clone + devShell entry + first screen
if MODE == "--gum":
    drain(8.0)  # gum needs devShell entry too
    send("\x03", 1.0)  # Ctrl-C cancels gum choose
elif MODE == "--loom":
    wait_for(r"LOOM", 120, "Loom disk screen")
    send("\x11", 1.0)  # Ctrl+Q quit
elif MODE == "--quit":
    wait_for(r"LOOM", 120, "Loom disk screen (default)")
    send("\x11", 1.0)
else:
    if not wait_for(r"LOOMTEST01", 180, "disk card"):
        sys.exit(1)
    send("\r", 1.0)          # select vda -> Encrypt
    send("\r", 0.5)          # keep encrypt=true -> Profile
    send("\r", 0.5)          # keep desktop=true -> Virtualisation
    send("\r", 0.5)          # keep virtualisation=false -> Hostname
    send("\r", 0.5)          # accept wujie -> Mesh
    send("\r", 0.5)          # keep mesh=false -> AgeKey
    send("\x15/root/keys.txt\r", 0.5)  # Ctrl-U 清掉默认路径，改填 VM 内的 key -> LuksPass
    for _ in range(3):
        send("testpw\r", 0.3)
        send("testpw\r", 0.4)
    drain(3.0)               # Summary: preflight + validation land
    if MODE == "--dry":
        send("d", 0.5)
        send("\r", 1.0)
        ok = wait_for(r"Dryruncomplete", 900, "dry-run Done card")
        send("q", 1.0)
    else:
        send("ERASE\r", 1.0)
        drain(5.0)
        send("q", 1.0)       # must be ignored while installing
        ok = wait_for(r"Systemwoven", 2400, "real install Done card")
        send("q", 1.0)
    drain(1.0)

try:
    _, status = os.waitpid(pid, os.WNOHANG)
    if _ == 0:
        time.sleep(2.0)
        _, status = os.waitpid(pid, os.WNOHANG)
        if _ == 0:
            os.kill(pid, 9)
            _, status = os.waitpid(pid, 0)
except ChildProcessError:
    status = 0

txt = re.sub(rb"\x1b\[[0-9;?]*[a-zA-Z]|\x1b[()][0-9A-B]|\x1b[=>]", b"", buf).decode(errors="replace")
flat = re.sub(r"\s+", "", txt)
open(f"/tmp/vm-capture-{MODE.strip('-')}.txt", "w").write(txt)
exit_code = os.waitstatus_to_exitcode(status)
print("exit:", exit_code)

base = ["LOOM", "weaveyoursystem"]
if MODE == "--gum":
    kws = ["Language", "English", "Chinese"]
    ok = exit_code != 0  # Ctrl-C cancel -> non-zero
elif MODE == "--loom":
    kws = base + ["no-op", "LOOMTEST01"]
    ok = exit_code == 0
elif MODE == "--quit":
    kws = base + ["LOOMTEST01"]
    ok = exit_code == 0
elif MODE == "--dry":
    kws = base + ["LOOMTEST01", "Review", "Dryrun", "Installing", "evaluateonly",
                  r"re:\d+/5", "Dryruncomplete", "nodiskchangesweremade"]
    ok = ok and "doingdisko" not in flat
    print("OK  " if "doingdisko" not in flat else "MISS", "no disko in dry run")
else:
    kws = base + ["LOOMTEST01", "Installing", r"re:\d+/12", "Systemwoven", "loginaswzy"]
    frames = [int(p) for p in re.findall(r"(\d+)%·\d+/12", flat)]
    print("gauge frames seen:", len(frames), "max:", max(frames) if frames else None)
    ok = ok and bool(frames)

for kw in kws:
    if kw.startswith("re:"):
        hit = re.search(kw[3:], flat) is not None
    else:
        hit = re.sub(r"\s+", "", kw) in flat
    print("OK  " if hit else "MISS", kw)
    ok = ok and hit
sys.exit(0 if ok else 1)
