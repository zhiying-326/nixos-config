{ ... }:
{
  # ===========================================================================
  # 真机磁盘布局：替换整块 NixOS 目标盘（本机为 2.05T Topmore Aquarius，原 Arch），
  # Windows 保留在 1T YMTC PC300。设备名在 live/安装后可能互换（本次 Topmore
  # 在 live 是 nvme0n1，安装后重启变成 nvme1n1），因此一律使用 PARTLABEL/by-id，
  # 不要写死 nvme0n1/nvme1n1。
  #
  #   <target-disk>p1  1 GiB   vfat   PARTLABEL=NIXOS-ESP   -> /boot
  #   <target-disk>p2  剩余   LUKS   PARTLABEL=NIXOS-LUKS  -> /dev/mapper/cryptroot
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

      # Windows 在 1T YMTC 的独立 ESP（200 MiB vfat），不会被自动探测；
      # 默认按 F7 用固件菜单选择。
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
      options = [
        "subvol=@root"
        "compress=zstd:3"
        "noatime"
      ];
    };

    "/nix" = {
      device = "/dev/mapper/cryptroot";
      fsType = "btrfs";
      options = [
        "subvol=@nix"
        "compress=zstd:3"
        "noatime"
      ];
    };

    "/home" = {
      device = "/dev/mapper/cryptroot";
      fsType = "btrfs";
      options = [
        "subvol=@home"
        "compress=zstd:3"
        "noatime"
      ];
      # agenix 的 age 私钥在 /home/wzy；activation 现在在 initrd 里执行，
      # 必须让 /home 在 initrd 就挂载，否则开机时解密失败。
      neededForBoot = true;
    };

    "/var/log" = {
      device = "/dev/mapper/cryptroot";
      fsType = "btrfs";
      options = [
        "subvol=@log"
        "compress=zstd:3"
        "noatime"
      ];
    };

    "/boot" = {
      device = "/dev/disk/by-partlabel/NIXOS-ESP";
      fsType = "vfat";
      options = [
        "fmask=0077"
        "dmask=0077"
      ];
    };
  };

  # 不使用磁盘 swap 或 swapfile；swap 只由 modules/system.nix 的 zram 提供。
  swapDevices = [ ];
}
