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
    imv
    nautilus
    localsend

    # 开发工具链
    rustup
    fnm
    uv
    python3
    claude-code
  ];
}
