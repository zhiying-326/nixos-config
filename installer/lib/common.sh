# shellcheck shell=bash
# 共享基础设施：日志、错误处理、锁、工作目录。由 tui.sh / backend.sh source。
# 入口脚本负责 set -Eeuo pipefail 并调用 setup_traps。

LOG="${INSTALLER_LOG:-/tmp/nixos-installer.log}"
RUN_DIR=/run/nixos-installer
LUKS_KEYFILE="$RUN_DIR/luks.key"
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

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
warn() { printf '警告: %s\n' "$*" >&2; }
die() {
  printf '错误: %s\n' "$*" >&2
  printf '错误: %s\n' "$*" >>"$LOG"
  exit 1
}

# 执行并记录长步骤。pipefail 由入口脚本保证，失败会触发 ERR trap。
# 注意：绝不要把密码作为参数传给 run（会进日志）。
run() {
  log "\$ $*"
  "$@" 2>&1 | tee -a "$LOG"
}

cleanup() {
  rm -f "$LUKS_KEYFILE"
  unset LUKS_PASS WZY_PASS ROOT_PASS \
    INSTALLER_LUKS_PASSWORD INSTALLER_WZY_PASSWORD INSTALLER_ROOT_PASSWORD
}

on_error() {
  local rc=$?
  {
    printf '\n安装失败（退出码 %s）。日志: %s\n' "$rc" "$LOG"
    printf '已保留现场：未自动 umount /mnt，工作目录 %s 未删除。\n' "${WORKDIR:-<未创建>}"
    printf '排查后手动清理：umount -R /mnt; cryptsetup close cryptroot\n'
    printf '不要直接重启；修复后可重新运行安装器。\n'
  } >&2
}

setup_traps() {
  trap cleanup EXIT
  trap on_error ERR
}

take_lock() {
  exec 9>/run/nixos-installer.lock
  flock -n 9 || die "已有安装器实例在运行（/run/nixos-installer.lock）"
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
  [ -f "$src/flake.nix" ] || die "$src 不是配置仓库（缺少 flake.nix）"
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
    command -v "$c" >/dev/null 2>&1 || die "缺少 $c；请在 nix develop .#installer 环境里运行"
  done
}
