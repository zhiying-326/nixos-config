{ lantel, ... }:
{
  # 可选监控面板：由独立 flake https://github.com/zhiying-326/lantel 提供。
  # 这里只保留站点相关的设备清单、检查项与端口；代码和 NixOS 模块在 lantel 仓库。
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
        agentUrl = "http://127.0.0.1:8485";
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
        target = "http://127.0.0.1:8485/health";
        expectedStatus = 200;
      }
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
