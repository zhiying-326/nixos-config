# shellcheck shell=bash
# 共享基础设施：日志、错误处理、锁、工作目录、i18n。由 backend.sh source
# （交互前端 Loom 独立实现 UI，不 source 本库）。

# i18n：UI_LANG=en|zh，t() 按语言取串。默认英文：live ISO 裸控制台无 CJK 字形。
UI_LANG="${UI_LANG:-en}"
t() {
  if [ "$UI_LANG" = zh ]; then printf '%s' "$2"; else printf '%s' "$1"; fi
}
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

# 协议 v1.3：当前运行步骤 id（step_start 记录、step_done 清空），progress 事件用它；
# nix 两阶段计数（fetch 获取预构建包 / build 本地构建，每次 run 开始清零）；
# JSON_ESCAPED 是 json_escape 的结果。
CURRENT_STEP=""
PF_D=0 PF_T=0   # fetch: paths acquired (download / local copy) / paths to fetch
PB_D=0 PB_T=0   # build: derivations building / derivations to build
JSON_ESCAPED=""

# JSONL 步骤事件（仅进度模式输出到 stdout；普通模式静默）。
step_start() {
  CURRENT_STEP="$1"
  [ "$PROGRESS_MODE" = true ] || return 0
  jq -cn --arg id "$1" --arg label "$2" '{type:"step",id:$id,label:$label,state:"start"}'
}
step_done() {
  CURRENT_STEP=""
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

# ---- 协议 v1.4：步骤计划（前端不再硬编码步骤/权重）----
# backend.sh plan --config FILE [--dry-run] --json 输出 {protocol, steps, phases}。
# 这份表必须与 run_install 的 step_start/step_done 顺序一致；dry-run 只跑前 5 步。
export PROTOCOL_VERSION="1.4"

plan_row() {
  printf '%s\t%s\t%s\n' "$1" "$2" "$3"
}

plan_emit() {
  local dry_run=$1 mesh=$2
  plan_row preflight "Preflight checks" 1
  plan_row validate "Validate answers" 1
  plan_row prepare "Prepare configuration" 2
  plan_row facter "Detect hardware (nixos-facter)" 4
  plan_row eval "Pre-wipe evaluation" 10
  if [ "$dry_run" = true ]; then
    return 0
  fi
  plan_row disko "Partition & format (disko)" 6
  plan_row target "Copy config to target" 1
  if [ "$mesh" = true ]; then
    plan_row agekey "Copy age key" 1
  fi
  plan_row install "Install system (nixos-install)" 66
  plan_row passwords "Set user passwords" 1
  plan_row export "Export config repo" 4
  plan_row cleanup "Unmount & finish" 3
}

# ---- 协议 v1.2：长命令输出实时流式 + nix 下载进度解析 ----
# nixos-install/disko 会输出数千行：逐行路径绝不 fork jq。
# 纯 bash 替换做 JSON 字符串转义（反斜杠/双引号/tab；其余控制字符已在
# run() 的流式管道里去掉），结果写入全局 JSON_ESCAPED，printf 直接拼 JSON。
json_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\t'/\\t}
  printf -v JSON_ESCAPED '%s' "$s"
}

# 解析 nix 三阶段进度（非 TTY 的 plain 行；TTY 动画的 \r 已在上游切成行）：
#   fetch: these N paths will be fetched / this path will be fetched => PF_T 累加
#          copying path '...' from 'http...'                        => PF_D+1
#          copying path '...' to '...'                               => PF_D+1
#          （本地 store→目标复制：nix 把它计入 fetch 批次头总数，故同算 fetch）
#   build: these N derivations will be built / this derivation ...   => PB_T 累加
#          building '/nix/store/....drv'...                          => PB_D+1
# 批次头累加（nixos-install 内部多批次），done 钳制到 total，保证单调不回退。
# v1.3 事件带 phase 字段（fetch|build）；前端按阶段加权混合（旧 v1.2 无 phase 事件仍兼容）。
parse_progress_line() {
  local line=$1 phase="" d t
  if [[ $line =~ ^these\ ([0-9]+)\ paths\ will\ be\ fetched ]]; then
    PF_T=$((PF_T + BASH_REMATCH[1])); phase=fetch
  elif [[ $line == "this path will be fetched"* ]]; then
    PF_T=$((PF_T + 1)); phase=fetch
  elif [[ $line =~ ^these\ ([0-9]+)\ derivations\ will\ be\ built ]]; then
    PB_T=$((PB_T + BASH_REMATCH[1])); phase=build
  elif [[ $line == "this derivation will be built"* ]]; then
    PB_T=$((PB_T + 1)); phase=build
  elif [[ $line == "copying path '"*" from 'http"* ]]; then
    PF_D=$((PF_D + 1)); phase=fetch
  elif [[ $line == "building '"* ]]; then
    PB_D=$((PB_D + 1)); phase=build
  elif [[ $line == "copying path '"*" to '"* ]]; then
    PF_D=$((PF_D + 1)); phase=fetch
  else
    return 0
  fi
  case $phase in
    fetch) d=$PF_D t=$PF_T ;;
    build) d=$PB_D t=$PB_T ;;
  esac
  if [ "$t" -gt 0 ] && [ "$d" -gt "$t" ]; then
    d=$t
    case $phase in
      fetch) PF_D=$d ;; build) PB_D=$d ;;
    esac
  fi
  json_escape "$CURRENT_STEP"
  printf '{"type":"progress","id":"%s","phase":"%s","done":%d,"total":%d}\n' \
    "$JSON_ESCAPED" "$phase" "$d" "$t"
}

# 流式输出的一行：写日志 + 发 log 事件 + 解析进度（用原始行，不带时间戳）。
# 时间戳用 bash 内建 %(…)T，避免每行 fork date。
_stream_line() {
  local line=$1 ts stamped
  [ -n "$line" ] || return 0
  printf -v ts '%(%H:%M:%S)T' -1
  stamped="[$ts] $line"
  printf '%s\n' "$stamped" >>"$LOG"
  json_escape "$stamped"
  printf '{"type":"log","line":"%s"}\n' "$JSON_ESCAPED"
  parse_progress_line "$line"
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
    # 优先用随附 Loom 的 relay 子命令（Rust）解析：CR/LF 分帧、控制字符
    # 过滤、日志落盘、nix fetch/build 进度都在这一个进程里，避免 bash
    # 管线的子 shell/块缓冲问题。旧二进制或 INSTALLER_RELAY=0 时回退。
    local relay_bin="$SRC_DIR/installer/bin/loom"
    if [ "${INSTALLER_RELAY:-1}" != "0" ] && [ -x "$relay_bin" ] \
      && "$relay_bin" relay --help >/dev/null 2>&1; then
      "$@" 2>&1 | "$relay_bin" relay --step "$CURRENT_STEP" --log "$LOG"
      return $?
    fi
    # 回退（协议 v1.2 起的纯 bash 实现）：实时流式转发合并的 stdout+stderr。
    # 按 \n 与 \r 双切行（nix 进度动画用 \r），去掉除 tab 外的控制字符与
    # 空行；每行写日志 + 发 log 事件，并解析 nix 下载进度。pipefail 传播
    # 命令退出码，失败仍触发 ERR trap。stdbuf -oL 强制 tr 行缓冲：否则 tr
    # 对管道输出做块缓冲，数千行会憋到命令结束才一次性涌出（VM 实测：
    # gauge 卡死、日志空白）。
    local line
    PF_D=0 PF_T=0 PB_D=0 PB_T=0
    "$@" 2>&1 | stdbuf -oL tr '\r' '\n' | stdbuf -oL tr -d '\000-\010\013\014\016-\037\177' \
      | while IFS= read -r line || [ -n "$line" ]; do _stream_line "$line"; done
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
