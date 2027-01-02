{ ... }:
{
  # 进项目目录自动加载 devshell（flake.nix / .envrc），出目录自动卸载。
  # 与 uv/fnm 混合模式互补：需要系统库（PKG_CONFIG_PATH 等）的
  # Rust/C 项目用 `nix develop` devshell 补齐编译环境（如 flake.nix 的
  # `.#loom`）。注意 direnv 只作用于终端 shell，GUI 编辑器读不到这里的 PATH。
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    # 由 zsh.nix 的 initContent source 构建期生成的 direnvInit（省 fork）
    enableZshIntegration = false;
  };
}
