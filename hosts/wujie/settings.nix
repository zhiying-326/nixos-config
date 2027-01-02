# 由 NixOS 交互式安装器生成（2027-01-02T07:57:02+00:00）。不含密码与 age key 内容。
# 重新安装会覆盖；日常修改请直接编辑本文件后 nixos-rebuild。
{ ... }:
{
  imports = [ ../../profiles/mesh.nix ];

  networking.hostName = "wujie";

  installer = {
    disk = "/dev/disk/by-id/nvme-YMTC_PC300-1TB-B_YMA21T0KA234420789";
    encrypt = true;
    profile = "desktop";
    mesh = true;
    meshIpv4 = "10.0.0.2/24";
  };
}
