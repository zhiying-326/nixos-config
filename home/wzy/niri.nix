{ ... }:
{
  # niri 配置完全由 Nix 声明并只读链接进 ~/.config/niri/config.kdl。
  # 不再有 DMS 运行时生成的 dms/*.kdl；按键、布局、输入设备、窗口规则
  # 都在 files/niri/config.kdl 里维护。
  xdg.configFile."niri/config.kdl".source = ./files/niri/config.kdl;
}
