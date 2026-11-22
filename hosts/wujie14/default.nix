{ lib, pkgs, ... }:
{
  imports = [
    ../../modules/system.nix
    ../../modules/desktop.nix
    ../../modules/mihomo.nix
    ../../modules/packages.nix
    ../../modules/virtualisation.nix
  ];

  networking.hostName = "wujie14";

  # 首次安装时使用的 NixOS 版本，升级后不要改。
  system.stateVersion = "26.05";
}
