{ config, lib, ... }:
{
  imports = [ ../modules/desktop.nix ];

  # 桌面 profile 同时负责 Home Manager 的桌面层与 AI 工具层。AI 独立成
  # home/wzy/ai/，便于以后给 headless 按需加载；由 settings.nix 的
  # installer.profile 通过 mkIf 控制，不再需要静态 profile.nix。
  config = lib.mkIf (config.installer.profile == "desktop") {
    home-manager.users.wzy.imports = [
      ../home/wzy/desktop
      ../home/wzy/ai
    ];
  };
}
