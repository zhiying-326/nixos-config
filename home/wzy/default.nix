{ config, ... }:
{
  # Home Manager 入口：core 层所有主机加载；桌面层在 ./desktop/，AI 工具层
  # 在 ./ai/，两者都由 profiles/desktop.nix 按安装 profile 导入。
  imports = [
    ./core
  ];

  home = {
    username = "wzy";
    homeDirectory = "/home/wzy";
    stateVersion = "27.05";

    sessionVariables = {
      # nh os switch 的默认 flake：不设则 nh 回退到 /etc/nixos
      # （安装器留下的 root 属主副本，libgit2 报 not owned by current user）。
      # installer 生成的 hosts/<hostname> 会覆盖为
      # ~/nixos-config#<hostname>（flake attr 与 hostname 同名）。
      NH_FLAKE = "${config.home.homeDirectory}/nixos-config";
    };
  };
}
