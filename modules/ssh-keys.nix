{ ... }:
{
  # 远程运维：仅密钥登录。wujie14 与安装器生成的 host 共用；
  # 换机器/换密钥时只改这里。
  services.openssh = {
    enable = true;
    # 不在所有接口暴露 22；运维入口走 EasyTier mesh（见下方防火墙规则）。
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # 禁止 root 直接 SSH 登录：日常用 wzy + sudo，运维入口只有一个。
      PermitRootLogin = "no";
    };
  };

  # 仅在 mesh 接口放行 SSH。非 mesh 主机（installer.mesh=false）没有
  # easytier0，规则不生效；需要局域网直连时自行补对应接口，例如：
  #   networking.firewall.interfaces.wlan0.allowedTCPPorts = [ 22 ];
  networking.firewall.interfaces.easytier0.allowedTCPPorts = [ 22 ];

  users.users.wzy.openssh.authorizedKeys.keys = [
    # Arch 宿主机（EasyTier mesh 运维入口）
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMIiqLkPtt2OtFUwN61/VzHiB36Pk+olIhaE67kyLYga zhiying326@outlook.com"
  ];
}
