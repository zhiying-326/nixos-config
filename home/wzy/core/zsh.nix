{
  config,
  lib,
  pkgs,
  ...
}:
let
  zshDir = "${config.xdg.configHome}/zsh";

  # 构建期生成各工具的 zsh init 脚本：替代每次开 shell 时
  # `eval "$(xxx init zsh)"` 的命令替换 + 进程启动（实测省 ~30ms）。
  # 输出是纯静态 zsh 代码，随对应包版本在 nix flake update 后自动更新。
  zoxideInit = pkgs.runCommand "zoxide-init.zsh" { } ''
    ${lib.getExe config.programs.zoxide.package} init zsh > $out
  '';
  starshipInit = pkgs.runCommand "starship-init.zsh" { } ''
    ${lib.getExe config.programs.starship.package} init zsh > $out
  '';
  direnvInit = pkgs.runCommand "direnv-init.zsh" { } ''
    ${lib.getExe config.programs.direnv.package} hook zsh > $out
  '';
in
{
  # 历史文件父目录兜底（新机器首次登录时 zsh 不会自建）
  home.file.".local/state/zsh/.keep".text = "";

  programs.zsh = {
    enable = true;
    dotDir = zshDir;
    enableCompletion = true;

    # 默认的 `compinit` 每次启动都会跑 compaudit 扫描所有 fpath 目录；
    # `-C` 跳过安全检查与 dump 过期检查（实测省 ~20ms）。
    # 代价：新装命令的补全不会自动进 dump，缺补全时删
    # `~/.config/zsh/.zcompdump` 后重开 shell 即可重建。
    completionInit = "autoload -U compinit && compinit -C";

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
      # vim/vi 由 programs.neovim 的 viAlias/vimAlias 提供，不再写 shell 别名
      cat = "bat --paging=never";
      ls = "eza --icons=auto";
      ll = "eza -lh --icons=auto --git";
      la = "eza -lah --icons=auto --git";
      tree = "eza --tree --icons=auto";
      df = "df -h";
      "-" = "cd -";
    };

    initContent = ''
      ${builtins.readFile ../files/zsh/.zshrc}

      # fzf 的键位脚本需要真正的 tty；避免 `zsh -ic` 报 "can't change option: zle"
      if [[ -o interactive && -t 1 ]]; then
        source ${config.programs.fzf.package}/share/fzf/key-bindings.zsh
        source ${config.programs.fzf.package}/share/fzf/completion.zsh
      fi

      # 缓存版 init 脚本（对应模块的 enableZshIntegration 已关闭）
      source ${zoxideInit}
      if [[ "$TERM" != "dumb" && "$TERM" != "linux" ]]; then
        source ${starshipInit}
      fi
      source ${direnvInit}

      # Hindsight（NAS 记忆服务）MCP token：从 gnome-keyring 取，供 OpenCode 的
      # mcp 配置通过 {env:HINDSIGHT_API_KEY} 引用（录入见 pi.nix / secret-tool）。
      if [[ -z "$HINDSIGHT_API_KEY" ]]; then
        HINDSIGHT_API_KEY="$(secret-tool lookup provider hindsight 2>/dev/null)"
        [[ -n "$HINDSIGHT_API_KEY" ]] && export HINDSIGHT_API_KEY
      fi
    '';
    envExtra = builtins.readFile ../files/zsh/.zshenv;
  };

  programs.starship = {
    enable = true;
    # 由 initContent source 构建期生成的 starshipInit
    enableZshIntegration = false;
    # 符号配置直接用 HM 模块的 nerd-font-symbols preset；
    # 覆盖项写 settings（按需合并到 preset 之上）。
    presets = [ "nerd-font-symbols" ];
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
    # 由 initContent source 构建期生成的 zoxideInit
    enableZshIntegration = false;
  };

  programs.bat.enable = true;

  # 安装 eza；别名在 shellAliases 里显式定义，避免 HM 别名不带参数
  programs.eza.enable = true;

  programs.yazi = {
    enable = true;
    enableZshIntegration = true;
  };
}
