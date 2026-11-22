{ config, lib, pkgs, inputs, ... }:
{
  # ---------------------------------------------------------------------------
  # Nix
  # ---------------------------------------------------------------------------
  nix = {
    settings = {
      experimental-features = [ "nix-command" "flakes" ];
      auto-optimise-store = true;
      trusted-users = [ "root" "wzy" ];
    };

    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };

    optimise.automatic = true;
  };

  # Claude Code 是 unfree 包，只放行它
  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [ "claude-code" "claude-code-bin" ];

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

    FNM_NODE_DIST_MIRROR = "https://cdn.npmmirror.com/binaries/node";
    RUSTUP_DIST_SERVER = "https://rsproxy.cn";
    RUSTUP_UPDATE_ROOT = "https://rsproxy.cn/rustup";

    # Claude Code 的非敏感配置；ANTHROPIC_AUTH_TOKEN 由 zsh 从本地密钥文件读取
    ANTHROPIC_BASE_URL = "https://api.deepseek.com/anthropic";
    ANTHROPIC_MODEL = "deepseek-flash[1m]";
    ANTHROPIC_DEFAULT_OPUS_MODEL = "deepseek-flash[1m]";
    ANTHROPIC_DEFAULT_SONNET_MODEL = "deepseek-flash[1m]";
    ANTHROPIC_DEFAULT_HAIKU_MODEL = "deepseek-flash";
    CLAUDE_CODE_SUBAGENT_MODEL = "deepseek-flash";
    CLAUDE_CODE_EFFORT_LEVEL = "max";
    CLAUDE_CODE_AUTO_COMPACT_WINDOW = "786432";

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
  zramSwap = {
    enable = true;
    memoryPercent = 50;
    priority = 100;
  };

  # zram 需要更积极的换出策略
  boot.kernel.sysctl."vm.swappiness" = 100;

  services.fstrim.enable = true;

  # ---------------------------------------------------------------------------
  # 网络 / 蓝牙
  # ---------------------------------------------------------------------------
  networking.networkmanager.enable = true;
  networking.firewall.enable = true;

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
