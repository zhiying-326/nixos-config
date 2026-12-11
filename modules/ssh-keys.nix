{ config, ... }:
let
  keys = {
    # Arch 宿主机：管理员 / break-glass，所有机器都接受。
    arch = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMIiqLkPtt2OtFUwN61/VzHiB36Pk+olIhaE67kyLYga zhiying326@outlook.com";

    # wujie14 的 wzy key。
    wujie14 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINRaBwLBjhfRVybfQJm3jcbbgcMBSko6X6cxQYUDrsKE wzy@wujie14";

    # 等三星生成自己的用户 key 后再加：
    # samsung = "ssh-ed25519 ... wzy@samsung";
  };

  # 每台机器额外接受哪些 peer 的 key；方向明确，自己不在自己的列表里。
  # Arch 是公共管理员 key，不在这里重复登记。
  peers = {
    # 现在：三星接受 wujie14 进来。
    samsung = [ "wujie14" ];

    # 以后想让三星反连 wujie14，先生成 samsung key 加进 keys，再加：
    # wujie14 = [ "samsung" ];
  };

  host = config.networking.hostName;
  trusted = [ keys.arch ] ++ map (name: keys.${name}) (peers.${host} or [ ]);
in
{
  # 远程运维：仅密钥登录。所有 NixOS host 共用这份模块。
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

  users.users.wzy.openssh.authorizedKeys.keys = trusted;
}
