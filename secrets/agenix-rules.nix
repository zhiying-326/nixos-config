let
  # 通用身份 /var/lib/age/keys.txt：所有主机都有，只负责 GitHub token。
  user = "age1cx737n6lz4z2xwsqmj3wrecgzg6dyac8r8jffm2y0kqen3fr54vqp70set";

  # mesh 专用身份 /var/lib/age/mesh-keys.txt：只安装在 mesh 主机。
  # 公钥由 `age-keygen -y` 生成；私钥离线备份，不提交。
  mesh = "age12p2v8sjxs07wdxtedtvfwk5d0t66d5mkj7rt64m72h7c99zk0cnqyax634";
in
{
  "mihomo-config.yaml.age" = {
    publicKeys = [ mesh ];
    armor = true;
  };
  "easytier-network.env.age" = {
    publicKeys = [ mesh ];
    armor = true;
  };
  "github-token.age" = {
    publicKeys = [ user ];
    armor = true;
  };
}
