{
  lib,
  config,
  ...
}:
lib.mkIf config.installer.mesh {
  # EasyTier：去中心化 mesh 组网（国内公共中继，无需账号）。
  # 网络名/密码在 agenix secret `secrets/easytier-network.env.age`：
  #   ET_NETWORK_NAME=...
  #   ET_NETWORK_SECRET=...
  # 新机器加入：恢复 age key（modules/secrets.nix）即可自动解密；
  # 静态 IP 按 hosts 里的约定。
  services.easytier = {
    enable = true;
    instances.main = {
      environmentFiles = [ config.age.secrets.easytier-network.path ];
      settings = {
        hostname = config.networking.hostName;
        listeners = [
          "tcp://0.0.0.0:11010"
          "udp://0.0.0.0:11010"
        ];
        # 公共共享节点：仅用于节点发现/打洞辅助，流量优先 P2P 直连，
        # 中继转发也是端到端加密（network_secret）。2027-01-02 实测可用；
        # 原 easytier.weiai.org.cn 已不可达并移除，多节点互备。
        peers = [
          "tcp://225284.xyz:11010"
          "tcp://ros.scpsl.com.cn:11010"
          "tcp://dreamlife.indevs.in:11010"
          "tcp://boi.de5.net:11010"
          "tcp://et.basd1.de:11010"
          # NAS 局域网地址：公共中继不可用/离线时仍可在家里直连组网
          "tcp://192.168.110.86:11010"
        ];
      };
      extraSettings.flags.dev_name = "easytier0";
      # 节点不可达时 EasyTier 每秒重试；INFO 日志会把 journal 刷爆。
      extraArgs = [
        "--console-log-level"
        "warn"
        # RPC 管理口只监听本机，避免 easytier-cli 读出明文 network_secret
        "--rpc-portal"
        "127.0.0.1:15888"
        "--rpc-portal-whitelist"
        "127.0.0.1/32"
      ];
    };
  };

  # age key 缺失时 agenix activation 解密会失败（不会静默跳过）；
  # ConditionPathExists 只保证 key 缺失现场下服务本身不进入 failed。
  # 正常安装器会强制校验并复制 mesh key，丢失后先恢复 key 再 switch。
  systemd.services.easytier-main = {
    unitConfig.ConditionPathExists = config.age.secrets.easytier-network.path;
    # 重新加密 secret 后自动重启
    restartTriggers = [ config.age.secrets.easytier-network.file ];
  };

  # 放行 P2P 监听端口；信任隧道接口（回包从 easytier0 注入）。
  # checkReversePath=loose 已由 modules/system.nix 全局设置。
  networking.firewall = {
    allowedTCPPorts = [ 11010 ];
    allowedUDPPorts = [ 11010 ];
    trustedInterfaces = [ "easytier0" ];
  };
}
