{ pkgs, ... }:
{
  # core 层包：终端、CLI、开发工具。GUI/媒体包在 desktop-packages.nix，
  # AI 工具在 ai.nix（仅 desktop profile 导入）。
  home.packages = with pkgs; [
    # 终端与 CLI
    gh
    fd
    ripgrep
    fastfetch
    imagemagick
    resvg
    yt-dlp # B站 / YouTube 等视频下载（合并音视频用系统 ffmpeg）
    deno # yt-dlp 处理 YouTube JS challenge 的运行时

    # 开发工具链
    # Rust 不装全局，也不装 rustup：由各项目的 flake devShell 提供（见
    # flake.nix 的 `.#loom`，或 `nix shell nixpkgs#rustc nixpkgs#cargo`）。
    # 这样编译器版本跟项目 flake.lock / buildRustPackage 完全一致。
    # 需要 nightly 或钉定旧版本时用 rust-overlay 或 fenix。
    fnm
    uv
    python3
    gcc # nvim-treesitter 编译 parser；rustc 链接也用得到
    pkg-config # 编译 *-sys crate 时查找系统库
    nixd # Nix LSP（VS Code nix-ide 插件用，选项补全/诊断）
    nixfmt # Nix 格式化（与 flake formatter 一致）
    nix-output-monitor # nom build 进度
    age # age/age-keygen；agenix CLI 在 devShell 里
    tree-sitter
    gnupg # gpg：git commit 签名、加密文件
    yq # YAML/XML/TOML 处理，jq 语法包装器（依赖 jq）

    # 磁盘分析
    ncdu # ncurses 交互式磁盘占用分析
    dust # du 的可视化替代（原名 du-dust）
  ];
}
