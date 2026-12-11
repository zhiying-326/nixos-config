{ config, ... }:
{
  # 无桌面 profile：系统基础与 Home Manager core 层由 mkHost / home/wzy
  # 提供。桌面层（home/wzy/desktop.nix）和 AI 工具层（home/wzy/ai.nix）
  # 都不加载，也不启用 gnome-keyring。这里留作无头主机专用配置的落点。
  assertions = [
    {
      assertion = config.installer.profile == "headless";
      message = "profiles/headless.nix 已导入，但 installer.profile != \"headless\"；请同步 hosts/<name>/profile.nix 与 settings.nix。";
    }
  ];
}
