{
  pkgs,
  lib,
  config,
  ...
}:
let
  u = config.users.users.wzy;

  # 万象拼音的语法模型（octagram，官方标注必装）。上游反复覆盖同一个 LTS
  # 发布资产，nixpkgs 因此不打包；这里固定哈希自取，随 rimeDataPkgs 装进
  # 共享数据目录（librime 先找用户目录，再回退共享目录，无需手工放置）。
  # 哈希过期由三层自动化兜底：GitHub Actions 每日预取刷新（update-gram.yml）、
  # install.sh 安装前就地修正、手动跑 scripts/update-wanxiang-gram.sh。
  rime-wanxiang-gram = pkgs.stdenvNoCC.mkDerivation {
    pname = "rime-wanxiang-gram";
    version = "LTS";
    src = pkgs.fetchurl {
      # GitHub 直连优先，失败回退 ghfast.top 镜像。
      # 哈希校验保证内容一致，坏镜像只会被跳过。
      urls = [
        "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram"
        "https://ghfast.top/https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram"
      ];
      hash = "sha256-ne6fkTXkbdlTz9TSM9Vm2DnyRHc4UD1gRyEbIxPvi/Y=";
    };
    dontUnpack = true;
    installPhase = ''
      install -Dm644 $src $out/share/rime-data/wanxiang-lts-zh-hans.gram
    '';
  };
in
{
  # ---------------------------------------------------------------------------
  # Niri（系统级会话注册）
  # ---------------------------------------------------------------------------
  programs.niri.enable = true;

  # ---------------------------------------------------------------------------
  # Dux Shell（DMS）：状态栏、启动器、通知、锁屏、电源菜单、截图等
  # nixpkgs 原生模块，无需额外 flake 输入。
  # ---------------------------------------------------------------------------
  programs.dux-shell = {
    enable = true;
    systemd = {
      enable = true;
      restartIfChanged = true;
    };
  };

  # 图形化登录界面：在 niri 里运行 Dux Greeter
  services.displayManager.dux-greeter = {
    enable = true;
    compositor.name = "niri";
    # 复用用户的 DMS 主题/壁纸设置（首次登录前不存在时会自动跳过）
    configHome = u.home;
  };

  # 自动登录：开机直接进 niri，跳过 greeter。走 dux-greeter 原生模块支持的
  # 标准选项 services.displayManager.autoLogin（内部接 greetd 的
  # initial_session），会话名取 defaultSession（niri 模块已 mkDefault "niri"）。
  # 登录仍走 greetd 的 PAM 栈（substack login），gnome-keyring 照常自动解锁。
  services.displayManager.autoLogin = {
    enable = true;
    user = u.name;
  };

  # ---------------------------------------------------------------------------
  # Dux 应用套件（Arch 上对应的 dux-files / dux-calendar / dux-search / dux-gop）
  # ---------------------------------------------------------------------------
  programs.dux-files = {
    enable = true;
    systemd.enable = true;
    portal.enable = true;
  };

  programs.dux-calendar = {
    enable = true;
    systemd.enable = true;
  };

  programs.dux-search.enable = true;

  # LocalSend：模块自动装包并放行防火墙 53317 TCP/UDP（接收文件必需）。
  programs.localsend.enable = true;

  # Dux Files 的 systemd 用户服务默认 PATH 只含自身依赖，导致双击文件时
  # 找不到 nvim/kitty/code/loupe 等会话应用；补上用户和系统 PATH。
  systemd.user.services.dfiles.environment.PATH = lib.mkForce (
    lib.concatStringsSep ":" [
      "${u.home}/.local/bin"
      "/run/wrappers/bin"
      "/etc/profiles/per-user/${u.name}/bin"
      "/run/current-system/sw/bin"
      (lib.makeBinPath (
        with pkgs;
        [
          quickshell
          bubblewrap
          ffmpegthumbnailer
          poppler-utils
          coreutils
          findutils
          gnugrep
          gnused
          systemd
        ]
      ))
    ]
  );

  # ---------------------------------------------------------------------------
  # XDG portal
  # ---------------------------------------------------------------------------
  # niri 模块已经配置了 niri 的后端列表；这里把文件选择器换成 dux-files。
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
    config.niri."org.freedesktop.impl.portal.FileChooser" = lib.mkForce "dfiles";
  };

  # ---------------------------------------------------------------------------
  # 登录密钥环
  # ---------------------------------------------------------------------------
  # keyring 在图形登录时自动解锁，这里不需要额外配置：
  # services.gnome.gnome-keyring.enable 会自己设
  # security.pam.services.login.enableGnomeKeyring = true（见 nixpkgs
  # nixos/modules/services/desktops/gnome/gnome-keyring.nix），而 greetd 的四个
  # PAM 栈都是 substack/include `login`，规则直接继承，日志里真实登录也是
  # pam_unix(greetd:session)。
  # 反例（勿踩）：不要挂到 security.pam.services.dms-greeter 上。greetd 的 toml
  # 没设 [general] service，默认用 `greetd` 这个栈，dms-greeter 那段根本不会被
  # 调用（pam_unix(dms-greeter:…) 在 journal 里一次都不出现）。
  services.gnome.gnome-keyring.enable = true;

  # ---------------------------------------------------------------------------
  # 输入法
  # ---------------------------------------------------------------------------
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5 = {
      # Wayland 下使用 text-input 协议；不再全局设置 GTK_IM_MODULE/QT_IM_MODULE
      waylandFrontend = true;
      addons = with pkgs; [
        (fcitx5-rime.override {
          rimeDataPkgs = [
            rime-data
            rime-wanxiang
            rime-wanxiang-gram
          ];
        })
        fcitx5-gtk
        qt6Packages.fcitx5-configtool
      ];
    };
  };

  # ---------------------------------------------------------------------------
  # 字体
  # ---------------------------------------------------------------------------
  # 生成 /usr/share/fonts 等传统字体路径：nix-ld 跑的预编译二进制 /
  # AppImage 不走 Nix profile，靠 fontDir 才能找到字体。
  fonts.fontDir.enable = true;

  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-cjk-serif
    noto-fonts-color-emoji
    maple-mono.NF-CN
    terminus_font
  ];

  fonts.fontconfig.defaultFonts = {
    monospace = [
      "Maple Mono NF CN"
      "Noto Sans Mono CJK SC"
    ];
    sansSerif = [
      "Noto Sans"
      "Noto Sans CJK SC"
    ];
    serif = [
      "Noto Serif"
      "Noto Serif CJK SC"
    ];
  };

  # ---------------------------------------------------------------------------
  # 桌面运行时依赖
  # Dux Shell 自带状态栏/通知/锁屏/启动器/截图等，不再需要
  # waybar / mako / fuzzel / swaylock / wlogout / grim / slurp。
  # ---------------------------------------------------------------------------
  environment.systemPackages = with pkgs; [
    dux-gop
    xwayland-satellite

    # Qt 平台主题引擎：DMS 检测到 QT_QPA_PLATFORMTHEME=qtengine 后会生成配置
    qtengine

    # DMS 及常用应用会调用的基础工具
    wl-clipboard
    brightnessctl
    playerctl
    libnotify
    xdg-utils

    # GIO/Nautilus 通过 org.gnome.desktop.default-applications.terminal
    # 调用 xdg-terminal-exec 来启动 Terminal=true 应用；提供这个二进制。
    xdg-terminal-exec

    # GTK 主题 / 图标
    adw-gtk3
    papirus-icon-theme
  ];
}
