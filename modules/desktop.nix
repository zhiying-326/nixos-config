{
  pkgs,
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
      hash = "sha256-9SQpnjQneIPzYGjsLNA2uskdFmVsOfZieckUCKoKdCs=";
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

    # 让 gsettings 找到 gsettings-desktop-schemas（Noctalia/GTK 读写主题设置）
    XDG_DATA_DIRS = [
      "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
    ];
  };

  # 让系统 profile 中的 Qt 插件（输入法等）进入 QT_PLUGIN_PATH；
  # 具体平台主题（adwaita-dark）由 Home Manager 的 qt 模块声明。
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

  # ---------------------------------------------------------------------------
  # Niri（系统级会话注册）
  # ---------------------------------------------------------------------------
  programs.niri.enable = true;

  # ---------------------------------------------------------------------------
  # Noctalia v5 桌面 shell（状态栏、启动器、控制中心、通知、锁屏、剪贴板、
  # 截图、壁纸与主题）
  # 包由 Home Manager 的 programs.noctalia 安装并声明配置
  # （home/wzy/noctalia.nix），这里只负责图形登录界面。
  # ---------------------------------------------------------------------------
  # 图形化登录界面：Noctalia Greeter（greetd + 自带 wlroots 会话）。
  services.displayManager.noctalia-greeter = {
    enable = true;
    cursorTheme = {
      package = pkgs.adwaita-icon-theme;
      name = "Adwaita";
    };
    settings = {
      cursor.size = 24;
      keyboard.layout = "us";
    };
    # 允许当前用户免密码把 Noctalia 外观/壁纸/显示器布局同步到登录界面。
    passwordlessSyncUsers = [ u.name ];
  };

  # ---------------------------------------------------------------------------
  # 桌面应用
  # ---------------------------------------------------------------------------
  # LocalSend：模块自动装包并放行防火墙 53317 TCP/UDP（接收文件必需）。
  # LocalSend：模块自动装包并放行防火墙 53317 TCP/UDP（接收文件必需）。
  programs.localsend.enable = true;

  # ---------------------------------------------------------------------------
  # XDG portal
  # ---------------------------------------------------------------------------
  # niri 模块默认配置 FileChooser = gnome（Nautilus，useNautilus 默认开启），
  # Secret = gnome-keyring；这里补上 GTK portal 作为通用后端。
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  # ---------------------------------------------------------------------------
  # 登录密钥环
  # ---------------------------------------------------------------------------
  # 只服务桌面 AI 工具（pi 通过 secret-tool 取 API key）。
  # 图形登录时自动解锁：gnome-keyring 模块会设
  # security.pam.services.login.enableGnomeKeyring = true；greetd 的 PAM 栈
  # （/etc/pam.d/greetd）通过 substack/include `login` 继承它，Noctalia 锁屏
  # 也直接使用 `login` PAM 服务，因此登录和锁屏解锁都能自动解锁 keyring。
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
  # Noctalia 通知提示音使用的 freedesktop 声音主题
  xdg.sounds.enable = true;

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
  # Noctalia 自带状态栏/通知/锁屏/启动器/截图/剪贴板/OSD，不再需要
  # waybar / mako / fuzzel / swaylock / wlogout / grim / slurp。
  # ---------------------------------------------------------------------------
  environment.systemPackages = with pkgs; [
    xwayland-satellite

    # 桌面环境及常用应用会调用的基础工具
    wl-clipboard
    brightnessctl
    playerctl
    libnotify
    xdg-utils

    # GIO/Nautilus 通过 org.gnome.desktop.default-applications.terminal
    # 调用 xdg-terminal-exec 来启动 Terminal=true 应用；提供这个二进制。
    xdg-terminal-exec

    # 桌面工具依赖
    glib
    gsettings-desktop-schemas
    libva-utils
    vulkan-tools
    mesa-demos

    # 需要系统层注册 polkit action 的应用：home profile 在
    # /etc/profiles/per-user，polkitd 不扫；系统 profile 的 share/polkit-1
    # 由 NixOS polkit 模块的 pathsToLink 自动链接，action 因此可用。
    # 注意：polkitd 只在启动时读一次 action，switch 后需
    # `sudo systemctl restart polkit`（或重启）才生效。
    keepassxc # 密码管理器；指纹快速解锁依赖其 polkit action

    # GTK 主题 / 图标
    adw-gtk3
    papirus-icon-theme
  ];
}
