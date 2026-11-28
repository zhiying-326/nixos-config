{ ... }:
{
  # 远程运维：仅密钥登录。wujie14 与安装器目标机共用；
  # 换机器/换密钥时只改这里。lab 实验机故意不导入（允许密码登录）。
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };

  users.users.wzy.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBHKTtMjve0/rTAZDdbWiwkU14oxZoShcp0K0WOK70O0 wzy-mac"
    # Arch 宿主机（EasyTier mesh 运维入口）
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMIiqLkPtt2OtFUwN61/VzHiB36Pk+olIhaE67kyLYga zhiying326@outlook.com"
  ];

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBHKTtMjve0/rTAZDdbWiwkU14oxZoShcp0K0WOK70O0 wzy-mac"
  ];
}
