{ ... }:
{
  # herdr（AI agent 终端多路复用器）：用 Home Manager 的 programs.herdr 模块
  # 声明 config.toml（home-manager master 自带，nixpkgs 仅有包）。
  #
  # 开启 mutableSettings：herdr 运行时会自己写 config.toml（channel set、
  # config reset-keys、侧栏开关等），只读 store 链接会让这些操作失败。
  # 激活时把下面声明的值合并进可写的 ~/.config/herdr/config.toml 并
  # `herdr server reload-config`，herdr/用户写入的其他键会保留；
  # 声明值是权威，但删掉某个声明不会把它从文件里移除。
  # （注意：合并走 jaq 重写 TOML，文件里的注释不会保留，注释写这里。）
  programs.herdr = {
    enable = true;
    mutableSettings = true;

    # 默认配置迁移自 Arch 上验证过的设置：
    # system 桌面通知（Umbriel 可用）、声音提醒、重启后自动恢复 agent 会话。
    settings = {
      onboarding = false; # 跳过首次启动的英文引导界面

      # 通知（阻塞提醒）：off / herdr / terminal / system
      # terminal 让外层终端发桌面通知（SSH 远程时也能用），
      # system 直接调用系统通知服务（本机桌面推荐，Umbriel 下已验证可用）。
      ui.toast = {
        delivery = "system";
        delay_seconds = 1; # agent 停下超过 1 秒才提醒，避免一闪而过的误报
      };

      # 声音提醒：完成/需要输入时播放提示音。
      # 想换自定义提示音可放 mp3 到 ~/.config/herdr/sounds/ 再设 path。
      ui.sound.enabled = true;

      # 会话持久化：服务器/机器重启后自动恢复 agent 会话。
      session = {
        resume_agents_on_restore = true;
        startup_per_agent_delay_ms = 100;
      };

      # 其他常用设置（按需取消注释）：
      # theme.name = "catppuccin"; # 内置主题：tokyo-night / gruvbox 等；"terminal" 跟随终端配色
      # keys.prefix = "ctrl+b"; # 前缀键，和 tmux 冲突时可改 "ctrl+a" / "ctrl+space"
      # terminal.default_shell = "fish"; # 新 pane 用的 shell，默认跟随 $SHELL
    };
  };
}
