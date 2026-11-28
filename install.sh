#!/usr/bin/env bash
# NixOS 交互式安装器 bootstrap（官方 live ISO 内运行）：
#   curl -fsSL https://raw.githubusercontent.com/zhiying-326/nixos-config/main/install.sh | sudo bash
# 可选环境变量：INSTALLER_REF（tag/分支，默认 main）、INSTALLER_REPO、INSTALLER_SRC。
#
# 重要：整个脚本包在 main() 里。curl|bash 时 bash 从管道增量读取脚本；若在顶层
# exec </dev/tty，会把"读取脚本本身"的 stdin 也切到键盘，bash 转而去键盘读剩余
# 脚本内容而卡死（无 UI）。包成函数后，bash 先把整个函数体从管道解析完再执行，
# 此时 exec </dev/tty 只影响交互子进程（gum），不再影响脚本读取。

main() {
  set -Eeuo pipefail

  REPO_URL="${INSTALLER_REPO:-https://github.com/zhiying-326/nixos-config}"
  REF="${INSTALLER_REF:-main}"
  SRC="${INSTALLER_SRC:-/tmp/nixos-installer-src}"

  die() { printf '错误: %s\n' "$*" >&2; exit 1; }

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

  [ "$EUID" -eq 0 ] || die "请用 sudo bash 运行（需要 root 分区/安装）"
  [ "$(uname -m)" = "x86_64" ] || die "仅支持 x86_64"
  [ -d /sys/firmware/efi ] || die "仅支持 UEFI：请在 BIOS 里选 UEFI 模式启动 live ISO"
  command -v curl >/dev/null 2>&1 || die "live 环境缺少 curl"

  # 防止在已安装系统上误运行：live ISO 的 / 是 overlay/squashfs/iso9660。
  fstype=$(findmnt -nro FSTYPE /)
  case "$fstype" in
    overlay | squashfs | iso9660 | tmpfs | ramfs) ;;
    *) die "/ 的文件系统是 $fstype，不像 live 环境；请从官方 NixOS live ISO 启动" ;;
  esac

  if mountpoint -q /mnt; then
    die "/mnt 已挂载；请先 umount -R /mnt 再运行安装器"
  fi

  # 网络检查（官方源或国内镜像任一可达即可）
  if ! curl -fsS --max-time 8 https://cache.nixos.org/nix-cache-info >/dev/null 2>&1 \
    && ! curl -fsS --max-time 8 https://mirrors.ustc.edu.cn/nix-channels/store/nix-cache-info >/dev/null 2>&1; then
    die "网络不可用：先运行 nmtui 连接网络，再重新执行安装命令"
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
  "${git_cmd[@]}" clone --depth 1 --branch "$REF" "$REPO_URL" "$SRC"
  commit=$("${git_cmd[@]}" -C "$SRC" rev-parse HEAD)
  printf '\n==> 配置仓库 %s\n==> ref %s @ %s\n\n' "$REPO_URL" "$REF" "$commit"

  # 无人值守模式（--config）不需要 TTY；TUI 模式必须有终端。
  case " $* " in
    *" --config "*) ;;
    *) [ -t 0 ] || die "没有可用 TTY（gum 需要终端）；无人值守请用 --config" ;;
  esac

  cd "$SRC"
  exec nix develop .#installer -c ./installer/tui.sh "$@"
}

main "$@"
