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
    ffmpegthumbnailer # 视频缩略图（Nautilus 等文件管理器）
    nautilus # 文件管理器（同时作为 niri portal 的文件选择器后端）
    gnome-calendar # 日历（原 Dux Calendar）
    file-roller # 归档管理器（原 Dux Files 的压缩包处理）
    obsidian
    qbittorrent # BT 下载
  ];
}
