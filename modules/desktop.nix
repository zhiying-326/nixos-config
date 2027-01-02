{
  pkgs,
  lib,
  config,
  ...
}:
let
  u = config.users.users.wzy;
  desktop = import ../lib/desktop.nix { inherit pkgs; };
in
lib.mkIf (config.installer.profile == "desktop") {
  # ---------------------------------------------------------------------------
  # 桌面会话环境 / Qt
  # ---------------------------------------------------------------------------
  environment = {
    sessionVariables = {
      TERMINAL = "kitty";
      BROWSER = "chromium";
      NIXOS_OZONE_WL = "1";

      # 让 gsettings 找到 gsettings-desktop-schemas（Noctalia/GTK 读写主题设置）
      XDG_DATA_DIRS = [
        "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
      ];
    };

    # -------------------------------------------------------------------------
    # 桌面运行时依赖
    # Noctalia 自带状态栏/通知/锁屏/启动器/截图/剪贴板/OSD，不再需要
    # waybar / mako / fuzzel / swaylock / wlogout / grim / slurp。
    # -------------------------------------------------------------------------
    systemPackages = with pkgs; [
      # Umbriel 内置 Xwayland 懒启动；需要 Xwayland 二进制在 PATH 上。
      xwayland

      # 桌面环境及常用应用会调用的基础工具
      wl-clipboard
      brightnessctl
      playerctl
      libnotify
      xdg-utils

      # GIO/文件管理器通过 org.gnome.desktop.default-applications.terminal
      # 调用 xdg-terminal-exec 来启动 Terminal=true 应用；提供这个二进制。
      xdg-terminal-exec

      # 桌面工具依赖
      glib
      gsettings-desktop-schemas
      libva-utils
      vulkan-tools
      mesa-demos

      # GTK 主题 / 图标
      adw-gtk3
      papirus-icon-theme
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

  # ---------------------------------------------------------------------------
  # Umbriel（Noctalia 官方 Wayland 合成器，系统级会话注册）
  # 模块注册 display-manager 会话、portal 后端，并安装 Umbriel；
  # 用户配置由 Home Manager 的 programs.umbriel 生成（home/wzy/desktop/umbriel.nix）。
  # ---------------------------------------------------------------------------
  programs = {
    umbriel.enable = true;

    # LocalSend：模块自动装包并放行防火墙 53317 TCP/UDP（接收文件必需）。
    localsend.enable = true;

    # AppImage：Winc 官方只发 AppImage/deb/rpm。programs.appimage 提供 appimage-run
    # （解包运行，不依赖 FUSE）；binfmt 让 .AppImage 可直接执行，winc 自更新后
    # exec 新 AppImage 自重启时也走 appimage-run。
    appimage = {
      enable = true;
      binfmt = true;
    };

    dconf.enable = true;
  };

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
  # （home/wzy/desktop/noctalia.nix），这里只负责图形登录界面。
  # ---------------------------------------------------------------------------
  services = {
    # 图形化登录界面：Noctalia Greeter（greetd + 自带 wlroots 会话）。
    displayManager.noctalia-greeter = {
      enable = true;
      cursorTheme = {
        inherit (desktop.cursor) package name;
      };
      settings = {
        inherit (desktop.cursor) size;
        keyboard.layout = "us";
        # 默认会话固定为 Umbriel（选择器里仍可选其他已安装会话）。
        session.default = "Umbriel";
      };
      # 允许当前用户免密码把 Noctalia 外观/壁纸/显示器布局同步到登录界面。
      passwordlessSyncUsers = [ u.name ];
    };

    # -------------------------------------------------------------------------
    # Chromium：profile / 缓存放内存（类似 CachyOS 的 profile-sync-daemon）
    # -------------------------------------------------------------------------
    # psd 通过 fuse-overlayfs 把 ~/.config/chromium 叠在 /run/user 的 tmpfs 上，
    # 定时/退出时 rsync 回磁盘（接管哪些浏览器见 home/wzy/desktop/chromium.nix）。
    psd.enable = true;

    # -------------------------------------------------------------------------
    # 登录密钥环
    # -------------------------------------------------------------------------
    # 只服务桌面 AI 工具（pi 通过 secret-tool 取 API key）。
    # 图形登录时自动解锁：gnome-keyring 模块会设
    # security.pam.services.login.enableGnomeKeyring = true；greetd 的 PAM 栈
    # （/etc/pam.d/greetd）通过 substack/include `login` 继承它，Noctalia 锁屏
    # 也直接使用 `login` PAM 服务，因此登录和锁屏解锁都能自动解锁 keyring。
    # headless 没有图形登录，也不加载 AI 层，故不启用。
    gnome.gnome-keyring.enable = true;

    # -------------------------------------------------------------------------
    # 音频 / 电源 / 外设 / 存储
    # -------------------------------------------------------------------------
    pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
    };
    pulseaudio.enable = false;

    upower.enable = true;

    # 电源管理：TLP（替代 power-profiles-daemon）。NetworkManager 启用时
    # TLP 模块自动带上 tlp-rdw；tlp-pd 提供与 power-profiles-daemon 相同的
    # DBus 接口（org.freedesktop.UPower.PowerProfiles），桌面电源模式切换仍可用。
    # 电池充电区间 50%~70%：支持 charge_control_*_threshold 的机型（如
    # ThinkPad）由 TLP 的 natacpi 插件写入；本机 EC 未暴露时 TLP 自动跳过。
    # BAT0（主电池）/ BAT1（副电池，双电池 ThinkPad）都配置，迁移到其他
    # 支持充电阈值的机器无需改配置。
    tlp = {
      enable = true;
      pd.enable = true;
      settings = {
        START_CHARGE_THRESH_BAT0 = 50;
        STOP_CHARGE_THRESH_BAT0 = 70;
        START_CHARGE_THRESH_BAT1 = 50;
        STOP_CHARGE_THRESH_BAT1 = 70;
      };
    };

    gvfs.enable = true;
    udisks2.enable = true;

    # sched_ext 桌面调度器（lavd 面向交互延迟，内核 ≥6.12，latest 满足）。
    # BPF 调度器异常时内核会自动回退默认 CFS；不想要时改 enable = false。
    # 运行状态：scxctl get / journalctl -u scx_loader。
    scx-loader = {
      enable = true;
      config.default_sched = "scx_lavd";
    };

    # CachyOS 默认的进程优先级守护：ananicy-cpp 使用 cachyos-ananicy-rules，
    # 按进程名调 nice/ionice/sched（编译/后台任务让路、前台应用优先）。
    # 与 sched_ext 同用一般没问题；若以后装 gamemode（两者会抢 nice）或
    # 遇到微卡顿，先把 services.ananicy.enable 关掉排查。
    ananicy.enable = true;
  };

  systemd = {
    services.greetd.environment = desktop.locale;

    # psd 卸载 fuse-overlayfs 调用 fusermount3；NixOS 只有 /run/wrappers/bin 里
    # 那份是 setuid，psd 自带 PATH 会优先命中 store 里非 setuid 的版本（报
    # Operation not permitted）。把 /run/wrappers 放到服务 PATH 最前面。
    user.services = {
      psd.path = lib.mkBefore [ "/run/wrappers" ];
      psd-resync.path = lib.mkBefore [ "/run/wrappers" ];
    };

    # ~/.cache 整目录挂 2 GiB tmpfs（Chromium 缓存 ~450 MB、kitty、mesa 等着色器
    # 缓存都是纯临时数据），重启自动清空；profile 本体由 psd 管理并回写。
    #
    # 注意挂载点必须是 ~/.cache 本身而不是 ~/.cache/chromium：systemd 的 mount
    # unit 会以 root 身份创建缺失的挂载点及父目录，之前挂在 ~/.cache/chromium
    # 时它把 ~/.cache 建成了 root:root，导致 tmpfiles 报 "unsafe path transition"、
    # home-manager 激活在 `ln ~/.cache/.keep` 处失败（XDG 目录全没建）、kitty 在
    # `cache_dir()` 创建 ~/.cache/kitty 时 PermissionError 打不开。挂 ~/.cache
    # 本身 + tmpfs 的 uid=/gid= 选项（wzy 已在 system.nix 固定 uid=1000）就
    # 不会有 root 属主的父目录。
    tmpfiles.rules = [
      "d /home/${u.name}/.cache/chromium 0700 ${u.name} ${u.group} - -"
      # DMS/Dux 曾在运行时写入 /etc/chromium/policies/managed/dms-theme.json
      # （BrowserThemeColor=#251e21 的托管策略，锁死 Chromium 主题并显示
      # “由贵单位管理”）；该文件不归 NixOS /etc 管理，切到 Noctalia 后一直残留。
      # tmpfiles 的 R 规则 = 递归删除（rm -rf）；每次激活/启动幂等清掉，
      # Chromium 重启后回到自带/GTK 主题。
      "R /etc/chromium/policies/managed/dms-theme.json"
    ];
  };

  fileSystems."/home/${u.name}/.cache" = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [
      "size=2G"
      "mode=0755"
      "uid=${toString u.uid}"
      "gid=${toString config.users.groups.users.gid}"
      "noatime"
      "nodev"
      "nosuid"
    ];
  };

  # ---------------------------------------------------------------------------
  # XDG portal
  # ---------------------------------------------------------------------------
  # Umbriel 模块会装上 xdg-desktop-portal-umbriel（截屏/录屏/全局快捷键/
  # Inhibit 等）和 GTK portal；FileChooser 走 Luciole 自带的后端，
  # Secret 走 gnome-keyring，不再依赖 xdg-desktop-portal-gnome / Nautilus。
  xdg = {
    portal = {
      enable = true;
      extraPortals = [ pkgs.luciole ];
      config.umbriel = {
        default = [
          "umbriel"
          "gtk"
        ];
        "org.freedesktop.impl.portal.Access" = "gtk";
        "org.freedesktop.impl.portal.FileChooser" = [
          "luciole"
          "gtk"
        ];
        "org.freedesktop.impl.portal.Notification" = "gtk";
        "org.freedesktop.impl.portal.Secret" = "gnome-keyring";
      };
    };

    # Noctalia 通知提示音使用的 freedesktop 声音主题
    sounds.enable = true;
  };

  # ---------------------------------------------------------------------------
  # 外设 / 权限
  # ---------------------------------------------------------------------------
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  security.rtkit.enable = true;

  # ---------------------------------------------------------------------------
  # 字体
  # ---------------------------------------------------------------------------
  # 生成 /usr/share/fonts 等传统字体路径：nix-ld 跑的预编译二进制 /
  # AppImage 不走 Nix profile，靠 fontDir 才能找到字体。
  fonts = {
    fontDir.enable = true;

    packages = with pkgs; [
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-cjk-serif
      noto-fonts-color-emoji
      maple-mono.NF-CN
      terminus_font
    ];

    fontconfig.defaultFonts = {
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
  };
}
