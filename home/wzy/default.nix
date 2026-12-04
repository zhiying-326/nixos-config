{ pkgs, config, ... }:
{
  imports = [
    ./packages.nix
    ./kitty.nix
    ./niri.nix
    ./nvim.nix
    ./mpv.nix
    ./git.nix
    ./direnv.nix
    ./claude.nix
    ./pi.nix
    ./continue.nix
    ./herdr.nix
    ./dms.nix
    ./udiskie.nix
    ./fcitx5.nix
    ./zsh.nix
  ];

  home = {
    username = "wzy";
    homeDirectory = "/home/wzy";
    stateVersion = "27.05";

    sessionVariables = {
      ELECTRON_OZONE_PLATFORM_HINT = "auto";
      # nh os switch 的默认 flake：不设则 nh 回退到 /etc/nixos
      # （安装器留下的 root 属主副本，libgit2 报 not owned by current user）。
      # installer 生成的 hosts/<hostname> 会覆盖为
      # /etc/nixos#<hostname>（flake attr 与 hostname 同名）。
      NH_FLAKE = "${config.home.homeDirectory}/nixos-config";
    };

    pointerCursor = {
      enable = true;
      name = "Adwaita";
      package = pkgs.adwaita-icon-theme;
      size = 24;
      gtk.enable = true;
    };

    # 启用万象拼音方案（nixpkgs rime-wanxiang；语法模型见 modules/desktop.nix）
    file.".local/share/fcitx5/rime/default.custom.yaml".text = ''
      patch:
        __include: wanxiang_suggested_default:/
    '';
  };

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
    gtk3.extraConfig.gtk-application-prefer-dark-theme = true;
    gtk4.extraConfig.gtk-application-prefer-dark-theme = true;
  };

  # 覆盖 nvim.desktop：明确声明 text/x-nix。Terminal=true 由会话/Dux Files
  # 的终端设置（$TERMINAL）决定，不在这里写死 kitty。
  xdg.desktopEntries.nvim = {
    name = "Neovim";
    genericName = "文本编辑器";
    comment = "可扩展的跨平台文本编辑器";
    exec = "nvim %F";
    terminal = true;
    icon = "nvim";
    categories = [
      "Utility"
      "TextEditor"
    ];
    mimeType = [
      "text/plain"
      "text/markdown"
      "text/x-nix"
      "text/x-python"
      "text/x-shellscript"
      "text/x-c"
      "text/x-csrc"
      "text/x-c++src"
      "text/x-c++hdr"
      "text/x-chdr"
      "text/x-java"
      "text/x-makefile"
      "text/x-tcl"
      "text/x-tex"
      "application/x-shellscript"
    ];
  };

  # DMS/dfiles 运行时会把 mimeapps.list 改写成普通文件；强制 HM 覆盖，
  # 避免激活时因旧的 mimeapps.list.hm-backup 冲突而失败。
  xdg.configFile."mimeapps.list".force = true;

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
      "text/html" = "chromium.desktop";
      "x-scheme-handler/http" = "chromium.desktop";
      "x-scheme-handler/https" = "chromium.desktop";
      "inode/directory" = "dev.duxlabs.files.desktop";
      "image/png" = "org.gnome.Loupe.desktop";
      "image/jpeg" = "org.gnome.Loupe.desktop";
      "image/webp" = "org.gnome.Loupe.desktop";
      "video/mp4" = "org.gnome.Showtime.desktop";
      "video/x-matroska" = "org.gnome.Showtime.desktop";
      "video/webm" = "org.gnome.Showtime.desktop";
      "video/ogg" = "org.gnome.Showtime.desktop";
      "video/quicktime" = "org.gnome.Showtime.desktop";
      "video/mpeg" = "org.gnome.Showtime.desktop";
      "video/x-msvideo" = "org.gnome.Showtime.desktop";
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
      # .nix 用 Neovim；其余文本沿用 DMS 的 notepad 默认。
      "text/x-nix" = "nvim.desktop";
      "text/plain" = "dev.duxlabs.shell.notepad.desktop";
      "text/markdown" = "dev.duxlabs.shell.notepad.desktop";
      "text/x-c++src" = "dev.duxlabs.shell.notepad.desktop";
      "text/x-csrc" = "dev.duxlabs.shell.notepad.desktop";
      "text/x-python" = "dev.duxlabs.shell.notepad.desktop";
      "text/x-shellscript" = "dev.duxlabs.shell.notepad.desktop";
      "application/json" = "dev.duxlabs.shell.notepad.desktop";
      "application/x-zerosize" = "dev.duxlabs.shell.notepad.desktop";
      "application/gzip" = "dev.duxlabs.files.desktop";
      "application/x-7z-compressed" = "dev.duxlabs.files.desktop";
      "application/x-bzip2" = "dev.duxlabs.files.desktop";
      "application/x-rar" = "dev.duxlabs.files.desktop";
      "application/x-tar" = "dev.duxlabs.files.desktop";
      "application/x-xz" = "dev.duxlabs.files.desktop";
      "application/zip" = "dev.duxlabs.files.desktop";
      "text/calendar" = "dev.duxlabs.calendar.desktop";
      "x-scheme-handler/calendar" = "dev.duxlabs.calendar.desktop";
      "x-scheme-handler/webcal" = "dev.duxlabs.calendar.desktop";
      "x-scheme-handler/webcals" = "dev.duxlabs.calendar.desktop";
      "x-scheme-handler/file" = "dev.duxlabs.files.desktop";
      "x-scheme-handler/sftp" = "dev.duxlabs.files.desktop";
    };
  };
}
