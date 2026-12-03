{ lib, pkgs, ... }:
{
  # ---------------------------------------------------------------------------
  # Nix
  # ---------------------------------------------------------------------------
  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = true;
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

    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
  };

  # 只放行必需的 unfree 包
  nixpkgs.config.allowUnfreePackages = [
    "claude-code"
    "claude-code-bin"
    "obsidian"
    "vscode"
    "vscode-deepseek" # continue.nix 里包装过的 vscode
  ];

  # claude-code：nixpkgs 默认从 downloads.claude.ai 下载 claude.zst（无镜像，
  # 中国大陆直连 403，旁路由分流规则也常漏掉 anthropic 域名）。改从 npm
  # 平台包取同一二进制（已逐字节验证与 CDN 版 sha256 一致）：npmmirror
  # 国内直连，npmjs 兜底，安装时不再依赖代理。nixpkgs 更新版本后需同步
  # 更新 hash（版本变了 tgz 就变）：
  #   curl -sL https://registry.npmmirror.com/@anthropic-ai/claude-code-linux-x64/<version> | jq .dist
  #   nix hash convert --hash-algo sha256 --to sri <sha256>
  nixpkgs.overlays = [
    (final: prev: {
      claude-code = prev.claude-code.overrideAttrs (old: {
        src = final.fetchurl {
          urls = [
            "https://registry.npmmirror.com/@anthropic-ai/claude-code-linux-x64/-/claude-code-linux-x64-${old.version}.tgz"
            "https://registry.npmjs.org/@anthropic-ai/claude-code-linux-x64/-/claude-code-linux-x64-${old.version}.tgz"
          ];
          hash = "sha256-HIny8eC+6TdCz/jekYH8B8cCzgZR8Ukrs7l0h9OoSvE=";
        };
        # tgz 解包后 cwd 是 package/，里面就是原生 claude ELF；
        # 其余（autoPatchelfHook、wrapProgram、dontStrip）保持不变。
        dontUnpack = false;
        installPhase = builtins.replaceStrings
          [ "unzstd -q $src -o $out/bin/claude" ]
          [ "install -m 755 claude $out/bin/claude" ]
          old.installPhase;
      });
    })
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
  # 共享模块默认 50%；wujie14 在 hosts/wujie14/default.nix 覆盖为 8 GiB 上限。
  boot.zswap.enable = false;
  boot.kernelParams = [ "zswap.enabled=0" ];

  zramSwap = {
    enable = true;
    memoryPercent = lib.mkDefault 50;
    algorithm = "zstd";
    priority = 100;
  };

  # zram 需要更积极的换出策略
  boot.kernel.sysctl."vm.swappiness" = 100;

  # 只有 zram swap：内存压力打满后由 oomd 按 PSI 及时杀掉失控进程，
  # 避免整机长时间卡死（编译 + 浏览器 + 容器/虚拟机并发的场景）。
  # 必须显式接管 slice，否则 oomd 只监控不动手；用户 slice 超压时
  # 会整组杀掉（含桌面会话），比整机冻死强，留意 journalctl -u systemd-oomd。
  systemd.oomd = {
    enable = true;
    enableUserSlices = true;
  };

  services.fstrim.enable = true;

  # ---------------------------------------------------------------------------
  # 网络 / 蓝牙
  # ---------------------------------------------------------------------------
  networking.networkmanager.enable = true;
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
