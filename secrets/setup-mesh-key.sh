#!/usr/bin/env bash
# 一次性迁移：把 mesh age 私钥安装到当前主机，并按 secrets/agenix-rules.nix
# 重新加密 secrets/*.age。
#
# 用法（需要 sudo，会提示密码）：
#   secrets/setup-mesh-key.sh [SOURCE_KEY]
# 默认 SOURCE_KEY=/home/wzy/.config/age/mesh-keys.txt
#
# 依赖 devShell：nix develop（或 direnv allow）后 agenix/age 在 PATH 中。
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd -- "$SCRIPT_DIR/.." && pwd)
SRC=${1:-/home/wzy/.config/age/mesh-keys.txt}
DST=/var/lib/age/mesh-keys.txt
BASE=/var/lib/age/keys.txt

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

AGENIX=$(command -v agenix || true)
AGE=$(command -v age || true)
AGE_KEYGEN=$(command -v age-keygen || true)
[ -n "$AGENIX" ] && [ -n "$AGE" ] && [ -n "$AGE_KEYGEN" ] \
  || die "agenix/age not found; run inside 'nix develop' (or direnv allow)"
[ -f "$SRC" ] || die "mesh key not found: $SRC (pass the path as the first argument)"
[ -f "$REPO/secrets/agenix-rules.nix" ] || die "missing $REPO/secrets/agenix-rules.nix"

sudo -v
sudo test -f "$BASE" || die "base age key missing: $BASE (restore it first)"

# 1. 安装 mesh 私钥（仅在目标不存在时写入；已有则校验一致）。
sudo install -d -m 700 -o root -g root /var/lib/age
if ! sudo test -f "$DST"; then
  sudo install -m 600 -o root -g root "$SRC" "$DST"
  echo "installed $DST"
else
  echo "using existing $DST"
fi

PUB=$("$AGE_KEYGEN" -y "$SRC")
grep -Fq "$PUB" "$REPO/secrets/agenix-rules.nix" \
  || die "mesh public key not found in agenix-rules.nix: $PUB"
[ "$(sudo "$AGE_KEYGEN" -y "$DST")" = "$PUB" ] \
  || die "$DST does not match $SRC; refusing to rekey"

# 2. 备份现有密文（root-only），rekey 失败时可回滚。
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP=/var/lib/age/secrets-backup-$STAMP
sudo mkdir -p -m 700 "$BACKUP"
sudo cp -a "$REPO"/secrets/*.age "$BACKUP"/
echo "backup: $BACKUP"

# 3. 按 rules 重新加密：github-token -> 基础 key；mesh secrets -> mesh key。
#    agenix 从 cwd 自动发现 secrets/agenix-rules.nix。两把身份合并成一个
#    临时 identity 文件，使脚本可重复运行（mesh secret 已换 key 也能解密）。
COMBINED=/var/lib/age/.rekey-identities
trap 'sudo rm -f "$COMBINED"' EXIT
sudo sh -c "cat '$BASE' '$DST' > '$COMBINED' && chmod 600 '$COMBINED'"
(
  cd "$REPO/secrets"
  sudo "$AGENIX" -r -i "$COMBINED"
)
sudo rm -f "$COMBINED"
trap - EXIT
# agenix 以 root 写入；把仓库里的密文交还给当前用户，方便 git diff/commit。
sudo chown "$(id -u):$(id -g)" "$REPO"/secrets/*.age

# 4. 验证两把 key 各自只能解开自己的 secret。
sudo "$AGE" -d -i "$DST" "$REPO/secrets/mihomo-config.yaml.age" >/dev/null
sudo "$AGE" -d -i "$DST" "$REPO/secrets/easytier-network.env.age" >/dev/null
sudo "$AGE" -d -i "$BASE" "$REPO/secrets/github-token.age" >/dev/null
if sudo "$AGE" -d -i "$BASE" "$REPO/secrets/mihomo-config.yaml.age" >/dev/null 2>&1; then
  die "isolation check failed: base key still decrypts mihomo-config"
fi
if sudo "$AGE" -d -i "$DST" "$REPO/secrets/github-token.age" >/dev/null 2>&1; then
  die "isolation check failed: mesh key still decrypts github-token"
fi
echo "verified: mesh key -> mesh secrets; base key -> github-token; cross-decrypt denied"

cat <<EOF

Done on $(hostname). Next:
  1. Copy the mesh key to every other mesh host (root-only), e.g.:
       scp $SRC samsung:/tmp/mesh-keys.txt
       ssh -t samsung 'sudo install -m 600 -o root -g root /tmp/mesh-keys.txt /var/lib/age/mesh-keys.txt && rm -f /tmp/mesh-keys.txt'
  2. Rebuild each mesh host so the new identityPaths and re-encrypted secrets
     are activated:
       nh os switch          # or: sudo nixos-rebuild switch --flake .#<host>
  3. Back up $SRC offline and remove the local copy once every mesh host has it.
EOF
