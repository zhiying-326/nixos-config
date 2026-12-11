{ lib, config, ... }:
{
  # hosts/samsung：三星老机器的无头配置。安装时由 loom 从 hosts/0_template
  # 复制 default/hardware/disk，并生成该目录下的 settings.nix、profile.nix
  # 与 hardware-report.json。已转入 repo 工作流：NH_FLAKE 指向 ~/nixos-config，
  # 改动后直接 nh os switch，不再先 rsync 到 /etc/nixos。
  imports = [
    ./hardware.nix
    ./disk.nix
    ./settings.nix
    ./profile.nix
    ../../modules/ssh-keys.nix
  ];

  # 首次安装时使用的 NixOS 版本，升级后不要改。
  # 2026-12 全盘重装，状态全新，随安装版本升到 27.05。
  system.stateVersion = "27.05";

  # hosts/samsung/ 的 flake attr 就是 hostname；nh os switch 默认按本机
  # hostname 选 attr，两者一致。NH_FLAKE 指向 ~/nixos-config#samsung。
  home-manager.users.wzy.home.sessionVariables.NH_FLAKE =
    lib.mkForce "${config.users.users.wzy.home}/nixos-config#${config.networking.hostName}";

  # 目标盘是 btrfs；每月校验数据完整性。
  services.btrfs.autoScrub.enable = true;
}
