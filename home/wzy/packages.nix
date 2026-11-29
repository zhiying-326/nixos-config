{ pkgs, ... }:
{
  home.packages = with pkgs; [
    # 终端与 CLI
    kitty
    gh
    libsecret # secret-tool：gnome-keyring 统一密钥存取
    fd
    ripgrep
    cava
    fastfetch
    imagemagick
    resvg

    # 浏览器 / 媒体 / 文件
    chromium
    showtime # GNOME 的新视频播放器（GTK4/libadwaita）
    amberol # GNOME Circle 音乐播放器
    yt-dlp # B站 / YouTube 等视频下载（合并音视频用系统 ffmpeg）
    deno # yt-dlp 处理 YouTube JS challenge 的运行时
    loupe
    seahorse # gnome-keyring 图形管理（密码和密钥）
    nautilus
    ffmpegthumbnailer # nautilus 视频缩略图
    obsidian
    # vscode 由 continue.nix 安装包装版（启动时从 keyring 注入 DeepSeek key）

    # 开发工具链
    rustup
    fnm
    uv
    python3
    claude-code
    pi-coding-agent
    herdr
    gcc # nvim-treesitter 编译 parser 需要
    pkg-config # rustup 工具链编译 *-sys crate 时查找系统库
    nixd # Nix LSP（VS Code nix-ide 插件用，选项补全/诊断）
    nixfmt # Nix 格式化（与 flake formatter 一致）
    nh # nixos-rebuild 替代：generation diff / 清理
    nix-output-monitor # nom build 进度
    age # age/age-keygen；agenix CLI 在 devShell 里
    tree-sitter
  ];
}
