# shellcheck shell=bash
# 安装前检查：root / x86_64 / UEFI / live 环境 / /mnt / 网络 / 工具。

preflight() {
  [ "$EUID" -eq 0 ] || die "need root; run with sudo"
  [ "$(uname -m)" = "x86_64" ] || die "x86_64 only"
  [ -d /sys/firmware/efi ] || die "UEFI only; boot the live ISO in UEFI mode"

  local fstype mem_kib
  fstype=$(findmnt -nro FSTYPE /)
  case "$fstype" in
    overlay | squashfs | iso9660 | tmpfs | ramfs) ;;
    *)
      if [ "${INSTALLER_ALLOW_INSTALLED:-}" = "1" ]; then
        warn "INSTALLER_ALLOW_INSTALLED=1: running on an installed system (testing/dry-run only)"
      else
        die "/ is $fstype, not a live environment; boot the official NixOS live ISO"
      fi
      ;;
  esac

  if [ "$DRY_RUN" != "true" ] && mountpoint -q /mnt; then
    die "/mnt is mounted; umount -R /mnt first"
  fi

  require_cmds nix curl lsblk findmnt jq nixos-facter disko \
    nixos-install nixos-enter cryptsetup tar
  if [ "$MESH" = "true" ]; then
    require_cmds age age-keygen
  fi

  # 低内存 live ISO 的 /nix/.rw-store 是约 50% RAM 的 tmpfs；桌面闭包
  # 解包约 10.4 GiB，容易 OOM。这里只警告，缓解命令见安装文档。
  mem_kib=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo 2>/dev/null || true)
  if [ -n "$mem_kib" ] && [ "$mem_kib" -lt $((8 * 1024 * 1024)) ]; then
    warn "RAM < 8 GiB (${mem_kib} KiB): the live /nix tmpfs may OOM; see docs/install-real-hardware.md for the zram workaround"
  fi

  if ! curl -fsS --max-time 8 https://cache.nixos.org/nix-cache-info >/dev/null 2>&1 \
    && ! curl -fsS --max-time 8 https://mirrors.ustc.edu.cn/nix-channels/store/nix-cache-info >/dev/null 2>&1; then
    die "no network; run nmtui to connect first"
  fi

  log "preflight passed (live=$fstype, UEFI, x86_64, network OK)"
}
