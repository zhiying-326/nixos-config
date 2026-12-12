{ ... }:
{
  # Gatus：声明式状态页，只在 samsung 上运行。检查项直接写在 Nix 里，
  # 不需要网页初始化；状态页通过 mesh 访问 http://10.126.126.2:8080。
  services.gatus = {
    enable = true;
    settings = {
      web = {
        address = "0.0.0.0";
        port = 8080;
      };

      # Gatus 默认按 cwd 找 data/；显式放到 systemd StateDirectory 里，
      # 避免 DynamicUser + ProtectSystem=strict 下写入失败。
      storage = {
        type = "sqlite";
        path = "/var/lib/gatus/data.db";
      };

      # 约定：wujie14=.1 / samsung=.2。加新 mesh 节点时在这里补 endpoint。
      endpoints = [
        {
          name = "wujie14-ping";
          group = "mesh";
          url = "icmp://10.126.126.1";
          interval = "30s";
          conditions = [ "[CONNECTED] == true" ];
        }
        {
          name = "samsung-ping";
          group = "mesh";
          url = "icmp://10.126.126.2";
          interval = "30s";
          conditions = [ "[CONNECTED] == true" ];
        }
        {
          name = "wujie14-ssh";
          group = "services";
          url = "tcp://10.126.126.1:22";
          interval = "30s";
          conditions = [ "[CONNECTED] == true" ];
        }
        {
          name = "samsung-ssh";
          group = "services";
          url = "tcp://10.126.126.2:22";
          interval = "30s";
          conditions = [ "[CONNECTED] == true" ];
        }
        {
          name = "wujie14-easytier";
          group = "services";
          url = "tcp://10.126.126.1:11010";
          interval = "30s";
          conditions = [ "[CONNECTED] == true" ];
        }
        {
          name = "samsung-easytier";
          group = "services";
          url = "tcp://10.126.126.2:11010";
          interval = "30s";
          conditions = [ "[CONNECTED] == true" ];
        }
        {
          name = "wujie14-netdata";
          group = "services";
          url = "http://10.126.126.1:19999/api/v1/info";
          interval = "30s";
          conditions = [
            "[STATUS] == 200"
            "[RESPONSE_TIME] < 2000"
          ];
        }
        {
          name = "samsung-netdata";
          group = "services";
          url = "http://10.126.126.2:19999/api/v1/info";
          interval = "30s";
          conditions = [
            "[STATUS] == 200"
            "[RESPONSE_TIME] < 2000"
          ];
        }
        {
          name = "internet";
          group = "internet";
          url = "https://www.baidu.com";
          interval = "60s";
          conditions = [
            "[STATUS] == 200"
            "[RESPONSE_TIME] < 5000"
          ];
        }
      ];
    };
  };

  networking.firewall.interfaces.easytier0.allowedTCPPorts = [ 8080 ];
}
