{ pkgs, lib, ... }:
let
  seed = import ./lib/seed.nix { inherit pkgs; };
in
{
  # kitty.conf 由 Nix 管理；两个 dank-* 文件由 DMS 动态生成。
  xdg.configFile."kitty/kitty.conf".source = ./files/kitty/kitty.conf;

  # 首次激活时放入主题种子；之后 DMS 可以自由覆盖，重建不会重置。
  home.activation.seedDmsKittyTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    lib.concatStringsSep "\n" [
      (seed {
        source = ./files/kitty/dank-theme.conf;
        target = ".config/kitty/dank-theme.conf";
      })
      (seed {
        source = ./files/kitty/dank-tabs.conf;
        target = ".config/kitty/dank-tabs.conf";
      })
    ]
  );
}
