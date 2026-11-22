{ config, pkgs, lib, ... }:
let
  zshDir = "${config.xdg.configHome}/zsh";
in
{
  # 原样迁移 Arch 的 ~/.config/zsh/.zshrc/.zshenv。
  # 插件、starship.toml、fzf 脚本用 Nix store 里的文件做符号链接，
  # 自定义配置本身仍由 builtins.readFile 部署，行为与 Arch 上一致。
  programs.zsh = {
    enable = true;
    dotDir = zshDir;

    # 以下功能全部由原 .zshrc 自己处理，避免重复加载
    enableCompletion = false;
    autosuggestion.enable = false;
    syntaxHighlighting.enable = false;
    fastSyntaxHighlighting.enable = false;

    # 与 .zshrc 里的历史设置保持一致；HM 仍会额外打开 HIST_FCNTL_LOCK
    history = {
      size = 50000;
      save = 50000;
      path = "${config.xdg.stateHome}/zsh/history";
      append = true;
      ignoreDups = false;
      ignoreAllDups = true;
      ignoreSpace = true;
      findNoDups = true;
      share = true;
      saveNoDups = false;
      extended = false;
      expireDuplicatesFirst = false;
    };

    initContent = builtins.readFile ./files/zsh/.zshrc;

    # .zshenv 对所有 zsh 生效；API key 仍只从私有文件读取
    envExtra = ''
      ${builtins.readFile ./files/zsh/.zshenv}

      if [[ -r "$HOME/.config/secrets/anthropic.key" ]]; then
        export ANTHROPIC_AUTH_TOKEN="$(<"$HOME/.config/secrets/anthropic.key")"
      fi
    '';
  };

  xdg.enable = true;

  xdg.configFile = {
    # .zshrc 里通过 $ZDOTDIR/starship.toml 引用
    "zsh/starship.toml".source = ./files/starship.toml;

    # 原 .zshrc 的 _zplugin 期望的插件目录。
    # fast-syntax-highlighting 会 source 同目录的 fast-highlight 等文件，
    # 所以必须链接整个目录，不能只链接 .plugin.zsh。
    "zsh/plugins/zsh-autosuggestions".source =
      "${pkgs.zsh-autosuggestions}/share/zsh-autosuggestions";

    "zsh/plugins/fast-syntax-highlighting".source =
      "${pkgs.zsh-fast-syntax-highlighting}/share/zsh/plugins/fast-syntax-highlighting";
  };

  # .zshrc 按 Arch 的路径查找 fzf 脚本
  home.file = {
    ".fzf/shell/key-bindings.zsh".source = "${pkgs.fzf}/share/fzf/key-bindings.zsh";
    ".fzf/shell/completion.zsh".source = "${pkgs.fzf}/share/fzf/completion.zsh";
  };
}
