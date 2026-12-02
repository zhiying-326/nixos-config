#!/usr/bin/env bash
# 从 installer/loom 源码重建随仓库携带的静态 Loom 二进制（installer/bin/loom）。
# 用法：./installer/update-loom.sh
# 注意：源码改动先 git add，再运行本脚本——git flake 只纳入已跟踪文件。
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
OUT=$(nix build "$REPO_ROOT#loom-static" --no-link --print-out-paths)
install -m 755 "$OUT/bin/loom" "$SCRIPT_DIR/bin/loom"
version=$("$SCRIPT_DIR/bin/loom" --version)
printf 'updated %s (%s)\n' "$SCRIPT_DIR/bin/loom" "$version"
