# 由 NixOS 交互式安装器生成（2026-11-29T01:35:14+00:00）。不含密码与 age key 内容。
# 重新安装会覆盖；日常修改请直接编辑本文件后 nixos-rebuild。
{ lib, ... }:
{
  imports = lib.optional true ../../profiles/mesh.nix;

  networking.hostName = "wujie14";

  installer = {
    disk = "/dev/disk/by-id/nvme-nvme.1e4b-44544d434a4c47573130414e31323237-546f706d6f7265204171756172697573-00000001";
    encrypt = true;
    mesh = true;
    meshIpv4 = "10.126.126.1/24";

  };

  services.easytier.instances.main.settings.ipv4 = "10.126.126.1/24";
}
