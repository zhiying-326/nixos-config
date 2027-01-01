{ pkgs, ... }:
{
  # 桌面层包：GUI、媒体、文件管理器依赖。由 desktop.nix 导入。
  # 有 Home Manager 模块的应用优先用模块（如 kitty/btop 在各自 nix 文件里）。
  home.packages = with pkgs; [
    cava
    # chromium 由 home/wzy/chromium.nix 的 programs.chromium 提供（含扩展声明）
    qt6Packages.qt6ct # Qt6 平台主题工具，读取 Noctalia 模板的配色
    showtime # GNOME 的新视频播放器（GTK4/libadwaita）
    amberol # GNOME Circle 音乐播放器
    loupe
    seahorse # gnome-keyring 图形管理（密码和密钥）
    ffmpegthumbnailer # 视频缩略图（Nautilus 等文件管理器）
    nautilus # 文件管理器（同时作为 XDG portal 的文件选择器后端）
    gnome-calendar # 日历（原 Dux Calendar）
    file-roller # 归档管理器（原 Dux Files 的压缩包处理）
    qbittorrent # BT 下载
  ];
}
