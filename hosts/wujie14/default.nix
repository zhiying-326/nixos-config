{ ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ../../profiles/desktop.nix
    ../../profiles/mesh.nix
    ../../modules/ssh-keys.nix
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

  # 远程运维 SSH 公钥与“仅密钥登录”策略已提取到 modules/ssh-keys.nix
  # （安装器目标机共用）；密码在真机本地修改，不由 Nix 管理。
}
