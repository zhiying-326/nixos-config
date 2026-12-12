# 本机配置档（静态导入）。与 settings.nix 的 installer.profile 保持一致。
# wujie14 同时是 libvirt 宿主机，额外导入可选虚拟化能力。
{ ... }:
{
  imports = [
    ../../profiles/desktop.nix
    ../../profiles/virtualisation.nix
    ../../profiles/lantel-agent.nix
    ../../profiles/lantel.nix
  ];
}
