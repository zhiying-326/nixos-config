{ pkgs, ... }:
{
  home.packages = with pkgs; [
    # 终端与 CLI
    kitty
    neovim
    git
    gh
    jq
    bat
    eza
    fd
    ripgrep
    fzf
    zoxide
    yazi
    starship
    btop
    cava
    fastfetch
    imagemagick
    resvg
    p7zip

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
