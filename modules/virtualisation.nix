{
  config,
  lib,
  pkgs,
  ...
}:
lib.mkIf config.installer.virtualisation {
  # 防火墙后端目前是 iptables（networking.nftables.enable 默认 false）：libvirt
  # 启动默认网络 virbr0 时会自己往 INPUT 链插 accept 规则，VM 的 DHCP/DNS 与
  # 访问宿主都靠这些规则。若将来切到 nftables 后端，libvirt 的规则与 NixOS 防火墙
  # 不在同一张表，需要显式信任桥接口：
  #   networking.firewall.trustedInterfaces = [ "virbr0" ];
  virtualisation.libvirtd = {
    enable = true;
    qemu = {
      package = pkgs.qemu_kvm;
      swtpm.enable = true;
    };
  };

  programs.virt-manager.enable = true;

  # 组权限跟着虚拟化能力走：installer.virtualisation=false 时本模块被 mkIf
  # 丢弃，用户也不会挂着永远不存在的 libvirtd/kvm 组引用。
  users.users.wzy.extraGroups = [
    "libvirtd"
    "kvm"
  ];

  # 宿主机关掉 libvirtd 时（如 VM），配套工具也不装
  environment.systemPackages = lib.mkIf config.virtualisation.libvirtd.enable (
    with pkgs;
    [
      virt-viewer
      spice-vdagent
      swtpm
    ]
  );
}
