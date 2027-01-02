{
  lib,
  pkgs,
  config,
  ...
}:
let
  # 从 facter 报告读 CPU 厂商/特性，做机型自适应调优。
  cpus = config.hardware.facter.report.hardware.cpu or [ ];
  hasVendor = v: builtins.any (c: (c.vendor_name or "") == v) cpus;
  hasFeature = f: builtins.any (c: builtins.elem f (c.features or [ ])) cpus;
  isAmd = hasVendor "AuthenticAMD";
  isIntel = hasVendor "GenuineIntel";

  # CachyOS 内核按 CPU 特性选优化档位：AMD + AVX-512（Zen4/Zen5）
  # 用 znver4；其他支持 AVX2 的机器用 x86_64-v3；更老的 CPU 用通用
  # baseline。用指令集特性而非型号字符串判断，避免模板把 znver4 内核
  # 装到 Intel/旧 AMD 机器上。
  processorSuffix =
    if isAmd && hasFeature "avx512f" then
      "-zen4"
    else if hasFeature "avx2" then
      "-x86_64-v3"
    else
      "";
  cachyosKernel = variant: pkgs.cachyosKernels."linuxPackages-cachyos-${variant}${processorSuffix}";
in
{
  # 硬件事实由安装器在 live 环境运行 `nixos-facter -o hardware-report.json`
  # 生成，随生成的 host 目录提交（flake 暴露 host 依赖它；模板本身不含）。
  # 模块是 nixpkgs 内置的 hardware.facter，无需额外 flake input；
  # 它只产生内核模块/固件/CPU 等配置，不生成 fileSystems，与 disko 不冲突。
  hardware.facter.reportPath = ./hardware-report.json;

  # 默认 BORE 调度内核 + LTS specialisation（出现在 Limine 的 generation
  # 子菜单里，可与默认内核一起切换）；两者都走二进制缓存。wujie 的 8845HS
  # 命中 -zen4，其他机器按上面的处理器特性回退到 v3/通用内核。
  boot.kernelPackages = lib.mkDefault (cachyosKernel "bore");
  specialisation."CachyOS-LTS".configuration = {
    boot.kernelPackages = lib.mkForce (cachyosKernel "lts");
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

  # zram（100% RAM）在 modules/system.nix 统一配置；磁盘 swap 由 disk.nix
  # 的 @swap 子卷提供（低优先级应急兜底）。个别机型需要缩小 zram 时可在
  # 自己的 hardware.nix 里覆盖 zramSwap.memoryMax。
}
