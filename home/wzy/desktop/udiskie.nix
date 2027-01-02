{ lib, pkgs, ... }:
let
  desktop = import ../../../lib/desktop.nix { inherit pkgs; };
in
{
  # U 盘管理（Windows 式体验）：插入自动挂载 + 通知，Noctalia 状态栏托盘里
  # 提供卸载/弹出（弹出 = 同步缓存并断电，即「安全移除」）。
  # 依赖系统级 services.udisks2（modules/desktop.nix 已启用）。
  # udiskie 在 Wayland 下自动走 appindicator/SNI，由 Noctalia 栏的托盘承载。
  services.udiskie = {
    enable = true;
    automount = true;
    notify = true;
    tray = "auto"; # 有设备时才显示托盘图标
  };

  # udiskie 是 systemd user service，由 systemd --user 启动，不继承
  # Umbriel 配置里的 environment 块（那个只作用于合成器启动的子进程）。
  # 给它单独设置中文 locale，避免状态栏/通知回退到 user manager 的 en_US.UTF-8。
  systemd.user.services.udiskie.Service.Environment = lib.mapAttrsToList (
    k: v: "${k}=${v}"
  ) desktop.locale;
}
