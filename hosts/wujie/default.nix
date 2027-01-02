{
  ...
}:
{
  # 已提交的真机 host（安装器生成后转入 repo 工作流）。installer.* 选项、
  # profile 激活、SSH 公钥、NH_FLAKE、共享系统模块由 flake.nix 的 mkHost
  # 统一导入；本目录只保留一机一份的内容（stateVersion、磁盘、硬件报告、
  # 配置档开关在 settings.nix）。
  imports = [
    ./hardware.nix
    ./disk.nix
    ./settings.nix
  ];

  # 首次安装时使用的 NixOS 版本，升级后不要改。
  # 2026-12 全盘重装，状态全新，随安装版本升到 27.05。
  system.stateVersion = "27.05";
}
