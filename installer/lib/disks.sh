# shellcheck shell=bash
# 磁盘枚举、live 启动盘排除、by-id 解析与目标盘校验。
# 用户可见文案经 t() 双语（ui.sh 提供）；默认英文。

# 向上找到整盘（处理 分区->盘、dm-crypt/Ventoy->分区->盘）。
# lsblk -s 反向列出底层 slave 链路；先去掉 btrfs SOURCE 的 [/@subvol] 后缀。
parent_disk() {
  local dev=${1%%[*}
  lsblk -snro NAME,TYPE "$dev" 2>/dev/null | awk '$2 == "disk" { print "/dev/" $1; exit }'
}

# live 启动盘：/iso 的源设备所在整盘；兜底扫描 iso9660 分区。
live_disk() {
  local src
  src=$(findmnt -nro SOURCE /iso 2>/dev/null || true)
  if [ -z "$src" ]; then
    src=$(lsblk -nro PATH,FSTYPE 2>/dev/null | awk '$2 == "iso9660" { print $1; exit }')
  fi
  [ -n "$src" ] || return 0
  parent_disk "$src"
}

# 整盘 -> /dev/disk/by-id（优先）或 by-path；都没有则输出空。
stable_path() {
  local dev=$1 link
  for link in /dev/disk/by-id/*; do
    [ -e "$link" ] || continue
    if [ "$(readlink -f "$link")" = "$dev" ]; then
      printf '%s\n' "$link"
      return 0
    fi
  done
  for link in /dev/disk/by-path/*; do
    [ -e "$link" ] || continue
    if [ "$(readlink -f "$link")" = "$dev" ]; then
      printf '%s\n' "$link"
      return 0
    fi
  done
}

# 枚举候选整盘（排除 live 盘、zram/dm/loop、挂载了 /iso 或 /ventoy 的盘）。
# 每行：稳定路径  容量  型号  序列号  接口
list_disks() {
  local live=$1 path size model serial tran stable
  while IFS=$'\t' read -r path size model serial tran; do
    [ -n "$path" ] || continue
    if [ -n "$live" ] && [ "$(readlink -f "$path")" = "$(readlink -f "$live")" ]; then
      continue
    fi
    stable=$(stable_path "$path")
    if [ -z "$stable" ]; then
      warn "$(t 'no by-id/by-path stable path, skipped' '没有 by-id/by-path 稳定路径，已跳过'): $path"
      continue
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$stable" "$size" "${model:-unknown}" "${serial:-}" "${tran:-}"
  done < <(
    lsblk --json -o PATH,TYPE,SIZE,MODEL,SERIAL,TRAN,MOUNTPOINTS \
      | jq -r '
          .blockdevices[]
          | select(.type == "disk")
          | select(.path | test("^/dev/(zram|dm-|loop)") | not)
          | select(([.mountpoints[]? // empty]
              | any(. == "/iso" or . == "/ventoy")) | not)
          | [.path, .size, (.model // ""), (.serial // ""), (.tran // "")]
          | @tsv'
  )
}

disk_has_mounts() {
  lsblk -nro MOUNTPOINTS "$1" 2>/dev/null | grep -q '[^[:space:]]'
}

disk_has_ntfs() {
  lsblk -nro FSTYPE "$1" 2>/dev/null | grep -qi 'ntfs'
}

# ESP 分区类型 GUID
disk_has_esp() {
  lsblk -nro PARTTYPE "$1" 2>/dev/null | grep -qi 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b'
}

validate_disk() {
  local real
  [ -n "$DISK" ] || die "$(t 'no target disk selected' '未选择目标磁盘')"
  case "$DISK" in
    /dev/disk/by-id/* | /dev/disk/by-path/*) ;;
    *) die "$(t 'target disk must use a /dev/disk/by-id/ or by-path/ path' '目标磁盘必须使用 /dev/disk/by-id/ 或 by-path/ 路径'): $DISK" ;;
  esac
  [ -b "$DISK" ] || die "$(t 'target disk does not exist or is not a block device' '目标磁盘不存在或不是块设备'): $DISK"
  real=$(readlink -f "$DISK")
  [ "$(lsblk -dnro TYPE "$real")" = "disk" ] || die "$(t 'not a whole disk (whole-disk install only)' '不是整盘（安装只支持整盘）'): $DISK"
  [ "$(lsblk -dnro RO "$real")" != "1" ] || die "$(t 'device is read-only' '设备是只读的'): $DISK"

  local live
  live=$(live_disk)
  if [ -n "$live" ] && [ "$real" = "$(readlink -f "$live")" ]; then
    die "$(t 'target is the live boot disk; refusing' '目标是 live 启动盘，拒绝操作'): $live"
  fi
  if disk_has_mounts "$real"; then
    die "$(t 'target has mounted partitions (incl. swap); umount first' '目标上有已挂载分区（含 swap）；请先 umount 后再安装'): $DISK"
  fi
}

# 选中磁盘后的警告（不自动禁止，确认环节会再次提示）。
warn_disk() {
  local real
  real=$(readlink -f "$DISK")
  if disk_has_ntfs "$real"; then
    warn "$(t 'NTFS partitions found (possibly Windows); whole-disk install will ERASE them!' '存在 NTFS 分区（可能是 Windows）；整盘安装会将其清空！'): $DISK"
  fi
  if disk_has_esp "$real"; then
    warn "$(t 'an ESP already exists; it will be rebuilt and existing systems on this disk will not boot' '已有 ESP 分区；将被重建，盘上原有系统无法再启动'): $DISK"
  fi
}

disk_summary() {
  local real
  real=$(readlink -f "$DISK")
  printf '%s: %s\n' "$(t 'Disk' '磁盘')" "$DISK"
  lsblk -dnro MODEL,SERIAL,SIZE,TRAN "$real" 2>/dev/null \
    | awk -v lbl="$(t 'Model/Serial/Size' '型号/序列号/容量')" '{ printf "%s: %s\n", lbl, $0 }'
}
