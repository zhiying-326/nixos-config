#!/usr/bin/env bash
# gum TUI 前端（回退路径：install.sh --gum；默认前端是 Loom）：
# 选语言 -> 收集答案 -> 汇总确认 -> 调用 run_install。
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
Usage: installer/tui.sh [--dry-run]
  --dry-run   generate config and print the disko script only; no disk changes
Unattended: installer/backend.sh --config FILE (see installer/example-config.json)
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
    *) die "unknown argument: $1 (see --help)" ;;
  esac
  shift
done

gum_require
[ -t 0 ] || die "gum needs a TTY; for unattended use backend.sh --config"

# 第一个问题：语言（默认 English）。
choose_language

choose_disk() {
  local live sel row p size model serial
  live=$(live_disk)
  if [ -n "$live" ]; then
    log "$(t 'Excluded live boot disk' '已排除 live 启动盘'): $live"
  fi
  mapfile -t rows < <(list_disks "$live")
  if [ "${#rows[@]}" -eq 0 ]; then
    die "$(t 'No usable target disk (live boot disk/zram/dm excluded)' '没有可用的目标磁盘（已排除 live 启动盘/zram/dm）')"
  fi
  local labels=()
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r p size model serial _ <<<"$row"
    labels+=("$p  $size  $model  $serial")
  done
  sel=$(gum choose --height 15 --header "$(t 'Select the target disk (the WHOLE disk will be erased)' '选择目标磁盘（整盘将被清空）')" "${labels[@]}") || die "$(t 'cancelled' '已取消')"
  DISK=${sel%% *}
  # 选盘后立刻校验（整盘/非 live/未挂载/容量），别让用户填完密码才失败。
  validate_disk
}

gum style --border rounded --padding "0 2" \
  "$(t 'NixOS Interactive Installer' 'NixOS 交互式安装器')" \
  "$(t 'desktop + optional mesh · user wzy · whole-disk install' 'desktop + 可选 mesh · 固定用户 wzy · 整盘安装')"
log "$(t 'Log (no passwords)' '日志（不含密码）'): $LOG"

choose_disk
warn_disk
disk_summary

ENCRYPT=$(ask_yes_no "$(t 'Enable LUKS full-disk encryption? (recommended)' '启用 LUKS 全盘加密？（推荐）')" yes)
HOSTNAME=""
while :; do
  HOSTNAME=$(prompt_text "$(t 'Hostname' '主机名')" "wujie14")
  if hostname_valid "$HOSTNAME"; then break; fi
  warn "$(t 'Invalid hostname (start with a letter; letters, digits, hyphen)' 'hostname 不合法（以字母开头；字母数字与连字符）'): $HOSTNAME"
done
log "$(t "Note: flake host will be '$HOSTNAME'; rebuild with /etc/nixos#$HOSTNAME." "提示：flake host 将与 hostname 同名（$HOSTNAME）；日后 rebuild 用 /etc/nixos#$HOSTNAME。")"

MESH=$(ask_yes_no "$(t 'Install mesh (mihomo + EasyTier)? Requires an age key' '安装 mesh（mihomo + EasyTier）？需要 age key')" no)
if [ "$MESH" = "true" ]; then
  # age-keygen 在下面的校验循环里用；不在 devShell 里运行时提前给出明确错误。
  require_cmds age age-keygen
  while :; do
    AGE_KEY=$(prompt_text "$(t 'Path to the age key (USB stick or mount point)' 'age key 路径（U 盘或临时挂载点）')" "/run/media/wzy/USB/keys.txt")
    if [ -r "$AGE_KEY" ] && age-keygen -y "$AGE_KEY" >/dev/null 2>&1; then break; fi
    warn "$(t 'age key missing/unreadable/not a valid age identity' 'age key 不存在/不可读/不是有效 age 私钥'): $AGE_KEY"
  done
  while :; do
    # 约定：wujie14=.1，vm=.2，Arch=.3；同名重装沿用本机 IP，新机器从 .4 起。
    ipv4_default="10.126.126.4/24"
    case "$HOSTNAME" in
      wujie14) ipv4_default="10.126.126.1/24" ;;
      vm) ipv4_default="10.126.126.2/24" ;;
      Arch) ipv4_default="10.126.126.3/24" ;;
    esac
    MESH_IPV4=$(prompt_text "$(t 'EasyTier static IPv4 (CIDR; convention: wujie14=.1, vm=.2, Arch=.3, new nodes from .4)' 'EasyTier 静态 IPv4（CIDR；约定 wujie14=.1、vm=.2、Arch=.3，新机器从 .4 起）')" "$ipv4_default")
    if ipv4_valid "$MESH_IPV4"; then break; fi
    warn "$(t 'Invalid IPv4 (need a usable host address in CIDR form)' 'IPv4 不合法（需要可用主机地址的 CIDR）'): $MESH_IPV4"
  done
fi
if [ "$MESH" = "true" ] && [ "$ENCRYPT" = "false" ]; then
  warn "$(t 'mesh without LUKS: the age key and mesh secrets will be stored unencrypted on disk' 'mesh 且未启用 LUKS：age 私钥和 mesh secrets 将明文落盘')"
fi

if [ "$DRY_RUN" = "true" ]; then
  LUKS_PASS=dry-run WZY_PASS=dry-run ROOT_PASS=dry-run
else
  if [ "$ENCRYPT" = "true" ]; then
    LUKS_PASS=$(prompt_secret_twice "$(t 'LUKS passphrase (typed at every boot)' 'LUKS 密码（每次启动输入）')")
  fi
  WZY_PASS=$(prompt_secret_twice "$(t 'wzy user password (login / sudo / keyring)' 'wzy 用户密码（登录/sudo/keyring）')")
  ROOT_PASS=$(prompt_secret_twice "$(t 'root password' 'root 密码')")
fi

# 汇总确认：只显示路径与开关，不显示任何密码。
profile="desktop"
if [ "$MESH" = "true" ]; then profile="desktop + mesh"; fi
partitions=$(disk_partitions)
summary=$(printf '%s\n' \
  "$(t 'Target disk' '目标磁盘'): $DISK" \
  "          $(lsblk -dnro MODEL,SERIAL,SIZE "$DISK" 2>/dev/null | sed 's/\\x20/ /g')" \
  "$(t 'Existing partitions' '现有分区'):" \
  "$partitions" \
  "$(t 'LUKS encryption' 'LUKS 加密'): $ENCRYPT" \
  "$(t 'Hostname' '主机名'):   $HOSTNAME" \
  "$(t 'Profile' '配置'):     $profile")
if [ "$MESH" = "true" ]; then
  summary+=$(printf '\n%s: %s\n%s:  %s' \
    "$(t 'mesh IPv4' 'mesh IPv4')" "$MESH_IPV4" \
    "$(t 'age key' 'age key')" "$AGE_KEY")
fi
gum style --border rounded --padding "1 2" "$summary"
warn_disk

base=$(basename "$(readlink -f "$DISK")")
ans=$(gum input --header "$(t "Type ERASE (or disk name $base) to confirm wiping the whole disk" "输入 ERASE（或磁盘名 $base）确认清空整盘")" --placeholder "ERASE") || die "$(t 'cancelled' '已取消')"
if [ "$ans" != "ERASE" ] && [ "$ans" != "$base" ]; then
  die "$(t 'Not confirmed; aborted' '未确认清盘，已取消')"
fi

run_install

if [ "$DRY_RUN" != "true" ]; then
  if gum confirm --default=yes "$(t 'Installation complete. Reboot into the new system now?' '安装完成，现在重启进入新系统？')"; then
    reboot
  fi
  if [ "${INSTALLER_EXPORT_HOME:-1}" != "0" ]; then
    log "$(t "Reboot manually later; config is in /etc/nixos/hosts/$HOSTNAME (flake attr: $HOSTNAME), and the repo copy is in ~/nixos-config." "稍后手动重启即可；配置在 /etc/nixos/hosts/$HOSTNAME（flake attr: $HOSTNAME），repo 副本在 ~/nixos-config。")"
  else
    log "$(t "Reboot manually later; config is in /etc/nixos/hosts/$HOSTNAME (flake attr: $HOSTNAME)." "稍后手动重启即可；配置在 /etc/nixos/hosts/$HOSTNAME（flake attr: $HOSTNAME）。")"
  fi
fi
