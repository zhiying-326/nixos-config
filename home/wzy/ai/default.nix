{ pkgs, ... }:
{
  # AI 工具层：只由 profiles/desktop.nix 导入。headless 没有输入法/中文字形，
  # 也没有图形登录自动解锁 gnome-keyring，交互式 AI 工具价值不大，故不加载。
  # API key 统一存 gnome-keyring（见 pi.nix 注释）。
  imports = [
    ./pi.nix
    ./herdr.nix
    ./opencode.nix
  ];

  # herdr 由 programs.herdr 模块（herdr.nix）负责装包，这里不重复列。
  home.packages = with pkgs; [
    libsecret # secret-tool：录入/查询 gnome-keyring 中的 provider key
    pi-coding-agent
  ];
}
