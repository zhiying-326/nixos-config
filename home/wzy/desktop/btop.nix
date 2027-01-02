{ ... }:
{
  # btop 配置由 Home Manager 的 programs.btop 生成；包由 modules/packages.nix
  # 在系统级安装（headless 也可用）。主题本体由 Noctalia 模板写到
  # ~/.config/btop/themes/noctalia.theme。
  programs.btop = {
    enable = true;
    package = null;
    settings = {
      color_theme = "noctalia";
    };
  };
}
