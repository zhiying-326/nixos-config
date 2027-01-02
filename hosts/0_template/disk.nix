{
  ...
}:
{
  # 通用 btrfs 子卷 / disko / Limine 布局在 modules/disk-layout.nix；
  # 本文件保留给单机覆盖（例如不同的分区或子卷方案）。
  imports = [ ../../modules/disk-layout.nix ];
}
