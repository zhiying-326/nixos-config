# shellcheck shell=bash
# 安装核心：前端（TUI/后端）收集答案后调用 run_install。
# 依赖全局：SRC_DIR DISK ENCRYPT HOSTNAME MESH MESH_IPV4 AGE_KEY DRY_RUN
#           LUKS_PASS WZY_PASS ROOT_PASS（密码仅在内存）。

run_install() {
  setup_nix_env
  preflight
  validate_answers
  take_lock
  make_workdir
  log "workdir (tmpfs): $WORKDIR"
  copy_src "$SRC_DIR"

  # 安装副本：带 luksKeyFile，供 disko 格式化时读取密码。
  write_settings "$WORKDIR/hosts/installer/settings.nix" yes
  run nixos-facter -o "$WORKDIR/hosts/installer/hardware-report.json"

  # 清盘之前先完整求值目标系统：配置有错就在这一步失败，磁盘尚未动。
  log "pre-wipe eval check (nixosConfigurations.installer)"
  run nix eval --raw "$WORKDIR#nixosConfigurations.installer.config.system.build.toplevel.drvPath"

  if [ "$DRY_RUN" = "true" ]; then
    local cmd
    # disko --dry-run 的 stdout 含版本行，最后一行才是脚本路径。
    cmd=$(disko --dry-run --flake "$WORKDIR#installer" --mode destroy,format,mount | tail -n1)
    log "dry-run: disko would run $cmd"
    cat "$cmd" >>"$LOG"
    log "dry-run: full script written to $LOG; no disk changes made."
    log "real install next steps: disko destroy,format,mount -> copy to /mnt/etc/nixos"
    log "  -> copy age key (mesh) -> nixos-install -> nixos-enter chpasswd -> umount"
    return 0
  fi

  # LUKS 密码：/run tmpfs 0600，无尾随换行（cryptsetup --key-file 原样读取），
  # EXIT trap 保证删除。密码内容不进日志/命令行/store。
  if [ "$ENCRYPT" = "true" ]; then
    mkdir -p "$RUN_DIR"
    (
      umask 077
      printf '%s' "$LUKS_PASS" >"$LUKS_KEYFILE"
    )
  fi

  # ERASE 确认已在前端完成，跳过 disko 自己的交互式二次确认。
  run disko --flake "$WORKDIR#installer" --mode destroy,format,mount --yes-wipe-all-disks

  # 目标系统保留一份配置用于日后 rebuild。重新生成不含 luksKeyFile 的
  # settings.nix：disko 会把 luks.settings 合并进 boot.initrd.luks.devices，
  # 留着 keyFile 会让启动时的 initrd 去找一个不存在的文件。
  run install -d -m 755 /mnt/etc/nixos
  run cp -a "$WORKDIR/." /mnt/etc/nixos/
  write_settings /mnt/etc/nixos/hosts/installer/settings.nix no

  if [ "$MESH" = "true" ]; then
    copy_age_key
  fi

  run nixos-install --flake /mnt/etc/nixos#installer --no-root-passwd

  # 密码经 stdin 传给目标系统的 chpasswd，不进命令行/日志。
  log "setting wzy / root passwords (nixos-enter + chpasswd)"
  printf 'wzy:%s\nroot:%s\n' "$WZY_PASS" "$ROOT_PASS" \
    | nixos-enter --root /mnt -c chpasswd 2>&1 | tee -a "$LOG"

  run sync
  run umount -R /mnt
  if [ "$ENCRYPT" = "true" ]; then
    if ! cryptsetup close cryptroot 2>>"$LOG"; then
      warn "failed to close cryptroot (may still be in use); reboot will clean up"
    fi
  fi

  log "installation complete: hostname=$HOSTNAME, LUKS=$ENCRYPT, mesh=$MESH"
  log "target system config kept in /etc/nixos (host name: installer);"
  log "future upgrades: sudo nixos-rebuild switch --flake /etc/nixos#installer"
  if [ "$MESH" = "true" ]; then
    log "first boot auto-decrypts secrets and starts mihomo / EasyTier (IP $MESH_IPV4)"
  fi
}
