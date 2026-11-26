{ ... }:
{
  # age 私钥不在仓库里。新机器必须先恢复 ~/.config/age/keys.txt（0600），
  # 否则 activation 无法解密 agenix 密钥；请把这个文件离线备份。
  age.identityPaths = [ "/home/wzy/.config/age/keys.txt" ];

  # mihomo 配置含订阅 token；systemd 以 root 身份通过 LoadCredential 读取，
  # mihomo 的 DynamicUser 不需要直接访问该文件。
  age.secrets.mihomo-config = {
    file = ../secrets/mihomo-config.yaml.age;
    mode = "0400";
  };

  # EasyTier 网络名/密码；systemd 以 root 读取 EnvironmentFile。
  age.secrets.easytier-network = {
    file = ../secrets/easytier-network.env.age;
    mode = "0400";
  };
}
