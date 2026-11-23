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

      # Windows 在独立 ESP（nvme1n1p1），不会被自动探测；默认按 F7 用固件菜单选择。
      # 要加进启动菜单：启用 edk2-uefi-shell，在 shell 里用 `map -c` 找到含
      # Microsoft 目录的句柄（如 HD0c1），然后设置：
      #   boot.loader.systemd-boot.edk2-uefi-shell.enable = true;
      #   boot.loader.systemd-boot.windows."Windows 11".efiDeviceHandle = "HD0c1";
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
