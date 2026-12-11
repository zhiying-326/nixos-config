{ config, ... }:
{
  # 无桌面 profile：系统基础与 Home Manager core 层由 mkHost / home/wzy
  # 提供。这里留作无头主机专用配置的落点，目前不启用任何桌面组件。
  assertions = [
    {
      assertion = config.installer.profile == "headless";
      message = "profiles/headless.nix 已导入，但 installer.profile != \"headless\"；请同步 hosts/<name>/profile.nix 与 settings.nix。";
    }
  ];
}
