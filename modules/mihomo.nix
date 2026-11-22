{ pkgs, ... }:
{
  services.mihomo = {
    enable = true;

    # 含订阅 token，仓库必须保持 private；Nix store 内为全局可读。
    configFile = ./mihomo-config.yaml;

    # 配置里 tun.enable: true；该选项给服务 CAP_NET_ADMIN 等必需能力
    tunMode = true;

    # 使用 nixpkgs 的 metacubexd，避免运行时往 /var/lib/mihomo/ui 下载
    webui = pkgs.metacubexd;
  };

  environment.systemPackages = [ pkgs.mihomo ];

  # NixOS 的 tunMode 只给 CAP_NET_ADMIN；auto-detect-interface 绑定物理网卡
  #（SO_BINDTODEVICE）还需要 CAP_NET_RAW，否则所有出站连接都会失败。
  systemd.services.mihomo.serviceConfig = {
    AmbientCapabilities = [ "CAP_NET_RAW" ];
    CapabilityBoundingSet = [ "CAP_NET_RAW" ];
  };

  # TUN + policy routing 需要放宽反向路径过滤，否则部分流量会被 nftables 丢弃
  networking.firewall.checkReversePath = "loose";

  # TUN 的回包从 mihomo 接口注入内核，必须放行；否则 curl 会一直停在 SYN-SENT
  networking.firewall.trustedInterfaces = [ "mihomo" ];
}
