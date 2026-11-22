{ lib, ... }:
{
  # ===========================================================================
  # 真机磁盘布局：替换整块 nvme0n1（原 Arch），Windows 保留在 nvme1n1。
  #
  #   nvme0n1p1  1 GiB   vfat   PARTLABEL=NIXOS-ESP   -> /boot
  #   nvme0n1p2  剩余   LUKS   PARTLABEL=NIXOS-LUKS  -> /dev/mapper/cryptroot
  #     btrfs 子卷：@root  @nix  @home  @log
  #
  # 分区/格式化步骤见 docs/install-real-hardware.md。
  # ===========================================================================

  boot.loader = {
    timeout = 5;
    efi.canTouchEfiVariables = true;

    systemd-boot = {
      enable = true;
      configurationLimit = 15;

      # Windows 在独立的 ESP（nvme1n1p1）上，systemd-boot 不会自动探测。
      # 默认按 F7 使用固件启动菜单选择 Windows。若希望 systemd-boot 菜单里
      # 直接出现 Windows，需要先启用 EDK2 UEFI Shell 并查出设备句柄：
      #
      #   boot.loader.systemd-boot.edk2-uefi-shell.enable = true;
      #   boot.loader.systemd-boot.windows."Windows" = {
      #     title = "Windows 11";
      #     efiDeviceHandle = "HD0c1";  # 以 EDK2 Shell 中 `map -c` 的结果为准
      #   };
      #
      # 安装后进 EDK2 Shell，依次尝试 `ls HD0c1:\EFI`，含 Microsoft 目录的
      # 句柄就是正确的，再用 `HD0c1:\EFI\Microsoft\Boot\Bootmgfw.efi` 验证。
    };
  };

  boot.initrd.luks.devices."cryptroot" = {
    device = "/dev/disk/by-partlabel/NIXOS-LUKS";
    # 允许 TRIM 穿透到 SSD；对笔记本的安全权衡可接受。
    allowDiscards = true;
  };

  fileSystems = {
    "/" = {
      device = "/dev/mapper/cryptroot";
      fsType = "btrfs";
      options = [ "subvol=@root" "compress=zstd:3" "noatime" ];
    };

    "/nix" = {
      device = "/dev/mapper/cryptroot";
      fsType = "btrfs";
      options = [ "subvol=@nix" "compress=zstd:3" "noatime" ];
    };

    "/home" = {
      device = "/dev/mapper/cryptroot";
      fsType = "btrfs";
      options = [ "subvol=@home" "compress=zstd:3" "noatime" ];
    };

    "/var/log" = {
      device = "/dev/mapper/cryptroot";
      fsType = "btrfs";
      options = [ "subvol=@log" "compress=zstd:3" "noatime" ];
    };

    "/boot" = {
      device = "/dev/disk/by-partlabel/NIXOS-ESP";
      fsType = "vfat";
      options = [ "fmask=0077" "dmask=0077" ];
    };
  };

  swapDevices = [ ];
}
