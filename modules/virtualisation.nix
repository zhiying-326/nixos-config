{
  config,
  lib,
  pkgs,
  ...
}:
{
  virtualisation.libvirtd = {
    enable = true;
    qemu = {
      package = pkgs.qemu_kvm;
      swtpm.enable = true;
    };
  };

  programs.virt-manager.enable = true;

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
