# 由 NixOS 交互式安装器生成（2026-12-14T12:53:10+00:00）。不含密码与 age key 内容。
# 重新安装会覆盖；日常修改请直接编辑本文件后 nixos-rebuild。
{ ... }:
{
  imports = [ ../../profiles/mesh.nix ];

  networking.hostName = "wujie14";

  installer = {
    disk = "/dev/disk/by-id/nvme-Topmore_Aquarius_DTMCJLGW10AN1227";
    encrypt = true;
    profile = "desktop";
    mesh = true;
    meshIpv4 = "10.126.126.1/24";
  };
}
