# 本机配置档（静态导入）。与 settings.nix 的 installer.profile 保持一致。
# 三台主机平等：t14 与 wujie14/samsung 一样接入 mesh 监控（面板 + agent）。
{ ... }:
{
  imports = [
    ../../profiles/desktop.nix
    ../../profiles/lantel-agent.nix
    ../../profiles/lantel.nix
  ];
}
