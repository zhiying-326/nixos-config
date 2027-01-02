{ lib, config, ... }:
{
  # 安装器 host 模板：安装时复制为 hosts/<hostname>/，并生成该目录下的
  # settings.nix 与 hardware-report.json（不提交模板本身的生成文件）。
  # flake 会自动把带这两个文件的 hosts/<name> 暴露为 nixosConfigurations.<name>。
  # installer.* 选项、断言与 mesh 推导由 flake.nix 的 mkHost 统一导入
  # （modules/installer.nix）；本文件只保留一机一份的内容。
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

  # 生成目录 hosts/<hostname>/ 的 flake attr 就是 hostname；nh os switch
  # 默认按本机 hostname 选 attr，两者一致。NH_FLAKE 直接指向用户目录下的
  # ~/nixos-config（安装器会把仓库复制到 /home/wzy/nixos-config），重装后
  # 无需再从 /etc/nixos 手动切换；/etc/nixos 仅保留作安装期副本/兜底。
  home-manager.users.wzy.home.sessionVariables.NH_FLAKE =
    lib.mkForce "${config.users.users.wzy.home}/nixos-config#${config.networking.hostName}";
  # 系统级也给一份（PAM / systemd 用户环境）：TTY 登录 shell 是 login shell，
  # HM 生成的 .zshenv 只在非 login shell source hm-session-vars.sh，再加
  # setopt no_global_rcs 跳过 /etc/zprofile，否则 `nh os switch` 会回退 /etc/nixos。
  environment.sessionVariables.NH_FLAKE =
    "${config.users.users.wzy.home}/nixos-config#${config.networking.hostName}";

  # 目标盘是 btrfs；每月校验数据完整性。
  services.btrfs.autoScrub.enable = true;
}
