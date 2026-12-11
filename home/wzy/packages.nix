{ pkgs, ... }:
{
  # core 层包：终端、CLI、开发工具。GUI/媒体包在 desktop-packages.nix。
  home.packages = with pkgs; [
    # 终端与 CLI
    gh
    libsecret # secret-tool：gnome-keyring 统一密钥存取
    fd
    ripgrep
    fastfetch
    imagemagick
    resvg
    yt-dlp # B站 / YouTube 等视频下载（合并音视频用系统 ffmpeg）
    deno # yt-dlp 处理 YouTube JS challenge 的运行时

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
    nix-output-monitor # nom build 进度
    age # age/age-keygen；agenix CLI 在 devShell 里
    tree-sitter
  ];
}
