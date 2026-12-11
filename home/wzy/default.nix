{ config, ... }:
{
  # Home Manager core 层：CLI、开发工具、AI 终端工具。桌面层在
  # ./desktop.nix，由 profiles/desktop.nix 按安装 profile 导入。
  imports = [
    ./packages.nix
    ./nvim.nix
    ./git.nix
    ./direnv.nix
    ./claude.nix
    ./pi.nix
    ./herdr.nix
    ./zsh.nix
  ];

  home = {
    username = "wzy";
    homeDirectory = "/home/wzy";
    stateVersion = "27.05";

    sessionVariables = {
      # nh os switch 的默认 flake：不设则 nh 回退到 /etc/nixos
      # （安装器留下的 root 属主副本，libgit2 报 not owned by current user）。
      # installer 生成的 hosts/<hostname> 会覆盖为
      # /etc/nixos#<hostname>（flake attr 与 hostname 同名）。
      NH_FLAKE = "${config.home.homeDirectory}/nixos-config";
    };
  };
}
