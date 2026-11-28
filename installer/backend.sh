#!/usr/bin/env bash
# 无 TUI 安装后端：--config JSON（不含密码）+ 环境变量/交互提供密码。
# 可用于无人值守测试；CI 中密码经 INSTALLER_*_PASSWORD 环境变量传入。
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
用法: installer/backend.sh [--config FILE] [选项]
  --config FILE     JSON 答案（见 installer/example-config.json；不含密码）
  --dry-run         只生成配置并打印 disko 脚本，不修改磁盘
  --yes-erase       显式确认清盘（等价于 config.confirm="ERASE"）
  --disk PATH       /dev/disk/by-id/...（覆盖 config）
  --hostname NAME   默认 wujie14
  --encrypt BOOL    true/false，默认 true
  --mesh BOOL       true/false，默认 false
  --mesh-ipv4 CIDR  mesh=true 时必填
  --age-key PATH    mesh=true 时必填
密码：INSTALLER_LUKS_PASSWORD / INSTALLER_WZY_PASSWORD / INSTALLER_ROOT_PASSWORD；
未提供且有 TTY+gum 时交互输入。密码不写入任何文件/日志/命令行。
EOF
}

norm_bool() {
  case "$1" in
    true | yes | 1) printf 'true' ;;
    false | no | 0) printf 'false' ;;
    *) die "布尔值必须是 true/false：$1" ;;
  esac
}

CONFIG_FILE="" YES_ERASE=false confirm=""
f_disk="" f_hostname="" f_encrypt="" f_mesh="" f_ipv4="" f_age=""
while [ $# -gt 0 ]; do
  case "$1" in
    --config) CONFIG_FILE=${2:?--config 需要文件}; shift ;;
    --dry-run) DRY_RUN=true ;;
    --yes-erase) YES_ERASE=true ;;
    --disk) f_disk=${2:?}; shift ;;
    --hostname) f_hostname=${2:?}; shift ;;
    --encrypt) f_encrypt=$(norm_bool "${2:?}"); shift ;;
    --mesh) f_mesh=$(norm_bool "${2:?}"); shift ;;
    --mesh-ipv4) f_ipv4=${2:?}; shift ;;
    --age-key) f_age=${2:?}; shift ;;
    -h | --help) usage; exit 0 ;;
    *) die "未知参数：$1（见 --help）" ;;
  esac
  shift
done

if [ -n "$CONFIG_FILE" ]; then
  [ -r "$CONFIG_FILE" ] || die "无法读取 config：$CONFIG_FILE"
  jq -e 'type == "object"' "$CONFIG_FILE" >/dev/null || die "config 必须是 JSON 对象"
  DISK=$(jq -r '.disk // empty' "$CONFIG_FILE")
  # 注意：jq 的 `//` 会把 false 当空值，布尔字段必须用 has() 判断。
  ENCRYPT=$(norm_bool "$(jq -r 'if has("encrypt") then .encrypt else true end' "$CONFIG_FILE")")
  HOSTNAME=$(jq -r '.hostname // "wujie14"' "$CONFIG_FILE")
  MESH=$(norm_bool "$(jq -r 'if has("mesh") then .mesh else false end' "$CONFIG_FILE")")
  MESH_IPV4=$(jq -r '.meshIpv4 // empty' "$CONFIG_FILE")
  AGE_KEY=$(jq -r '.ageKey // empty' "$CONFIG_FILE")
  confirm=$(jq -r '.confirm // empty' "$CONFIG_FILE")
fi
if [ -n "$f_disk" ]; then DISK=$f_disk; fi
if [ -n "$f_hostname" ]; then HOSTNAME=$f_hostname; fi
if [ -n "$f_encrypt" ]; then ENCRYPT=$f_encrypt; fi
if [ -n "$f_mesh" ]; then MESH=$f_mesh; fi
if [ -n "$f_ipv4" ]; then MESH_IPV4=$f_ipv4; fi
if [ -n "$f_age" ]; then AGE_KEY=$f_age; fi

# 禁止自动确认清盘：必须显式 --yes-erase 或 config.confirm="ERASE"。
if [ "$DRY_RUN" != "true" ] && [ "$YES_ERASE" != "true" ] && [ "$confirm" != "ERASE" ]; then
  die "必须显式确认清盘：--yes-erase 或 config 里 \"confirm\": \"ERASE\""
fi

# 密码：优先环境变量（CI），读入后立即 unset；其次 TTY 交互；dry-run 用占位值。
LUKS_PASS="${INSTALLER_LUKS_PASSWORD:-}"
WZY_PASS="${INSTALLER_WZY_PASSWORD:-}"
ROOT_PASS="${INSTALLER_ROOT_PASSWORD:-}"
unset INSTALLER_LUKS_PASSWORD INSTALLER_WZY_PASSWORD INSTALLER_ROOT_PASSWORD
if [ "$DRY_RUN" = "true" ]; then
  : "${LUKS_PASS:=dry-run}" "${WZY_PASS:=dry-run}" "${ROOT_PASS:=dry-run}"
else
  if [ "$ENCRYPT" = "true" ] && [ -z "$LUKS_PASS" ]; then
    if [ -t 0 ] && command -v gum >/dev/null 2>&1; then
      LUKS_PASS=$(prompt_secret_twice "LUKS 密码")
    else
      die "缺少 LUKS 密码：设置 INSTALLER_LUKS_PASSWORD 或在 TTY 中运行"
    fi
  fi
  if [ -z "$WZY_PASS" ]; then
    if [ -t 0 ] && command -v gum >/dev/null 2>&1; then
      WZY_PASS=$(prompt_secret_twice "wzy 用户密码")
    else
      die "缺少 wzy 密码：设置 INSTALLER_WZY_PASSWORD 或在 TTY 中运行"
    fi
  fi
  if [ -z "$ROOT_PASS" ]; then
    if [ -t 0 ] && command -v gum >/dev/null 2>&1; then
      ROOT_PASS=$(prompt_secret_twice "root 密码")
    else
      die "缺少 root 密码：设置 INSTALLER_ROOT_PASSWORD 或在 TTY 中运行"
    fi
  fi
fi

run_install
log "后端执行结束；重启后从目标盘启动（UEFI 启动顺序必要时自行调整）"
