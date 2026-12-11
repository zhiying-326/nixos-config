# 由 NixOS 交互式安装器生成（2026-12-11T13:27:30+00:00）。不含密码与 age key 内容。
# 重新安装会覆盖；日常修改请直接编辑本文件后 nixos-rebuild。
{ ... }:
{
  imports = [ ../../profiles/mesh.nix ];

  networking.hostName = "samsung";

  installer = {
    disk = "/dev/disk/by-id/ata-MG_BGM3M7_SSD_256GB_MGM7080000000000935";
    encrypt = true;
    profile = "headless";
    mesh = true;
    meshIpv4 = "10.126.126.2/24";
  };
}
