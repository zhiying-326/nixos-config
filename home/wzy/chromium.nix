{ ... }:
{
  # profile-sync-daemon（系统层 services.psd 启用，见 modules/desktop.nix）：
  # 只接管 Chromium 的 profile（~/.config/chromium），通过 fuse-overlayfs 把
  # 写操作放进 /run/user 下的 tmpfs，每小时及注销/关机时 rsync 回磁盘。
  # 崩溃恢复快照保留 5 份（~/.config/chromium-backup-crashrecovery-*）。
  xdg.configFile."psd/psd.conf".text = ''
    BROWSERS=(chromium)
    USE_BACKUPS="yes"
    BACKUP_LIMIT=5
  '';
}
