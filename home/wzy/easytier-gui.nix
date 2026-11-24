{ pkgs, ... }:
{
  # EasyTier 图形界面（官方 Tauri 应用，自打包，见 pkgs/easytier-gui.nix）。
  # 连接本机 easytier-core RPC（127.0.0.1:11011）查看节点/流量/拓扑。
  home.packages = [ (pkgs.callPackage ../../pkgs/easytier-gui.nix { }) ];
}
