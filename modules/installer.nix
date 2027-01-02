{ lib, config, ... }:
let
  cfg = config.installer;

  # 与安装器 backend_cmd::ipv4_valid 对齐：四段 0-255、前缀 0-32，且不接受
  # 前导零（避免 010 之类的歧义写法）。
  meshIpv4Valid =
    value:
    builtins.match "((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9][0-9]|[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9][0-9]|[0-9])/(3[0-2]|[12][0-9]|[0-9])" value
    != null;
in
{
  # 安装器契约：所有 Loom 生成的 host 共用，由 flake.nix 的 mkHost 统一导入。
  # 这里只放跨机器必须一致的接口、校验和推导；一机一份的内容
  # （stateVersion、NH_FLAKE、磁盘布局、hardware 调优）仍留在 hosts/<name>/。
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

    profile = lib.mkOption {
      type = lib.types.enum [
        "desktop"
        "headless"
      ];
      default = "desktop";
      description = "配置档：desktop 启用桌面系统模块与 Home Manager 桌面/AI 层；headless 只装 CLI/运维基础。";
    };

    virtualisation = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "是否启用虚拟化（libvirt / virt-manager / KVM）。";
    };

    mesh = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "是否启用 mesh（mihomo + EasyTier，需要 age key）。";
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
      # 契约校验：所有机器同一套规则。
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
          assertion = cfg.meshIpv4 == null || meshIpv4Valid cfg.meshIpv4;
          message = "installer.meshIpv4 必须是合法的 IPv4 CIDR（八位组 0-255，前缀 0-32），例如 10.0.0.2/24。";
        }
      ];
    }
    # mesh IPv4 单一事实来源：由 installer.meshIpv4 推导，settings.nix
    # 不再双写 services.easytier。模块级 mkIf：mesh=false 时整块丢弃，
    # 不引用未导入的 easytier 选项。
    (lib.mkIf cfg.mesh {
      services.easytier.instances.main.settings.ipv4 = cfg.meshIpv4;
    })
  ];
}
