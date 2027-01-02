{
  pkgs,
  lib,
  config,
  ...
}:
lib.mkIf config.installer.mesh {
  services.mihomo = {
    enable = true;

    # 含订阅 token，由 agenix 解密到 /run/agenix/mihomo-config；
    # systemd 以 root 身份通过 LoadCredential 读给服务，明文不进 Nix store。
    configFile = config.age.secrets.mihomo-config.path;

    # 配置里 tun.enable: true；该选项给服务 CAP_NET_ADMIN 等必需能力
    tunMode = true;

    # 面板改回运行时下载（yaml 里 external-ui-url 走 ghfast 加速），
    # 面板内置“更新”按钮可手动拉最新版，不再受 nixpkgs 打包滞后限制。
  };

  environment.systemPackages = [ pkgs.mihomo ];

  # NixOS 的 tunMode 只给 CAP_NET_ADMIN；auto-detect-interface 绑定物理网卡
  #（SO_BINDTODEVICE）还需要 CAP_NET_RAW，否则所有出站连接都会失败。
  systemd.services.mihomo = {
    # age key 缺失时 agenix activation 解密会失败（不会静默跳过）；
    # ConditionPathExists 只保证 key 缺失现场下服务本身不进入 failed。
    # 正常安装器会强制校验并复制 mesh key，丢失后先恢复 key 再 switch。
    unitConfig.ConditionPathExists = config.age.secrets.mihomo-config.path;
    serviceConfig = {
      AmbientCapabilities = [ "CAP_NET_RAW" ];
      CapabilityBoundingSet = [ "CAP_NET_RAW" ];
      # 首启/手动联网前 geodata 下载失败会 exit 1；联网后自动重试，
      # 而不是停在 failed。10s 间隔不会触发 systemd 默认 start limit。
      Restart = "on-failure";
      RestartSec = "10s";
    };
    # 重新加密 secrets/mihomo-config.yaml.age 后自动重启
    restartTriggers = [ config.age.secrets.mihomo-config.file ];
  };

  # TUN 的回包从 mihomo 接口注入内核，必须放行；否则 curl 会一直停在 SYN-SENT
  # （checkReversePath=loose 已移至 modules/system.nix，easytier 也依赖）
  networking.firewall.trustedInterfaces = [ "mihomo" ];
}
