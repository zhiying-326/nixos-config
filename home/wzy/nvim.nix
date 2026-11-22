{ ... }:
{
  # 迁移 Arch 上的 Neovim 配置。
  # colors/dms.lua 与 lua/lualine/themes/dms.lua 由 DMS 动态生成，不在此管理。
  xdg.configFile = {
    "nvim/init.lua".source = ./files/nvim/init.lua;
    "nvim/nvim-pack-lock.json".source = ./files/nvim/nvim-pack-lock.json;
    "nvim/lua/config/options.lua".source = ./files/nvim/lua/config/options.lua;
    "nvim/lua/config/keymaps.lua".source = ./files/nvim/lua/config/keymaps.lua;
    "nvim/lua/config/plugins.lua".source = ./files/nvim/lua/config/plugins.lua;
  };
}
