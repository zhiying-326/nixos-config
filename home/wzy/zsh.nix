{ config, lib, ... }:
let
  zshDir = "${config.xdg.configHome}/zsh";
in
{
  # 历史文件父目录兜底（新机器首次登录时 zsh 不会自建）
  home.file.".local/state/zsh/.keep".text = "";

  programs.zsh = {
    enable = true;
    dotDir = zshDir;
    enableCompletion = true;

    autosuggestion = {
      enable = true;
      highlight = "fg=241";
      strategy = [
        "history"
        "completion"
      ];
    };

    syntaxHighlighting = {
      enable = true;
      styles = {
        comment = "fg=245";
        command = "fg=78,bold";
        alias = "fg=78";
        builtin = "fg=78";
        path = "fg=211";
        "single-quoted-argument" = "fg=187";
        "double-quoted-argument" = "fg=187";
        "unknown-token" = "fg=203,bold";
      };
    };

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

    setOptions = [
      "AUTOCD"
      "NO_BEEP"
      "INTERACTIVE_COMMENTS"
      "NO_FLOW_CONTROL"
      "COMPLETE_IN_WORD"
      "ALWAYS_TO_END"
      "CORRECT"
    ];

    shellAliases = {
      vim = "nvim";
      vi = "nvim";
      cat = "bat --paging=never";
      ls = "eza --icons=auto";
      ll = "eza -lh --icons=auto --git";
      la = "eza -lah --icons=auto --git";
      tree = "eza --tree --icons=auto";
      df = "df -h";
      "-" = "cd -";
    };

    initContent = ''
      ${builtins.readFile ./files/zsh/.zshrc}

      # fzf 的键位脚本需要真正的 tty；避免 `zsh -ic` 报 "can't change option: zle"
      if [[ -o interactive && -t 1 ]]; then
        source ${config.programs.fzf.package}/share/fzf/key-bindings.zsh
        source ${config.programs.fzf.package}/share/fzf/completion.zsh
      fi
    '';
    envExtra = builtins.readFile ./files/zsh/.zshenv;
  };

  # local.zsh 由 Nix 管理，现仅作本机临时覆盖占位（AI 配置见 claude.nix）
  xdg.configFile."zsh/local.zsh".source = ./files/zsh/local.zsh;

  programs.starship = {
    enable = true;
    enableZshIntegration = true;
    settings = lib.importTOML ./files/starship.toml;
  };

  programs.fzf = {
    enable = true;
    # 由 .zshrc 在确认有 tty 后加载键位脚本
    enableZshIntegration = false;
    defaultCommand = "fd --type f --hidden --strip-cwd-prefix";
    defaultOptions = [
      "--height=60%"
      "--layout=reverse"
      "--border=rounded"
    ];

    # Ctrl+T：右侧预览文件内容
    fileWidget.options = [
      "--preview 'bat --color=always --style=numbers --line-range=:200 {}'"
      "--preview-window=right:60%"
    ];

    # Alt+C：右侧预览目录树
    changeDirWidget.command = "fd --type d --hidden --strip-cwd-prefix";
    changeDirWidget.options = [
      "--preview 'eza --tree --level=2 --icons=auto {}'"
      "--preview-window=right:50%"
    ];
  };

  programs.zoxide = {
    enable = true;
    enableZshIntegration = true;
  };

  programs.bat.enable = true;

  # 安装 eza；别名在 shellAliases 里显式定义，避免 HM 别名不带参数
  programs.eza.enable = true;

  programs.yazi = {
    enable = true;
    enableZshIntegration = true;
  };
}
