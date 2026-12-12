{ config, ... }:
let
  # 每台主机的 wzy 用户 key。三台主机平等，没有专门的管理员/break-glass 主机。
  keys = {
    wujie14 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINRaBwLBjhfRVybfQJm3jcbbgcMBSko6X6cxQYUDrsKE wzy@wujie14";
    samsung = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOACT2gwuze0lkMKbzEixrFpDM1AJmGBY47cohgKUjiw wzy@samsung";
    t14 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICnA1Mgei/jKNQv5Irc+qfm6JD0pWfVqxs2VUM8cl/49 wzy@t14";
  };

  # 互为 peer：每台主机接受其余所有主机的 key，自己不在自己的列表里。
  peers = {
    wujie14 = [
      "samsung"
      "t14"
    ];
    samsung = [
      "wujie14"
      "t14"
    ];
    t14 = [
      "wujie14"
      "samsung"
    ];
  };

  host = config.networking.hostName;
  trusted = map (name: keys.${name}) (peers.${host} or [ ]);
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
