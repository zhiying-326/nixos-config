# shellcheck shell=bash
# 答案校验与 settings.nix 生成。生成文件只含路径/开关，不含任何密码或 key 内容。

hostname_valid() {
  # 首字符必须是字母：hosts/<hostname> 会作为 flake attribute 名使用。
  [[ "$1" =~ ^[a-zA-Z]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]]
}

# CIDR 格式 + 每段 <=255 + 前缀 <=32 + 主机位不全 0/全 1（前缀 <31 时）。
ipv4_valid() {
  local cidr=$1 a b c d prefix o ipint mask host hostmax
  [[ "$cidr" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})/([0-9]{1,2})$ ]] || return 1
  a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]} c=${BASH_REMATCH[3]} d=${BASH_REMATCH[4]}
  prefix=${BASH_REMATCH[5]}
  # 10# 强制十进制：前导零（08、0255）在 bash 算术里会被当作八进制，
  # 导致合法地址被拒或广播/网络地址逃过校验。
  for o in "$a" "$b" "$c" "$d"; do
    ((10#$o <= 255)) || return 1
  done
  ((prefix <= 32)) || return 1
  if ((prefix < 31)); then
    ipint=$(((10#$a << 24) | (10#$b << 16) | (10#$c << 8) | 10#$d))
    if ((prefix == 0)); then mask=0; else mask=$(((0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF)); fi
    host=$((ipint & ~mask & 0xFFFFFFFF))
    hostmax=$((~mask & 0xFFFFFFFF))
    ((host != 0 && host != hostmax)) || return 1
  fi
  return 0
}

validate_answers() {
  hostname_valid "$HOSTNAME" || die "invalid hostname: $HOSTNAME"
  case "$ENCRYPT" in true | false) ;; *) die "encrypt must be true/false" ;; esac
  case "$MESH" in true | false) ;; *) die "mesh must be true/false" ;; esac
  validate_disk
  if [ "$MESH" = "true" ]; then
    [ -n "$MESH_IPV4" ] || die "mesh requires an EasyTier static IPv4 (CIDR)"
    ipv4_valid "$MESH_IPV4" || die "invalid mesh IPv4 (need a usable host address in CIDR form): $MESH_IPV4"
    # 约定：wujie14=.1，vm=.2，Arch=.3；新机器应避开，防止 mesh 内冲突。
    # 同名机器重装（如 wujie14 仍用 .1）不算冲突，不警告。
    local reserved_owner=""
    case "$MESH_IPV4" in
      *.1/24) reserved_owner=wujie14 ;;
      *.2/24) reserved_owner=vm ;;
      *.3/24) reserved_owner=Arch ;;
    esac
    if [ -n "$reserved_owner" ] && [ "$HOSTNAME" != "$reserved_owner" ]; then
      warn "mesh IPv4 $MESH_IPV4 may clash with existing nodes (convention: wujie14=.1 / vm=.2 / Arch=.3)"
    fi
    validate_age_key
  fi
  if [ "$MESH" = "true" ] && [ "$ENCRYPT" = "false" ]; then
    warn "mesh=true with LUKS disabled: the age key and mesh secrets will be stored unencrypted on disk"
  fi
}

# 生成 settings.nix。
#   $1 目标路径
#   $2 yes/no：是否写入 installer.luksKeyFile（仅安装阶段的工作副本用 yes；
#      目标系统 /mnt/etc/nixos 的副本必须用 no，否则 disko 会把 keyFile
#      合并进 boot.initrd.luks.devices，启动时引用不存在的文件）。
write_settings() {
  local dest=$1 with_keyfile=$2
  local mesh_import_line="" mesh_ipv4_line="" keyfile_line=""
  if [ "$MESH" = "true" ]; then
    mesh_import_line=$'  imports = [ ../../profiles/mesh.nix ];\n\n'
    mesh_ipv4_line=$'\n'"    meshIpv4 = \"$MESH_IPV4\";"
  fi
  if [ "$with_keyfile" = "yes" ] && [ "$ENCRYPT" = "true" ]; then
    keyfile_line=$'\n'"    luksKeyFile = \"$LUKS_KEYFILE\";"
  fi
  mkdir -p "$(dirname "$dest")"
  cat >"$dest" <<EOF
# 由 NixOS 交互式安装器生成（$(date -Is)）。不含密码与 age key 内容。
# 重新安装会覆盖；日常修改请直接编辑本文件后 nixos-rebuild。
{ ... }:
{
${mesh_import_line}  networking.hostName = "$HOSTNAME";

  installer = {
    disk = "$DISK";
    encrypt = $ENCRYPT;
    mesh = $MESH;$mesh_ipv4_line$keyfile_line
  };
}
EOF
}
