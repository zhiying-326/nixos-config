{ pkgs, lib, ... }:
{
  # 迁移 Arch 上的 Neovim 配置。
  # colors/dms.lua 与 lua/lualine/themes/dms.lua 由 DMS 动态生成，不在此管理。
  # treesitter parser 不由 Nix 管理：plugins.lua 首次启动时自动编译安装。
  xdg.configFile = {
    "nvim/init.lua".source = ./files/nvim/init.lua;
    "nvim/lua/config/options.lua".source = ./files/nvim/lua/config/options.lua;
    "nvim/lua/config/keymaps.lua".source = ./files/nvim/lua/config/keymaps.lua;
    "nvim/lua/config/plugins.lua".source = ./files/nvim/lua/config/plugins.lua;
  };

  # nvim-pack-lock.json 是运行时状态：vim.pack.update() 要写回它，
  # 不能做成只读 store 链接。首次激活种子化，之后本地升级自由；
  # 想固定给新机器时，把 ~/.config/nvim/nvim-pack-lock.json 拷回仓库即可。
  home.activation.seedNvimPackLock = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    lock="$HOME/.config/nvim/nvim-pack-lock.json"
    if [ -L "$lock" ] || [ ! -s "$lock" ]; then
      ${pkgs.coreutils}/bin/mkdir -p "$HOME/.config/nvim"
      ${pkgs.coreutils}/bin/rm -f "$lock"
      ${pkgs.coreutils}/bin/install -m644 ${./files/nvim/nvim-pack-lock.json} "$lock"
    fi
  '';
}
