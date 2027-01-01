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
  # Umbriel（Noctalia 官方 Wayland 合成器，系统级会话注册）
  # 模块注册 display-manager 会话、portal 后端，并安装 Umbriel；
  # 用户配置由 Home Manager 的 programs.umbriel 生成（home/wzy/umbriel.nix）。
  # ---------------------------------------------------------------------------
  programs.umbriel.enable = true;

  # Umbriel 及其 portal 的官方二进制缓存；必须保持 flake input 使用自带
  # nixpkgs（不 follows），store 路径才能命中缓存，否则会本地编译。
  nix.settings = {
    extra-substituters = [ "https://noctalia.cachix.org" ];
    extra-trusted-public-keys = [
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];
  };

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
      # 默认会话固定为 Umbriel（选择器里仍可选其他已安装会话）。
      session.default = "Umbriel";
    };
    # 允许当前用户免密码把 Noctalia 外观/壁纸/显示器布局同步到登录界面。
    passwordlessSyncUsers = [ u.name ];
  };

  # ---------------------------------------------------------------------------
  # Chromium：profile / 缓存放内存（类似 CachyOS 的 profile-sync-daemon）
  # ---------------------------------------------------------------------------
  # psd 通过 fuse-overlayfs 把 ~/.config/chromium 叠在 /run/user 的 tmpfs 上，
  # 定时/退出时 rsync 回磁盘（接管哪些浏览器见 home/wzy/chromium.nix）。
  services.psd.enable = true;

  # psd 卸载 fuse-overlayfs 调用 fusermount3；NixOS 只有 /run/wrappers/bin 里
  # 那份是 setuid，psd 自带 PATH 会优先命中 store 里非 setuid 的版本（报
  # Operation not permitted）。把 /run/wrappers 放到服务 PATH 最前面。
  systemd.user.services.psd.path = lib.mkBefore [ "/run/wrappers" ];
  systemd.user.services.psd-resync.path = lib.mkBefore [ "/run/wrappers" ];

  # Chromium 的磁盘缓存（~/.cache/chromium，约 450 MB）是纯临时数据，整目录
  # 挂 1 GiB tmpfs，重启自动清空；profile 本体由 psd 管理并回写。
  # wzy 的 uid 由 NixOS 运行时分配（option 为 null），挂载选项不写死 uid/gid，
  # 由下面的 tmpfiles 规则在挂载后 chown 给 wzy:users。
  fileSystems."/home/${u.name}/.cache/chromium" = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [
      "size=1G"
      "mode=0700"
      "noatime"
      "nodev"
      "nosuid"
    ];
  };
  systemd.tmpfiles.rules = [
    "d /home/${u.name}/.cache/chromium 0700 ${u.name} ${u.group} - -"
  ];

  # DMS/Dux 曾在运行时写入 /etc/chromium/policies/managed/dms-theme.json
  # （BrowserThemeColor=#251e21 的托管策略，锁死 Chromium 主题并显示
  # “由贵单位管理”）；该文件不归 NixOS /etc 管理，切到 Noctalia 后一直残留。
  # 每次 activation 幂等清掉，Chromium 重启后回到自带/GTK 主题。
  system.activationScripts.removeDmsChromiumPolicy = ''
    rm -f /etc/chromium/policies/managed/dms-theme.json
  '';

  # ---------------------------------------------------------------------------
  # 桌面应用
  # ---------------------------------------------------------------------------
  # LocalSend：模块自动装包并放行防火墙 53317 TCP/UDP（接收文件必需）。
  programs.localsend.enable = true;

  # AppImage：Winc 官方只发 AppImage/deb/rpm。programs.appimage 提供 appimage-run
  # （解包运行，不依赖 FUSE）；binfmt 让 .AppImage 可直接执行，winc 自更新后
  # exec 新 AppImage 自重启时也走 appimage-run。
  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  # ---------------------------------------------------------------------------
  # XDG portal
  # ---------------------------------------------------------------------------
  # Umbriel 模块会装上 xdg-desktop-portal-umbriel（截屏/录屏/全局快捷键/
  # Inhibit 等）和 GTK portal；这里保留原来的 gnome FileChooser（Nautilus）
  # 与 gnome-keyring Secret 后端，并显式声明 umbriel 会话的 portal 选择，
  # 避免用户配置覆盖掉包里的 portals.conf。
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gnome ];
    config.umbriel = {
      default = [
        "umbriel"
        "gnome"
        "gtk"
      ];
      "org.freedesktop.impl.portal.Access" = "gtk";
      "org.freedesktop.impl.portal.FileChooser" = "gnome";
      "org.freedesktop.impl.portal.Notification" = "gtk";
      "org.freedesktop.impl.portal.Secret" = "gnome-keyring";
    };
  };

  # xdg-desktop-portal-gnome 的 FileChooser 依赖 Nautilus 的 D-Bus 服务。
  services.dbus.packages = [ pkgs.nautilus ];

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

  # 电源管理：TLP（替代 power-profiles-daemon）。NetworkManager 启用时
  # TLP 模块自动带上 tlp-rdw；tlp-pd 提供与 power-profiles-daemon 相同的
  # DBus 接口（org.freedesktop.UPower.PowerProfiles），桌面电源模式切换仍可用。
  # 电池充电区间 50%~70%：支持 charge_control_*_threshold 的机型（如
  # ThinkPad）由 TLP 的 natacpi 插件写入；本机 EC 未暴露时 TLP 自动跳过。
  # BAT0（主电池）/ BAT1（副电池，双电池 ThinkPad）都配置，迁移到其他
  # 支持充电阈值的机器无需改配置。
  services.tlp = {
    enable = true;
    pd.enable = true;
    settings = {
      START_CHARGE_THRESH_BAT0 = 50;
      STOP_CHARGE_THRESH_BAT0 = 70;
      START_CHARGE_THRESH_BAT1 = 50;
      STOP_CHARGE_THRESH_BAT1 = 70;
    };
  };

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

  # CachyOS 默认的进程优先级守护：ananicy-cpp 使用 cachyos-ananicy-rules，
  # 按进程名调 nice/ionice/sched（编译/后台任务让路、前台应用优先）。
  # 与 sched_ext 同用一般没问题；若以后装 gamemode（两者会抢 nice）或
  # 遇到微卡顿，先把 services.ananicy.enable 关掉排查。
  services.ananicy.enable = true;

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
    # Umbriel 内置 Xwayland 懒启动；需要 Xwayland 二进制在 PATH 上。
    xwayland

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
