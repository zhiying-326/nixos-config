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
    # 监控默认随每台机器安装：lantel-core 面板 + lantel-agent 主机指标。
    # 放在模板的 default.nix（而不是 profile.nix）：profile.nix 会被安装器
    # 按 desktop/headless 答案重写，模板导入不随重装丢失。
    ../../profiles/lantel.nix
    ../../profiles/lantel-agent.nix
  ];

  # 首次安装时使用的 NixOS 版本，升级后不要改。
  # 2026-12 全盘重装，状态全新，随安装版本升到 27.05。
  system.stateVersion = "27.05";

  # 生成目录 hosts/<hostname>/ 的 flake attr 就是 hostname；nh os switch
  # 默认按本机 hostname 选 attr，两者一致。NH_FLAKE 仍显式指向目标机自己的
  # /etc/nixos，避免 repo 里同名 manual host 干扰已安装系统的切换。
  home-manager.users.wzy.home.sessionVariables.NH_FLAKE =
    lib.mkForce "/etc/nixos#${config.networking.hostName}";

  # 目标盘是 btrfs；每月校验数据完整性。
  services.btrfs.autoScrub.enable = true;
}
