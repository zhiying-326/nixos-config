{ lib, pkgs, ... }:
{
  # ---------------------------------------------------------------------------
  # Nix
  # ---------------------------------------------------------------------------
  nix = {
    # GitHub token 走 store 外的文件（agenix 解密到 /etc/nix/access-tokens.conf，
    # 见 modules/secrets.nix），避免 access-tokens 明文进 store。
    # ! 前缀：文件不存在时静默跳过（如重装后尚未恢复 age 私钥）。
    extraOptions = "!include /etc/nix/access-tokens.conf";

    # 纯 flakes 环境：关掉 nix-channel（~/.nix-channels 与 nix-channel.service），
    # 避免误 `nix-channel --update` 拉回一份旧 nixpkgs。`nix shell nixpkgs#...`
    # 与 nixPath 已由 flake.nix 指向锁定的 nixpkgs，不依赖 channel。
    channel.enable = false;

    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [
        "root"
        "@wheel"
      ];

      # /nix 剩余空间低于 min-free 时，构建前自动 GC 到 max-free，
      # 避免构建中途磁盘写满失败（weekly gc 之外的兜底）。
      min-free = 5 * 1024 * 1024 * 1024;
      max-free = 10 * 1024 * 1024 * 1024;

      # 镜像挂掉时快速 fallback 到 cache.nixos.org，不死等
      connect-timeout = 5;
      stalled-download-timeout = 30;
      download-attempts = 3;

      # 国内二进制缓存镜像（与 Arch 的 pacman 镜像一致，USTC 优先）。
      # 镜像同步 cache.nixos.org，签名公钥相同；官方源保留作兜底。
      substituters = lib.mkForce [
        "https://mirrors.ustc.edu.cn/nix-channels/store"
        "https://mirror.nju.edu.cn/nix-channels/store"
        "https://cache.nixos.org"
      ];
    };

  };

  # generation 清理交给 nh clean（weekly）：--keep 5 保底，避免长期不
  # rebuild 时纯按时间 GC（nix.gc --delete-older-than）把回滚 generation
  # 删光。store 兜底仍由上面 min-free/max-free 负责。
  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      extraArgs = "--keep-since 14d --keep 5";
    };
  };

  # store 去重改为定时批量：auto-optimise-store 每次写 store 都做硬链接，
  # 拖慢构建；定时 optimise 效果相同且不影响构建路径。
  nix.optimise.automatic = true;

  # 只放行必需的 unfree 包
  nixpkgs.config.allowUnfreePackages = [
    "claude-code"
    "obsidian"
    "vscode"
    "vscode-deepseek" # continue.nix 里包装过的 vscode
  ];

  # 国内下载 Node / Rust 工具链使用的镜像（与 Arch 上保持一致）
  environment.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
    TERMINAL = "kitty";
    BROWSER = "chromium";
    NIXOS_OZONE_WL = "1";

    # Dux Shell 检测该变量后会用 qtengine 应用动态主题
    QT_QPA_PLATFORMTHEME = "qtengine";
    QT_QPA_PLATFORMTHEME_QT6 = "qtengine";

    # Claude Code 的密钥存 gnome-keyring，经 apiKeyHelper 动态读取（见 home/wzy/claude.nix）

    # 让 gsettings 找到 gsettings-desktop-schemas（DMS 用它读写图标/GTK 设置）
    XDG_DATA_DIRS = [
      "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
    ];
  };

  # 让系统 profile 中的 Qt 插件（qtengine、输入法等）进入 QT_PLUGIN_PATH
  qt.enable = true;

  # ---------------------------------------------------------------------------
  # 本地化
  # ---------------------------------------------------------------------------
  time.timeZone = "Asia/Shanghai";
  time.hardwareClockInLocalTime = false;

  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings.LC_MESSAGES = "zh_CN.UTF-8";

  console.useXkbConfig = true;
  services.xserver.xkb.layout = "us";

  # ---------------------------------------------------------------------------
  # 内存 / 磁盘维护
  # ---------------------------------------------------------------------------
  # 仅使用 zram 作为 swap：不配置磁盘 swap/swapfile，也显式关闭 zswap。
  # 共享模块默认 50%；wujie14 在 hosts/wujie14/hardware.nix 覆盖为 8 GiB 上限。
  boot.zswap.enable = false;
  boot.kernelParams = [ "zswap.enabled=0" ];

  # /tmp 进内存（默认上限 RAM 的 50%）：编译/解压等临时文件不落盘。
  # 超大构建报 ENOSPC 时调 boot.tmp.tmpfsSize 或临时改回 false。
  boot.tmp.useTmpfs = true;

  zramSwap = {
    enable = true;
    memoryPercent = lib.mkDefault 50;
    algorithm = "zstd";
    priority = 100;
  };

  # zram 需要更积极的换出策略；page-cluster=0 关掉 swap 预读
  # （zram 随机读几乎零成本，预读只会白白增加换入延迟）。
  boot.kernel.sysctl = {
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
  };

  # 只有 zram swap：内存压力打满后由 oomd 按 PSI 及时杀掉失控进程，
  # 避免整机长时间卡死（编译 + 浏览器 + 容器/虚拟机并发的场景）。
  # 必须显式接管 slice，否则 oomd 只监控不动手；用户 slice 超压时
  # 会整组杀掉（含桌面会话），比整机冻死强，留意 journalctl -u systemd-oomd。
  systemd.oomd = {
    enable = true;
    enableUserSlices = true;
  };

  # sched_ext 桌面调度器（lavd 面向交互延迟，内核 ≥6.12，latest 满足）。
  # BPF 调度器异常时内核会自动回退默认 CFS；不想要时改 enable = false。
  # 运行状态：scxctl get / journalctl -u scx_loader。
  services.scx-loader = {
    enable = true;
    config.default_sched = "scx_lavd";
  };

  services.fstrim.enable = true;

  # /var/log 是独立 btrfs 子卷；限制 journal 体积，防止异常服务刷爆日志盘
  # （easytier 节点不可达时曾每秒重试刷日志）。
  services.journald.settings.Journal.SystemMaxUse = "500M";

  # ---------------------------------------------------------------------------
  # 网络 / 蓝牙
  # ---------------------------------------------------------------------------
  networking.networkmanager.enable = true;
  # facter 会给探测到的网卡设 interfaces.<name>.useDHCP = mkDefault true，
  # 从而拉起 dhcpcd 与 NetworkManager 抢管理权：睡眠唤醒后 dhcpcd 拿不到
  # 租约会退化成 169.254 IPv4LL 并加默认路由，mihomo TUN auto-detect-interface
  # 跟着把全部流量绑到死网卡上（WiFi/有线一起断）。显式关掉，NM 独占 DHCP。
  networking.dhcpcd.enable = false;
  networking.firewall.enable = true;
  # TUN/mesh 类服务（mihomo、easytier）的回包从虚拟接口注入，
  # 需放宽反向路径过滤，否则部分流量被 nftables 丢弃。
  networking.firewall.checkReversePath = "loose";

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # ---------------------------------------------------------------------------
  # 音频 / 电源 / 外设
  # ---------------------------------------------------------------------------
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;

  services.upower.enable = true;
  services.power-profiles-daemon.enable = true;
  services.fwupd.enable = true;

  services.gvfs.enable = true;
  services.udisks2.enable = true;

  # ---------------------------------------------------------------------------
  # 用户
  # ---------------------------------------------------------------------------
  programs.zsh.enable = true;
  users.defaultUserShell = pkgs.zsh;

  programs.nix-ld.enable = true;
  programs.dconf.enable = true;

  users.users.wzy = {
    isNormalUser = true;
    description = "wzy";
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "render"
      "input"
      "libvirtd"
      "kvm"
    ];
  };

  security.sudo.wheelNeedsPassword = true;
}
