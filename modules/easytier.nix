{ config, ... }:
{
  # EasyTier：去中心化 mesh 组网（国内公共中继，无需账号）。
  # 网络名/密码在 /var/lib/easytier/network.env（root 0600，不进 store）：
  #   ET_NETWORK_NAME=...
  #   ET_NETWORK_SECRET=...
  # 新机器加入：装 easytier，用同一对 name/secret（可存 keyring：
  # secret-tool lookup provider easytier），静态 IP 按 hosts 里的约定。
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
        # 注：官方 public.easytier.cn 已 NXDOMAIN（2026-11 实测），
        # 改用社区共享节点；失效可随时换，不影响已有直连。
        peers = [
          "tcp://easytier.weiai.org.cn:11010"
          "udp://easytier.weiai.org.cn:11010"
          "tcp://et.fpfast.top:48625"
        ];
      };
      extraSettings.flags.dev_name = "easytier0";
      # GUI（2.6.4）默认找 11011；core 2.7.0 默认 15888，不改的话
      # GUI 找不到实例会试图 pkexec 自拉 core 然后静默退出。
      # 配置文件里的 rpc_portal 实测不生效，用命令行参数强制。
      extraArgs = [ "--rpc-portal" "127.0.0.1:11011" ];
    };
  };

  # 未配密钥的机器（新装/一次性 VM）安静跳过，不报 failed。
  systemd.services.easytier-main.unitConfig.ConditionPathExists =
    "/var/lib/easytier/network.env";

  # 放行 P2P 监听端口；信任隧道接口（回包从 easytier0 注入）。
  # checkReversePath=loose 已由 mihomo 模块全局设置。
  networking.firewall = {
    allowedTCPPorts = [ 11010 ];
    allowedUDPPorts = [ 11010 ];
    trustedInterfaces = [ "easytier0" ];
  };
}
