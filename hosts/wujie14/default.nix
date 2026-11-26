{ ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ../../profiles/desktop.nix
    ../../profiles/mesh.nix
  ];

  # 首次安装时使用的 NixOS 版本，升级后不要改。
  system.stateVersion = "26.05";

  # EasyTier 虚拟网静态 IP（约定：wujie14=.1，vm=.2，Arch=.3）
  services.easytier.instances.main.settings.ipv4 = "10.126.126.1/24";

  # 每月校验 btrfs 数据完整性（仅真机是 btrfs；VM 为 ext4 不受影响）。
  services.btrfs.autoScrub.enable = true;

  # 真机使用 8 GiB zram；memoryMax 单位是字节，memoryPercent=100
  # 是为了避免共享模块里的 50% 上限把容量压到约 7 GiB。
  zramSwap = {
    memoryPercent = 100;
    memoryMax = 8 * 1024 * 1024 * 1024;
  };

  # 远程运维：仅密钥登录（密码已改强，不再经 SSH 传输）；root 同样只允许密钥。
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };

  # 密码已在真机本地修改，不再由 Nix 管理（避免哈希进仓库）。
  users.users.wzy = {
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBHKTtMjve0/rTAZDdbWiwkU14oxZoShcp0K0WOK70O0 wzy-mac"
      # Arch 宿主机（EasyTier mesh 运维入口）
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMIiqLkPtt2OtFUwN61/VzHiB36Pk+olIhaE67kyLYga zhiying326@outlook.com"
    ];
  };

  users.users.root = {
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBHKTtMjve0/rTAZDdbWiwkU14oxZoShcp0K0WOK70O0 wzy-mac"
    ];
  };
}
