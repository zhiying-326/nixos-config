{ pkgs, lib, ... }:
{
  imports = [
    ./packages.nix
    ./kitty.nix
    ./niri.nix
    ./nvim.nix
    ./git.nix
    ./direnv.nix
    ./claude.nix
    ./pi.nix
    ./herdr.nix
    ./easytier-gui.nix
    ./dms.nix
    ./fcitx5.nix
    ./zsh.nix
  ];

  home = {
    username = "wzy";
    homeDirectory = "/home/wzy";
    stateVersion = "26.05";

    sessionVariables = {
      ELECTRON_OZONE_PLATFORM_HINT = "auto";
    };

    pointerCursor = {
      enable = true;
      name = "Adwaita";
      package = pkgs.adwaita-icon-theme;
      size = 24;
      gtk.enable = true;
    };

    # 启用 rime-ice（雾凇拼音）方案
    file.".local/share/fcitx5/rime/default.custom.yaml".text = ''
      patch:
        __include: rime_ice_suggestion:/
    '';
  };

  # 私有杂项密钥目录（AI key 已迁 gnome-keyring，见 claude.nix）。
  home.activation.createSecretsDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.coreutils}/bin/install -d -m 700 "$HOME/.config/secrets"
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
    categories = [ "Utility" "TextEditor" ];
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
      "video/mp4" = "mpv.desktop";
      "video/x-matroska" = "mpv.desktop";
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
