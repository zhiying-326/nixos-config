{ ... }:
{
  # kitty 配置全部由 Home Manager 的 programs.kitty 生成（不再保留 kitty.conf
  # 文件）。静态 Catppuccin 写在 settings 里作为 Noctalia 模板尚未渲染时的
  # fallback；extraConfig 末尾 include 运行时生成的 themes/noctalia.conf，
  # kitty 中后 include 的同名键会覆盖前面的静态颜色。
  programs.kitty = {
    enable = true;

    font = {
      name = "Maple Mono NF CN";
      size = 12.0;
    };

    settings = {
      window_padding_width = 12;
      background_opacity = 0.80;
      background_blur = 32;
      hide_window_decorations = true;
      remember_window_size = false;
      cursor_shape = "block";
      cursor_blink_interval = 1;
      scrollback_lines = 3000;
      copy_on_select = "yes";
      strip_trailing_spaces = "smart";

      tab_bar_style = "powerline";
      tab_bar_align = "left";

      shell_integration = "enabled";

      # 静态 Catppuccin Macchiato fallback（Noctalia 模板覆盖同名键）
      cursor = "#f5bde6";
      cursor_text_color = "#24273a";
      foreground = "#cad3f5";
      background = "#24273a";
      selection_foreground = "#24273a";
      selection_background = "#f5bde6";
      active_border_color = "#f5bde6";
      inactive_border_color = "#24273a";
      url_color = "#8aadf4";
      color0 = "#494d64";
      color1 = "#ed8796";
      color2 = "#a6da95";
      color3 = "#eed49f";
      color4 = "#8aadf4";
      color5 = "#f5bde6";
      color6 = "#8bd5ca";
      color7 = "#a5adcb";
      color8 = "#5b6078";
      color9 = "#ed8796";
      color10 = "#a6da95";
      color11 = "#eed49f";
      color12 = "#8aadf4";
      color13 = "#f5bde6";
      color14 = "#8bd5ca";
      color15 = "#b8c0e0";
      tab_bar_background = "#1e2030";
      tab_bar_margin_color = "#1e2030";
      active_tab_foreground = "#24273a";
      active_tab_background = "#f5bde6";
      active_tab_font_style = "bold";
      inactive_tab_foreground = "#a5adcb";
      inactive_tab_background = "#1e2030";
      inactive_tab_font_style = "normal";
      tab_activity_symbol = ''" ● "'';
      tab_title_template = "{fmt.fg.red}{bell_symbol}{activity_symbol}{fmt.fg.tab}{title[:30]}{title[30:] and '…'} [{index}]";
      active_tab_title_template = "{fmt.fg.red}{bell_symbol}{activity_symbol}{fmt.fg.tab}{title[:30]}{title[30:] and '…'} [{index}]";
    };

    keybindings = {
      "ctrl+shift+n" = "new_window";
      "ctrl+shift+q" = "close_window";
      "ctrl+shift+t" = "new_tab";
      "ctrl+shift+w" = "close_tab";
      # Ctrl+= 与 Ctrl+Shift+= 都绑定到 +1.0；显式覆盖 kitty 默认的
      # ctrl+shift+equal = +2.0，避免缩小 1 后放大 2 导致字号偏大。
      "ctrl+equal" = "change_font_size all +1.0";
      "ctrl+shift+equal" = "change_font_size all +1.0";
      # 保留 ctrl+plus 以兼容数字键盘/不需要 Shift 的布局。
      "ctrl+plus" = "change_font_size all +1.0";
      "ctrl+minus" = "change_font_size all -1.0";
      "ctrl+0" = "change_font_size all 0";
    };

    # HM kitty 模块默认会写 `shell_integration no-rc`；上面 settings 里已
    # 显式声明 shell_integration enabled，这里把模块的 no-rc 行关掉。
    shellIntegration.mode = null;

    # 只有运行时生成的 palette 片段需要 include（文件不存在时 kitty 只告警）。
    extraConfig = ''
      include themes/noctalia.conf
    '';
  };

  # kitty 进程本身冷启动约 180ms（Python + GL + 字体/字形缓存），比 zsh 还贵；
  # `--single-instance` 让后续启动的 kitty 把新窗口交给已有实例创建（共享
  # GPU 字形缓存），实测新窗口 + zsh 约 60ms。带 `--single-instance` 启动的
  # 首个实例承担 server 角色；若之前所有 kitty 都关了，下一次仍是冷启动。
  # 覆盖系统 kitty.desktop（~/.local/share/applications 优先）：启动器/文件
  # 管理器走这个入口；Umbriel 快捷键在 umbriel.nix 里同步加参数。
  xdg.desktopEntries.kitty = {
    name = "kitty";
    genericName = "Terminal emulator";
    comment = "Fast, feature-rich, GPU based terminal";
    icon = "kitty";
    exec = "kitty --single-instance";
    categories = [
      "System"
      "TerminalEmulator"
    ];
    startupNotify = true;
    type = "Application";
    settings = {
      TryExec = "kitty";
      X-TerminalArgExec = "--";
      X-TerminalArgTitle = "--title";
      X-TerminalArgAppId = "--class";
      X-TerminalArgDir = "--working-directory";
      X-TerminalArgHold = "--hold";
    };
  };
}
