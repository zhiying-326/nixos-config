{ lib, pkgs, ... }:
{
  imports = [
    ./vm-hardware.nix
  ];

  # ===========================================================================
  # VM 测试配置：与真机共享除 real hardware/disk 以外的全部模块。
  # ===========================================================================

  # 仅影响 `nix build .#vm` 生成的一次性 VM 脚本；在现有 VM 内 rebuild 时无副作用。
  virtualisation.vmVariant.virtualisation = {
    memorySize = 8192;
    cores = 4;
    diskSize = 40 * 1024;
    graphics = true;
    resolution = { x = 1920; y = 1080; };
  };

  services.qemuGuest.enable = true;
  services.spice-vdagentd.enable = true;

  # 保证切换配置后仍能 SSH 回来（当前 VM 也是靠 SSH 操作的）。
  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = true;
  };

  # 仅用于新建用户时的临时密码；已存在的 wzy 用户密码不会被覆盖。
  users.users.wzy = {
    initialPassword = "nixos";
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII7MvxyGPlJj1GY/ozOjbgwktQPfVIFlTVbqSbII/Yeu zhiying326@outlook.com"
    ];
  };
  users.users.root.initialPassword = "nixos";

  # VM 里不需要宿主机的虚拟化功能，省一点开销。
  virtualisation.libvirtd.enable = lib.mkForce false;
  programs.virt-manager.enable = lib.mkForce false;
}
