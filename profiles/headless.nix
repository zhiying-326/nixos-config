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

  # 无头机器可能合盖放在一边：不要让 systemd-logind 因盒盖挂起。
  # 不设置时 systemd 默认 HandleLidSwitch=suspend（deep sleep），
  # 合盖后 mesh/SSH 会一起断开。三个来源都显式忽略。
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };
}
