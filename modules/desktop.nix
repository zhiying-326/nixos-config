{
  pkgs,
  lib,
  config,
  ...
}:
let
  u = config.users.users.wzy;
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
  # DMS GTK/Qt 主题：登录后自动执行设置页里的 Apply 流程
  # ---------------------------------------------------------------------------
  # DMS 默认把“生成主题”和“应用到 GTK/Qt”分开，避免覆盖用户配置；
  # 这里只在登录时对当前主题跑一次同样的 gtk.sh/qt.sh/qtengine 流程。
  # 改主题/壁纸后如果还想立即应用，可以手动 restart 这个服务。
  systemd.user.services.dms-apply-theme = {
    description = "Apply current DMS GTK/Qt colors after login";
    wantedBy = [ "graphical-session.target" ];
    after = [
      "dms.service"
      "graphical-session.target"
    ];
    partOf = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Environment = [
        "PATH=${
          lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.findutils
            pkgs.gnused
            pkgs.gnugrep
            pkgs.glib
          ]
        }:/run/current-system/sw/bin:/etc/profiles/per-user/${u.name}/bin"
      ];
      ExecStart = pkgs.writeShellScript "dms-apply-theme" ''
        set -u
        dms=${config.programs.dux-shell.package}/bin/dms
        shell_dir=""
        mode=""
        for _ in $(${pkgs.coreutils}/bin/seq 1 40); do
          shell_dir=$(
            ${pkgs.findutils}/bin/find "/run/user/$(${pkgs.coreutils}/bin/id -u)/dms-shell" \
              -mindepth 1 -maxdepth 1 -type d 2>/dev/null | ${pkgs.coreutils}/bin/head -n1
          )
          mode=$("$dms" ipc call theme getMode 2>/dev/null || true)
          if [ -n "$shell_dir" ] && [ -n "$mode" ]; then
            break
          fi
          ${pkgs.coreutils}/bin/sleep 0.5
        done
        if [ -z "$shell_dir" ]; then
          exit 0
        fi

        is_light=false
        [ "$mode" = "light" ] && is_light=true

        if ${pkgs.bash}/bin/bash "$shell_dir/scripts/gtk.sh" "$HOME/.config" apply "$is_light"; then
          ${pkgs.bash}/bin/bash "$shell_dir/scripts/gtk.sh" "$HOME/.config" patch "$is_light"
          patch_rc=$?
          if [ "$patch_rc" -eq 0 ] || [ "$patch_rc" -eq 3 ]; then
            if [ "$is_light" = true ]; then
              theme="adw-gtk3"
              reset="Adwaita"
            else
              theme="adw-gtk3-dark"
              reset="adw-gtk3"
            fi
            cur=$(${pkgs.glib}/bin/gsettings get org.gnome.desktop.interface gtk-theme | ${pkgs.coreutils}/bin/tr -d "'")
            if [ "$cur" != "$theme" ]; then
              ${pkgs.glib}/bin/gsettings set org.gnome.desktop.interface gtk-theme "$theme"
            elif [ "$patch_rc" -eq 0 ]; then
              ${pkgs.glib}/bin/gsettings set org.gnome.desktop.interface gtk-theme "$reset"
              ${pkgs.glib}/bin/gsettings set org.gnome.desktop.interface gtk-theme "$theme"
            fi
          fi
        fi

        # qt5ct/qt6ct 未安装时 qt.sh 会返回 1；DMS 本身也容忍，真正生效的是 qtengine。
        ${pkgs.bash}/bin/bash "$shell_dir/scripts/qt.sh" "$HOME/.config" || true
        "$dms" matugen qtengine --config-dir "$HOME/.config" || true
      '';
    };
  };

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
  services.gnome.gnome-keyring.enable = true;
  security.pam.services.dms-greeter.enableGnomeKeyring = true;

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
            rime-ice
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
