{ pkgs, lib, ... }:
{
  # kitty.conf 由 Nix 管理；两个 dank-* 文件由 DMS 动态生成。
  xdg.configFile."kitty/kitty.conf".source = ./files/kitty/kitty.conf;

  # 首次激活时放入主题种子；之后 DMS 可以自由覆盖，重建不会重置。
  home.activation.seedDmsKittyTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    theme="$HOME/.config/kitty/dank-theme.conf"
    tabs="$HOME/.config/kitty/dank-tabs.conf"
    ${pkgs.coreutils}/bin/mkdir -p "$HOME/.config/kitty"

    if [ -L "$theme" ] || [ ! -e "$theme" ]; then
      ${pkgs.coreutils}/bin/rm -f "$theme"
      ${pkgs.coreutils}/bin/install -m644 ${./files/kitty/dank-theme.conf} "$theme"
    fi

    if [ -L "$tabs" ] || [ ! -e "$tabs" ]; then
      ${pkgs.coreutils}/bin/rm -f "$tabs"
      ${pkgs.coreutils}/bin/install -m644 ${./files/kitty/dank-tabs.conf} "$tabs"
    fi
  '';
}
