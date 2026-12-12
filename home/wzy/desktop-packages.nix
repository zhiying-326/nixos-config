{ pkgs, ... }:
{
  # 桌面层包：GUI、媒体、文件管理器依赖。由 desktop.nix 导入。
  home.packages = with pkgs; [
    kitty
    cava
    chromium
    showtime # GNOME 的新视频播放器（GTK4/libadwaita）
    amberol # GNOME Circle 音乐播放器
    loupe
    seahorse # gnome-keyring 图形管理（密码和密钥）
    ffmpegthumbnailer # 视频缩略图（dux-files / 其他文件管理器）
    obsidian
    keepassxc # 密码管理器（本地加密数据库）
    qbittorrent # BT 下载
    # vscode 由 continue.nix 安装包装版（启动时从 keyring 注入 DeepSeek key）
  ];
}
