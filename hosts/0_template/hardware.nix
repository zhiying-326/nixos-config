{
  lib,
  pkgs,
  config,
  ...
}:
let
  # 从 facter 报告读 CPU 厂商，做机型自适应调优。
  cpus = config.hardware.facter.report.hardware.cpu or [ ];
  hasVendor = v: builtins.any (c: (c.vendor_name or "") == v) cpus;
  isAmd = hasVendor "AuthenticAMD";
  isIntel = hasVendor "GenuineIntel";
in
{
  # 硬件事实由安装器在 live 环境运行 `nixos-facter -o hardware-report.json`
  # 生成，随生成的 host 目录提交（flake 暴露 host 依赖它；模板本身不含）。
  # 模块是 nixpkgs 内置的 hardware.facter，无需额外 flake input；
  # 它只产生内核模块/固件/CPU 等配置，不生成 fileSystems，与 disko 不冲突。
  hardware.facter.reportPath = ./hardware-report.json;

  # 8845HS 是 Zen 4：默认 BORE 调度 + znver4 优化内核；LTS 作为 specialisation
  # 出现在 Limine 的 generation 子菜单里，可与默认内核一起切换。两者都走二进制缓存。
  boot.kernelPackages = lib.mkDefault pkgs.cachyosKernels.linuxPackages-cachyos-bore-zen4;
  specialisation."CachyOS-LTS".configuration = {
    boot.kernelPackages = lib.mkForce pkgs.cachyosKernels.linuxPackages-cachyos-lts-zen4;
  };
  hardware.enableRedistributableFirmware = lib.mkDefault true;

  # CPU 自适应：facter 在裸机上已按厂商自动设置 amd_pstate=active（内核 ≥6.3）、
  # amd/intel microcode，并按 vmx/svm 特征加载 kvm-intel/kvm-amd。这里再显式补
  # kvm 模块，使调优不依赖 facter 内部的裸机/虚拟化开关（虚拟化环境加载也无害）。
  boot.kernelModules = lib.optional isAmd "kvm-amd" ++ lib.optional isIntel "kvm-intel";

  # sof/alsa 固件自带：新机型声卡 DSP 需要，无明显坏处。
  hardware.firmware = with pkgs; [
    sof-firmware
    alsa-firmware
  ];

  hardware.graphics.enable = lib.mkDefault true;


  # zram = min(RAM/2, 8 GiB)：memoryPercent=50 给出 RAM/2，memoryMax 封顶 8 GiB
  # （zram 模块取两者较小值）。无需单独探测内存大小。
  zramSwap = {
    memoryPercent = 50;
    memoryMax = 8 * 1024 * 1024 * 1024;
  };
}
