{ ... }:
{
  # U 盘管理（Windows 式体验）：插入自动挂载 + 通知，DMS 状态栏托盘里
  # 提供卸载/弹出（弹出 = 同步缓存并断电，即「安全移除」）。
  # 依赖系统级 services.udisks2（modules/desktop.nix 已启用）。
  # udiskie 在 Wayland 下自动走 appindicator/SNI，由 DMS 栏的托盘承载。
  services.udiskie = {
    enable = true;
    automount = true;
    notify = true;
    tray = "auto"; # 有设备时才显示托盘图标
  };
}
