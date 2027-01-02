{ ... }:
{
  # mesh 能力由 settings.nix 的 installer.mesh 通过 mkIf 控制；这里统一导入
  # 相关模块，未启用时各模块的 config 被 mkIf 丢弃。
  imports = [
    ../modules/mesh-secrets.nix
    ../modules/mihomo.nix
    ../modules/easytier.nix
  ];
}
