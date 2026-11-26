{ lib, ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ../../profiles/desktop.nix
  ];

  system.stateVersion = "26.05";

  # 实验机：允许密码/root SSH，方便直接操作；不要照搬到生产配置。
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = true;
      PermitRootLogin = "yes";
    };
  };

  users.users.wzy.initialPassword = "nixos";
  users.users.root.initialPassword = "nixos";

  # VM 里不需要嵌套虚拟化工具
  virtualisation.libvirtd.enable = lib.mkForce false;
  programs.virt-manager.enable = lib.mkForce false;
}
