{
  config,
  lib,
  pkgs,
  ...
}:
let
  # 内置模板资产随 Noctalia 包发布；user 模板只负责把当前 palette 渲染成可写
  # 片段，主配置仍由 Home Manager 模块生成并 include 这些片段。
  templateDir = "${config.programs.noctalia.package}/share/noctalia/assets/templates";
  desktop = import ../../../lib/desktop.nix { inherit pkgs; };
in
{
  # Noctalia v5：Umbriel / niri 的原生 Wayland 桌面 shell（状态栏、启动器、
  # 控制中心、通知、锁屏、剪贴板、截图、壁纸与主题）。
  #
  # 配置分两层（见 https://docs.noctalia.dev/noctalia/configuration）：
  #   1. 本文件声明 ~/.config/noctalia/config.toml（只读，进 Nix store），
  #      构建时由 Home Manager 调用 `noctalia config validate` 校验。
  #   2. 在 Noctalia 设置界面里的改动写到
  #      ~/.local/state/noctalia/settings.toml，优先级高于本文件；
  #      想固化到仓库时把对应值抄回这里即可，两边不会互相覆盖文件。
  #
  # 由 home/wzy/desktop/default.nix 导入（仅 desktop profile）。
  programs.noctalia = {
    enable = true;
    # 由 systemd 用户服务管理，绑定 graphical-session.target（Umbriel 会话启动）。
    systemd.enable = true;

    settings = {
      shell = {
        font_family = "Maple Mono NF CN";
        polkit_agent = true;
        # Umbriel 总览里直接打字打开启动器；从启动器打开应用后关闭总览。
        umbriel_overview_type_to_launch_enabled = true;
        umbriel_overview_close_on_launch_enabled = true;
        clipboard_enabled = true;
        clipboard_history_max_entries = 100;
        screen_time_enabled = true;
        screenshot = {
          directory = "${config.home.homeDirectory}/Pictures/Screenshots";
          copy_to_clipboard = true;
        };
        session = {
          grid = true;
          grid_columns = 3;
        };
        launcher.pinned = [
          "chromium-browser"
          "LocalSend"
          "dev.noctalia.luciole"
          "winc"
        ];
        panel.open_near_click_session = true;
      };

      # 顶栏沿用 DMS 的布局习惯：左侧启动器/设置/工作区/当前窗口/媒体，
      # 中间时钟，右侧托盘、剪贴板、网络、系统监控、内存、音量、亮度、
      # 电池、电源菜单。
      bar = {
        order = [ "default" ];
        default = {
          position = "top";
          thickness = 34;
          margin_ends = 0;
          widget_spacing = 10;
          background_opacity = 0.92;
          compositor_blur = true;
          start = [
            "launcher"
            "settings"
            "workspaces"
            "active_window"
            "media"
          ];
          center = [ "clock" ];
          end = [
            "tray"
            "clipboard"
            "network"
            "sysmon"
            "ram"
            "volume"
            "brightness"
            "battery"
            "session"
          ];
        };
      };

      # 底部应用 dock：钉住常用应用 + 显示运行中的应用，窗口最小化后可从
      # dock 恢复（Umbriel 会通过 foreign-toplevel 上报最小化状态）。
      dock = {
        enabled = true;
        position = "bottom";
        show_running = true;
        launcher_position = "start";
        pinned = [
          "kitty"
          "winc"
          "LocalSend"
          "dev.noctalia.luciole"
          "chromium-browser"
        ];
        reserve_space = false;
        smart_auto_hide = true;
        background_opacity = 0.92;
        compositor_blur = true;
      };

      location.address = "德兴,中国";

      # 锁屏登录框（在锁屏组件编辑器里调整过位置/尺寸/样式）。
      lockscreen_widgets = {
        enabled = false;
        schema_version = 2;
        widget_order = [ "lockscreen-login-box@eDP-1" ];
        grid = {
          cell_size = 16;
          major_interval = 4;
          visible = true;
        };
        widget."lockscreen-login-box@eDP-1" = {
          box_height = 196.0;
          box_width = 810.0;
          cx = 823.0;
          cy = 846.0;
          output = "eDP-1";
          placement_height = 1028.0;
          placement_width = 1645.0;
          rotation = 0.0;
          type = "login_box";
          settings = {
            background_color = "surface_container";
            background_opacity = 0.88;
            background_radius = 12.0;
            center_password_text = false;
            input_opacity = 1.0;
            input_radius = 6.0;
            layout = "regular";
            show_caps_lock = true;
            show_keyboard_layout = true;
            show_login_button = true;
            show_media = true;
            show_media_controls = true;
            show_password_reveal = true;
            show_session_buttons = true;
            show_unlock_hint = true;
            show_weather = true;
          };
        };
      };

      widget = {
        active_window.icon_size = 18;
        # 托盘默认收进抽屉，只固定显示输入法（fcitx5）。
        tray = {
          drawer = true;
          pinned = [ "输入法" ];
        };
      };

      # 静态 Catppuccin 深色主题（默认状态）。模板渲染当前 palette 到各应用的
      # 可写片段文件；主配置由 Home Manager 模块生成并 include 这些片段，
      # 不走内置/社区模板自带的 post_hook（那会改写 Nix 管理的只读软链）。
      theme = {
        mode = "dark";
        shell_mode = "follow";
        source = "builtin";
        builtin = "Catppuccin";
        sync_color_scheme = true;

        templates = {
          enable_builtin_templates = false;
          enable_community_templates = false;

          user = {
            # kitty：programs.kitty 主配置 include themes/noctalia.conf。
            kitty = {
              input_path = "${templateDir}/kitty/kitty.conf";
              output_path = "$XDG_CONFIG_HOME/kitty/themes/noctalia.conf";
              post_hook = "pkill -USR1 kitty >/dev/null 2>&1 || true";
            };

            # GTK 3/4：gtk.gtk3/4.extraCss @import noctalia.css。
            # 模板里的 noctalia.css 还会 @import noctalia-extensions.css；
            # 关闭 community templates 后没人生成它，这里显式渲染空片段，
            # 避免 GTK 应用每次启动都报 Failed to import。
            gtk3 = {
              input_path = "${templateDir}/gtk/gtk3.css";
              output_path = "$XDG_CONFIG_HOME/gtk-3.0/noctalia.css";
            };
            gtk3_extensions = {
              input_path = "${../files/noctalia/noctalia-extensions.css}";
              output_path = "$XDG_CONFIG_HOME/gtk-3.0/noctalia-extensions.css";
            };
            gtk4 = {
              input_path = "${templateDir}/gtk/gtk4.css";
              output_path = "$XDG_CONFIG_HOME/gtk-4.0/noctalia.css";
            };
            gtk4_extensions = {
              input_path = "${../files/noctalia/noctalia-extensions.css}";
              output_path = "$XDG_CONFIG_HOME/gtk-4.0/noctalia-extensions.css";
            };

            # Qt：qt.qt6ctSettings 指向 colors/noctalia.conf（custom_palette）。
            qt = {
              input_path = "${templateDir}/qt/qtct.conf";
              output_path = [
                "$XDG_CONFIG_HOME/qt5ct/colors/noctalia.conf"
                "$XDG_CONFIG_HOME/qt6ct/colors/noctalia.conf"
              ];
            };

            # Umbriel：programs.umbriel.settings 已有 include.optional.files。
            umbriel = {
              input_path = "${templateDir}/umbriel/umbriel.toml";
              output_path = "$XDG_CONFIG_HOME/umbriel/noctalia.toml";
            };

            # btop：programs.btop 设置 color_theme = "noctalia"。
            btop = {
              input_path = "${templateDir}/btop/btop.theme";
              output_path = "$XDG_CONFIG_HOME/btop/themes/noctalia.theme";
              post_hook = "pkill -SIGUSR2 -x btop >/dev/null 2>&1 || true";
            };

            # fcitx5：圆角主题（DMS 风格几何 + Noctalia palette）；
            # classicui.conf 由 Home Manager 的 i18n.inputMethod 固定选择 noctalia。
            # 先用 index 保证两个 SVG 先写入，再写 theme.conf 并热重载。
            fcitx5_panel = {
              index = 0;
              input_path = "${../files/noctalia/fcitx5-panel.svg}";
              output_path = "$XDG_DATA_HOME/fcitx5/themes/noctalia/panel.svg";
            };
            fcitx5_highlight = {
              index = 1;
              input_path = "${../files/noctalia/fcitx5-highlight.svg}";
              output_path = "$XDG_DATA_HOME/fcitx5/themes/noctalia/highlight.svg";
            };
            fcitx5 = {
              index = 2;
              input_path = "${../files/noctalia/fcitx5-theme.conf}";
              output_path = "$XDG_DATA_HOME/fcitx5/themes/noctalia/theme.conf";
              post_hook = "busctl --user call org.fcitx.Fcitx5 /controller org.fcitx.Fcitx.Controller1 ReloadAddonConfig s classicui >/dev/null 2>&1 || true";
            };
          };
        };
      };

      wallpaper.enabled = true;

      lockscreen = {
        enabled = true;
        lock_before_suspend = true;
      };

      # DMS 原来的空闲策略（AC：5 分钟锁屏，10 分钟挂起）。Noctalia 的 idle
      # 行为不区分 AC/电池，这里取 AC 的值；需要调整直接改这里。
      idle = {
        behavior_order = [
          "lock"
          "screen-off"
          "suspend"
        ];
        behavior.lock = {
          enabled = true;
          timeout = 300;
          action = "lock";
        };
        behavior.screen-off = {
          enabled = false;
          timeout = 0;
          action = "screen_off";
        };
        behavior.suspend = {
          enabled = true;
          timeout = 600;
          action = "lock_and_suspend";
        };
      };
    };
  };

  # 中文界面/通知（与图形会话 locale 一致）；launcher 拉起的 Qt6 应用也
  # 需要 qt6ct 环境变量，统一由 lib/desktop.nix 提供。
  systemd.user.services.noctalia.Service.Environment = lib.mapAttrsToList (
    k: v: "${k}=${v}"
  ) desktop.graphicalEnv;
}
