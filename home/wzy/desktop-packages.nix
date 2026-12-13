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
    qbittorrent # BT 下载
    vscode # 原版 VS Code（不再为 Continue 做启动包装）
  ];
}
