{ config, ... }:
{
  imports = [ ../modules/desktop.nix ];

  # 桌面 profile 同时负责 Home Manager 的桌面层与 AI 工具层。AI 独立成
  # home/wzy/ai.nix，便于以后给 headless 按需加载；headless 主机导入
  # profiles/headless.nix，两者都不加载。
  home-manager.users.wzy.imports = [
    ../home/wzy/desktop.nix
    ../home/wzy/ai.nix
  ];

  # 结构一致性：实际导入的 profile 必须与 settings.nix 记录的一致。
  assertions = [
    {
      assertion = config.installer.profile == "desktop";
      message = "profiles/desktop.nix 已导入，但 installer.profile != \"desktop\"；请同步 hosts/<name>/profile.nix 与 settings.nix。";
    }
  ];
}
