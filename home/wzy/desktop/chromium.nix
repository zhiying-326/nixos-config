{ ... }:
{
  # 声明式安装 Chromium 扩展：HM 只往 profile 的 "External Extensions/" 里写
  # 一个 JSON（external_update_url 指向 Chrome Web Store），Chromium 启动时
  # 自己拉取/更新最新版。扩展的设置、过滤规则、登录态都存在 profile 里由
  # 扩展自己管理，Nix 不接管；也不写 /etc/chromium/policies 托管策略，
  # 所以不会出现「由贵单位管理」横幅。卸载/禁用仍可在 chrome://extensions 操作，
  # 但下次启动会按这里的声明重新装回。
  programs.chromium = {
    enable = true;
    extensions = [
      # AdGuard 广告拦截器
      { id = "bgnkhhnnamicmpeenaelnjfhikgbkllg"; }
      # 陪读蛙 - AI 双语翻译、视频字幕与背单词（Read Frog）
      { id = "modkelfkcfjpgbfmnbnllalkiogfofhb"; }
      # Bitwarden 密码管理器（登录时选自托管，填 Vaultwarden 地址）
      { id = "nngceckbapebfimnlniiiahkandclblb"; }
    ];
  };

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
