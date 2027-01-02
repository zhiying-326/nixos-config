{ pkgs }:
let
  locale = {
    LANG = "zh_CN.UTF-8";
    LC_MESSAGES = "zh_CN.UTF-8";
  };
  qtPlatformTheme = "qt6ct";
in
{
  # 图形会话共享值：系统模块（modules/desktop.nix）与 Home Manager 桌面模块
  # 共用一份，避免 locale / Qt 平台主题 / 光标配置分散后漂移。
  inherit locale qtPlatformTheme;
  graphicalEnv = locale // {
    QT_QPA_PLATFORMTHEME = qtPlatformTheme;
  };
  cursor = {
    name = "Adwaita";
    size = 24;
    package = pkgs.adwaita-icon-theme;
  };
}
