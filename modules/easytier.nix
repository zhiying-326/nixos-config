{ config, ... }:
{
  # EasyTier：去中心化 mesh 组网（国内公共中继，无需账号）。
  # 网络名/密码在 /var/lib/easytier/network.env（root 0600，不进 store）：
  #   ET_NETWORK_NAME=...
  #   ET_NETWORK_SECRET=...
  # 新机器加入：装 easytier，用同一对 name/secret（在已入网机器上
  # sudo cat /var/lib/easytier/network.env 可查；也可另存 keyring：
  # secret-tool store --label='EasyTier' provider easytier），静态 IP 按 hosts 里的约定。
  services.easytier = {
    enable = true;
    instances.main = {
      environmentFiles = [ "/var/lib/easytier/network.env" ];
      settings = {
        hostname = config.networking.hostName;
        listeners = [
          "tcp://0.0.0.0:11010"
          "udp://0.0.0.0:11010"
        ];
        # 共享节点：仅用于节点发现/打洞辅助，流量优先 P2P 直连，
        # 中继转发也是端到端加密（network_secret）。
        # 官方 public.easytier.cn 已 NXDOMAIN；et.fpfast.top 也已 NXDOMAIN，
        # weiai 的 UDP 端口一直超时，2026-11 实测只剩 TCP 可用。
        peers = [
          "tcp://easytier.weiai.org.cn:11010"
        ];
      };
      extraSettings.flags.dev_name = "easytier0";
      # 节点不可达时 EasyTier 每秒重试；INFO 日志会把 journal 刷爆。
      extraArgs = [
        "--console-log-level"
        "warn"
      ];
    };
  };

  # 未配密钥的机器（新装/一次性 VM）安静跳过，不报 failed。
  systemd.services.easytier-main.unitConfig.ConditionPathExists = "/var/lib/easytier/network.env";

  # 放行 P2P 监听端口；信任隧道接口（回包从 easytier0 注入）。
  # checkReversePath=loose 已由 modules/system.nix 全局设置。
  networking.firewall = {
    allowedTCPPorts = [ 11010 ];
    allowedUDPPorts = [ 11010 ];
    trustedInterfaces = [ "easytier0" ];
  };
}
