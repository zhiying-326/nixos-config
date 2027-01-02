{
  ...
}:
{
  # 通用硬件调优（CachyOS 内核按 CPU 特性选档、firmware、KVM 模块）在
  # modules/hardware.nix；host 只提供安装器生成的 facter 报告路径。
  imports = [ ../../modules/hardware.nix ];
  hardware.facter.reportPath = ./hardware-report.json;
}
