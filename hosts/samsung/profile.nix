# 由 NixOS 交互式安装器生成（2026-12-12T01:51:58+00:00）。
# 静态导入配置档；与 settings.nix 的 installer.profile 保持一致。
{ ... }:
{
  imports = [
    ../../profiles/headless.nix
    ../../profiles/lantel.nix
    ../../profiles/lantel-agent.nix
  ];
}
