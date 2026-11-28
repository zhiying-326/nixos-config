#!/usr/bin/env bash
# gum TUI 前端：收集答案 -> 汇总确认 -> 调用 run_install。
# 由 install.sh 在 `nix develop .#installer` 中启动，也可手动运行。
# shellcheck source-path=SCRIPTDIR
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SRC_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/checks.sh
source "$SCRIPT_DIR/lib/checks.sh"
# shellcheck source=lib/disks.sh
source "$SCRIPT_DIR/lib/disks.sh"
# shellcheck source=lib/secrets.sh
source "$SCRIPT_DIR/lib/secrets.sh"
# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh"
# shellcheck source=lib/ui.sh
source "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/install.sh
source "$SCRIPT_DIR/lib/install.sh"
setup_traps

usage() {
  cat <<'EOF'
用法: installer/tui.sh [--dry-run]
  --dry-run   只生成配置并打印 disko 脚本，不修改磁盘
无人值守: installer/backend.sh --config FILE（见 installer/example-config.json）
EOF
}

# --config 直接转交后端（保留全部原始参数）
orig_args=("$@")
for a in "$@"; do
  if [ "$a" = "--config" ]; then
    exec "$SCRIPT_DIR/backend.sh" "${orig_args[@]}"
  fi
done
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=true ;;
    -h | --help) usage; exit 0 ;;
    *) die "未知参数：$1（见 --help）" ;;
  esac
  shift
done

gum_require
[ -t 0 ] || die "gum 需要 TTY；无人值守请用 backend.sh --config"

choose_disk() {
  local live sel row p size model serial
  live=$(live_disk)
  if [ -n "$live" ]; then
    log "已排除 live 启动盘：$live"
  fi
  mapfile -t rows < <(list_disks "$live")
  if [ "${#rows[@]}" -eq 0 ]; then
    die "没有可用的目标磁盘（已排除 live 启动盘/zram/dm）"
  fi
  local labels=()
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r p size model serial _ <<<"$row"
    labels+=("$p  $size  $model  $serial")
  done
  sel=$(gum choose --height 15 --header "选择目标磁盘（整盘清空，不可恢复）" "${labels[@]}") \
    || die "已取消"
  DISK=${sel%% *}
}

gum style --border rounded --padding "0 2" \
  "NixOS 交互式安装器" "desktop + 可选 mesh · 固定用户 wzy · 整盘安装"
log "日志：$LOG（不含密码）"

choose_disk
warn_disk
disk_summary

ENCRYPT=$(ask_yes_no "启用 LUKS 全盘加密？（推荐）" yes)
HOSTNAME=""
while :; do
  HOSTNAME=$(prompt_text "主机名" "wujie14")
  if hostname_valid "$HOSTNAME"; then break; fi
  warn "hostname 不合法（字母数字与连字符）：$HOSTNAME"
done

MESH=$(ask_yes_no "安装 mesh（mihomo + EasyTier）？需要 age key" no)
if [ "$MESH" = "true" ]; then
  while :; do
    AGE_KEY=$(prompt_text "age key 路径（U 盘或临时挂载点）" "/run/media/wzy/USB/keys.txt")
    if [ -r "$AGE_KEY" ] && age-keygen -y "$AGE_KEY" >/dev/null 2>&1; then break; fi
    warn "age key 不存在/不可读/不是有效 age 私钥：$AGE_KEY"
  done
  while :; do
    MESH_IPV4=$(prompt_text "EasyTier 静态 IPv4（CIDR，避开 .1/.2/.3）" "10.126.126.4/24")
    if ipv4_valid "$MESH_IPV4"; then break; fi
    warn "IPv4 不合法（需要可用主机地址的 CIDR）：$MESH_IPV4"
  done
fi

if [ "$DRY_RUN" = "true" ]; then
  LUKS_PASS=dry-run WZY_PASS=dry-run ROOT_PASS=dry-run
else
  if [ "$ENCRYPT" = "true" ]; then
    LUKS_PASS=$(prompt_secret_twice "LUKS 密码（每次启动输入）")
  fi
  WZY_PASS=$(prompt_secret_twice "wzy 用户密码（登录/sudo/keyring）")
  ROOT_PASS=$(prompt_secret_twice "root 密码")
fi

# 汇总确认：只显示路径与开关，不显示任何密码。
profile="desktop"
if [ "$MESH" = "true" ]; then profile="desktop + mesh"; fi
summary=$(printf '%s\n' \
  "目标磁盘: $DISK" \
  "          $(lsblk -dnro MODEL,SERIAL,SIZE "$DISK" 2>/dev/null)" \
  "LUKS 加密: $ENCRYPT" \
  "主机名:   $HOSTNAME" \
  "配置:     $profile")
if [ "$MESH" = "true" ]; then
  summary+=$(printf '\nmesh IPv4: %s\nage key:  %s（只复制，不显示内容）' "$MESH_IPV4" "$AGE_KEY")
fi
gum style --border rounded --padding "1 2" "$summary"
warn_disk

base=$(basename "$(readlink -f "$DISK")")
ans=$(gum input --placeholder "输入 ERASE（或磁盘名 $base）确认清空整盘") || die "已取消"
if [ "$ans" != "ERASE" ] && [ "$ans" != "$base" ]; then
  die "未确认清盘，已取消"
fi

run_install

if [ "$DRY_RUN" != "true" ]; then
  if gum confirm --default=yes "安装完成，现在重启进入新系统？"; then
    reboot
  fi
  log "稍后手动重启即可；新系统配置在 /etc/nixos（host: installer）"
fi
