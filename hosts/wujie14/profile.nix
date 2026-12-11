# 本机配置档（静态导入）。与 settings.nix 的 installer.profile 保持一致。
{ ... }:
{
  imports = [ ../../profiles/desktop.nix ];
}
