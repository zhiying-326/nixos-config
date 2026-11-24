{ pkgs, ... }:
{
  services.mihomo = {
    enable = true;

    # 含订阅 token，仓库必须保持 private；Nix store 内为全局可读。
    configFile = ./mihomo-config.yaml;

    # 配置里 tun.enable: true；该选项给服务 CAP_NET_ADMIN 等必需能力
    tunMode = true;

    # 面板改回运行时下载（yaml 里 external-ui-url 走 ghfast 加速），
    # 面板内置“更新”按钮可手动拉最新版，不再受 nixpkgs 打包滞后限制。
  };

  environment.systemPackages = [ pkgs.mihomo ];

  # NixOS 的 tunMode 只给 CAP_NET_ADMIN；auto-detect-interface 绑定物理网卡
  #（SO_BINDTODEVICE）还需要 CAP_NET_RAW，否则所有出站连接都会失败。
  systemd.services.mihomo.serviceConfig = {
    AmbientCapabilities = [ "CAP_NET_RAW" ];
    CapabilityBoundingSet = [ "CAP_NET_RAW" ];
  };

  # TUN 的回包从 mihomo 接口注入内核，必须放行；否则 curl 会一直停在 SYN-SENT
  # （checkReversePath=loose 已移至 modules/system.nix，easytier 也依赖）
  networking.firewall.trustedInterfaces = [ "mihomo" ];
}
