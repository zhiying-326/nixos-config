#!/usr/bin/env bash
# loom relay CLI 回归：CR/LF 分帧、控制字符过滤、日志落盘、fetch/build
# 进度事件。假定 target/debug/loom 已构建（CI: cargo build 之后）。
set -Eeuo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
BIN=${LOOM_BIN:-$ROOT/target/debug/loom}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat >"$TMP/in" <<'EOF'
these 2 paths will be fetched
copying path '/nix/store/aaaa-hello-1.0' from 'https://cache.nixos.org'...
this path will be fetched
copying path '/nix/store/aaaa-world-1.0' to 'local'
these 1 derivations will be built
building '/nix/store/bbbb-marker-1.0.drv'...
EOF

"$BIN" relay --step install --log "$TMP/log" <"$TMP/in" >"$TMP/out"

got=$(jq -r 'select(.type == "progress") | "\(.phase):\(.done)/\(.total)"' "$TMP/out")
want=$'fetch:0/2\nfetch:1/2\nfetch:1/3\nfetch:2/3\nbuild:0/1\nbuild:1/1'
[ "$got" = "$want" ] || {
  printf 'progress mismatch:\nwant:\n%s\ngot:\n%s\n' "$want" "$got" >&2
  exit 1
}

logs=$(jq -r 'select(.type == "log") | .line' "$TMP/out" | wc -l)
[ "$logs" -eq 6 ] || {
  printf 'expected 6 log events, got %s\n' "$logs" >&2
  exit 1
}
grep -q '^\[[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\] these 2 paths will be fetched$' "$TMP/log" || {
  printf 'log file missing timestamped line\n' >&2
  exit 1
}

printf 'test-relay: ok\n'
