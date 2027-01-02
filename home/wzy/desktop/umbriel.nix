{ config, pkgs, ... }:
let
  desktop = import ../../../lib/desktop.nix { inherit pkgs; };
in
{
  # Umbriel（Noctalia 官方 Wayland 合成器）：配置由 Home Manager 的
  # programs.umbriel.settings 序列化为只读的 ~/.config/umbriel/config.toml。
  # 布局/动画/配色迁移自原 niri 配置，窗口规则与按键适配 Umbriel 的
  # TOML 语法；桌面 shell 仍是 Noctalia v5，操作通过 `noctalia msg` IPC。
  programs.umbriel = {
    enable = true;

    settings = {
      include.optional.files = [
        "${config.home.homeDirectory}/.config/umbriel/noctalia.toml"
      ];

      general = {
        # Noctalia 由 Home Manager 的 systemd 用户服务随 graphical-session.target
        # 启动（programs.noctalia.systemd.enable），因此这里不再重复 autostart。
        # 使用 Umbriel 内置 Xwayland（懒启动，不需要 xwayland-satellite）。
        # 缩放屏上让 X11 应用看到物理分辨率更清晰；XSETTINGS 会告诉 GTK/
        # Chromium/Electron 等按 1.75 缩放界面。
        xwayland = true;
        xwayland_native_resolution = true;
        show_cheatsheet = false;
        # 对应原 niri 的 honor-xdg-activation-with-invalid-serial：
        # 部分应用经 Noctalia 启动器激活时携带过期/不受信任的 activation token。
        focus_on_activate = true;
        # 允许应用在窗口打开时恢复自己记住的最大化状态（如 Chromium 主窗口）。
        # 配合 layout.client_maximize = "edges"，Chromium 自己请求的最大化会落到屏幕边缘，
        # 而子窗口不会请求最大化，从而保持浮动。
        honor_restored_maximize = true;
      };

      environment = desktop.graphicalEnv;

      # ---------------------------------------------------------------------------
      # 输入设备
      # ---------------------------------------------------------------------------
      input = {
        keyboard = {
          layout = "us";
          numlock_toggle = true;
        };

        mouse = {
          sensitivity = 0.0;
        };

        touchpad = {
          tap = true;
          tap_and_drag = true;
          natural_scroll = true;
          disable_while_typing = true;
          sensitivity = 0.0;
          click_method = "clickfinger";
          scroll_method = "two_finger";
        };

        cursor = {
          theme = desktop.cursor.name;
          inherit (desktop.cursor) size;
        };
      };

      # ---------------------------------------------------------------------------
      # 布局 / 工作区
      # ---------------------------------------------------------------------------
      layout = {
        mode = "stacking";
        gap = 4;
        # 最大化到屏幕边缘（去掉 gap/边框，仍保留 Noctalia 面板独占区与标题栏）。
        # 标题栏最大化按钮与双击标题栏都按此策略处理。
        client_maximize = "edges";
        extent_presets = [
          0.333
          0.5
          0.667
        ];
        scrolling = {
          default_extent_fraction = 0.5;
          center_on_overview_select = true;
        };
      };

      workspaces.back_and_forth = true;

      # ---------------------------------------------------------------------------
      # 输出（迁移自原 niri 的自动结果：eDP-1 2880x1800@120，分数缩放 1.75）
      # ---------------------------------------------------------------------------
      output."eDP-1" = {
        mode = "2880x1800@120";
        position = [
          0
          0
        ];
        scale = 1.75;
      };

      # ---------------------------------------------------------------------------
      # 外观（配色由 Noctalia 模板提供，见文件顶部 include.optional）
      # ---------------------------------------------------------------------------
      appearance = {
        prefer_no_csd = true;
        border_width = 1;
        outer_border_width = 0;
        corner_radius = 16;
        corner_shape = "smooth";

        shadow = {
          enabled = true;
          softness = 30;
          offset_x = 0;
          offset_y = 5;
        };

        # Noctalia 官方推荐的 Umbriel 合成器设置（圆角、边框与模糊背景）。
        blur = {
          enabled = true;
          optimized = true;
          passes = 2;
          radius = 8;
          noise = 0.02;
          brightness = 0.9;
          contrast = 0.9;
          saturation = 1.1;
        };

        # stacking 模式使用 Umbriel 标题栏（含最小化/最大化/关闭按钮）；
        # prefer_no_csd 让应用把窗口装饰交给合成器。
        title_bar.mode = "on";
      };

      # 配色由 Noctalia 模板写到 ~/.config/umbriel/noctalia.toml，并通过
      # include.optional.files 加载。Umbriel 中 include 先应用、主文件最后
      # 应用，所以这里不能再写静态 colors，否则会覆盖模板配色。

      # ---------------------------------------------------------------------------
      # 动画（对应原 niri 的弹簧/缓动风格）
      # ---------------------------------------------------------------------------
      animation = {
        enabled = true;

        windows_in = {
          curve = "spring:1,900";
          style = "popin";
          scale = 0.9;
        };

        windows_out = {
          curve = "spring:1,1400";
          style = "popin";
          scale = 0.9;
        };

        windows_move.curve = "spring:1,800";
        windows_resize.curve = "spring:1,900";
        windows_opacity.curve = "spring:1,900";

        workspaces = {
          style = "slide";
          curve = "spring:1,800";
        };

        overview = {
          curve = "spring:1,800";
          workspace_curve = "spring:1,1000";
        };

        border.curve = "spring:1,900";

        # Noctalia 自己会做 layer 动画，合成器层动画保持关闭。
        layers.enabled = false;
      };

      # ---------------------------------------------------------------------------
      # 窗口规则
      # ---------------------------------------------------------------------------
      window_rule = [
        # Noctalia 官方建议：允许所有窗口使用合成器模糊（仅透明窗口可见）。
        {
          blur = true;
          blur_optimized = true;
        }

        # 小工具默认悬浮。
        {
          match.app_id = "^(org\\.gnome\\.Calculator|gnome-calculator|blueman-manager)$";
          default_floating = true;
        }

        # Noctalia 设置窗口悬浮，尺寸按上游推荐。
        {
          match.app_id = "^dev\\.noctalia\\.Noctalia$";
          default_floating = true;
          default_floating_size_px = {
            width = 1080;
            height = 920;
          };
        }

        # Umbriel 的共享选择器与快捷键面板。
        {
          match.app_id = "^dev\\.noctalia\\.UmbrielSharePicker$";
          default_floating = true;
          default_floating_size_px = {
            width = 800;
            height = 600;
          };
        }
        {
          match.app_id = "^dev\\.noctalia\\.UmbrielShortcuts$";
          default_floating = true;
          default_floating_size_px = {
            width = 940;
            height = 640;
          };
        }

        # 常用应用的初始状态（沿用 niri 规则）。
        # Chromium 不写窗口规则：由 Chromium 自己记住主窗口的最大化状态，
        # 经 general.honor_restored_maximize 与 layout.client_maximize = "edges" 落到
        # 屏幕边缘；子窗口不请求最大化，保持浮动。
        # kitty 默认浮动，大小为 1280x800；
        # 透明背景实时模糊下方窗口（而非缓存的壁纸模糊）。
        {
          match.app_id = "^kitty$";
          default_floating = true;
          default_floating_size_px = {
            width = 1280;
            height = 800;
          };
          blur = true;
          blur_optimized = false;
          blur_ignore_alpha = 0.01;
          blur_popups = true;
        }
        {
          match.app_id = "^dev\\.noctalia\\.luciole(-chooser)?$";
          default_floating = true;
        }
        # LocalSend 不记住窗口大小（上游在 Wayland 下禁用了尺寸恢复，
        # 且无法在 Wayland 自设尺寸），固定在适中的初始尺寸并保持浮动。
        {
          match.app_id = "^org\\.localsend\\.localsend_app$";
          default_floating = true;
          default_floating_size_px = {
            width = 1000;
            height = 650;
          };
        }
      ];

      # ---------------------------------------------------------------------------
      # Layer 规则：Noctalia 面板/通知/OSD 模糊
      # ---------------------------------------------------------------------------
      layer_rule = [
        {
          match.namespace = "^noctalia-(bar-[^\"]+|notification|dock|panel|attached-panel|osd|desktop-widget-[^\"]*)$";
          blur = true;
          blur_ignore_alpha = 0.6;
          blur_popups = true;
        }
        # 面板/通知/OSD 会盖在窗口上，需用实时模糊而非缓存的壁纸模糊。
        {
          match.namespace = "^noctalia-(notification|dock|panel|attached-panel|osd)$";
          blur_optimized = false;
        }
      ];

      # ---------------------------------------------------------------------------
      # 按键绑定
      # 定义 [keybinds] 会替换内置默认表，因此这里列出全部需要的绑定；
      # shell 操作走 Noctalia IPC（noctalia msg ...）。
      # ---------------------------------------------------------------------------
      keybinds = {
        # === System & Overview ===
        "Mod+O" = {
          action = "overview-toggle";
          repeat = false;
        };
        "Mod+Tab" = {
          action = "overview-toggle";
          repeat = false;
        };
        "Mod+Shift+Slash" = {
          action = "cheatsheet-toggle";
          repeat = false;
        };
        "Alt+Tab" = {
          action = "spawn noctalia msg window-switcher hold";
          repeat = false;
        };
        "Alt+Shift+Tab" = {
          action = "spawn noctalia msg window-switcher hold reverse";
          repeat = false;
        };

        # === Applications & Noctalia ===
        "Mod+T" = {
          action = "spawn kitty --single-instance";
          repeat = false;
        };
        "Mod+Return" = {
          action = "spawn kitty --single-instance";
          repeat = false;
        };
        "Mod+Space" = {
          action = "spawn noctalia msg panel-toggle launcher";
          repeat = false;
        };
        "Mod+V" = {
          action = "spawn noctalia msg panel-toggle clipboard";
          repeat = false;
        };
        # rbw-fzf：fzf 选条目复制密码/用户名/TOTP 到剪贴板
        "Mod+P" = {
          action = "spawn kitty --single-instance rbw-fzf";
          repeat = false;
        };
        "Mod+M" = {
          action = "spawn noctalia msg panel-toggle control-center media";
          repeat = false;
        };
        "Mod+X" = {
          action = "spawn noctalia msg panel-toggle session";
          repeat = false;
        };
        "Mod+A" = {
          action = "spawn noctalia msg panel-toggle control-center";
          repeat = false;
        };
        "Mod+Shift+C" = {
          action = "spawn noctalia msg color-pick";
          repeat = false;
        };
        "Mod+Alt+N" = {
          action = "spawn noctalia msg nightlight-toggle";
          repeat = false;
        };
        "Mod+Alt+I" = {
          action = "spawn noctalia msg caffeine-toggle";
          repeat = false;
        };
        "Mod+Comma" = {
          action = "spawn noctalia msg settings-toggle";
          repeat = false;
        };
        "Mod+Y" = {
          action = "spawn noctalia msg panel-toggle wallpaper";
          repeat = false;
        };
        "Mod+Ctrl+N" = {
          action = "spawn noctalia msg panel-toggle control-center notifications";
          repeat = false;
        };

        # === Security ===
        "Mod+Alt+L" = {
          action = "spawn noctalia msg session lock";
          repeat = false;
        };
        "Mod+Shift+E" = {
          action = "session-quit";
          repeat = false;
        };
        "Ctrl+Alt+Delete" = {
          action = "spawn kitty --single-instance btop";
          repeat = false;
        };
        "Ctrl+Alt+M" = {
          action = "spawn kitty --single-instance btop";
          repeat = false;
        };

        # === Audio Controls ===
        "XF86AudioRaiseVolume" = {
          action = "spawn noctalia msg volume-up";
          allow_when_locked = true;
        };
        "XF86AudioLowerVolume" = {
          action = "spawn noctalia msg volume-down";
          allow_when_locked = true;
        };
        "XF86AudioMute" = {
          action = "spawn noctalia msg volume-mute";
          allow_when_locked = true;
          repeat = false;
        };
        "XF86AudioMicMute" = {
          action = "spawn noctalia msg mic-mute";
          allow_when_locked = true;
          repeat = false;
        };
        "XF86AudioPause" = {
          action = "spawn noctalia msg media toggle";
          allow_when_locked = true;
          repeat = false;
        };
        "XF86AudioPlay" = {
          action = "spawn noctalia msg media toggle";
          allow_when_locked = true;
          repeat = false;
        };
        "XF86AudioPrev" = {
          action = "spawn noctalia msg media previous";
          allow_when_locked = true;
        };
        "XF86AudioNext" = {
          action = "spawn noctalia msg media next";
          allow_when_locked = true;
        };
        "Ctrl+XF86AudioRaiseVolume" = {
          action = "spawn noctalia msg media volume-up 3";
          allow_when_locked = true;
        };
        "Ctrl+XF86AudioLowerVolume" = {
          action = "spawn noctalia msg media volume-down 3";
          allow_when_locked = true;
        };

        # === Brightness Controls ===
        "XF86MonBrightnessUp" = {
          action = "spawn noctalia msg brightness-up";
          allow_when_locked = true;
        };
        "XF86MonBrightnessDown" = {
          action = "spawn noctalia msg brightness-down";
          allow_when_locked = true;
        };

        # === Window Management ===
        "Mod+Q" = {
          action = "window-close";
          repeat = false;
        };
        "Alt+F4" = {
          action = "window-close";
          repeat = false;
        };
        "Mod+F" = {
          action = "window-toggle-maximize-to-edges";
          repeat = false;
        };
        "Mod+Shift+F" = {
          action = "window-toggle-fullscreen";
          repeat = false;
        };
        "Mod+Shift+T" = {
          action = "window-toggle-floating";
          repeat = false;
        };
        "Mod+Shift+V" = {
          action = "window-focus-switch-floating";
          repeat = false;
        };
        # 无任务栏时恢复最近最小化的窗口（Noctalia 启动器/Alt+Tab 也可恢复）。
        "Mod+Shift+M" = {
          action = "window-restore-minimized";
          repeat = false;
        };
        "Mod+W" = {
          action = "column-toggle-tabbed";
          repeat = false;
        };

        # === Focus Navigation ===
        "Mod+Left" = "window-focus-left";
        "Mod+Down" = "window-focus-down";
        "Mod+Up" = "window-focus-up";
        "Mod+Right" = "window-focus-right";
        "Mod+H" = "window-focus-left";
        "Mod+J" = "window-focus-down";
        "Mod+K" = "window-focus-up";
        "Mod+L" = "window-focus-right";

        # === Window Movement ===
        "Mod+Shift+Left" = "column-move-left";
        "Mod+Shift+Down" = "window-move-down";
        "Mod+Shift+Up" = "window-move-up";
        "Mod+Shift+Right" = "column-move-right";
        "Mod+Shift+H" = "column-move-left";
        "Mod+Shift+J" = "window-move-down";
        "Mod+Shift+K" = "window-move-up";
        "Mod+Shift+L" = "column-move-right";

        # === Column Navigation ===
        "Mod+Home" = "column-focus-first";
        "Mod+End" = "column-focus-last";
        "Mod+Ctrl+Home" = "column-move-to-first";
        "Mod+Ctrl+End" = "column-move-to-last";

        # === Monitor Navigation ===
        "Mod+Ctrl+Left" = "output-focus-left";
        "Mod+Ctrl+Right" = "output-focus-right";
        "Mod+Ctrl+H" = "output-focus-left";
        "Mod+Ctrl+J" = "output-focus-down";
        "Mod+Ctrl+K" = "output-focus-up";
        "Mod+Ctrl+L" = "output-focus-right";

        # === Move to Monitor ===
        "Mod+Shift+Ctrl+Left" = "column-move-to-output-left";
        "Mod+Shift+Ctrl+Down" = "column-move-to-output-down";
        "Mod+Shift+Ctrl+Up" = "column-move-to-output-up";
        "Mod+Shift+Ctrl+Right" = "column-move-to-output-right";
        "Mod+Shift+Ctrl+H" = "column-move-to-output-left";
        "Mod+Shift+Ctrl+J" = "column-move-to-output-down";
        "Mod+Shift+Ctrl+K" = "column-move-to-output-up";
        "Mod+Shift+Ctrl+L" = "column-move-to-output-right";

        # === Workspace Navigation ===
        "Mod+Page_Down" = "workspace-next";
        "Mod+Page_Up" = "workspace-previous";
        "Mod+U" = "workspace-next";
        "Mod+I" = "workspace-previous";
        "Mod+Ctrl+Down" = "column-move-to-workspace-next";
        "Mod+Ctrl+Up" = "column-move-to-workspace-previous";
        "Mod+Ctrl+U" = "column-move-to-workspace-next";
        "Mod+Ctrl+I" = "column-move-to-workspace-previous";

        # === Move Workspaces ===
        "Mod+Shift+Page_Down" = "workspace-move-down";
        "Mod+Shift+Page_Up" = "workspace-move-up";
        "Mod+Shift+U" = "workspace-move-down";
        "Mod+Shift+I" = "workspace-move-up";

        # === Mouse Wheel Navigation ===
        "Mod+WheelDown" = {
          action = "workspace-next";
          cooldown_ms = 150;
        };
        "Mod+WheelUp" = {
          action = "workspace-previous";
          cooldown_ms = 150;
        };
        "Mod+Ctrl+WheelDown" = {
          action = "column-move-to-workspace-next";
          cooldown_ms = 150;
        };
        "Mod+Ctrl+WheelUp" = {
          action = "column-move-to-workspace-previous";
          cooldown_ms = 150;
        };
        "Mod+WheelRight" = "window-focus-right";
        "Mod+WheelLeft" = "window-focus-left";
        "Mod+Ctrl+WheelRight" = "column-move-right";
        "Mod+Ctrl+WheelLeft" = "column-move-left";
        "Mod+Shift+WheelDown" = "window-focus-right";
        "Mod+Shift+WheelUp" = "window-focus-left";
        "Mod+Ctrl+Shift+WheelDown" = "column-move-right";
        "Mod+Ctrl+Shift+WheelUp" = "column-move-left";

        # === Numbered Workspaces ===
        "Mod+1" = "workspace-switch --index 1";
        "Mod+2" = "workspace-switch --index 2";
        "Mod+3" = "workspace-switch --index 3";
        "Mod+4" = "workspace-switch --index 4";
        "Mod+5" = "workspace-switch --index 5";
        "Mod+6" = "workspace-switch --index 6";
        "Mod+7" = "workspace-switch --index 7";
        "Mod+8" = "workspace-switch --index 8";
        "Mod+9" = "workspace-switch --index 9";

        # === Move to Numbered Workspaces ===
        "Mod+Shift+1" = "column-move-to-workspace --index 1";
        "Mod+Shift+2" = "column-move-to-workspace --index 2";
        "Mod+Shift+3" = "column-move-to-workspace --index 3";
        "Mod+Shift+4" = "column-move-to-workspace --index 4";
        "Mod+Shift+5" = "column-move-to-workspace --index 5";
        "Mod+Shift+6" = "column-move-to-workspace --index 6";
        "Mod+Shift+7" = "column-move-to-workspace --index 7";
        "Mod+Shift+8" = "column-move-to-workspace --index 8";
        "Mod+Shift+9" = "column-move-to-workspace --index 9";

        # === Column Management ===
        "Mod+BracketLeft" = "window-consume-or-expel-left";
        "Mod+BracketRight" = "window-consume-or-expel-right";
        "Mod+Period" = "window-consume-or-expel-right";

        # === Sizing & Layout ===
        "Mod+R" = "window-cycle-primary-extent";
        "Mod+Shift+R" = "window-cycle-secondary-extent";
        "Mod+Ctrl+R" = "window-set-secondary-extent 1.0";
        "Mod+Ctrl+F" = "window-set-primary-extent 1.0";
        "Mod+C" = "column-center";

        # === Manual Sizing ===
        "Mod+Minus" = "window-modify-primary-extent -0.02";
        "Mod+Equal" = "window-modify-primary-extent +0.02";
        "Mod+Shift+Minus" = "window-modify-secondary-extent -0.02";
        "Mod+Shift+Equal" = "window-modify-secondary-extent +0.02";

        # === Screenshots (Noctalia) ===
        "XF86Launch1" = {
          action = "spawn noctalia msg screenshot-region";
          repeat = false;
        };
        "Ctrl+XF86Launch1" = {
          action = "spawn noctalia msg screenshot-fullscreen";
          repeat = false;
        };
        "Alt+XF86Launch1" = {
          action = "spawn noctalia msg screenshot-window";
          repeat = false;
        };
        "Print" = {
          action = "spawn noctalia msg screenshot-region";
          repeat = false;
        };
        "Ctrl+Print" = {
          action = "spawn noctalia msg screenshot-fullscreen";
          repeat = false;
        };
        "Alt+Print" = {
          action = "spawn noctalia msg screenshot-window";
          repeat = false;
        };
        "Shift+Print" = {
          action = "spawn noctalia msg screenshot-annotate";
          repeat = false;
        };

        # === System Controls ===
        "Mod+Escape" = {
          action = "shortcuts-inhibit-toggle";
          allow_when_inhibited = true;
          repeat = false;
        };
        "Mod+Shift+P" = "dpms-off";
      };
    };
  };
}
