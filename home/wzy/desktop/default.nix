{ pkgs, config, ... }:
let
  desktop = import ../../../lib/desktop.nix { inherit pkgs; };
in
{
  # Home Manager 桌面层入口：由 profiles/desktop.nix 导入；headless 主机不加载。
  imports = [
    ./packages.nix
    ./chromium.nix
    ./btop.nix
    ./kitty.nix
    ./umbriel.nix
    ./mpv.nix
    ./noctalia.nix
    ./udiskie.nix
    ./fcitx5.nix
    ./winc.nix
    ./rbw.nix
  ];

  # Wayland 用户服务（Noctalia、udiskie 等）挂到 Umbriel 的会话 target，
  # 保证合成器 READY 并导出 WAYLAND_DISPLAY 之后才启动；默认的
  # graphical-session.target 在 live switch / 旧会话残留时可能先于合成器 active，
  # 导致 Noctalia 报 "failed to connect to Wayland display"。
  wayland.systemd.target = "umbriel-session.target";

  home.sessionVariables = {
    ELECTRON_OZONE_PLATFORM_HINT = "auto";
    # Qt6 走 qt6ct 平台主题，读取 Noctalia 模板写入的 colors/noctalia.conf。
    QT_QPA_PLATFORMTHEME = desktop.qtPlatformTheme;
  };

  home.pointerCursor = {
    enable = true;
    inherit (desktop.cursor) name package size;
    gtk.enable = true;
  };

  # 启用万象拼音方案（nixpkgs rime-wanxiang；语法模型见 home/wzy/desktop/fcitx5.nix）
  home.file.".local/share/fcitx5/rime/default.custom.yaml".text = ''
    patch:
      __include: wanxiang_suggested_default:/
  '';

  gtk = {
    enable = true;
    theme = {
      name = "adw-gtk3-dark";
      package = pkgs.adw-gtk3;
    };
    iconTheme = {
      name = "Papirus-Dark";
      package = pkgs.papirus-icon-theme;
    };
    # Noctalia 模板写 ~/.config/gtk-{3,4}.0/noctalia.css；这里只声明式 import，
    # 不用内置 gtk 模板的 post_hook（会改写 HM 管理的只读 gtk.css）。
    gtk3 = {
      extraConfig.gtk-application-prefer-dark-theme = true;
      extraCss = ''@import url("noctalia.css");'';
    };
    gtk4 = {
      extraConfig.gtk-application-prefer-dark-theme = true;
      extraCss = ''@import url("noctalia.css");'';
    };
  };

  # 启动器图标与 .desktop 由 neovim 包自带（org.neovim.nvim.desktop），
  # 不再在 HM 里重复声明 nvim.desktop；下面 mimeApps 指向包自带的 id。

  # 强制 HM 覆盖现有的 mimeapps.list（之前由 DMS 在运行时改写为普通文件），
  # 避免激活时因旧的 mimeapps.list.hm-backup 冲突而失败。
  xdg.configFile."mimeapps.list".force = true;

  # Qt6 通过 qt6ct 读取 Noctalia 模板写出的 colors/noctalia.conf；qt6ct.conf
  # 由 Home Manager 的 qt 模块声明式生成（platformTheme 留空，环境变量由
  # Umbriel environment 与本文件 sessionVariables 提供）。
  qt = {
    enable = true;
    qt6ctSettings = {
      Appearance = {
        color_scheme_path = "${config.xdg.configHome}/qt6ct/colors/noctalia.conf";
        custom_palette = true;
        icon_theme = "Papirus-Dark";
        standard_dialogs = "xdgdesktopportal";
        style = "Fusion";
      };
    };
  };

  # 标准 XDG 用户目录；首次激活时自动创建，并导出 XDG_*_DIR 变量。
  xdg.userDirs = {
    enable = true;
    createDirectories = true;
    setSessionVariables = true;
    desktop = "${config.home.homeDirectory}/Desktop";
    documents = "${config.home.homeDirectory}/Documents";
    download = "${config.home.homeDirectory}/Downloads";
    music = "${config.home.homeDirectory}/Music";
    pictures = "${config.home.homeDirectory}/Pictures";
    projects = "${config.home.homeDirectory}/Projects";
    publicShare = "${config.home.homeDirectory}/Public";
    templates = "${config.home.homeDirectory}/Templates";
    videos = "${config.home.homeDirectory}/Videos";
  };

  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "text/html" = "chromium-browser.desktop";
      "x-scheme-handler/http" = "chromium-browser.desktop";
      "x-scheme-handler/https" = "chromium-browser.desktop";
      "inode/directory" = "dev.noctalia.luciole.desktop";
      "image/png" = "org.gnome.Loupe.desktop";
      "image/jpeg" = "org.gnome.Loupe.desktop";
      "image/webp" = "org.gnome.Loupe.desktop";
      "video/mp4" = "mpv.desktop";
      "video/x-matroska" = "mpv.desktop";
      "video/webm" = "mpv.desktop";
      "video/ogg" = "mpv.desktop";
      "video/quicktime" = "mpv.desktop";
      "video/mpeg" = "mpv.desktop";
      "video/x-msvideo" = "mpv.desktop";
      "audio/mpeg" = "io.bassi.Amberol.desktop";
      "audio/wav" = "io.bassi.Amberol.desktop";
      "audio/x-wav" = "io.bassi.Amberol.desktop";
      "audio/x-flac" = "io.bassi.Amberol.desktop";
      "audio/x-m4a" = "io.bassi.Amberol.desktop";
      "audio/ogg" = "io.bassi.Amberol.desktop";
      "audio/x-vorbis+ogg" = "io.bassi.Amberol.desktop";
      "audio/x-opus+ogg" = "io.bassi.Amberol.desktop";
      "audio/x-wavpack" = "io.bassi.Amberol.desktop";
      "audio/x-aac" = "io.bassi.Amberol.desktop";
      # 文本类统一用 Neovim（通过 xdg-terminal-exec 在 kitty 中打开）。
      "text/x-nix" = "org.neovim.nvim.desktop";
      "text/plain" = "org.neovim.nvim.desktop";
      "text/markdown" = "org.neovim.nvim.desktop";
      "text/x-c++src" = "org.neovim.nvim.desktop";
      "text/x-csrc" = "org.neovim.nvim.desktop";
      "text/x-python" = "org.neovim.nvim.desktop";
      "text/x-shellscript" = "org.neovim.nvim.desktop";
      "application/json" = "org.neovim.nvim.desktop";
      "application/x-zerosize" = "org.neovim.nvim.desktop";
      "application/gzip" = "dev.noctalia.luciole.desktop";
      "application/x-7z-compressed" = "dev.noctalia.luciole.desktop";
      "application/x-bzip2" = "dev.noctalia.luciole.desktop";
      "application/x-rar" = "dev.noctalia.luciole.desktop";
      "application/x-tar" = "dev.noctalia.luciole.desktop";
      "application/x-xz" = "dev.noctalia.luciole.desktop";
      "application/zip" = "dev.noctalia.luciole.desktop";
      "text/calendar" = "org.gnome.Calendar.desktop";
      "x-scheme-handler/calendar" = "org.gnome.Calendar.desktop";
      "x-scheme-handler/webcal" = "org.gnome.Calendar.desktop";
      "x-scheme-handler/webcals" = "org.gnome.Calendar.desktop";
      "x-scheme-handler/file" = "dev.noctalia.luciole.desktop";
      "x-scheme-handler/sftp" = "dev.noctalia.luciole.desktop";
      "x-scheme-handler/smb" = "dev.noctalia.luciole.desktop";
      "x-scheme-handler/webdav" = "dev.noctalia.luciole.desktop";
    };
  };
}
