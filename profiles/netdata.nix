{ ... }:
{
  # 可选监控：本机 Netdata 资源图表（CPU/内存/磁盘/温度/网络）。
  # 只在需要被监控的主机上显式导入；服务仅通过 easytier0 暴露 19999。
  imports = [ ../modules/netdata.nix ];
}
