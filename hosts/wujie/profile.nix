# 由 NixOS 交互式安装器生成（2027-01-02T07:56:07+00:00）。
# 静态导入配置档；与 settings.nix 的 installer.profile 保持一致。
{ ... }:
{
  imports = [
    ../../profiles/desktop.nix
    ../../profiles/virtualisation.nix
  ];
}
