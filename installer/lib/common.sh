# shellcheck shell=bash
# 共享基础设施：日志、错误处理、锁、工作目录。由 tui.sh / backend.sh source。
# 入口脚本负责 set -Eeuo pipefail 并调用 setup_traps。

LOG="${INSTALLER_LOG:-/tmp/nixos-installer.log}"
RUN_DIR=/run/nixos-installer
LUKS_KEYFILE="$RUN_DIR/luks.key"
AGE_KEYFILE="$RUN_DIR/age.key"
WORKDIR=""

# 安装答案（由前端设置；这里给默认值，避免 set -u 报错）。
# 密码只存在于 shell 变量：不写文件、不进环境变量/命令行/日志/Nix store。
SRC_DIR="${SRC_DIR:-}"
DISK="${DISK:-}"
ENCRYPT="${ENCRYPT:-true}"
HOSTNAME="${HOSTNAME:-wujie14}"
MESH="${MESH:-false}"
MESH_IPV4="${MESH_IPV4:-}"
AGE_KEY="${AGE_KEY:-}"
DRY_RUN="${DRY_RUN:-false}"
LUKS_PASS="${LUKS_PASS:-}"
WZY_PASS="${WZY_PASS:-}"
ROOT_PASS="${ROOT_PASS:-}"

# 进度模式：backend.sh --progress 置 true，stdout 只输出 JSONL 事件供前端渲染。
PROGRESS_MODE="${PROGRESS_MODE:-false}"

# JSONL 步骤事件（仅进度模式输出到 stdout；普通模式静默，gum 流程不受影响）。
step_start() {
  [ "$PROGRESS_MODE" = true ] || return 0
  jq -cn --arg id "$1" --arg label "$2" '{type:"step",id:$id,label:$label,state:"start"}'
}
step_done() {
  [ "$PROGRESS_MODE" = true ] || return 0
  jq -cn --arg id "$1" '{type:"step",id:$id,state:"done"}'
}
step_skip() {
  [ "$PROGRESS_MODE" = true ] || return 0
  jq -cn --arg id "$1" --arg label "$2" '{type:"step",id:$id,label:$label,state:"skip"}'
}
emit_done() {
  [ "$PROGRESS_MODE" = true ] || return 0
  jq -cn --argjson ok "$1" --arg msg "$2" '{type:"done",ok:$ok,msg:$msg}'
}

log() {
  local line
  line="[$(date +%H:%M:%S)] $*"
  printf '%s\n' "$line" >>"$LOG"
  if [ "$PROGRESS_MODE" = true ]; then
    jq -cn --arg line "$line" '{type:"log",line:$line}'
  else
    printf '%s\n' "$line"
  fi
}
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
  printf 'error: %s\n' "$*" >&2
  printf 'error: %s\n' "$*" >>"$LOG"
  if [ "$PROGRESS_MODE" = true ]; then
    jq -cn --arg msg "$*" '{type:"done",ok:false,msg:$msg}'
  fi
  exit 1
}

# 执行并记录长步骤。pipefail 由入口脚本保证，失败会触发 ERR trap。
# 注意：绝不要把密码作为参数传给 run（会进日志）。
run() {
  log "\$ $*"
  if [ "$PROGRESS_MODE" = true ]; then
    "$@" >>"$LOG" 2>&1
  else
    "$@" 2>&1 | tee -a "$LOG"
  fi
}

cleanup() {
  rm -f "$LUKS_KEYFILE" "$AGE_KEYFILE"
  unset LUKS_PASS WZY_PASS ROOT_PASS \
    INSTALLER_LUKS_PASSWORD INSTALLER_WZY_PASSWORD INSTALLER_ROOT_PASSWORD
}

on_error() {
  local rc=$?
  if [ "$PROGRESS_MODE" = true ]; then
    jq -cn --arg msg "installation failed (exit $rc); log: $LOG" '{type:"done",ok:false,msg:$msg}'
  fi
  {
    printf '\nInstallation failed (exit code %s). Log: %s\n' "$rc" "$LOG"
    printf 'Scene preserved: /mnt not auto-umounted, workdir %s kept.\n' "${WORKDIR:-<not created>}"
    printf 'After investigating, clean up manually: umount -R /mnt; cryptsetup close cryptroot\n'
    printf 'Do NOT reboot directly; fix the issue and re-run the installer.\n'
  } >&2
}

setup_traps() {
  trap cleanup EXIT
  trap on_error ERR
}

take_lock() {
  exec 9>/run/nixos-installer.lock
  flock -n 9 || die "another installer instance is running (/run/nixos-installer.lock)"
}

# 工作目录放 /run（tmpfs）：生成文件与仓库副本不落盘，重启即消失。
make_workdir() {
  WORKDIR=$(mktemp -d /run/nixos-installer.XXXXXX)
}

# 复制仓库到工作目录。必须去掉 .git：nix 对 git 树只纳入已跟踪文件，
# 现场生成的 settings.nix / hardware-report.json 会被忽略；
# 去掉 .git 后是普通 path flake，所有文件都参与求值。
copy_src() {
  local src=$1
  [ -f "$src/flake.nix" ] || die "$src is not the config repo (missing flake.nix)"
  cp -a "$src/." "$WORKDIR/"
  rm -rf "$WORKDIR/.git" "$WORKDIR/.direnv" "$WORKDIR/result"
}

# live 环境下载走国内镜像（与 modules/system.nix 一致），追加到现有 NIX_CONFIG。
setup_nix_env() {
  export NIX_CONFIG="${NIX_CONFIG:-}
experimental-features = nix-command flakes
substituters = https://mirrors.ustc.edu.cn/nix-channels/store https://mirror.nju.edu.cn/nix-channels/store https://cache.nixos.org
connect-timeout = 5
stalled-download-timeout = 30
download-attempts = 3"
}

require_cmds() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "missing $c; run inside 'nix develop .#installer'"
  done
}
