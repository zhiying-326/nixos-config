{ pkgs, ... }:
{
  services.mihomo = {
    enable = true;

    # 配置含订阅 token，不能放进 Nix store。
    # 由 scripts/fetch-mihomo-config.sh 从 GitHub 私有仓库拉取后安装到这里。
    configFile = "/etc/mihomo/config.yaml";

    # 配置里 tun.enable: true；该选项给服务 CAP_NET_ADMIN 等必需能力
    tunMode = true;

    # 使用 nixpkgs 的 metacubexd，避免运行时往 /var/lib/mihomo/ui 下载
    webui = pkgs.metacubexd;
  };

  environment.systemPackages = [ pkgs.mihomo ];

  # 配置目录固定为 root 0700；config.yaml 由拉取脚本以 0600 安装
  systemd.tmpfiles.rules = [
    "d /etc/mihomo 0700 root root -"
  ];

  # NixOS 的 tunMode 只给 CAP_NET_ADMIN；auto-detect-interface 绑定物理网卡
  #（SO_BINDTODEVICE）还需要 CAP_NET_RAW，否则所有出站连接都会失败。
  systemd.services.mihomo.serviceConfig = {
    AmbientCapabilities = [ "CAP_NET_RAW" ];
    CapabilityBoundingSet = [ "CAP_NET_RAW" ];
  };

  # 首次安装时配置还没拉取，跳过服务而不是让 nixos-rebuild 整体失败；
  # 运行 scripts/fetch-mihomo-config.sh 后会 restart 启动。
  systemd.services.mihomo.unitConfig.ConditionPathExists = "/etc/mihomo/config.yaml";

  # TUN + policy routing 需要放宽反向路径过滤，否则部分流量会被 nftables 丢弃
  networking.firewall.checkReversePath = "loose";

  # TUN 的回包从 mihomo 接口注入内核，必须放行；否则 curl 会一直停在 SYN-SENT
  networking.firewall.trustedInterfaces = [ "mihomo" ];
}
