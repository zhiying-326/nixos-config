{ pkgs, lib, ... }:
{
  # DMS 的设置/会话是运行时文件，Nix 不在之后覆盖它们。
  # 首次激活时从 Arch 迁移的配置作为种子；已有内容（包括 GUI 改动）保持不动。
  home.activation.seedDmsState = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    cfg="$HOME/.config/dms/settings.json"
    sess="$HOME/.local/state/dms/session.json"
    ${pkgs.coreutils}/bin/mkdir -p "$HOME/.config/dms" "$HOME/.local/state/dms"

    if [ -L "$cfg" ] || [ ! -s "$cfg" ]; then
      ${pkgs.coreutils}/bin/rm -f "$cfg"
      ${pkgs.coreutils}/bin/install -m644 ${./files/dms/settings.json} "$cfg"
    fi

    if [ -L "$sess" ] || [ ! -s "$sess" ]; then
      ${pkgs.coreutils}/bin/rm -f "$sess"
      ${pkgs.coreutils}/bin/install -m644 ${./files/dms/session.json} "$sess"
    fi

    cl="$HOME/.config/dms/clsettings.json"
    if [ -L "$cl" ] || [ ! -s "$cl" ]; then
      ${pkgs.coreutils}/bin/rm -f "$cl"
      ${pkgs.coreutils}/bin/install -m644 ${./files/dms/clsettings.json} "$cl"
    fi
  '';
}
