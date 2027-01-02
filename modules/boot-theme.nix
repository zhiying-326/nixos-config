{ lib, pkgs, ... }:
{
  # 静默启动：平时只显示 Plymouth 主题；只保留 critical 级内核日志，
  # systemd 失败状态仍由 rd.systemd.show_status=auto 显示。
  boot = {
    consoleLogLevel = lib.mkDefault 3;
    kernelParams = [
      "quiet"
      "rd.udev.log_level=3"
      "rd.systemd.show_status=auto"
    ];

    # 直接用 nixpkgs 的 catppuccin-plymouth（macchiato 变体，内置 two-step
    # 插件）：NixOS logo + 圆形进度，无自定义配色脚本。
    plymouth = {
      enable = lib.mkDefault true;
      theme = "catppuccin-macchiato";
      themePackages = [ pkgs.catppuccin-plymouth ];
    };

    # Limine 的 Catppuccin Macchiato（pink accent）配色直接用模块原生 style
    # 选项，不再外挂自定义 conf；额外菜单仍可通过 extraEntries 添加。
    loader.limine.style = {
      wallpapers = [ ];
      graphicalTerminal = {
        palette = "24273a;ed8796;a6da95;eed49f;8aadf4;f5bde6;8bd5ca;cad3f5";
        brightPalette = "5b6078;ed8796;a6da95;eed49f;8aadf4;f5bde6;8bd5ca;cad3f5";
        background = "24273a";
        foreground = "cad3f5";
        brightBackground = "5b6078";
        brightForeground = "cad3f5";
      };
      interface = {
        brandingColor = "f5bde6";
        helpColor = "f5bde6";
        helpColorBright = "f5bde6";
      };
    };
  };
}
