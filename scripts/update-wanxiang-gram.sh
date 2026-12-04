#!/usr/bin/env bash
# 万象拼音语法模型（wanxiang-lts-zh-hans.gram）：上游反复覆盖同一个 LTS
# 发布资产，仓库里的固定输出哈希会过期。本脚本预取最新文件并就地更新
# modules/desktop.nix 中的哈希；哈希未变时不做任何修改。
#
# 调用方：
#   - .github/workflows/update-gram.yml（每日定时刷新并提交）
#   - install.sh（安装前兜底修正，预取的文件构建时直接复用，无额外下载）
#   - 手动：rebuild 报 hash mismatch 时跑一次即可
set -euo pipefail
cd "$(dirname "$0")/.."

url='https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram'
file='modules/desktop.nix'

old=$(sed -n 's/^[[:space:]]*hash = "\(sha256-[^"]*\)";.*/\1/p' "$file")
if [ -z "$old" ]; then
  echo "error: no sha256 hash found in $file" >&2
  exit 1
fi

# store 里已有同哈希文件时直接跳过，不重复下载 382MB。
# （此时即使上游已更新也不影响构建：fetchurl 用钉住的旧文件照样成功，
# 新哈希由每日 CI 刷新。）
for p in /nix/store/*-wanxiang-lts-zh-hans.gram; do
  [ -e "$p" ] || continue
  if [ "$(nix hash file --sri "$p")" = "$old" ]; then
    echo "wanxiang gram already in store: $p"
    echo "hash up-to-date: $old (skip download)"
    exit 0
  fi
done

new=$(nix store prefetch-file --json "$url" | grep -o '"hash":"[^"]*"' | cut -d'"' -f4)
if [ -z "$new" ]; then
  echo "error: failed to prefetch $url" >&2
  exit 1
fi

if [ "$old" = "$new" ]; then
  echo "wanxiang gram hash up-to-date: $new"
  exit 0
fi

sed -i "s|$old|$new|" "$file"
echo "wanxiang gram hash updated:"
echo "  old: $old"
echo "  new: $new"
