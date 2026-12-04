#!/usr/bin/env bash
# 万象拼音语法模型（wanxiang-lts-zh-hans.gram）：上游反复覆盖同一个 LTS
# 发布资产，仓库里的固定输出哈希会过期。本脚本预取最新文件并就地更新
# modules/desktop.nix 中的哈希；哈希未变时不做任何修改。
#
# 调用方：
#   - .github/workflows/update-gram.yml（每日定时刷新并提交）
#   - install.sh（安装前兜底修正；store 已有同哈希文件时跳过下载）
#   - 手动：rebuild 报 hash mismatch 时跑一次即可
set -euo pipefail
cd "$(dirname "$0")/.."

file='modules/desktop.nix'
# 与 modules/desktop.nix 的 urls 保持一致：GitHub 优先，加速镜像兜底。
# 镜像只在 GitHub 不可达时启用（CI 在 GitHub runner 上跑，永远直连）。
urls=(
  'https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram'
  'https://ghfast.top/https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram'
  'https://gh-proxy.com/https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram'
)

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

new=""
for u in "${urls[@]}"; do
  if out=$(nix store prefetch-file --json "$u" 2>/dev/null); then
    new=$(printf '%s' "$out" | grep -o '"hash":"[^"]*"' | cut -d'"' -f4)
    if [ -n "$new" ]; then
      break
    fi
  fi
  echo "warning: prefetch failed via $u" >&2
done
if [ -z "$new" ]; then
  echo "error: failed to prefetch from all sources" >&2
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
