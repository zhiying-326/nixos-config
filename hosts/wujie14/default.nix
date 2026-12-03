{ lib, config, ... }:
let
  cfg = config.installer;
in
{
  # hosts/wujie14：真机配置。安装时由 loom 从 hosts/template 复制
  # default/hardware/disk 三个文件生成，之后转入 repo 工作流独立演进
  # （重装会被模板重置，NH_FLAKE 覆盖需重新应用，见下方注释）。
  # flake 自动把带 settings.nix + hardware-report.json 的 hosts/<name>
  # 暴露为 nixosConfigurations.<name>。
  imports = [
    ./hardware.nix
    ./disk.nix
    ./settings.nix
    ../../profiles/desktop.nix
    ../../modules/ssh-keys.nix
  ];

  options.installer = {
    disk = lib.mkOption {
      type = lib.types.str;
      description = "目标整盘（/dev/disk/by-id/... 或 by-path/...），安装会清空整盘。";
    };

    encrypt = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "是否用 LUKS 加密根分区。";
    };

    mesh = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "是否导入 profiles/mesh.nix（mihomo + EasyTier，需要 age key）。";
    };

    meshIpv4 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "EasyTier 虚拟网静态 IPv4（CIDR）。mesh=true 时必填。";
    };

    luksKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        仅安装阶段使用的 LUKS 密码文件路径（live 环境 /run tmpfs，0600）。
        disko 会把 luks.settings 原样合并进 boot.initrd.luks.devices，
        因此最终系统的 settings.nix 绝不能保留该选项，否则 initrd 启动时
        会引用一个不存在的密码文件路径。安装器在把配置复制到 /mnt/etc/nixos
        前会重新生成不含它的版本。
      '';
    };
  };

  config = lib.mkMerge [
    {
      # 首次安装时使用的 NixOS 版本，升级后不要改。
      # 2026-12 全盘重装，状态全新，随安装版本升到 27.05。
      system.stateVersion = "27.05";

      # hosts/wujie14/ 的 flake attr 就是 hostname；nh os switch 默认按本机
      # hostname 选 attr，两者一致。本目录就是安装器生成的配置（与实机磁盘
      # 布局一致），已转入 repo 工作流：NH_FLAKE 直接指向 ~/nixos-config，
      # 改动后直接 nh os switch，不再先 rsync 到 /etc/nixos。安装器模板
      # （hosts/template）仍钉 /etc/nixos：新装机生成目录尚未 git add，
      # git flake 看不见（INSTALLER_EXPORT_HOME=0 时 repo 也不存在）。
      # /etc/nixos 保留最后一次同步的副本，作已知良好备份。
      home-manager.users.wzy.home.sessionVariables.NH_FLAKE =
        lib.mkForce "${config.users.users.wzy.home}/nixos-config#${config.networking.hostName}";

      assertions = [
        {
          assertion = lib.hasPrefix "/dev/disk/by-" cfg.disk;
          message = "installer.disk 必须使用 /dev/disk/by-id/ 或 by-path/ 稳定路径，不要写死 nvmeXnY/sdX。";
        }
        {
          assertion = !cfg.mesh || cfg.meshIpv4 != null;
          message = "installer.mesh = true 时必须设置 installer.meshIpv4。";
        }
        {
          assertion =
            cfg.meshIpv4 == null
            || builtins.match "([0-9]{1,3}\\.){3}[0-9]{1,3}/([0-9]|[12][0-9]|3[0-2])" cfg.meshIpv4 != null;
          message = "installer.meshIpv4 必须是 CIDR 格式，例如 10.126.126.2/24。";
        }
      ];

      # 目标盘是 btrfs；每月校验数据完整性。
      services.btrfs.autoScrub.enable = true;
    }
    # mesh IPv4 单一事实来源：由 installer.meshIpv4 推导，settings.nix
    # 不再双写 services.easytier。模块级 mkIf：mesh=false 时整块丢弃，
    # 不引用未导入的 easytier 选项。
    (lib.mkIf cfg.mesh {
      services.easytier.instances.main.settings.ipv4 = cfg.meshIpv4;
    })
  ];
}
