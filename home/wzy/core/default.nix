{ ... }:
{
  # Home Manager core 层：CLI/开发工具/终端 shell/编辑器，所有主机加载。
  # 桌面层在 ../desktop/，AI 工具层在 ../ai/，均由 profiles/desktop.nix 按 profile 导入。
  imports = [
    ./packages.nix
    ./nvim.nix
    ./git.nix
    ./direnv.nix
    ./zsh.nix
  ];
}
