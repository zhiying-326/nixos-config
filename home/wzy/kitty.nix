{ ... }:
{
  # kitty 配置完全由 Nix 管理（只读）：主配置 + 静态 Catppuccin 主题。
  xdg.configFile = {
    "kitty/kitty.conf".source = ./files/kitty/kitty.conf;
    "kitty/theme.conf".source = ./files/kitty/theme.conf;
  };
}
