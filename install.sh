#!/usr/bin/env bash
# NixOS 交互式安装器 bootstrap（官方 live ISO 内运行）：
#   curl -fsSL https://zhiying-326.github.io/nix | sudo bash
# 短链是 GitHub Pages 转发页（zhiying-326.github.io 仓库的 nix 文件），永远取
# 本文件 main 版；直连长 URL：
#   https://raw.githubusercontent.com/zhiying-326/nixos-config/main/install.sh
# 可选环境变量：INSTALLER_REF（tag/分支/commit SHA，默认 main）、INSTALLER_REPO、
# INSTALLER_SRC（仅限 /tmp、/var/tmp 或 /run/nixos-installer-*）。
# 可选标志：默认 Loom ratatui 前端（仓库自带静态二进制）；--gum 回退旧 gum TUI
# （逃生门，后续版本移除）；--loom 保留兼容（no-op）。
#
# 重要：整个脚本包在 main() 里。curl|bash 时 bash 从管道增量读取脚本；若在顶层
# exec </dev/tty，会把"读取脚本本身"的 stdin 也切到键盘，bash 转而去键盘读剩余
# 脚本内容而卡死（无 UI）。包成函数后，bash 先把整个函数体从管道解析完再执行，
# 此时 exec </dev/tty 只影响交互子进程（Loom/gum），不再影响脚本读取。

main() {
  set -Eeuo pipefail

  REPO_URL="${INSTALLER_REPO:-https://github.com/zhiying-326/nixos-config}"
  REF="${INSTALLER_REF:-main}"
  SRC="${INSTALLER_SRC:-/tmp/nixos-installer-src}"

  die() { printf 'error: %s\n' "$*" >&2; exit 1; }

  usage() {
    cat <<'EOF'
Usage: curl -fsSL https://zhiying-326.github.io/nix | sudo bash [-s -- FLAGS]
  (no flag)      Loom ratatui frontend (default; static binary bundled in the repo)
  --gum          fall back to the legacy gum TUI (escape hatch, to be removed)
  --loom         no-op: Loom is the default now (kept for compatibility)
  --config FILE  unattended install (backend.sh; see installer/example-config.json)
  --dry-run      evaluate only, no disk changes (backend/--config or --gum;
                 in Loom press 'd' on the confirm screen instead)
  -h, --help     show this help
Env: INSTALLER_REF / INSTALLER_REPO / INSTALLER_SRC (see script header)
EOF
  }
  for a in "$@"; do
    case "$a" in -h | --help) usage; exit 0 ;; esac
  done

  export GIT_TERMINAL_PROMPT=0

  # INSTALLER_SRC 是 root 脚本里唯一会被 rm -rf 的用户输入；只允许临时目录，
  # 并规范化路径，避免误删 /home、/ 或挂载点内容。
  SRC=$(readlink -m -- "$SRC")
  case "$SRC" in
    /tmp/?* | /var/tmp/?* | /run/nixos-installer-?*) ;;
    *) die "INSTALLER_SRC must be under /tmp, /var/tmp, or /run/nixos-installer-*: $SRC" ;;
  esac

  # TUI 模式需把 stdin 切回终端；无人值守（--config）不需要终端。
  # 注意：/dev/tty 节点总存在，但无控制终端时打开会 ENXIO，故先试开。
  case " $* " in
    *" --config "*) ;;
    *)
      if [ ! -t 0 ] && (: </dev/tty) 2>/dev/null; then
        exec </dev/tty
      fi
      ;;
  esac

  [ "$EUID" -eq 0 ] || die "run with sudo bash (need root to partition/install)"
  [ "$(uname -m)" = "x86_64" ] || die "x86_64 only"
  [ -d /sys/firmware/efi ] || die "UEFI only; select UEFI boot for the live ISO"
  command -v curl >/dev/null 2>&1 || die "curl missing in the live environment"

  # 防止在已安装系统上误运行：live ISO 的 / 是 overlay/squashfs/iso9660。
  fstype=$(findmnt -nro FSTYPE /)
  case "$fstype" in
    overlay | squashfs | iso9660 | tmpfs | ramfs) ;;
    *) die "/ is $fstype, not a live environment; boot the official NixOS live ISO" ;;
  esac

  if mountpoint -q /mnt; then
    die "/mnt is mounted; umount -R /mnt before running the installer"
  fi

  # 网络检查（官方源或国内镜像任一可达即可）
  if ! curl -fsS --max-time 8 https://cache.nixos.org/nix-cache-info >/dev/null 2>&1 \
    && ! curl -fsS --max-time 8 https://mirrors.ustc.edu.cn/nix-channels/store/nix-cache-info >/dev/null 2>&1; then
    die "no network; run nmtui to connect, then re-run the install command"
  fi

  # 与 modules/system.nix 一致的国内镜像，加速 live 环境的下载。
  export NIX_CONFIG="${NIX_CONFIG:-}
experimental-features = nix-command flakes
substituters = https://mirrors.ustc.edu.cn/nix-channels/store https://mirror.nju.edu.cn/nix-channels/store https://cache.nixos.org
connect-timeout = 5
stalled-download-timeout = 30
download-attempts = 3"

  # 获取固定 ref 的仓库（live ISO 可能没有 git，用 nix 临时拉一个）
  git_cmd=(git)
  if ! command -v git >/dev/null 2>&1; then
    git_cmd=(nix shell nixpkgs#git -c git)
  fi
  rm -rf "$SRC"
  if ! "${git_cmd[@]}" clone --depth 1 --branch "$REF" "$REPO_URL" "$SRC"; then
    # --branch 只接受分支/标签；commit SHA 需要先 fetch 再 checkout。
    printf 'warning: clone --branch %s failed; retrying as commit/tag\n' "$REF" >&2
    rm -rf "$SRC"
    "${git_cmd[@]}" clone --depth 1 --no-checkout "$REPO_URL" "$SRC"
    "${git_cmd[@]}" -C "$SRC" fetch --depth 1 origin "$REF"
    "${git_cmd[@]}" -C "$SRC" checkout --detach FETCH_HEAD
  fi
  commit=$("${git_cmd[@]}" -C "$SRC" rev-parse HEAD)
  printf '\n==> config repo %s\n==> ref %s @ %s\n\n' "$REPO_URL" "$REF" "$commit"

  # 前端选择：默认 Loom；--gum 回退旧 gum TUI；--loom 已是默认，保留兼容（no-op）。
  GUM=false
  args=()
  for a in "$@"; do
    case "$a" in
      --gum) GUM=true ;;
      --loom) printf 'note: Loom is the default frontend now; --loom is a no-op\n' >&2 ;;
      *) args+=("$a") ;;
    esac
  done

  # 无人值守模式（--config）不需要 TTY；TUI 模式必须有终端。
  case " $* " in
    *" --config "*) ;;
    *) [ -t 0 ] || die "no TTY available (the TUI needs a terminal); use --config for unattended" ;;
  esac

  cd "$SRC"
  # 无人值守（--config）直连后端，与前端无关（前端标志已在上面剥掉）。
  case " ${args[*]} " in
    *" --config "*) exec nix develop .#installer -c ./installer/backend.sh "${args[@]}" ;;
  esac
  if [ "$GUM" != true ]; then
    if [ -x ./installer/bin/loom ]; then
      # Loom CLI 只认 --backend；dry-run 是 UI 汇总屏的 'd' 开关。显式拒绝
      # --dry-run，避免用户以为在评估模式而实际真装。
      for a in "${args[@]}"; do
        case "$a" in
          --dry-run)
            die "--dry-run is not a Loom CLI flag; press 'd' on Loom's confirm screen for an evaluate-only pass, or use --gum --dry-run"
            ;;
          *) die "unknown argument: $a (see --help)" ;;
        esac
      done
      # TTY 默认内核字体（CP437）没有 ╭╮╰╯✓ 等字形，圆角边框会显示成方框；
      # 加载仓库自带控制台字体（spleen 衍生，见 installer/fonts/）。按控制终端
      # 是否真实 VT 判断（不依赖 TERM：openvt 等环境 TERM 可能不是 linux）；
      # 图形终端/PTY 跳过，失败只警告不阻断安装。
      on_vt=false
      case "$(tty 2>/dev/null)" in /dev/tty[0-9]*) on_vt=true ;; esac
      if [ "$on_vt" = true ] && command -v setfont >/dev/null 2>&1; then
        setfont ./installer/fonts/loom-console.psfu \
          || printf 'warning: setfont failed; rounded borders may render as boxes\n' >&2
      fi
      exec nix develop .#installer -c ./installer/bin/loom --backend ./installer/backend.sh
    fi
    # 旧 ref（INSTALLER_REF）还没有 Loom 二进制时自动回退 gum，整体回退路径仍可用。
    printf 'warning: installer/bin/loom missing in ref %s; falling back to gum TUI\n' "$REF" >&2
  fi
  exec nix develop .#installer -c ./installer/tui.sh "${args[@]}"
}

main "$@"
