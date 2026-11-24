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
    mpv
    loupe
    nautilus
    ffmpegthumbnailer # nautilus 视频缩略图
    localsend
    obsidian
    vscode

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
    tree-sitter
  ];
}
