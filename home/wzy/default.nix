{ pkgs, lib, ... }:
{
  imports = [
    ./packages.nix
    ./kitty.nix
    ./niri.nix
    ./nvim.nix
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

  # Claude Code 的 API key 不放进 Nix store；只保证目录存在且私有。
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

  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "text/html" = "chromium.desktop";
      "x-scheme-handler/http" = "chromium.desktop";
      "x-scheme-handler/https" = "chromium.desktop";
      "inode/directory" = "org.gnome.Nautilus.desktop";
      "image/png" = "org.gnome.Loupe.desktop";
      "image/jpeg" = "org.gnome.Loupe.desktop";
      "image/webp" = "org.gnome.Loupe.desktop";
      "video/mp4" = "mpv.desktop";
      "video/x-matroska" = "mpv.desktop";
      "text/plain" = "nvim.desktop";
    };
  };
}
