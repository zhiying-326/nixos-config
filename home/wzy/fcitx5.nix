{ ... }:
{
  # fcitx5 的稳定偏好用 home-manager 固化：
  # - Maple Mono NF CN 11 字体
  # - 左 Shift 切换输入法（TriggerKeys=Shift+Shift_L）
  # - 临时切换输入法（AltTriggerKeys）留空，不占用快捷键
  # - Theme/DarkTheme=dms，主题资产由 DMS 动态写入 ~/.local/share/fcitx5/themes/dms
  xdg.configFile = {
    "fcitx5/config".source = ./files/fcitx5/config;
    "fcitx5/profile".source = ./files/fcitx5/profile;
    "fcitx5/conf/classicui.conf".source = ./files/fcitx5/conf/classicui.conf;
  };
}
