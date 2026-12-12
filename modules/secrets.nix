{ ... }:
{
  # 通用 secret 与基础 age 身份：所有主机都由 mkHost 导入。
  # mesh 专用身份/secret 见 modules/mesh-secrets.nix。

  # 通用 age 私钥不在仓库里。新机器必须先恢复 /var/lib/age/keys.txt（0600，root），
  # 该路径在根子卷上，initrd 阶段 activation 可直接读取，不依赖 /home 挂载。
  # 这把 key 只加密 GitHub token；mesh secrets 使用独立的 mesh-keys.txt。
  # 请把两把 key 都离线备份。
  age.identityPaths = [ "/var/lib/age/keys.txt" ];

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
