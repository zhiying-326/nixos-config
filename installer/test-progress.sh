#!/usr/bin/env bash
# 协议 v1.3 回归测试：run() 实时流式输出 + nix 三阶段（fetch/build/copy）进度解析。
# 不需要 root/磁盘/nix：假命令输出本机实测采样的 nix 2.34 非 TTY 输出。
# 运行：bash installer/test-progress.sh（需要 jq，devShell/本机均有）。
# shellcheck source-path=SCRIPTDIR
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

command -v jq >/dev/null 2>&1 || { printf 'test-progress: jq is required\n' >&2; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export INSTALLER_LOG="$TMP/installer.log"

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
PROGRESS_MODE=true

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$*" >&2; }
assert_eq() { # expected actual label
  if [ "$1" = "$2" ]; then ok; else fail "$3: expected [$1] got [$2]"; fi
}

# ---- fixture：实测 nix 2.34 非 TTY 输出（批次头 + 5 条 copying）----
fake_nix() {
  printf '%s\n' \
    'building the flake in /mnt/etc/nixos...' \
    'these 5 paths will be fetched (63.4 KiB download, 36.7 MiB unpacked):' \
    '  /nix/store/754mnxiiif3q5jm5qvczm0a0d50bp9zf-glibc-2.44-57' \
    '  /nix/store/5yk9i4x442q0gi3xhjwlkmzq30m8dxmr-xgcc-16.2.0-libgcc' \
    '  /nix/store/dcg4mi1h810kl0q5skk995b8nb2idg1g-hello-2.12.3' \
    '  /nix/store/cccccccccccccccccccccccccccccccc-path-4' \
    '  /nix/store/dddddddddddddddddddddddddddddddd-path-5'
  printf '%s\n' \
    "copying path '/nix/store/5yk9i4x442q0gi3xhjwlkmzq30m8dxmr-xgcc-16.2.0-libgcc' from 'https://mirrors.ustc.edu.cn/nix-channels/store'..." \
    "copying path '/nix/store/dcg4mi1h810kl0q5skk995b8nb2idg1g-hello-2.12.3' from 'https://mirrors.ustc.edu.cn/nix-channels/store'..." \
    "copying path '/nix/store/754mnxiiif3q5jm5qvczm0a0d50bp9zf-glibc-2.44-57' from 'https://mirrors.ustc.edu.cn/nix-channels/store'..." \
    "copying path '/nix/store/cccccccccccccccccccccccccccccccc-path-4' from 'https://cache.nixos.org'..." \
    "copying path '/nix/store/dddddddddddddddddddddddddddddddd-path-5' from 'https://cache.nixos.org'..." \
    'installing the boot loader...'
}

# ---- A：正常安装流：每行一个 log 事件 + progress 0/5 -> 5/5 ----
out="$TMP/a.jsonl"
{
  step_start install "Install system (nixos-install)"
  run fake_nix
  step_done install
} >"$out"

assert_eq "" "$CURRENT_STEP" "A: step_done clears CURRENT_STEP"
if jq -e . "$out" >/dev/null 2>&1; then ok; else fail "A: stdout is not pure JSONL"; fi
assert_eq '["start","done"]' "$(jq -cs '[.[] | select(.type=="step") | .state]' "$out")" "A: step start+done"
assert_eq '["install","install"]' "$(jq -cs '[.[] | select(.type=="step") | .id]' "$out")" "A: step ids"
# 13 行输出 + run() 的 "$ fake_nix" 回显 = 14 个 log 事件
assert_eq 14 "$(jq -s '[.[] | select(.type=="log")] | length' "$out")" "A: one log event per line"
assert_eq 14 "$(jq -r 'select(.type=="log") | .line' "$out" | grep -cE '^\[[0-9]{2}:[0-9]{2}:[0-9]{2}\] ')" "A: [HH:MM:SS] timestamps"
if jq -r 'select(.type=="log") | .line' "$out" | grep -qF "\$ fake_nix"; then ok; else fail "A: command echo logged"; fi

expected_progress='{"type":"progress","id":"install","phase":"fetch","done":0,"total":5}
{"type":"progress","id":"install","phase":"fetch","done":1,"total":5}
{"type":"progress","id":"install","phase":"fetch","done":2,"total":5}
{"type":"progress","id":"install","phase":"fetch","done":3,"total":5}
{"type":"progress","id":"install","phase":"fetch","done":4,"total":5}
{"type":"progress","id":"install","phase":"fetch","done":5,"total":5}'
assert_eq "$expected_progress" "$(jq -c 'select(.type=="progress") | {type,id,phase,done,total}' "$out")" "A: fetch sequence 0/5..5/5"

# log 事件内容与原始行逐字一致（去掉时间戳前缀后 diff）
fake_nix >"$TMP/a.expected"
jq -r 'select(.type=="log") | .line' "$out" | sed 's/^\[[0-9:]\{8\}\] //' | tail -n 13 >"$TMP/a.lines"
if diff -u "$TMP/a.expected" "$TMP/a.lines" >"$TMP/a.diff" 2>&1; then ok; else fail "A: log lines differ from raw output"; cat "$TMP/a.diff" >&2; fi
# 日志文件同样收到时间戳行
assert_eq 14 "$(grep -cE '^\[[0-9]{2}:[0-9]{2}:[0-9]{2}\] ' "$INSTALLER_LOG")" "A: log file lines"

# ---- B：\r 切行 / 控制字符剥离 / JSON 转义 / 无尾换行 ----
fake_tricky() {
  printf 'first\rsecond\n'
  printf 'quote " back\\ tab\there\n'
  printf 'bell\a esc\033[31m red\033[0m end\n'
  printf 'tail without newline'
}
out="$TMP/b.jsonl"
{
  step_start install "Install system (nixos-install)"
  run fake_tricky
  step_done install
} >"$out"
if jq -e . "$out" >/dev/null 2>&1; then ok; else fail "B: invalid JSON (escaping?)"; fi
assert_eq 6 "$(jq -s '[.[] | select(.type=="log")] | length' "$out")" "B: 5 lines + command echo"
assert_eq 0 "$(jq -s '[.[] | select(.type=="progress")] | length' "$out")" "B: no progress events"
jq -r 'select(.type=="log") | .line' "$out" | sed 's/^\[[0-9:]\{8\}\] //' | tail -n 5 >"$TMP/b.lines"
printf '%b\n' 'first' 'second' 'quote " back\\ tab\there' 'bell esc[31m red[0m end' 'tail without newline' >"$TMP/b.expected"
if diff -u "$TMP/b.expected" "$TMP/b.lines" >"$TMP/b.diff" 2>&1; then ok; else fail "B: \\r/control/escape handling"; cat "$TMP/b.diff" >&2; fi

# ---- C：total=0 不确定进度 / 钳制 / 步骤 id 跟随 / 每次 run 计数清零 ----
fake_no_header() {
  printf '%s\n' \
    "copying path '/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-path-1' from 'https://cache.nixos.org'..." \
    "copying path '/nix/store/ffffffffffffffffffffffffffffffff-path-2' from 'https://cache.nixos.org'..."
}
fake_over() {
  printf '%s\n' 'these 2 paths will be fetched (1 KiB download, 1 KiB unpacked):'
  printf '%s\n' \
    "copying path '/nix/store/1' from 'https://cache.nixos.org'..." \
    "copying path '/nix/store/2' from 'https://cache.nixos.org'..." \
    "copying path '/nix/store/3' from 'https://cache.nixos.org'..." \
    "copying path '/nix/store/4' from 'https://cache.nixos.org'..."
}
out="$TMP/c.jsonl"
{
  step_start disko "Partition & format (disko)"
  run fake_no_header
  step_done disko
  step_start eval "Pre-wipe evaluation"
  run fake_over
  step_done eval
} >"$out"
expected_progress='{"type":"progress","id":"disko","phase":"fetch","done":1,"total":0}
{"type":"progress","id":"disko","phase":"fetch","done":2,"total":0}
{"type":"progress","id":"eval","phase":"fetch","done":0,"total":2}
{"type":"progress","id":"eval","phase":"fetch","done":1,"total":2}
{"type":"progress","id":"eval","phase":"fetch","done":2,"total":2}
{"type":"progress","id":"eval","phase":"fetch","done":2,"total":2}
{"type":"progress","id":"eval","phase":"fetch","done":2,"total":2}'
assert_eq "$expected_progress" "$(jq -c 'select(.type=="progress") | {type,id,phase,done,total}' "$out")" "C: indeterminate/clamp/step id"

# ---- D：失败命令——退出码经 pipefail 传播，ERR trap 仍触发 ----
fake_fail() {
  printf '%s\n' 'these 1 paths will be fetched (0 KiB download, 0 KiB unpacked):'
  printf '%s\n' "copying path '/nix/store/xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx-fail' from 'https://cache.nixos.org'..."
  printf 'error: builder failed\n' >&2
  exit 7
}
out="$TMP/d.jsonl" err="$TMP/d.err"
# 子 shell 内 set -e + ERR trap（同入口脚本语义）。注意不能把子 shell 放进
# ||/if 上下文：bash 会因此抑制其中的 errexit 与 ERR trap。外层 set +e 只为接住退出码。
set +e
( set -e; trap - EXIT; trap on_error ERR; run fake_fail ) >"$out" 2>"$err"
rc=$?
set -e
assert_eq 7 "$rc" "D: exit status propagates through pipeline"
if jq -s -e 'any(.[]; .type=="done" and .ok==false)' "$out" >/dev/null; then ok; else fail "D: done ok:false event"; fi
if jq -r 'select(.type=="log") | .line' "$out" | grep -qF 'error: builder failed'; then ok; else fail "D: stderr merged into stream"; fi
assert_eq 2 "$(jq -s '[.[] | select(.type=="progress")] | length' "$out")" "D: progress emitted before failure"
if grep -qF 'Installation failed (exit code 7)' "$err"; then ok; else fail "D: ERR trap fired"; fi

# ---- E：非进度模式行为不变（原始行到 stdout + tee 日志，无 JSON）----
PROGRESS_MODE=false
out="$TMP/e.out"
run fake_nix >"$out"
PROGRESS_MODE=true
if grep -q '{"type"' "$out"; then fail "E: JSON leaked into normal mode"; else ok; fi
assert_eq 14 "$(wc -l <"$out")" "E: command echo + 13 raw lines on stdout"
tail -n 13 "$out" >"$TMP/e.lines"
if diff -u "$TMP/a.expected" "$TMP/e.lines" >"$TMP/e.diff" 2>&1; then ok; else fail "E: normal-mode stdout changed"; cat "$TMP/e.diff" >&2; fi
if grep -qF 'installing the boot loader...' "$INSTALLER_LOG"; then ok; else fail "E: tee to log in normal mode"; fi

# ---- F：实时性——tr 必须行缓冲（stdbuf -oL），首行在命令结束前就可观测 ----
# 回归 VM 真安装暴露的块缓冲 bug：无 stdbuf 时 tr 把输出憋到进程结束。
slow_producer() { printf 'first-line\n'; sleep 1; printf 'second-line\n'; }
out="$TMP/f.jsonl"
{ step_start install "Install system"; run slow_producer; step_done install; } >"$out" &
fpid=$!
sleep 0.4
if grep -q 'first-line' "$out"; then ok; else fail "F: first line not streamed before command finished (block buffering?)"; fi
wait "$fpid"
if grep -q 'second-line' "$out"; then ok; else fail "F: second line missing after completion"; fi

# ---- G：同一 run 内多批次累计——total 累加、done 单调，gauge 不回退 ----
fake_two_batches() {
  printf '%s\n' 'these 2 paths will be fetched (1 KiB download, 1 KiB unpacked):'
  printf '%s\n' "copying path '/nix/store/b1' from 'https://cache.nixos.org'..."
  printf '%s\n' "copying path '/nix/store/b2' from 'https://cache.nixos.org'..."
  printf '%s\n' 'these 3 paths will be fetched (2 KiB download, 2 KiB unpacked):'
  printf '%s\n' "copying path '/nix/store/b3' from 'https://cache.nixos.org'..."
  printf '%s\n' "copying path '/nix/store/b4' from 'https://cache.nixos.org'..."
  printf '%s\n' "copying path '/nix/store/b5' from 'https://cache.nixos.org'..."
}
out="$TMP/g.jsonl"
{ step_start install "Install system"; run fake_two_batches; step_done install; } >"$out"
assert_eq '0 2 1 2 2 2 2 5 3 5 4 5 5 5' "$(jq -r 'select(.type=="progress") | "\(.done) \(.total)"' "$out" | tr '\n' ' ' | sed 's/ $//')" "G: cumulative batches, monotonic done"

# ---- H：v1.3 build/copy 阶段——批次头、building 行、copying N paths、单数头 ----
fake_build_copy() {
  printf '%s\n' 'these 2 derivations will be built:'
  printf '%s\n' "building '/nix/store/a1111111111111111111111111111111-foo-1.0.drv'..."
  printf '%s\n' "building '/nix/store/a2222222222222222222222222222222-bar-2.0.drv'..."
  printf '%s\n' 'copying 2 paths...'
  printf '%s\n' "copying path '/nix/store/a1111111111111111111111111111111-foo-1.0' to 'local'..."
  printf '%s\n' "copying path '/nix/store/a2222222222222222222222222222222-bar-2.0' to 'local'..."
  printf '%s\n' 'this derivation will be built:'
  printf '%s\n' "building '/nix/store/a3333333333333333333333333333333-baz-3.0.drv'..."
  printf '%s\n' 'this path will be fetched (1 KiB download, 1 KiB unpacked):'
  printf '%s\n' "copying path '/nix/store/a4444444444444444444444444444444-qux-4.0' from 'https://cache.nixos.org'..."
  printf '%s\n' 'copying 1 path...'
  printf '%s\n' "copying path '/nix/store/a5555555555555555555555555555555-quux-5.0' to 'local'..."
}
out="$TMP/h.jsonl"
{ step_start install "Install system"; run fake_build_copy; step_done install; } >"$out"
assert_eq 'build 0 2 build 1 2 build 2 2 copy 0 2 copy 1 2 copy 2 2 build 2 3 build 3 3 fetch 0 1 fetch 1 1 copy 2 3 copy 3 3' \
  "$(jq -r 'select(.type=="progress") | "\(.phase) \(.done) \(.total)"' "$out" | tr '\n' ' ' | sed 's/ $//')" \
  "H: build/copy phases, singular headers, cumulative totals"

# ---- I：现代 nixos-install（nix build --store 目标）：无 copy 批次头时 to 行计入 fetch ----
fake_local_copy() {
  printf '%s\n' 'these 2 paths will be fetched (1 KiB download, 1 KiB unpacked):'
  printf '%s\n' "copying path '/nix/store/b1111111111111111111111111111111-foo-1.0' from 'https://cache.nixos.org'..."
  printf '%s\n' "copying path '/nix/store/b2222222222222222222222222222222-bar-2.0' to 'local'..."
  printf '%s\n' "copying path '/nix/store/b3333333333333333333333333333333-baz-3.0' to 'local'..."
  printf '%s\n' 'these 1 derivations will be built:'
  printf '%s\n' "building '/nix/store/b4444444444444444444444444444444-qux-4.0.drv'..."
}
out="$TMP/i.jsonl"
{ step_start install "Install system"; run fake_local_copy; step_done install; } >"$out"
assert_eq 'fetch 0 2 fetch 1 2 fetch 2 2 fetch 2 2 build 0 1 build 1 1' \
  "$(jq -r 'select(.type=="progress") | "\(.phase) \(.done) \(.total)"' "$out" | tr '\n' ' ' | sed 's/ $//')" \
  "I: local-store copies without copy header count into fetch batch (clamped)"

printf 'test-progress: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1