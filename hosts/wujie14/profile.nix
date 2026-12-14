# 由 NixOS 交互式安装器生成（2026-12-14T12:52:31+00:00）。
# 静态导入配置档；与 settings.nix 的 installer.profile 保持一致。
{ ... }:
{
  imports = [
    ../../profiles/desktop.nix
    ../../profiles/virtualisation.nix
    ../../profiles/lantel-agent.nix
    ../../profiles/lantel.nix
  ];
}
