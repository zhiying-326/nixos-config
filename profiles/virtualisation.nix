{ ... }:
{
  # 可选能力 profile：libvirt / virt-manager / KVM。不属于 desktop/headless
  # 的默认组合，由需要跑虚拟机的主机在自己的 profile.nix 里显式导入：
  #   imports = [ ../../profiles/desktop.nix ../../profiles/virtualisation.nix ];
  # 这样 headless 以及普通 desktop 安装都不会白白启用 libvirtd。
  imports = [ ../modules/virtualisation.nix ];
}
