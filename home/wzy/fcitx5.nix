{ pkgs, lib, ... }:
let
  seed = import ./lib/seed.nix { inherit pkgs; };
in
{
  # fcitx5 的稳定偏好作为种子：
  # - Noto Sans CJK SC 11 字体
  # - 左 Shift 切换输入法（TriggerKeys=Shift+Shift_L）
  # - 临时切换输入法（AltTriggerKeys）留空，不占用快捷键
  # - Theme/DarkTheme=default（fcitx5 自带默认主题，不再依赖 DMS 动态资产）
  #
  # 种子模式而非只读链接：fcitx5-configtool GUI 会回写 profile/config/classicui，
  # 只读链接下 GUI 改动会丢失。改默认后想重新播种，先删对应本地文件。
  home.activation.seedFcitx5 = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    lib.concatStringsSep "\n" [
      (seed {
        source = ./files/fcitx5/config;
        target = ".config/fcitx5/config";
      })
      (seed {
        source = ./files/fcitx5/profile;
        target = ".config/fcitx5/profile";
      })
      (seed {
        source = ./files/fcitx5/conf/classicui.conf;
        target = ".config/fcitx5/conf/classicui.conf";
      })
    ]
  );
}
