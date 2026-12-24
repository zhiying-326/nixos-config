# 本机配置档（静态导入）。与 settings.nix 的 installer.profile 保持一致。
# 目前只有 t14 这一台真机（samsung/wujie14 已删除，lantel 监控已停用）。
{ ... }:
{
  imports = [
    ../../profiles/desktop.nix
  ];
}
