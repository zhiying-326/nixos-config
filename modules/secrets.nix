{ ... }:
{
  # age 私钥不在仓库里。新机器必须先恢复 /var/lib/age/keys.txt（0600，root），
  # 该路径在根子卷上，initrd 阶段 activation 可直接读取，不依赖 /home 挂载。
  # 请把这个文件离线备份。
  age.identityPaths = [ "/var/lib/age/keys.txt" ];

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

  # GitHub token（nix.conf 的 access-tokens 行）：避免 nix flake update 等
  # 操作被 GitHub API 匿名限流（403 后静默用缓存，lock 不更新）。
  # 经 nix.extraOptions 的 !include 引入（见 modules/system.nix），
  # token 不进 store/git。owner 必须是 wzy：nix flake update 以普通用户
  # 跑，root-only 0400 会读不到，!include 静默跳过等于白配。
  age.secrets.github-token = {
    file = ../secrets/github-token.age;
    path = "/etc/nix/access-tokens.conf";
    owner = "wzy";
    mode = "0400";
  };
}
