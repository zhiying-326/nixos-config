{
  lib,
  pkgs,
  modulesPath,
  ...
}:
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  # ---------------------------------------------------------------------------
  # 内核
  # ---------------------------------------------------------------------------
  # Ryzen 7 8845HS（HawkPoint）用较新的内核支持更好。
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "usbhid"
    "usb_storage"
    "sd_mod"
    "btrfs"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-amd" ];
  boot.extraModulePackages = [ ];

  boot.kernelParams = [
    # AMD P-State 主动调频；新款内核通常已是默认，显式写上以防回退。
    "amd_pstate=active"
  ];

  # ---------------------------------------------------------------------------
  # CPU / 固件 / 显卡
  # ---------------------------------------------------------------------------
  hardware.cpu.amd.updateMicrocode = true;

  # 无线网卡 AX200、AMD GPU、SOF 声卡 DSP 等需要固件。
  hardware.enableRedistributableFirmware = true;
  hardware.firmware = with pkgs; [
    sof-firmware
    alsa-firmware
  ];

  # Radeon 780M：amdgpu + Mesa（RADV/VA-API 都由 Mesa 提供）
  hardware.graphics.enable = true;

  # ---------------------------------------------------------------------------
  # 存储控制器（根分区文件系统在 disk.nix 中声明）
  # ---------------------------------------------------------------------------
  # Topmore Aquarius 2.05T: NixOS；YMTC PC300 1T: Windows。
  # 设备编号可能随启动环境互换，配置使用 PARTLABEL/by-id，不要写死 nvmeXnY。
  # 有线网卡 Motorcomm YT6801 使用主线的 dwmac-motorcomm，无需额外模块。
}
