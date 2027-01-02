{ ... }:
{
  # 可选能力：libvirt / virt-manager / KVM。由 settings.nix 的
  # installer.virtualisation 通过 mkIf 控制，不属于 desktop/headless 默认组合。
  imports = [ ../modules/virtualisation.nix ];
}
