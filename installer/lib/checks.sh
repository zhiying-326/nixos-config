# shellcheck shell=bash
# 安装前检查：root / x86_64 / UEFI / live 环境 / /mnt / 网络 / 工具。
# preflight() 是安装路径（失败即 die）；preflight_report() 是查询版，
# 同一套判断但只报告不 die，供 backend.sh preflight --json 使用。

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

# 单条检查结果 -> 一行 JSON（id/label/ok/detail/fatal）。
_pf_check() {
  # $1 id  $2 label  $3 ok(true/false)  $4 fatal(true/false)  $5 detail
  jq -cn --arg id "$1" --arg label "$2" --argjson ok "$3" --argjson fatal "$4" --arg detail "$5" \
    '{id: $id, label: $label, ok: $ok, detail: $detail, fatal: $fatal}'
}

# 查询版 preflight：镜像 preflight() 的判断，但只收集结果、绝不 die。
# 每行输出一个 JSON 对象，固定顺序 root/arch/uefi/live/mnt/network/memory/tools；
# backend.sh 的 cmd_preflight 组装成 {"checks":[...]}。不需 root/live 环境。
preflight_report() {
  local arch fstype mem_kib missing c

  if [ "$EUID" -eq 0 ]; then
    _pf_check root "Running as root" true true "uid 0"
  else
    _pf_check root "Running as root" false true "uid $EUID (run with sudo)"
  fi

  arch=$(uname -m)
  if [ "$arch" = "x86_64" ]; then
    _pf_check arch "x86_64 architecture" true true "$arch"
  else
    _pf_check arch "x86_64 architecture" false true "$arch (x86_64 only)"
  fi

  if [ -d /sys/firmware/efi ]; then
    _pf_check uefi "UEFI firmware" true true "/sys/firmware/efi present"
  else
    _pf_check uefi "UEFI firmware" false true "no /sys/firmware/efi; boot the live ISO in UEFI mode"
  fi

  fstype=$(findmnt -nro FSTYPE / 2>/dev/null || true)
  case "$fstype" in
    overlay | squashfs | iso9660 | tmpfs | ramfs)
      _pf_check live "NixOS live environment" true true "/ is $fstype"
      ;;
    *)
      if [ "${INSTALLER_ALLOW_INSTALLED:-}" = "1" ]; then
        _pf_check live "NixOS live environment" true true \
          "/ is ${fstype:-unknown}; INSTALLER_ALLOW_INSTALLED=1 override (testing/dry-run only)"
      else
        _pf_check live "NixOS live environment" false true \
          "/ is ${fstype:-unknown}, not a live environment; boot the official NixOS live ISO"
      fi
      ;;
  esac

  if mountpoint -q /mnt 2>/dev/null; then
    _pf_check mnt "/mnt not mounted" false true "umount -R /mnt first"
  else
    _pf_check mnt "/mnt not mounted" true true "/mnt is not a mountpoint"
  fi

  if curl -fsS --max-time 8 https://cache.nixos.org/nix-cache-info >/dev/null 2>&1; then
    _pf_check network "Network (Nix cache reachable)" true true "cache.nixos.org reachable"
  elif curl -fsS --max-time 8 https://mirrors.ustc.edu.cn/nix-channels/store/nix-cache-info >/dev/null 2>&1; then
    _pf_check network "Network (Nix cache reachable)" true true "mirrors.ustc.edu.cn reachable"
  else
    _pf_check network "Network (Nix cache reachable)" false true "no network; run nmtui to connect first"
  fi

  # 与 preflight() 相同：低内存只警告（fatal=false），不阻塞。
  mem_kib=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo 2>/dev/null || true)
  if [ -n "$mem_kib" ] && [ "$mem_kib" -lt $((8 * 1024 * 1024)) ]; then
    _pf_check memory "RAM >= 8 GiB" false false \
      "RAM < 8 GiB (${mem_kib} KiB): the live /nix tmpfs may OOM; see docs/install-real-hardware.md for the zram workaround"
  elif [ -n "$mem_kib" ]; then
    _pf_check memory "RAM >= 8 GiB" true false "$((mem_kib / 1024 / 1024)) GiB RAM"
  else
    _pf_check memory "RAM >= 8 GiB" true false "MemTotal unavailable"
  fi

  # 基础命令集（与 preflight() 的 require_cmds 一致）；mesh 的 age/age-keygen
  # 由 validate/安装路径校验，查询只报基础集。逐个收集缺失，不 die。
  missing=""
  for c in nix curl lsblk findmnt jq nixos-facter disko nixos-install nixos-enter cryptsetup tar; do
    command -v "$c" >/dev/null 2>&1 || missing="${missing:+$missing, }$c"
  done
  if [ -n "$missing" ]; then
    _pf_check tools "Required tools available" false true "missing: $missing"
  else
    _pf_check tools "Required tools available" true true "all required commands present"
  fi
}
