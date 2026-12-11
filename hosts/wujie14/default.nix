{ lib, config, ... }:
{
  # hosts/wujie14：真机配置。安装时由 loom 从 hosts/template 复制
  # default/hardware/disk 三个文件生成，之后转入 repo 工作流独立演进
  # （重装会被模板重置，NH_FLAKE 覆盖需重新应用，见下方注释）。
  # flake 自动把带 settings.nix + hardware-report.json 的 hosts/<name>
  # 暴露为 nixosConfigurations.<name>。
  # installer.* 选项、断言与 mesh 推导由 flake.nix 的 mkHost 统一导入
  # （modules/installer.nix）；本文件只保留一机一份的内容。
  imports = [
    ./hardware.nix
    ./disk.nix
    ./settings.nix
    ../../profiles/desktop.nix
    ../../modules/ssh-keys.nix
  ];

  # 首次安装时使用的 NixOS 版本，升级后不要改。
  # 2026-12 全盘重装，状态全新，随安装版本升到 27.05。
  system.stateVersion = "27.05";

  # hosts/wujie14/ 的 flake attr 就是 hostname；nh os switch 默认按本机
  # hostname 选 attr，两者一致。本目录就是安装器生成的配置（与实机磁盘
  # 布局一致），已转入 repo 工作流：NH_FLAKE 直接指向 ~/nixos-config，
  # 改动后直接 nh os switch，不再先 rsync 到 /etc/nixos。安装器模板
  # （hosts/template）仍钉 /etc/nixos：新装机生成目录尚未 git add，
  # git flake 看不见（INSTALLER_EXPORT_HOME=0 时 repo 也不存在）。
  # /etc/nixos 保留最后一次同步的副本，作已知良好备份。
  home-manager.users.wzy.home.sessionVariables.NH_FLAKE =
    lib.mkForce "${config.users.users.wzy.home}/nixos-config#${config.networking.hostName}";

  # 目标盘是 btrfs；每月校验数据完整性。
  services.btrfs.autoScrub.enable = true;
}
