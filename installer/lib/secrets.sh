# shellcheck shell=bash
# age key 校验与复制。key 内容绝不进入日志、Nix store 或仓库副本。

# 校验：可读、是有效 age 私钥、公钥在 agenix recipients 里、能解开现有 secrets。
validate_age_key() {
  [ -n "$AGE_KEY" ] || die "安装 mesh 需要 age key（--age-key / TUI 输入路径）"
  [ -r "$AGE_KEY" ] || die "age key 不存在或不可读：$AGE_KEY"

  local pub recipients
  pub=$(age-keygen -y "$AGE_KEY" 2>/dev/null) \
    || die "$AGE_KEY 不是有效的 age 私钥"
  recipients=$(nix eval --raw -f "$SRC_DIR/secrets/agenix-rules.nix" \
    --apply 'r: builtins.concatStringsSep "\n" (builtins.concatLists (map (s: s.publicKeys) (builtins.attrValues r)))') \
    || die "无法读取 secrets/agenix-rules.nix"
  if ! printf '%s\n' "$recipients" | grep -qxF "$pub"; then
    die "age key 公钥与 secrets/agenix-rules.nix 的 recipient 不匹配：$pub"
  fi

  local s
  for s in mihomo-config.yaml.age easytier-network.env.age; do
    age -d -i "$AGE_KEY" "$SRC_DIR/secrets/$s" >/dev/null 2>&1 \
      || die "age key 无法解密 secrets/$s（key 与 secrets 不配套）"
  done
  log "age key 校验通过（公钥 $pub，可解密全部 secrets）"
}

# 复制到目标系统：0600 root:root，根子卷上，首次启动 activation 即可解密。
copy_age_key() {
  run install -d -m 700 -o root -g root /mnt/var/lib/age
  run install -m 600 -o root -g root "$AGE_KEY" /mnt/var/lib/age/keys.txt
  log "age key 已复制到 /mnt/var/lib/age/keys.txt（0600 root:root）"
}
