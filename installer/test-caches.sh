#!/usr/bin/env bash
# 缓存/镜像配置同步检查：modules/system.nix 是系统侧唯一事实来源；
# install.sh（bootstrap）与 installer/loom/src/install_cmd.rs（Loom）里的
# 安装期副本必须保持同样的 substituters 顺序与 trusted-public-keys。
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# ---- modules/system.nix ----
awk '/substituters = lib\.mkForce \[/{f=1; next} f && /\];/{f=0} f' \
  "$ROOT/modules/system.nix" | grep -oE 'https://[^"]+' >"$TMP/system_urls"
awk '/trusted-public-keys = (lib\.mkForce )?\[/{f=1; next} f && /\];/{f=0} f' \
  "$ROOT/modules/system.nix" | grep -oE '"[^"]+"' | tr -d '"' >"$TMP/system_keys"

# ---- install.sh ----
grep -E '^substituters = ' "$ROOT/install.sh" |
  grep -oE 'https://[^ ]+' >"$TMP/install_urls"
grep -E '^trusted-public-keys = ' "$ROOT/install.sh" |
  sed 's/^trusted-public-keys = //' | tr ' ' '\n' | sed '/^$/d' >"$TMP/install_keys"

# ---- installer/loom/src/install_cmd.rs ----
RUST="$ROOT/installer/loom/src/install_cmd.rs"
awk '/let substituters = format!\(/{f=1; next} f && /https:\/\//{print; exit}' "$RUST" |
  grep -oE 'https://[^ "]+' >"$TMP/rust_urls"
awk '/const INSTALLER_PUBLIC_KEYS: &str = concat!\(/{f=1; next} f && /^\);/{f=0} f' "$RUST" |
  grep -oE '"[^"]+"' | tr -d '"' | tr ' ' '\n' | sed '/^$/d' >"$TMP/rust_keys"

fail=0
for name in system_urls install_urls rust_urls system_keys install_keys rust_keys; do
  if [ ! -s "$TMP/$name" ]; then
    printf 'FAIL: extracted %s is empty\n' "$name" >&2
    fail=1
  fi
done
if [ "$fail" -ne 0 ]; then
  exit 1
fi

compare() { # label canonical other
  if ! diff -u "$2" "$3" >"$TMP/diff"; then
    printf 'FAIL: %s out of sync:\n' "$1" >&2
    cat "$TMP/diff" >&2
    fail=1
  fi
}
compare "install.sh substituters" "$TMP/system_urls" "$TMP/install_urls"
compare "Loom substituters" "$TMP/system_urls" "$TMP/rust_urls"
compare "install.sh trusted-public-keys" "$TMP/system_keys" "$TMP/install_keys"
compare "Loom trusted-public-keys" "$TMP/system_keys" "$TMP/rust_keys"

grep -q 'http-connections = 4;' "$ROOT/modules/system.nix" || {
  printf 'FAIL: modules/system.nix http-connections != 4\n' >&2
  fail=1
}
grep -q '^http-connections = 4$' "$ROOT/install.sh" || {
  printf 'FAIL: install.sh http-connections != 4\n' >&2
  fail=1
}

if [ "$fail" -ne 0 ]; then
  printf 'cache config check failed\n' >&2
  exit 1
fi
printf 'test-caches: system/install.sh/Loom caches in sync\n'
