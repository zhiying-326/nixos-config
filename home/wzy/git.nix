{ ... }:
{
  programs.git = {
    enable = true;

    settings = {
      user.name = "wzy";
      user.email = "zhiying-326@users.noreply.github.com";

      init.defaultBranch = "main";
      core.editor = "nvim";
      core.pager = "less -FRX";
      pull.rebase = true;
      push.autoSetupRemote = true;
      push.followTags = true;

      # 只对自己 GitHub 命名空间的 push 走 SSH；fetch/clone 仍走 HTTPS，
      # 避免 nvim 插件等第三方公开仓库被强制走 SSH（没有 key/agent 时失败）。
      url."git@github.com:zhiying-326/".pushInsteadOf = "https://github.com/zhiying-326/";
    };
  };
}
