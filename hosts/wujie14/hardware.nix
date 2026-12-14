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

  # 内核：钉 6.18 LTS（不用模板默认的 linuxPackages_latest）。
  # 实测 7.3.8 上本机触摸板（UNIW0001:00 093A:0255，PixArt I2C-HID，挂 AMD
  # DesignWare I2C AMDI0010:01）光标卡顿、libinput 报 "Touch jump detected
  # and discarded"；换 6.18.67 后流畅（去掉所有 niri/DMS 触摸板配置仍卡，
  # 排除配置因素）。等 7.x 修复后再重测并改回 latest；本机重新安装时
  # hardware.nix 会从 hosts/0_template 重新生成，届时要手动改回这一行。
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_6_18;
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

  # LUKS 密码提示改用 Plymouth 图形对话框，而非裸 framebuffer 文本控制台。
  # 不开时走 systemd-ask-password-console：高分屏笔记本（如 2.8K）下默认 console
  # 字体极小、提示排版易错位，且 amdgpu 接管显示做 modeset 时会在输密码中途闪屏。
  # Plymouth 依赖 early KMS——facter 已把显卡驱动（amdgpu 等）放进 boot.initrd.kernelModules，
  # 驱动 modeset 稳定后才绘制密码框，闪屏与字体问题一并消除。
  # 主题用 spinner：显示 NixOS 雪花 + 转圈，不显示机器厂商 logo（bgrt 会显示）。
  boot.plymouth.enable = true;
  boot.plymouth.theme = "spinner";

  # zram = min(RAM/2, 8 GiB)：memoryPercent=50 给出 RAM/2，memoryMax 封顶 8 GiB
  # （zram 模块取两者较小值）。无需单独探测内存大小。
  zramSwap = {
    memoryPercent = 50;
    memoryMax = 8 * 1024 * 1024 * 1024;
  };
}
