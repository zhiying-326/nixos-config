#!/usr/bin/env bash
# 从 GitHub 私有仓库拉取 mihomo config.yaml，安装到 /etc/mihomo/config.yaml。
# 配置里有订阅 token，所以不经过 Nix store，也不提交到本仓库。
set -euo pipefail

repo="${MIHOMO_CONFIG_REPO:-zhiying-326/mihomo-config}"
ref="${MIHOMO_CONFIG_REF:-main}"
path="${MIHOMO_CONFIG_PATH:-config.yaml}"

if ! command -v gh >/dev/null 2>&1; then
  echo "需要 gh（GitHub CLI）：nix shell nixpkgs#gh -c $0" >&2
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  echo "gh 尚未登录，请先执行：gh auth login" >&2
  exit 1
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

gh api \
  -H 'Accept: application/vnd.github.raw' \
  "repos/$repo/contents/$path?ref=$ref" >"$tmp"

if [[ ! -s "$tmp" ]]; then
  echo "拉取到的配置为空：$repo/$path@$ref" >&2
  exit 1
fi

# NixOS 服务把 mihomo 的状态目录放在 /var/lib/private/mihomo，并通过
# `-ext-ui` 使用 nixpkgs 的 metacubexd。Arch 配置里的
# /var/lib/mihomo/ui 会被 mihomo 校验拒绝（path is not subpath of home
# directory），因此去掉这两个 Arch 专用字段。
sed -i '/^external-ui:/d; /^external-ui-url:/d' "$tmp"

sudo install -d -m 700 /etc/mihomo
sudo install -m 600 "$tmp" /etc/mihomo/config.yaml
sudo systemctl restart mihomo

# 首次启动要下载 GeoSite/MMDB，服务会有一小段 activating
for _ in $(seq 1 30); do
  systemctl is-active --quiet mihomo && break
  sleep 1
done

if ! systemctl is-active --quiet mihomo; then
  echo "mihomo 启动失败，查看：sudo journalctl -u mihomo -n 50 --no-pager" >&2
  exit 1
fi

echo "已更新 mihomo 配置：$repo@$ref:$path"
echo "查看状态：systemctl status mihomo --no-pager"
