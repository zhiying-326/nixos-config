# shellcheck shell=bash
# age key 校验与复制。key 内容绝不进入日志、Nix store 或仓库副本。

# 纯校验（无副作用）：可读、是有效 age 私钥、公钥在 agenix recipients 里、能解开现有 secrets。
# 供安装期 validate_answers 与查询子命令 `backend.sh validate` 复用，避免逻辑漂移。
check_age_key() {
  [ -n "$AGE_KEY" ] || die "mesh requires an age key (--age-key / TUI path)"
  [ -r "$AGE_KEY" ] || die "age key missing or unreadable: $AGE_KEY"

  local pub recipients
  pub=$(age-keygen -y "$AGE_KEY" 2>/dev/null) \
    || die "$AGE_KEY is not a valid age identity"
  recipients=$(nix eval --raw -f "$SRC_DIR/secrets/agenix-rules.nix" \
    --apply 'r: builtins.concatStringsSep "\n" (builtins.concatLists (map (s: s.publicKeys) (builtins.attrValues r)))') \
    || die "cannot read secrets/agenix-rules.nix"
  if ! printf '%s\n' "$recipients" | grep -qxF "$pub"; then
    die "age key public key does not match agenix-rules.nix recipients: $pub"
  fi

  local s
  for s in mihomo-config.yaml.age easytier-network.env.age; do
    age -d -i "$AGE_KEY" "$SRC_DIR/secrets/$s" >/dev/null 2>&1 \
      || die "age key cannot decrypt secrets/$s (key/secrets mismatch)"
  done
}

# 校验并把 key 缓存到 /run（仅安装阶段调用；validate 查询用 check_age_key，不缓存）。
validate_age_key() {
  check_age_key

  # 在清盘前把 key 缓存到 /run（tmpfs，0600）：验证发生在 disko 之前，
  # 这样即使 key 源在目标盘上、或在漫长的 nixos-install 前被拔掉/断开，
  # 也不会出现“盘已清空但 key 读不到”的情况。
  local pub
  pub=$(age-keygen -y "$AGE_KEY" 2>/dev/null)
  install -d -m 700 -o root -g root "$RUN_DIR"
  install -m 600 -o root -g root "$AGE_KEY" "$AGE_KEYFILE"
  AGE_KEY="$AGE_KEYFILE"
  log "age key verified (pub $pub, decrypts all secrets; cached in $AGE_KEYFILE)"
}

# 复制到目标系统：0600 root:root，根子卷上，首次启动 activation 即可解密。
copy_age_key() {
  run install -d -m 700 -o root -g root /mnt/var/lib/age
  run install -m 600 -o root -g root "$AGE_KEY" /mnt/var/lib/age/keys.txt
  log "age key copied to /mnt/var/lib/age/keys.txt (0600 root:root)"
}
