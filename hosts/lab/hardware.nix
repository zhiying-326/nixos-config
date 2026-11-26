{ ... }:
{
  # libvirt virtio 设备（UEFI + virtio-blk 根盘 + virtio-net）
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_blk"
    "virtio_scsi"
    "virtio_net"
    "sr_mod"
  ];
  boot.kernelModules = [ "virtio_gpu" ];

  # virtio-vga-gl / virgl：guest 桌面 3D
  hardware.graphics.enable = true;
  services.spice-vdagentd.enable = true;
}
