{ ... }:
{
  # 每台 host 都跑一个 Netdata，提供本机 CPU/内存/磁盘/温度/网络图表。
  # 只通过 EasyTier mesh 暴露 19999；公网/局域网其他接口仍由防火墙挡住。
  services.netdata = {
    enable = true;
    config.web = {
      "bind to" = "0.0.0.0";
      # 访问控制交给防火墙（仅 easytier0 放行），Netdata 自身 ACL 放开。
      "allow connections from" = "*";
      "allow dashboard from" = "*";
    };
  };

  networking.firewall.interfaces.easytier0.allowedTCPPorts = [ 19999 ];
}
