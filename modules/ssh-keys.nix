{ config, ... }:
let
  # 每台主机的 wzy 用户 key（wujie = 安装后的 NixOS 本机；t14 = 开发机
  # CachyOS，用于从开发机经 EasyTier mesh 10.0.0.2 登录 wujie 运维）。
  keys = {
    wujie = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINRaBwLBjhfRVybfQJm3jcbbgcMBSko6X6cxQYUDrsKE wzy@wujie14";
    t14 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID4zyjLt2m2per2eX8NGWzb3HPwGRTKKt1cJMdnQAOeg wzy@t14";
  };

  # 互为 peer：每台主机接受其余主机的 key，自己不在自己的列表里。
  peers = {
    wujie = [ "t14" ];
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
  # easytier0，规则不生效。
  networking.firewall.interfaces.easytier0.allowedTCPPorts = [ 22 ];

  # 临时：同时允许局域网 192.168.0.0/16 直连 SSH。不用接口名（enp2s0/wlp3s0
  # 这类名字会随硬件/启动变化），改用来源网段匹配；现有防火墙 backend 是
  # iptables，所以走 extraCommands 往 nixos-fw 链里插 accept（mesh 上开发机
  # 10.0.0.2 有 IP 冲突，先用局域网运维；冲突解决/重新组网后可删）。
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -p tcp --dport 22 -s 192.168.0.0/16 -j nixos-fw-accept
  '';

  users.users.wzy.openssh.authorizedKeys.keys = trusted;
}
