{ ... }:
{
  # 可选监控服务端：Gatus 声明式状态页（检查项在 modules/gatus.nix）。
  # 只在一台常开主机上导入；状态页仅通过 easytier0 暴露 8080。
  imports = [ ../modules/gatus.nix ];
}
