# shellcheck shell=bash
# 安装核心：前端（TUI/后端）收集答案后调用 run_install。
# 依赖全局：SRC_DIR DISK ENCRYPT HOSTNAME MESH MESH_IPV4 AGE_KEY DRY_RUN
#           LUKS_PASS WZY_PASS ROOT_PASS（密码仅在内存）。

# 从 hosts/installer 模板生成 hosts/<hostname>/：
# default.nix/hardware.nix/disk.nix 是模板副本，settings.nix 与
# hardware-report.json 由安装器现场生成。同名静态 host（如 wujie14）会被
# 覆盖，旧配置仍保留在 git 历史里。
make_host_dir() {
  local dest=$1 template="$WORKDIR/hosts/installer"
  [ -d "$template" ] || die "installer template missing: $template"
  if [ "$dest" = "$template" ]; then
    return 0
  fi
  rm -rf "$dest"
  mkdir -p "$dest"
  cp -a "$template/default.nix" "$template/hardware.nix" "$template/disk.nix" "$dest/"
}

# 把完整 repo（含 .git）复制到目标用户 home，并用不含 keyFile 的目标
# hosts/<hostname> 覆盖同名目录；安装器不 commit/push，首启后由用户
# git diff/commit。只复制到 /home/wzy/nixos-config（安装器固定用户 wzy）。
export_home_repo() {
  local dst=/mnt/home/wzy/nixos-config
  local src_host="/mnt/etc/nixos/hosts/$HOSTNAME"

  [ -d "$src_host" ] || {
    warn "generated host dir missing: $src_host"
    return 0
  }

  run install -d -m 755 /mnt/home/wzy || return 0
  if [ -e "$dst/flake.nix" ]; then
    warn "$dst already exists; only updating hosts/$HOSTNAME"
  else
    run install -d -m 755 "$dst" || return 0
    run cp -a "$SRC_DIR/." "$dst/" || {
      warn "failed to copy repo to $dst; generated host remains in $src_host"
      return 0
    }
  fi
  run install -d -m 755 "$dst/hosts" || return 0
  run rm -rf "$dst/hosts/$HOSTNAME" || return 0
  run cp -a "$src_host" "$dst/hosts/$HOSTNAME" || return 0

  # nixos-install 已创建 wzy 用户；把 repo 交还给用户，避免首启后无法改。
  if ! nixos-enter --root /mnt -c 'chown -R wzy /home/wzy/nixos-config' >>"$LOG" 2>&1; then
    warn "failed to chown /home/wzy/nixos-config; run: sudo chown -R wzy /home/wzy/nixos-config"
  fi
  log "repo copied to /home/wzy/nixos-config with hosts/$HOSTNAME (review and git commit/push)"
}

run_install() {
  step_start preflight "Preflight checks"
  setup_nix_env
  preflight
  step_done preflight

  step_start validate "Validate answers"
  validate_answers
  step_done validate

  step_start prepare "Prepare configuration"
  take_lock
  make_workdir
  log "workdir (tmpfs): $WORKDIR"
  copy_src "$SRC_DIR"

  local host_dir="$WORKDIR/hosts/$HOSTNAME"
  make_host_dir "$host_dir"

  # 安装副本：带 luksKeyFile，供 disko 格式化时读取密码。
  write_settings "$host_dir/settings.nix" yes
  step_done prepare

  step_start facter "Detect hardware (nixos-facter)"
  run nixos-facter -o "$host_dir/hardware-report.json"
  step_done facter

  # 清盘之前先完整求值目标系统：配置有错就在这一步失败，磁盘尚未动。
  step_start eval "Pre-wipe evaluation"
  log "pre-wipe eval check (nixosConfigurations.$HOSTNAME)"
  run nix eval --raw "$WORKDIR#nixosConfigurations.$HOSTNAME.config.system.build.toplevel.drvPath"
  step_done eval

  if [ "$DRY_RUN" = "true" ]; then
    local cmd
    # disko --dry-run 的 stdout 含版本行，最后一行才是脚本路径。
    cmd=$(disko --dry-run --flake "$WORKDIR#$HOSTNAME" --mode destroy,format,mount | tail -n1)
    log "dry-run: disko would run $cmd"
    cat "$cmd" >>"$LOG"
    log "dry-run: full script written to $LOG; no disk changes made."
    log "real install next steps: disko destroy,format,mount -> copy to /mnt/etc/nixos"
    log "  -> copy age key (mesh) -> nixos-install -> chpasswd -> export ~/nixos-config -> umount"
    emit_done true "dry-run complete"
    return 0
  fi

  step_start disko "Partition & format (disko)"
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
  run disko --flake "$WORKDIR#$HOSTNAME" --mode destroy,format,mount --yes-wipe-all-disks
  step_done disko

  # 目标系统保留一份配置用于日后 rebuild。重新生成不含 luksKeyFile 的
  # settings.nix：disko 会把 luks.settings 合并进 boot.initrd.luks.devices，
  # 留着 keyFile 会让启动时的 initrd 去找一个不存在的文件。
  step_start target "Copy config to target"
  run install -d -m 755 /mnt/etc/nixos
  run cp -a "$WORKDIR/." /mnt/etc/nixos/
  write_settings "/mnt/etc/nixos/hosts/$HOSTNAME/settings.nix" no
  step_done target

  if [ "$MESH" = "true" ]; then
    step_start agekey "Copy age key"
    copy_age_key
    step_done agekey
  fi

  step_start install "Install system (nixos-install)"
  run nixos-install --flake "/mnt/etc/nixos#$HOSTNAME" --no-root-passwd
  step_done install

  # 密码经 stdin 传给目标系统的 chpasswd，不进命令行/日志。
  step_start passwords "Set user passwords"
  log "setting wzy / root passwords (nixos-enter + chpasswd)"
  if [ "$PROGRESS_MODE" = true ]; then
    printf 'wzy:%s\nroot:%s\n' "$WZY_PASS" "$ROOT_PASS" \
      | nixos-enter --root /mnt -c chpasswd >>"$LOG" 2>&1
  else
    printf 'wzy:%s\nroot:%s\n' "$WZY_PASS" "$ROOT_PASS" \
      | nixos-enter --root /mnt -c chpasswd 2>&1 | tee -a "$LOG"
  fi
  step_done passwords

  # 默认把 repo + hosts/<hostname> 放进目标 home；可用
  # INSTALLER_EXPORT_HOME=0 关闭（仅在 root shell/CI 里设置）。
  if [ "${INSTALLER_EXPORT_HOME:-1}" != "0" ]; then
    step_start export "Export config repo"
    export_home_repo
    step_done export
  else
    step_skip export "Export config repo"
  fi

  step_start cleanup "Unmount & finish"
  run sync
  run umount -R /mnt
  if [ "$ENCRYPT" = "true" ]; then
    if ! cryptsetup close cryptroot 2>>"$LOG"; then
      warn "failed to close cryptroot (may still be in use); reboot will clean up"
    fi
  fi
  step_done cleanup

  emit_done true ""
  log "installation complete: hostname=$HOSTNAME, LUKS=$ENCRYPT, mesh=$MESH"
  log "target system config kept in /etc/nixos/hosts/$HOSTNAME (flake attr: $HOSTNAME);"
  log "future upgrades: sudo nixos-rebuild switch --flake /etc/nixos#$HOSTNAME"
  if [ "$MESH" = "true" ]; then
    log "first boot auto-decrypts secrets and starts mihomo / EasyTier (IP $MESH_IPV4)"
  fi
}
