{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.installer;
  # 只有 installer.virtualisation = true 时才挂 @libvirt 子卷。
  hasVirt = config.virtualisation.libvirtd.enable;

  # btrfs 的 fs 级挂载参数（compress/nodatacow 等）全文件系统共享，只有
  # 第一个挂载的子卷生效；统一写以确保任意挂载顺序一致。commit=120
  # 减少事务提交/写放大（代价是硬断电最多丢 120s 未 fsync 写入）。
  btrfsMountOptions = [
    "compress=zstd:3"
    "noatime"
    "commit=120"
  ];

  btrfsContent = {
    type = "btrfs";
    extraArgs = [
      "-L"
      "nixos"
    ];
    subvolumes = {
      "@root" = {
        mountpoint = "/";
        mountOptions = btrfsMountOptions;
      };
      "@nix" = {
        mountpoint = "/nix";
        mountOptions = btrfsMountOptions;
      };
      "@home" = {
        mountpoint = "/home";
        mountOptions = btrfsMountOptions;
      };
      "@log" = {
        mountpoint = "/var/log";
        mountOptions = btrfsMountOptions;
      };
      "@cache" = {
        mountpoint = "/var/cache";
        mountOptions = btrfsMountOptions;
      };
      "@tmp" = {
        mountpoint = "/var/tmp";
        mountOptions = btrfsMountOptions;
      };
      "@swap" = {
        mountpoint = "/swap";
        mountOptions = btrfsMountOptions;
      };
    }
    // lib.optionalAttrs hasVirt {
      "@libvirt" = {
        mountpoint = "/var/lib/libvirt";
        mountOptions = btrfsMountOptions;
      };
    };
  };

  # LUKS 密码经 installer.luksKeyFile 传给 disko（仅安装副本设置该选项）。
  # disko 的 passwordFile 只用于安装阶段的 luksFormat / cryptsetup open，
  # 不会合并进 boot.initrd.luks.devices；settings 则会原样合并进 initrd，
  # 所以绝对不能把 keyFile 写进 settings（否则最终系统会引用一个不存在的
  # 安装期路径）。安装完成后 Loom 仍会把 luksKeyFile 从最终 settings.nix 移除，
  # 让目标系统的配置保持干净。
  rootContent =
    if cfg.encrypt then
      {
        type = "luks";
        name = "cryptroot";
        passwordFile = cfg.luksKeyFile;
        settings.allowDiscards = true;
        content = btrfsContent;
      }
    else
      btrfsContent;
in
{
  # 与已提交的真机 host 相同布局，但整盘参数化：
  #   p1  4 GiB  vfat  -> /boot（ESP；对齐 CachyOS 的 Limine 要求）
  #   p2  剩余   LUKS（可选）-> btrfs @root @nix @home @log @cache @tmp @swap
  #              （启用 virtualisation 时再加 @libvirt）
  disko.devices.disk.main = {
    type = "disk";
    device = cfg.disk;
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "4G";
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

  boot = {
    loader = {
      timeout = 3;
      efi.canTouchEfiVariables = true;
      limine = {
        enable = true;
        enableEditor = false;
        maxGenerations = 4;
      };
    };

  };

  # zram（priority 100）是主力；这里 8 GiB 磁盘 swap（priority 10）只在
  # zram 写满后应急使用（低优先级，内核优先分配高优先级 swap）。swapfile
  # 由 NixOS 的 mkswap-*.service 首次启动时用 `btrfs filesystem mkswapfile`
  # 创建（preallocated + NOCOW），不需要安装阶段手动创建。
  swapDevices = [
    {
      device = "/swap/swapfile";
      size = 8192;
      priority = 10;
    }
  ];

  # @cache/@tmp/@swap（及启用虚拟化时的 @libvirt/images）关闭 CoW：btrfs 的
  # nodatacow 挂载参数不能按子卷设置（全文件系统共享、仅首个挂载生效），
  # 必须在空目录上 chattr +C（新文件继承 NOCOW，同时关闭校验和与压缩）。
  # 这些挂载点标记 neededForBoot，让 initrd 先挂好子卷，激活脚本
  # （systemd 启动前）才作用在子卷本身；脚本幂等。@swap 里后续创建的
  # swapfile 由 mkswapfile 自身设为 NOCOW，目录 +C 只是补充保险。
  fileSystems = lib.mkMerge [
    {
      "/var/cache".neededForBoot = true;
      "/var/tmp".neededForBoot = true;
      "/swap".neededForBoot = true;
    }
    (lib.mkIf hasVirt {
      "/var/lib/libvirt".neededForBoot = true;
    })
  ];

  system.activationScripts.btrfsNoCow = {
    deps = [ "specialfs" ];
    text = ''
      ${lib.getExe' pkgs.e2fsprogs "chattr"} +C /var/cache /var/tmp /swap 2>/dev/null || true
    ''
    + lib.optionalString hasVirt ''
      ${lib.getExe' pkgs.coreutils "install"} -d -m 0711 /var/lib/libvirt/images
      ${lib.getExe' pkgs.e2fsprogs "chattr"} +C /var/lib/libvirt/images 2>/dev/null || true
    '';
  };

  # 目标盘是 btrfs；每月校验数据完整性。
  services.btrfs.autoScrub.enable = true;
}
