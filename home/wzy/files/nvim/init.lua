-- ~/.config/nvim/init.lua

-- ① 跳过 Arch fzf 包自带的 /usr/share/vim/vimfiles/plugin/fzf.vim
--    它只提供 :FZF 命令，和 fzf-lua 无关，却每次启动都被 source
--    必须在 runtime 插件加载之前设置，所以放在文件最顶端
vim.g.loaded_fzf = 1

-- leader 必须在任何插件加载之前设置，否则插件注册的 <leader> 映射
-- 会绑到默认的 \ 上，所以放在 vim.pack.add 之前
vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

-- ② 插件声明：后面要 require 的模块全部来自这里
--    { load = true } 不可省：init.lua 阶段 load 默认是 false，
--    那样插件的 plugin/ 和 ftdetect/ 脚本不会执行
vim.pack.add({
  -- base46：NvChad 的主题引擎（独立版），默认分支名就叫 v3.0
  { src = 'https://github.com/duxlabs-dev/base46', version = 'v3.0' },

  -- nvim-treesitter：重写版在 main 分支；master 是老版本，两者不兼容
  { src = 'https://github.com/nvim-treesitter/nvim-treesitter', version = 'main' },

  -- 图标 / 查找 / 按键提示 / 状态栏
  { src = 'https://github.com/nvim-tree/nvim-web-devicons' },
  { src = 'https://github.com/ibhagwan/fzf-lua' },
  { src = 'https://github.com/folke/which-key.nvim' },
  { src = 'https://github.com/nvim-lualine/lualine.nvim' },
}, { load = true })

require('config.options')

require('config.keymaps')

require('config.plugins')

