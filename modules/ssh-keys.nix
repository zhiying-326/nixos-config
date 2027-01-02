{ config, ... }:
let
  # 每台主机的 wzy 用户 key（wujie = 安装后的 NixOS 本机；t14 = 开发机
  # CachyOS，用于从开发机经 EasyTier mesh 10.0.0.2 登录 wujie 运维）。
  keys = {
    wujie = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINRaBwLBjhfRVybfQJm3jcbbgcMBSko6X6cxQYUDrsKE wzy@wujie14";
    t14 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID4zyjLt2m2per2eX8NGWzb3HPwGRTKKt1cJMdnQAOeg wzy@t14";
  };

  # 互为 peer：每台主机接受其余主机的 key，自己不在自己的列表里。
  # 新机器必须先在 keys 加自己的公钥，并由已有/新主机在 peers 中互相列出；
  # 未登记的新主机 authorized_keys 为空，mesh 放行 SSH 后也无法登录。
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
  # easytier0，规则不生效。局域网直连 22 已关闭（mesh 恢复正常，开发机
  # t14 使用 10.0.0.3，wujie 使用 10.0.0.2）。
  networking.firewall.interfaces.easytier0.allowedTCPPorts = [ 22 ];

  users.users.wzy.openssh.authorizedKeys.keys = trusted;
}
