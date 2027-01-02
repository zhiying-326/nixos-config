#!/usr/bin/env bash
# NixOS 交互式安装器 bootstrap（官方 live ISO 内运行）：
#   curl -fsSL https://zhiying-326.github.io/nix | sudo bash
# 短链是 GitHub Pages 转发页（zhiying-326.github.io 仓库的 nix 文件），永远取
# 本文件 main 版；直连长 URL：
#   https://raw.githubusercontent.com/zhiying-326/nixos-config/main/install.sh
# 可选环境变量：INSTALLER_REF（tag/分支/commit SHA，默认 main）、INSTALLER_REPO、
# INSTALLER_SRC（仅限 /tmp、/var/tmp 或 /run/nixos-installer-*）。
# HTTPS_PROXY / INSTALLER_PROXY：可选下载代理；设了会自动注入 nix-daemon，
# 用于加速或绕过被墙的 Nix/FOD 下载。
# INSTALLER_EXTRA_SUBSTITUTERS：额外二进制缓存（如 U 盘 file:///tmp/usb/nix-cache，
# 离线提供被墙下载，见 docs/install-real-hardware.md）。
# LOOM_FONT_SCALE=1/2：强制控制台字体大小（默认按帧缓冲分辨率自动，>=1200px 高用 16x32）。
# 可选标志：Loom ratatui 前端（仓库自带静态二进制）是唯一交互前端；
# --loom 保留兼容（no-op）；gum 前端已移除（--gum 报错）。
#
# 重要：整个脚本包在 main() 里。curl|bash 时 bash 从管道增量读取脚本；若在顶层
# exec </dev/tty，会把"读取脚本本身"的 stdin 也切到键盘，bash 转而去键盘读剩余
# 脚本内容而卡死（无 UI）。包成函数后，bash 先把整个函数体从管道解析完再执行，
# 此时 exec </dev/tty 只影响交互子进程（Loom），不再影响脚本读取。

main() {
  set -Eeuo pipefail

  REPO_URL="${INSTALLER_REPO:-https://github.com/zhiying-326/nixos-config}"
  REF="${INSTALLER_REF:-main}"
  SRC="${INSTALLER_SRC:-/tmp/nixos-installer-src}"

  die() { printf 'error: %s\n' "$*" >&2; exit 1; }

  usage() {
    cat <<'EOF'
Usage: curl -fsSL https://zhiying-326.github.io/nix | sudo bash [-s -- FLAGS]
  (no flag)      Loom ratatui frontend (the only interactive frontend)
  --loom         no-op: kept for compatibility with old commands
  --config FILE  unattended install (see installer/example-config.json)
  --dry-run      with --config: evaluate only, no target disk changes.
                 In Loom press 'd' on the confirm screen instead.
  -h, --help     show this help
The legacy gum TUI (--gum) has been removed.
Env: INSTALLER_REF / INSTALLER_REPO / INSTALLER_SRC (see script header)
     HTTPS_PROXY / INSTALLER_PROXY  optional proxy for downloads
     INSTALLER_EXTRA_SUBSTITUTERS  extra binary caches (e.g. file:///tmp/usb/nix-cache)
     LOOM_FONT_SCALE=1/2  force console font size (default: auto by resolution)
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

  # 规范化代理别名/大小写（与 loom backend_cmd::normalize_proxy_env 一致），
  # 确保后面的 curl/git/nix 也能用 INSTALLER_PROXY 或 HTTP(S)_PROXY。
  if [ -n "${INSTALLER_PROXY:-}" ]; then
    http_proxy="$INSTALLER_PROXY"
    https_proxy="$INSTALLER_PROXY"
  fi
  _http="${http_proxy:-${HTTP_PROXY:-}}"
  _https="${https_proxy:-${HTTPS_PROXY:-${_http:-}}}"
  if [ -n "$_https" ]; then
    _http="${_http:-$_https}"
    export http_proxy="$_http" HTTP_PROXY="$_http" https_proxy="$_https" HTTPS_PROXY="$_https"
  fi

  # 防止在已安装系统上误运行：live ISO 的 / 是 overlay/squashfs/iso9660。
  fstype=$(findmnt -nro FSTYPE /)
  case "$fstype" in
    overlay | squashfs | iso9660 | tmpfs | ramfs) ;;
    *)
      if [ "${INSTALLER_ALLOW_INSTALLED:-}" = 1 ]; then
        printf 'warning: / is %s; INSTALLER_ALLOW_INSTALLED=1 override (testing/dry-run only)\n' "$fstype" >&2
      else
        die "/ is $fstype, not a live environment; boot the official NixOS live ISO"
      fi
      ;;
  esac

  dry_run_arg=0
  for a in "$@"; do
    [ "$a" = "--dry-run" ] && dry_run_arg=1
  done
  if [ "$dry_run_arg" = 0 ] && mountpoint -q /mnt; then
    die "/mnt is mounted; umount -R /mnt before running the installer"
  fi

  # 网络检查（官方源或国内镜像任一可达即可）
  if ! curl -fsS --max-time 8 https://cache.nixos.org/nix-cache-info >/dev/null 2>&1 \
    && ! curl -fsS --max-time 8 https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store/nix-cache-info >/dev/null 2>&1; then
    die "no network; run nmtui to connect, then re-run the install command"
  fi

  # 与 modules/system.nix / Loom 一致（installer/test-caches.sh 校验）：TUNA 优先，
  # USTC（并发易 429 限流）垫底且 http-connections 降到 4；NJU 在真机上超时
  # 不再使用。带上 CachyOS 内核（lantian）与 Umbriel（noctalia cachix）缓存
  # 及三把公钥；http-connections 降到 4 避免触发按 IP 限流。
  # INSTALLER_EXTRA_SUBSTITUTERS 排在最前。
  extra_substituters="${INSTALLER_EXTRA_SUBSTITUTERS:-}"
  export NIX_CONFIG="${NIX_CONFIG:-}
experimental-features = nix-command flakes
substituters = ${extra_substituters:+$extra_substituters }https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store https://mirror.sjtu.edu.cn/nix-channels/store https://mirrors.cqupt.edu.cn/nix-channels/store https://cache.nixos.org https://cache.lantian.pub/lantian https://noctalia.cachix.org https://mirrors.ustc.edu.cn/nix-channels/store
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ= noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4=
http-connections = 4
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

  # 万象语法模型的 LTS 资产被上游反复覆盖，仓库哈希可能滞后。
  # 安装前预取并就地修正：store 已有同哈希文件时跳过下载；
  # 否则预取一次，构建时 fetchurl 直接复用，不会下载两遍。
  # 注意：下载发生在 Loom TUI 之前，进度条直接打在终端上，
  # 不会出现在 nixos-installer.log 里（属正常现象）。
  # 失败只警告：若哈希确实过期，构建阶段会报错。
  if [ -x "$SRC/scripts/update-wanxiang-gram.sh" ]; then
    printf '==> wanxiang gram: checking/refreshing hash (downloads ~382MB if not cached; progress below)\n'
    "$SRC/scripts/update-wanxiang-gram.sh" \
      || printf 'warning: wanxiang gram hash refresh failed; build may fail on hash mismatch\n' >&2
  fi

  # 前端：Loom 是唯一交互前端（gum 已移除）；--loom 保留兼容（no-op）。
  args=()
  for a in "$@"; do
    case "$a" in
      --gum) die "the gum frontend has been removed; Loom is the only interactive frontend (unattended: --config)" ;;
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
    *" --config "*) exec nix develop .#installer -c ./installer/bin/loom "${args[@]}" ;;
  esac
  # Loom CLI 只认 --backend；dry-run 是 UI 汇总屏的 'd' 开关。显式拒绝
  # --dry-run，避免用户以为在评估模式而实际真装。
  for a in "${args[@]}"; do
    case "$a" in
      --dry-run)
        die "--dry-run is not a Loom CLI flag; press 'd' on Loom's confirm screen for an evaluate-only pass"
        ;;
      *) die "unknown argument: $a (see --help)" ;;
    esac
  done
  [ -x ./installer/bin/loom ] || die "installer/bin/loom missing in ref $REF; use a newer ref (gum fallback removed)"
  # TTY 默认内核字体（CP437）没有 ╭╮╰╯✓ 等字形，圆角边框会显示成方框；
  # 加载仓库自带控制台字体（spleen 衍生，见 installer/fonts/）。按控制终端
  # 是否真实 VT 判断（不依赖 TERM：openvt 等环境 TERM 可能不是 linux）；
  # 图形终端/PTY 上 setfont 失败且无副作用，失败只警告不阻断安装。
  #
  # 注意：curl|bash 时上面的 exec </dev/tty 把 stdin 换成了 /dev/tty，
  # 此时 tty(1) 对它只报 "/dev/tty"（分不清真实 VT 与 pty），原来的
  # stdin 判定会漏掉整套官方安装命令。stderr 仍指向原始终端，能报出
  # /dev/ttyN；stdin 保留作为直接以 VT 运行时（sudo bash install.sh）的
  # 补充。不查 fd 1：命令替换本身会把 fd 1 换成捕获管道，tty 会报
  # "not a tty"。
  vt=""
  for fd in 2 0; do
    name=$(tty <&"$fd" 2>/dev/null) || continue
    case "$name" in /dev/tty[0-9]*) vt=$name; break ;; esac
  done
  # HiDPI 帧缓冲（如 2560x1600）下 8x16 字体物理尺寸过小：像素高度 >=1200
  # 时改用原生 16x32 字体（圆弧平滑，不用 setfont -d 像素翻倍）。
  # LOOM_FONT_SCALE=1/2 可强制指定。
  font_scale=${LOOM_FONT_SCALE:-}
  if [ -z "$font_scale" ]; then
    font_scale=1
    if [ -r /sys/class/graphics/fb0/virtual_size ]; then
      fb_h=$(cut -d, -f2 /sys/class/graphics/fb0/virtual_size)
      if [ "${fb_h:-0}" -ge 1200 ] 2>/dev/null; then
        font_scale=2
      fi
    fi
  fi
  font_file=./installer/fonts/loom-console.psfu
  if [ "$font_scale" = 2 ] && [ -f ./installer/fonts/loom-console-16x32.psfu ]; then
    font_file=./installer/fonts/loom-console-16x32.psfu
  fi
  if command -v setfont >/dev/null 2>&1; then
    if [ -n "$vt" ]; then
      setfont -C "$vt" "$font_file" \
        || printf 'warning: setfont failed; rounded borders may render as boxes\n' >&2
    else
      # 取不到 /dev/ttyN（例如 stdout/stderr 被重定向，stdin 是 /dev/tty）：
      # 直接尝试一次。真实 VT 上会成功；pty 上失败且无副作用，静默处理。
      setfont "$font_file" 2>/dev/null || true
    fi
  fi
  exec nix develop .#installer -c ./installer/bin/loom --backend ./installer/bin/loom
}

main "$@"
