{ lantel, ... }:
{
  # 每台 mesh 主机都运行一个独立的 lantel-core：各自发现 EasyTier 节点、
  # 轮询 agent、执行检查并保存自己的 SQLite 历史。这样任何一台关机都不会
  # 让整个面板消失；各实例的数据互不复制，页面结果会有少量时间差。
  # 这里只保留全站共用的设备清单、检查项与端口。
  imports = [ lantel.nixosModules.default ];

  services.lantel = {
    enable = true;
    port = 8484;

    devices = [
      {
        id = "wujie14";
        name = "wujie14";
        kind = "laptop";
        role = "主力机 · NixOS";
        meshIp = "10.126.126.1";
        agentUrl = "http://10.126.126.1:8485";
      }
      {
        id = "samsung";
        name = "samsung";
        kind = "server";
        role = "常开节点 · NixOS";
        meshIp = "10.126.126.2";
        agentUrl = "http://10.126.126.2:8485";
      }
      {
        id = "t14";
        name = "t14";
        kind = "laptop";
        role = "笔记本 · NixOS";
        meshIp = "10.126.126.3";
        agentUrl = "http://10.126.126.3:8485";
      }
    ];

    # 原生 TCP/HTTP 检查，替代 Gatus。设备在线/延迟由 EasyTier 提供，
    # 这里只检查需要显式验证的端口、agent 和公网。
    checks = [
      {
        id = "wujie14-ssh";
        name = "SSH";
        group = "services";
        deviceId = "wujie14";
        type = "tcp";
        target = "10.126.126.1:22";
      }
      {
        id = "wujie14-easytier";
        name = "EasyTier";
        group = "services";
        deviceId = "wujie14";
        type = "tcp";
        target = "10.126.126.1:11010";
      }
      {
        id = "wujie14-agent";
        name = "Agent";
        group = "services";
        deviceId = "wujie14";
        type = "http";
        target = "http://10.126.126.1:8485/health";
        expectedStatus = 200;
      }
      {
        id = "t14-ssh";
        name = "SSH";
        group = "services";
        deviceId = "t14";
        type = "tcp";
        target = "10.126.126.3:22";
      }
      {
        id = "t14-easytier";
        name = "EasyTier";
        group = "services";
        deviceId = "t14";
        type = "tcp";
        target = "10.126.126.3:11010";
      }
      {
        id = "t14-agent";
        name = "Agent";
        group = "services";
        deviceId = "t14";
        type = "http";
        target = "http://10.126.126.3:8485/health";
        expectedStatus = 200;
      }
      # 三星暂时关机；恢复开机后取消注释以下三项检查。
      /*
        {
          id = "samsung-ssh";
          name = "SSH";
          group = "services";
          deviceId = "samsung";
          type = "tcp";
          target = "10.126.126.2:22";
        }
        {
          id = "samsung-easytier";
          name = "EasyTier";
          group = "services";
          deviceId = "samsung";
          type = "tcp";
          target = "10.126.126.2:11010";
        }
        {
          id = "samsung-agent";
          name = "Agent";
          group = "services";
          deviceId = "samsung";
          type = "http";
          target = "http://10.126.126.2:8485/health";
          expectedStatus = 200;
        }
      */
      {
        id = "internet";
        name = "公网连通";
        group = "internet";
        type = "http";
        target = "https://www.baidu.com";
        intervalSeconds = 60;
        timeoutMs = 8000;
        expectedStatus = 200;
        maxLatencyMs = 5000;
      }
    ];
  };

  # EasyTier 和本机 agent 先起；collector 失败会重试，顺序只为减少启动噪音。
  systemd.services.lantel.after = [
    "easytier-main.service"
    "lantel-agent.service"
  ];
}
