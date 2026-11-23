{ ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
  ];

  # 首次安装时使用的 NixOS 版本，升级后不要改。
  system.stateVersion = "26.05";
}
