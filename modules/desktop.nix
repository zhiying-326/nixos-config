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
  # 桌面会话环境 / Qt
  # ---------------------------------------------------------------------------
  environment.sessionVariables = {
    TERMINAL = "kitty";
    BROWSER = "chromium";
    NIXOS_OZONE_WL = "1";

    # Dux Shell 检测该变量后会用 qtengine 应用动态主题
    QT_QPA_PLATFORMTHEME = "qtengine";
    QT_QPA_PLATFORMTHEME_QT6 = "qtengine";

    # 让 gsettings 找到 gsettings-desktop-schemas（DMS 用它读写图标/GTK 设置）
    XDG_DATA_DIRS = [
      "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
    ];
  };

  # 让系统 profile 中的 Qt 插件（qtengine、输入法等）进入 QT_PLUGIN_PATH
  qt.enable = true;

  # ---------------------------------------------------------------------------
  # 图形会话中文（系统/TTY/SSH 仍是 en_US）
  # ---------------------------------------------------------------------------
  # TTY console font 没有 CJK 字形，所以 zh_CN 只给图形会话；桌面 profile
  # 才安装 zh_CN locale 数据，headless 不装。
  i18n.supportedLocales = [
    "C.UTF-8/UTF-8"
    "en_US.UTF-8/UTF-8"
    "zh_CN.UTF-8/UTF-8"
  ];

  systemd.services.greetd.environment = {
    LANG = "zh_CN.UTF-8";
    LC_MESSAGES = "zh_CN.UTF-8";
  };
  systemd.user.services.dms.environment = {
    LANG = "zh_CN.UTF-8";
    LC_MESSAGES = "zh_CN.UTF-8";
  };
  systemd.user.services.dfiles.environment = {
    LANG = "zh_CN.UTF-8";
    LC_MESSAGES = "zh_CN.UTF-8";
  };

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
  # 只服务桌面 AI 工具（claude/pi/Continue 通过 secret-tool 取 API key）。
  # 图形登录时自动解锁：gnome-keyring 模块会设
  # security.pam.services.login.enableGnomeKeyring = true，而 greetd 的四个
  # PAM 栈都是 substack/include `login`，规则直接继承，日志里真实登录也是
  # pam_unix(greetd:session)。
  # 反例（勿踩）：不要挂到 security.pam.services.dms-greeter 上。greetd 的 toml
  # 没设 [general] service，默认用 `greetd` 这个栈，dms-greeter 那段根本不会被
  # 调用（pam_unix(dms-greeter:…) 在 journal 里一次都不出现）。
  # headless 没有图形登录，也不加载 AI 层，故不启用。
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
  # 音频 / 电源 / 外设 / 存储
  # ---------------------------------------------------------------------------
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  services.upower.enable = true;
  services.power-profiles-daemon.enable = true;

  services.gvfs.enable = true;
  services.udisks2.enable = true;

  programs.dconf.enable = true;

  # sched_ext 桌面调度器（lavd 面向交互延迟，内核 ≥6.12，latest 满足）。
  # BPF 调度器异常时内核会自动回退默认 CFS；不想要时改 enable = false。
  # 运行状态：scxctl get / journalctl -u scx_loader。
  services.scx-loader = {
    enable = true;
    config.default_sched = "scx_lavd";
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

    # DMS / 桌面工具依赖
    glib
    gsettings-desktop-schemas
    cups-pk-helper # DMS 系统检查：打印机管理（可选功能）
    qt6.qtbase # qmake6/qtpaths6：供 dms doctor 核实 qtengine (Qt6) 平台插件
    libva-utils
    vulkan-tools
    mesa-demos

    # GTK 主题 / 图标
    adw-gtk3
    papirus-icon-theme
  ];

  # ---------------------------------------------------------------------------
  # polkit actions
  # ---------------------------------------------------------------------------
  # KeePassXC 装在 home 用户 profile（/etc/profiles/per-user），polkitd 不扫
  # 那里，导致 org.keepassxc.KeePassXC.unlockDatabase action 未注册、指纹解锁
  # 授权请求直接失败。这里只把 policy 文件挂进 /etc/polkit-1/actions
  # （恰好在 polkitd 搜索路径里），包本体仍留在 home 层，不重复进系统闭包。
  # 注意：polkitd 只在启动时加载一次 policy，改这里后需
  # `sudo systemctl restart polkit` 才生效（nixos-rebuild 不会自动重启）。
  environment.etc."polkit-1/actions/org.keepassxc.KeePassXC.policy".source =
    "${pkgs.keepassxc}/share/polkit-1/actions/org.keepassxc.KeePassXC.policy";
}
