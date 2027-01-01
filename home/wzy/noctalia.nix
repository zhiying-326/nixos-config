{ config, ... }:
{
  # Noctalia v5：niri 的原生 Wayland 桌面 shell（状态栏、启动器、控制中心、
  # 通知、锁屏、剪贴板、截图、壁纸与主题）。
  #
  # 配置分两层（见 https://docs.noctalia.dev/noctalia/configuration）：
  #   1. 本文件声明 ~/.config/noctalia/config.toml（只读，进 Nix store），
  #      构建时由 Home Manager 调用 `noctalia config validate` 校验。
  #   2. 在 Noctalia 设置界面里的改动写到
  #      ~/.local/state/noctalia/settings.toml，优先级高于本文件；
  #      想固化到仓库时把对应值抄回这里即可，两边不会互相覆盖文件。
  #
  # 由 home/wzy/desktop.nix 导入（仅 desktop profile）。
  programs.noctalia = {
    enable = true;
    # 由 systemd 用户服务管理，绑定 graphical-session.target（niri-session 启动）。
    systemd.enable = true;

    settings = {
      shell = {
        font_family = "Noto Sans CJK SC";
        clipboard_enabled = true;
        clipboard_history_max_entries = 100;
        screenshot = {
          directory = "${config.home.homeDirectory}/Pictures/Screenshots";
          copy_to_clipboard = true;
        };
        session = {
          grid = true;
          grid_columns = 3;
        };
      };

      # 顶栏沿用 DMS 的布局习惯：左侧启动器/工作区/当前窗口，中间时钟，
      # 右侧媒体、托盘、通知、剪贴板、网络、蓝牙、音量、亮度、电池、
      # 控制中心、电源菜单。
      bar = {
        order = [ "default" ];
        default = {
          position = "top";
          thickness = 34;
          background_opacity = 0.92;
          compositor_blur = true;
          start = [
            "launcher"
            "workspaces"
            "active_window"
          ];
          center = [ "clock" ];
          end = [
            "media"
            "tray"
            "notifications"
            "clipboard"
            "network"
            "bluetooth"
            "volume"
            "brightness"
            "battery"
            "control-center"
            "session"
          ];
        };
      };

      # 静态 Catppuccin 深色主题（与 kitty/nvim/GTK/Qt 的静态配色一致）。
      # 不用 Noctalia 的运行时模板（templates），避免它在激活后改写
      # 由 Nix 管理的应用配置；GNOME color-scheme 仍随 mode 同步。
      theme = {
        mode = "dark";
        shell_mode = "follow";
        source = "builtin";
        builtin = "Catppuccin";
        sync_color_scheme = true;
      };

      wallpaper.enabled = true;

      # niri 总览背景：模糊并着色当前壁纸（对应 niri config.kdl 的
      # noctalia-backdrop layer-rule）。
      backdrop = {
        enabled = true;
        blur_intensity = 0.5;
        tint_intensity = 0.3;
      };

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

  # 中文界面/通知（与 modules/desktop.nix 的图形会话 locale 一致）。
  systemd.user.services.noctalia.Service.Environment = [
    "LANG=zh_CN.UTF-8"
    "LC_MESSAGES=zh_CN.UTF-8"
  ];
}
