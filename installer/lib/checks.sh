# shellcheck shell=bash
# 安装前检查：root / x86_64 / UEFI / live 环境 / /mnt / 网络 / 工具。

preflight() {
  [ "$EUID" -eq 0 ] || die "需要 root：请用 sudo 运行"
  [ "$(uname -m)" = "x86_64" ] || die "仅支持 x86_64"
  [ -d /sys/firmware/efi ] || die "仅支持 UEFI：请用 UEFI 模式启动 live ISO"

  local fstype
  fstype=$(findmnt -nro FSTYPE /)
  case "$fstype" in
    overlay | squashfs | iso9660 | tmpfs | ramfs) ;;
    *)
      if [ "${INSTALLER_ALLOW_INSTALLED:-}" = "1" ]; then
        warn "INSTALLER_ALLOW_INSTALLED=1：在已安装系统上运行（仅限测试/dry-run）"
      else
        die "/ 的文件系统是 $fstype，不像 live 环境；请从官方 NixOS live ISO 启动"
      fi
      ;;
  esac

  if [ "$DRY_RUN" != "true" ] && mountpoint -q /mnt; then
    die "/mnt 已挂载；请先 umount -R /mnt"
  fi

  require_cmds nix curl lsblk findmnt jq age age-keygen nixos-facter disko \
    nixos-install nixos-enter cryptsetup tar

  if ! curl -fsS --max-time 8 https://cache.nixos.org/nix-cache-info >/dev/null 2>&1 \
    && ! curl -fsS --max-time 8 https://mirrors.ustc.edu.cn/nix-channels/store/nix-cache-info >/dev/null 2>&1; then
    die "网络不可用：先运行 nmtui 连接网络"
  fi

  log "preflight 通过（live=$fstype, UEFI, x86_64, 网络可用）"
}
