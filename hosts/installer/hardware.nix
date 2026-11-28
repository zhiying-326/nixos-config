{ lib, pkgs, ... }:
{
  # 硬件事实由安装器在 live 环境运行 `nixos-facter -o hardware-report.json`
  # 生成（不提交）。模块是 nixpkgs 内置的 hardware.facter，无需额外 flake input；
  # 它只产生内核模块/固件/CPU 等配置，不生成 fileSystems，与 disko 不冲突。
  hardware.facter.reportPath = ./hardware-report.json;

  # 新机器优先用新内核；facter 报告负责具体模块与固件。
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;
  hardware.enableRedistributableFirmware = lib.mkDefault true;
}
