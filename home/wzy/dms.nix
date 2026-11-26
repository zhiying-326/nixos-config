{ pkgs, lib, ... }:
let
  seed = import ./lib/seed.nix { inherit pkgs; };
in
{
  # DMS 的设置/会话是运行时文件，Nix 不在之后覆盖它们。
  # 首次激活时从 Arch 迁移的配置作为种子；已有内容（包括 GUI 改动）保持不动。
  home.activation.seedDmsState = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    lib.concatStringsSep "\n" [
      (seed {
        source = ./files/dms/settings.json;
        target = ".config/dms/settings.json";
      })
      (seed {
        source = ./files/dms/session.json;
        target = ".local/state/dms/session.json";
      })
      (seed {
        source = ./files/dms/clsettings.json;
        target = ".config/dms/clsettings.json";
      })
    ]
  );
}
