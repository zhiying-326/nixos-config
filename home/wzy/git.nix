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
      url."git@github.com:".insteadOf = "https://github.com/";
    };
  };
}
