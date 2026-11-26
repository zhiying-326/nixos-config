{ lib, ... }:
{
  imports = [
    ./hardware.nix
    ../../profiles/desktop.nix
    ../../profiles/mesh.nix
  ];

  # 首次安装时使用的 NixOS 版本，升级后不要改。
  system.stateVersion = "26.05";

  # EasyTier 虚拟网静态 IP（约定：wujie14=.1，vm=.2，Arch=.3）
  services.easytier.instances.main.settings.ipv4 = "10.126.126.2/24";

  # 仅影响 `nix build .#vm` 生成的一次性 VM 脚本；在现有 VM 内 rebuild 时无副作用。
  virtualisation.vmVariant.virtualisation = {
    memorySize = 8192;
    cores = 4;
    diskSize = 40 * 1024;
    graphics = true;
    resolution = {
      x = 1920;
      y = 1080;
    };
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
      # 旧验证机
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII7MvxyGPlJj1GY/ozOjbgwktQPfVIFlTVbqSbII/Yeu zhiying326@outlook.com"
      # 当前 Arch 宿主机
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMIiqLkPtt2OtFUwN61/VzHiB36Pk+olIhaE67kyLYga zhiying326@outlook.com"
    ];
  };
  users.users.root.initialPassword = "nixos";

  # VM 里不需要宿主机的虚拟化功能，省一点开销。
  virtualisation.libvirtd.enable = lib.mkForce false;
  programs.virt-manager.enable = lib.mkForce false;
}
