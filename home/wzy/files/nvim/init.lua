-- ~/.config/nvim/init.lua

-- 启用 Lua 字节码缓存（~/.cache/nvim/luac）：启动时会 require 很多
-- 小模块，二次启动省掉重复解析源码（实测暖机启动 ~25ms → ~16ms）。
-- 必须在所有 require 之前调用；Nix store 里的路径变了 cache 键也随之变，不会脏。
vim.loader.enable()

-- ① 跳过 Arch fzf 包自带的 /usr/share/vim/vimfiles/plugin/fzf.vim
--    它只提供 :FZF 命令，和 fzf-lua 无关，却每次启动都被 source
--    必须在 runtime 插件加载之前设置，所以放在文件最顶端
vim.g.loaded_fzf = 1

-- leader 必须在任何插件加载之前设置，否则插件注册的 <leader> 映射
-- 会绑到默认的 \ 上，所以放在 require 之前
vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

-- ② 插件由 Home Manager 的 programs.neovim.plugins 安装到
--    ~/.local/share/nvim/site/pack/hm（Nix store 只读），随 Neovim 启动
--    自动加载，这里不再需要 vim.pack.add。

require('config.options')

require('config.keymaps')

require('config.plugins')

