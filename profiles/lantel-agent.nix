{ lantel, ... }:
{
  # 每台需要主机指标的机器都跑一个 lantel-agent（mesh 内只读接口）。
  imports = [ lantel.nixosModules.agent ];

  services.lantel-agent = {
    enable = true;
    port = 8485;
    interface = "easytier0";
  };
}
