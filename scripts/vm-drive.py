#!/usr/bin/env python3
"""Drive loom-test VM: virsh send-key typing + SSH/SCP helpers (host side)."""
import subprocess, sys, time, os

VIRSH = ["virsh", "-c", "qemu:///session"]
SHIFT = {"!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7",
         "*": "8", "(": "9", ")": "0", "_": "-", "+": "=", ":": ";", '"': "'",
         "<": ",", ">": ".", "?": "/", "~": "`", "{": "[", "}": "]", "|": "\\"}
NAMED = {" ": "SPACE", "\n": "ENTER", "\t": "TAB", "-": "MINUS", "=": "EQUAL",
         "/": "SLASH", ".": "DOT", ",": "COMMA", ";": "SEMICOLON", "'": "APOSTROPH",
         "\\": "BACKSLASH", "`": "GRAVE", "[": "LEFTBRACE", "]": "RIGHTBRACE"}

def keycodes(text):
    out = []
    for ch in text:
        if ch in SHIFT:
            out += ["KEY_LEFTSHIFT", "KEY_" + NAMED.get(SHIFT[ch], SHIFT[ch].upper())]
        elif ch.isupper():
            out += ["KEY_LEFTSHIFT", "KEY_" + ch]
        elif ch.islower() or ch.isdigit():
            out += ["KEY_" + ch.upper()]
        elif ch in NAMED:
            out += ["KEY_" + NAMED[ch]]
        else:
            raise ValueError(f"unmapped char: {ch!r}")
    return out

def type_text(text, holdtime=250, batch=16):
    codes = keycodes(text)
    for i in range(0, len(codes), batch):
        subprocess.run(VIRSH + ["send-key", "loom-test", "--codeset", "linux",
                                "--holdtime", str(holdtime)] + codes[i:i+batch], check=True)
        time.sleep(0.15)

def ssh(cmd, tty=False, timeout=600):
    env = dict(os.environ, SSH_ASKPASS="/tmp/vm-askpass.sh", SSH_ASKPASS_REQUIRE="force",
               DISPLAY=":0")
    args = ["ssh", "-p", "2222", "-o", "PubkeyAuthentication=no",
            "-o", "PreferredAuthentications=password", "-o", "StrictHostKeyChecking=no",
            "-o", "UserKnownHostsFile=/dev/null", "-o", "NumberOfPasswordPrompts=1"]
    if tty:
        args += ["-tt"]
    args += ["root@127.0.0.1", cmd]
    return subprocess.run(args, env=env, capture_output=True, text=True, timeout=timeout)

def scp(local, remote, timeout=300):
    env = dict(os.environ, SSH_ASKPASS="/tmp/vm-askpass.sh", SSH_ASKPASS_REQUIRE="force",
               DISPLAY=":0")
    return subprocess.run(["scp", "-P", "2222", "-o", "PubkeyAuthentication=no",
                           "-o", "PreferredAuthentications=password",
                           "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
                           local, "root@127.0.0.1:" + remote],
                          env=env, capture_output=True, text=True, timeout=timeout)

if __name__ == "__main__":
    op = sys.argv[1]
    if op == "type":
        type_text(sys.argv[2])
    elif op == "ssh":
        r = ssh(sys.argv[2], tty="-t" in sys.argv, timeout=int(os.environ.get("VM_TIMEOUT", "600")))
        sys.stdout.write(r.stdout)
        sys.stderr.write(r.stderr)
        sys.exit(r.returncode)
    elif op == "scp":
        r = scp(sys.argv[2], sys.argv[3])
        sys.stdout.write(r.stdout); sys.stderr.write(r.stderr)
        sys.exit(r.returncode)
