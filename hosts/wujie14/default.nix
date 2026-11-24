{ ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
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

  # 远程运维：wzy 可以用密码或密钥登录；root 只允许密钥登录。
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = true;
      PermitRootLogin = "prohibit-password";
    };
  };

  # 初始弱密码（SHA-512 crypt 哈希，不是明文；密码见安装记录，建议尽快修改）。
  users.users.wzy = {
    hashedPassword = "$6$r0tuxE33Ypz/jvVk$u/hmgTSJ6BTBjQzuvMrzzSQov.hWPlXjUu3BY4T4DYWyTQkle/yM.I9U3ClrjgXCKnPcf1ZeqKtdolZkFf4j71";
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBHKTtMjve0/rTAZDdbWiwkU14oxZoShcp0K0WOK70O0 wzy-mac"
      # Arch 宿主机（EasyTier mesh 运维入口）
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMIiqLkPtt2OtFUwN61/VzHiB36Pk+olIhaE67kyLYga zhiying326@outlook.com"
    ];
  };

  users.users.root = {
    hashedPassword = "$6$r0tuxE33Ypz/jvVk$u/hmgTSJ6BTBjQzuvMrzzSQov.hWPlXjUu3BY4T4DYWyTQkle/yM.I9U3ClrjgXCKnPcf1ZeqKtdolZkFf4j71";
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBHKTtMjve0/rTAZDdbWiwkU14oxZoShcp0K0WOK70O0 wzy-mac"
    ];
  };
}
