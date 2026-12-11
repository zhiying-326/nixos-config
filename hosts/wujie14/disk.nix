{ lib, config, ... }:
let
  cfg = config.installer;

  btrfsContent = {
    type = "btrfs";
    extraArgs = [
      "-L"
      "nixos"
    ];
    subvolumes = {
      "@root" = {
        mountpoint = "/";
        mountOptions = [
          "compress=zstd:3"
          "noatime"
        ];
      };
      "@nix" = {
        mountpoint = "/nix";
        mountOptions = [
          "compress=zstd:3"
          "noatime"
        ];
      };
      "@home" = {
        mountpoint = "/home";
        mountOptions = [
          "compress=zstd:3"
          "noatime"
        ];
      };
      "@log" = {
        mountpoint = "/var/log";
        mountOptions = [
          "compress=zstd:3"
          "noatime"
        ];
      };
    };
  };

  # LUKS 密码经 settings.keyFile 传给 disko（仅安装副本设置该选项）。
  # 注意：disko 把 luks.settings 原样合并进 boot.initrd.luks.devices，
  # allowDiscards 因此同时作用于安装时 open 与启动时 initrd；
  # keyFile 则绝不能留在最终系统配置里（会被合并进 initrd LUKS 配置，
  # 启动时引用不存在的文件；见 default.nix 选项说明）。
  rootContent =
    if cfg.encrypt then
      {
        type = "luks";
        name = "cryptroot";
        settings = {
          allowDiscards = true;
        }
        // lib.optionalAttrs (cfg.luksKeyFile != null) {
          keyFile = cfg.luksKeyFile;
        };
        content = btrfsContent;
      }
    else
      btrfsContent;
in
{
  # 与安装器模板 hosts/0_template/disk.nix 相同的布局，但整盘参数化：
  #   p1  1 GiB  vfat  -> /boot（ESP）
  #   p2  剩余   LUKS（可选）-> btrfs @root @nix @home @log
  disko.devices.disk.main = {
    type = "disk";
    device = cfg.disk;
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [
              "fmask=0077"
              "dmask=0077"
            ];
          };
        };
        root = {
          size = "100%";
          type = if cfg.encrypt then "8309" else "8300";
          content = rootContent;
        };
      };
    };
  };

  boot.loader = {
    timeout = 5;
    efi.canTouchEfiVariables = true;
    systemd-boot = {
      enable = true;
      configurationLimit = 15;
    };
  };

  # 不使用磁盘 swap；swap 只由 modules/system.nix 的 zram 提供。
  swapDevices = [ ];
}
