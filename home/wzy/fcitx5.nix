{ pkgs, lib, ... }:
{
  # fcitx5 的稳定偏好作为种子：
  # - Maple Mono NF CN 11 字体
  # - 左 Shift 切换输入法（TriggerKeys=Shift+Shift_L）
  # - 临时切换输入法（AltTriggerKeys）留空，不占用快捷键
  # - Theme/DarkTheme=dms，主题资产由 DMS 动态写入 ~/.local/share/fcitx5/themes/dms
  #
  # 种子模式而非只读链接：fcitx5-configtool GUI 会回写 profile/config/classicui，
  # 只读链接下 GUI 改动会丢失。改默认后想重新播种，先删对应本地文件。
  home.activation.seedFcitx5 = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    d="$HOME/.config/fcitx5"
    ${pkgs.coreutils}/bin/mkdir -p "$d/conf"
    for f in config profile conf/classicui.conf; do
      if [ -L "$d/$f" ] || [ ! -s "$d/$f" ]; then
        ${pkgs.coreutils}/bin/rm -f "$d/$f"
        ${pkgs.coreutils}/bin/install -m644 "${./files/fcitx5}/$f" "$d/$f"
      fi
    done
  '';
}
