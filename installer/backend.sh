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
# shellcheck source=lib/install.sh
source "$SCRIPT_DIR/lib/install.sh"
setup_traps

usage() {
  cat <<'EOF'
Usage: installer/backend.sh [--config FILE] [options]
  --config FILE     JSON answers (see installer/example-config.json; no passwords)
  --dry-run         generate config and print the disko script only; no disk changes
                    (with --progress: JSONL events, preflight -> eval -> disko dry-run)
  --progress        emit JSONL progress events on stdout (for the Loom frontend)
  --yes-erase       explicitly confirm wiping (equiv. config.confirm="ERASE")
  --disk PATH       /dev/disk/by-id/... (overrides config)
  --hostname NAME   default wujie14
  --encrypt BOOL    true/false, default true
  --mesh BOOL       true/false, default false
  --mesh-ipv4 CIDR  required when mesh=true
  --age-key PATH    required when mesh=true
Query subcommands (no install, no root/preflight; for frontends like Loom):
  backend.sh list-disks --json        candidate disks as JSON [{path,size,model,serial,tran}]
                                      (tran = interface, e.g. nvme/sata/usb; may be "")
  backend.sh validate --config FILE   {ok, errors:[{field,msg}]} via the install validators
  backend.sh preflight --json         environment report {checks:[{id,label,ok,detail,fatal}]}
                                      (reports only; exit 0 even when checks fail)
  backend.sh plan --config FILE [--dry-run] --json
                                      install step plan {protocol,steps:[{id,label,weight}],phases}
                                      (protocol v1.4; no install, no root/live needed)
Passwords: INSTALLER_LUKS_PASSWORD / INSTALLER_WZY_PASSWORD / INSTALLER_ROOT_PASSWORD;
if unset and a TTY is available, prompt interactively (read -s). Never written to files/logs/argv.
EOF
}

norm_bool() {
  case "$1" in
    true | yes | 1) printf 'true' ;;
    false | no | 0) printf 'false' ;;
    *) die "boolean must be true/false: $1" ;;
  esac
}

# ---- 查询子命令（不安装、不需 root/preflight；供 Loom 等前端调用）----
# 复用 lib 里的安装期校验函数，保证与真实安装同一套权威判断。

cmd_list_disks() {
  local rust_bin="$SRC_DIR/installer/bin/loom"
  if [ "${INSTALLER_RUST_BACKEND:-1}" != "0" ] && [ -x "$rust_bin" ] \
    && "$rust_bin" backend list-disks --help >/dev/null 2>&1; then
    exec "$rust_bin" backend list-disks "$@"
  fi
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) ;;
      -h | --help) usage; return 0 ;;
      *) die "unknown argument: $1 (see --help)" ;;
    esac
    shift
  done
  require_cmds lsblk jq findmnt
  local live
  live=$(live_disk)
  # list_disks 输出 TSV（稳定路径 容量 型号 序列号 接口）；转 JSON，tran 可为 ""。
  # 跳过盘的 warn 走 stderr，stdout 保持纯净 JSON。
  list_disks "$live" \
    | jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
        | {path: .[0], size: .[1], model: .[2], serial: .[3], tran: (.[4] // "")})'
}

_VALIDATE_ERRORS="[]"
_add_err() {
  _VALIDATE_ERRORS=$(jq --arg f "$1" --arg m "$2" '. + [{field: $f, msg: $m}]' <<<"$_VALIDATE_ERRORS")
}

cmd_validate() {
  local rust_bin="$SRC_DIR/installer/bin/loom"
  if [ "${INSTALLER_RUST_BACKEND:-1}" != "0" ] && [ -x "$rust_bin" ] \
    && "$rust_bin" backend validate --help >/dev/null 2>&1; then
    # Rust 需要仓库根定位 secrets/agenix-rules.nix（age key 校验）。
    INSTALLER_SRC_DIR="$SRC_DIR" exec "$rust_bin" backend validate "$@"
  fi
  local config="" msg
  while [ $# -gt 0 ]; do
    case "$1" in
      --config) config=${2:?--config needs a file}; shift ;;
      -h | --help) usage; return 0 ;;
      *) die "unknown argument: $1 (see --help)" ;;
    esac
    shift
  done
  [ -n "$config" ] || die "validate needs --config FILE"
  # 配置不可读/非 JSON 对象也返回结构化结果，前端总能拿到 JSON。
  if [ ! -r "$config" ] || ! jq -e 'type == "object"' "$config" >/dev/null 2>&1; then
    jq -n '{ok: false, errors: [{field: "config", msg: "cannot read config or not a JSON object"}]}'
    return 0
  fi
  require_cmds lsblk jq findmnt
  DISK=$(jq -r '.disk // empty' "$config")
  HOSTNAME=$(jq -r '.hostname // "wujie14"' "$config")
  ENCRYPT=$(jq -r 'if has("encrypt") then .encrypt else true end' "$config")
  MESH=$(jq -r 'if has("mesh") then .mesh else false end' "$config")
  MESH_IPV4=$(jq -r '.meshIpv4 // empty' "$config")
  AGE_KEY=$(jq -r '.ageKey // empty' "$config")

  _VALIDATE_ERRORS="[]"
  hostname_valid "$HOSTNAME" \
    || _add_err hostname "invalid hostname (start with a letter; letters, digits, hyphen)"
  case "$ENCRYPT" in true | false) ;; *) _add_err encrypt "must be true/false" ;; esac
  case "$MESH" in true | false) ;; *) _add_err mesh "must be true/false" ;; esac
  # validate_disk 失败时 die 到 stderr；在子 shell 里捕获为首个 disk 错误。
  if msg=$(validate_disk 2>&1); then :; else _add_err disk "${msg#error: }"; fi

  if [ "$MESH" = "true" ]; then
    require_cmds age age-keygen nix
    if [ -z "$MESH_IPV4" ]; then
      _add_err meshIpv4 "mesh requires an EasyTier static IPv4 (CIDR)"
    elif ! ipv4_valid "$MESH_IPV4"; then
      _add_err meshIpv4 "invalid IPv4 (need a usable host address in CIDR form)"
    fi
    if msg=$(check_age_key 2>&1); then :; else _add_err ageKey "${msg#error: }"; fi
  fi

  jq -n --argjson errors "$_VALIDATE_ERRORS" '{ok: ($errors | length == 0), errors: $errors}'
}

# 环境报告（不安装、不需 root/live）：preflight_report 每行一个检查 JSON，
# 这里组装成 {"checks":[...]}。检查失败不改退出码，结果都在 JSON 里。
cmd_preflight() {
  local rust_bin="$SRC_DIR/installer/bin/loom"
  if [ "${INSTALLER_RUST_BACKEND:-1}" != "0" ] && [ -x "$rust_bin" ] \
    && "$rust_bin" backend preflight --help >/dev/null 2>&1; then
    exec "$rust_bin" backend preflight "$@"
  fi
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) ;;
      -h | --help) usage; return 0 ;;
      *) die "unknown argument: $1 (see --help)" ;;
    esac
    shift
  done
  require_cmds jq
  preflight_report | jq -s '{checks: .}'
}

# 协议 v1.4：安装步骤计划。前端据此渲染清单和加权 gauge，不再硬编码步骤。
# 只读 config（mesh 决定是否含 agekey），--dry-run 只返回前 5 步；不安装、不需 root。
# Rust backend 迁移 phase 1：随附二进制支持 `backend plan` 时直接委托；
# 旧二进制或 INSTALLER_RUST_BACKEND=0 时走下面的 bash 实现。
cmd_plan() {
  local rust_bin="$SRC_DIR/installer/bin/loom"
  if [ "${INSTALLER_RUST_BACKEND:-1}" != "0" ] && [ -x "$rust_bin" ] \
    && "$rust_bin" backend plan --help >/dev/null 2>&1; then
    exec "$rust_bin" backend plan "$@"
  fi
  local config="" dry_run=false mesh=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --config) config=${2:?--config needs a file}; shift ;;
      --dry-run) dry_run=true ;;
      --json) ;;
      -h | --help) usage; return 0 ;;
      *) die "unknown argument: $1 (see --help)" ;;
    esac
    shift
  done
  require_cmds jq
  if [ -n "$config" ]; then
    [ -r "$config" ] || die "cannot read config: $config"
    jq -e 'type == "object"' "$config" >/dev/null 2>&1 || die "config must be a JSON object"
    mesh=$(jq -r 'if has("mesh") then .mesh else false end' "$config")
  fi
  case "$mesh" in true | false) ;; *) die "config.mesh must be true/false" ;; esac
  plan_emit "$dry_run" "$mesh" | jq -R -s \
    --arg protocol "$PROTOCOL_VERSION" --argjson dry "$dry_run" '
      split("\n")
      | map(select(length > 0) | split("\t")
          | {id: .[0], label: .[1], weight: (.[2] | tonumber)})
      | {protocol: $protocol, dryRun: $dry, steps: ., phases: {fetch: 0.45, build: 0.55}}'
}

case "${1:-}" in
  list-disks) shift; trap - ERR; cmd_list_disks "$@"; exit $? ;;
  validate) shift; trap - ERR; cmd_validate "$@"; exit $? ;;
  preflight) shift; trap - ERR; cmd_preflight "$@"; exit $? ;;
  plan) shift; trap - ERR; cmd_plan "$@"; exit $? ;;
esac

CONFIG_FILE="" YES_ERASE=false confirm=""
f_disk="" f_hostname="" f_encrypt="" f_mesh="" f_ipv4="" f_age=""
while [ $# -gt 0 ]; do
  case "$1" in
    --config) CONFIG_FILE=${2:?--config 需要文件}; shift ;;
    --dry-run) DRY_RUN=true ;;
    --progress) PROGRESS_MODE=true ;;
    --yes-erase) YES_ERASE=true ;;
    --disk) f_disk=${2:?}; shift ;;
    --hostname) f_hostname=${2:?}; shift ;;
    --encrypt) f_encrypt=$(norm_bool "${2:?}"); shift ;;
    --mesh) f_mesh=$(norm_bool "${2:?}"); shift ;;
    --mesh-ipv4) f_ipv4=${2:?}; shift ;;
    --age-key) f_age=${2:?}; shift ;;
    -h | --help) usage; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
  shift
done

if [ -n "$CONFIG_FILE" ]; then
  [ -r "$CONFIG_FILE" ] || die "cannot read config: $CONFIG_FILE"
  jq -e 'type == "object"' "$CONFIG_FILE" >/dev/null || die "config must be a JSON object"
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
  die "must explicitly confirm wiping: --yes-erase or \"confirm\": \"ERASE\" in config"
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
    if [ "$PROGRESS_MODE" != true ] && [ -t 0 ]; then
      LUKS_PASS=$(prompt_secret_twice "LUKS passphrase")
    else
      die "missing LUKS password: set INSTALLER_LUKS_PASSWORD or run in a TTY"
    fi
  fi
  if [ -z "$WZY_PASS" ]; then
    if [ "$PROGRESS_MODE" != true ] && [ -t 0 ]; then
      WZY_PASS=$(prompt_secret_twice "wzy user password")
    else
      die "missing wzy password: set INSTALLER_WZY_PASSWORD or run in a TTY"
    fi
  fi
  if [ -z "$ROOT_PASS" ]; then
    if [ "$PROGRESS_MODE" != true ] && [ -t 0 ]; then
      ROOT_PASS=$(prompt_secret_twice "root password")
    else
      die "missing root password: set INSTALLER_ROOT_PASSWORD or run in a TTY"
    fi
  fi
fi

run_install
log "backend finished; reboot and boot from the target disk (adjust UEFI boot order if needed)"
