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

  # Wi-Fi 接口名按 MAC 钉死：本机固件不预分配 PCIe 总线号，内核每次启动重新
  # 枚举时会互换顺序，AX200 在 02:00.0 与 03:00.0 之间跳，可预测网卡名跟着在
  # wlp2s0 / wlp3s0 之间变（journal: boot -1 `iwlwifi 0000:03:00.0 wlp3s0: renamed
  # from wlan0`，下一次启动变成 0000:02:00.0 → wlp2s0）。而 NetworkManager
  # 的连接配置（DMS 建网络时写入）带 connection.interface-name，名字一对不上就
  # 报 “profile is not compatible with device (mismatching interface name)”：
  # 开机不自动连、手动也连不上，只能忘记网络重连——重连又把名字绑在当次的名字
  # 上，下次启动再翻车。这里按 MAC 匹配（与 PCI 拓扑无关）固定为 wlan0。
  # 注意：重新安装时 hardware.nix 会从 hosts/0_template 重新生成，需手动改回。
  systemd.network.links."10-wifi-ax200" = {
    matchConfig.MACAddress = "8c:e9:ee:da:a1:92";
    linkConfig.Name = "wlan0";
  };

  # facter 报告记录的是安装当次的名字（wlp3s0），会给它生成 40-wlp3s0.link 和
  # network-addresses-wlp3s0.service。DHCP 由 NetworkManager 独占（system.nix
  # 已关 dhcpcd），这些按旧名字匹配的配置只会误导/残留，清空。
  hardware.facter.detected.dhcp.interfaces = [ ];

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
