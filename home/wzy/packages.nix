{ pkgs, ... }:
{
  home.packages = with pkgs; [
    # 终端与 CLI
    kitty
    gh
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
    tree-sitter
  ];
}
