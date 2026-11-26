{ pkgs, lib, ... }:
let
  seed = import ./lib/seed.nix { inherit pkgs; };
in
{
  xdg.configFile."niri/config.kdl".source = ./files/niri/config.kdl;

  # DMS 的按键页会把按键写入 ~/.config/niri/dms/binds.kdl。
  # 首次激活时放入种子（来自 Arch 上的 DMS 配置）；之后由 DMS 管理，重建不覆盖。
  home.activation.seedDmsBinds = lib.hm.dag.entryAfter [ "writeBoundary" ] (seed {
    source = ./files/niri/dms-binds.kdl;
    target = ".config/niri/dms/binds.kdl";
  });
}
