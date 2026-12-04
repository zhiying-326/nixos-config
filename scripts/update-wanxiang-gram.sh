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

new=$(nix store prefetch-file --json "$url" | grep -o '"hash":"[^"]*"' | cut -d'"' -f4)
if [ -z "$new" ]; then
  echo "error: failed to prefetch $url" >&2
  exit 1
fi

old=$(sed -n 's/^[[:space:]]*hash = "\(sha256-[^"]*\)";.*/\1/p' "$file")
if [ -z "$old" ]; then
  echo "error: no sha256 hash found in $file" >&2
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
