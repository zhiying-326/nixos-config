-- ~/.config/nvim/lua/config/keymaps.lua

-- mapleader / maplocalleader 在 init.lua 顶端设置（必须早于插件加载）

local map = vim.keymap.set   -- 只是省字，等价于原函数

-- ── 常用操作 ────────────────────────────────────────────
map('n', '<Esc>', '<cmd>nohlsearch<CR>')                    -- 清掉搜索残留高亮
map('n', '<leader>w', '<cmd>write<CR>', { desc = '保存' })
map('n', '<leader>q', '<cmd>quit<CR>',  { desc = '退出' })

-- ── 窗口间移动：省掉 <C-w> 前缀 ─────────────────────────
map('n', '<C-h>', '<C-w>h', { desc = '切到左边窗口' })
map('n', '<C-j>', '<C-w>j', { desc = '切到下边窗口' })
map('n', '<C-k>', '<C-w>k', { desc = '切到上边窗口' })
map('n', '<C-l>', '<C-w>l', { desc = '切到右边窗口' })

-- ── 缓冲区切换：不装 bufferline 也能用 ──────────────────
map('n', '<S-l>', '<cmd>bnext<CR>',     { desc = '下一个缓冲区' })
map('n', '<S-h>', '<cmd>bprevious<CR>', { desc = '上一个缓冲区' })

-- ── 可视模式下缩进后保持选中（不然一缩进选区就没了）──────
map('v', '<', '<gv', { desc = '反缩进并保持选中' })
map('v', '>', '>gv', { desc = '缩进并保持选中' })

-- ── 手动开启当前 buffer 的 treesitter 高亮 ──────────────
map('n', '<leader>th', function()
  local ok = pcall(vim.treesitter.start, 0)
  vim.notify(ok and 'treesitter 高亮已开启' or '这个文件类型没装 parser')
end, { desc = 'Treesitter 高亮' })

-- ── fzf-lua：模糊查找 ───────────────────────────────────
-- require 写在函数体内 = 第一次按才加载（11 ms），之后走 require 缓存
local fzf = function(fn)
  return function()
    require('fzf-lua')[fn]()
  end
end

map('n', '<leader>ff', fzf('files'),     { desc = '查找文件' })
map('n', '<leader>fg', fzf('live_grep'), { desc = '全局搜索内容' })
map('n', '<leader>fb', fzf('buffers'),   { desc = '切换缓冲区' })
map('n', '<leader>fh', fzf('helptags'),  { desc = '搜索帮助文档' })
map('n', '<leader>/',  fzf('blines'),    { desc = '本文件内搜索' })

-- ── 折叠：默认关闭，按键临时开启 ────────────────────────
map('n', '<leader>tf', function()
  -- foldmethod / foldexpr 是「窗口选项」，所以操作的是当前窗口
  if vim.wo.foldmethod == 'expr' then
    vim.wo.foldmethod = 'manual'   -- 回到手动折叠：全部展开、不再自动折
    vim.wo.foldenable = false
    vim.notify('折叠已关闭')
    return
  end

  -- 开启前确认 treesitter 在这个 buffer 上跑着，否则 foldexpr 会报错
  if not vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] then
    if not pcall(vim.treesitter.start, 0) then
      vim.notify('这个文件类型没有装 parser，无法按语法折叠')
      return
    end
  end

  vim.wo.foldexpr = 'v:lua.vim.treesitter.foldexpr()'  -- 先设 foldexpr
  vim.wo.foldmethod = 'expr'                            -- 再切 foldmethod
  vim.wo.foldlevel = 99                                 -- 全部展开，zc/za 手动折
  vim.wo.foldenable = true
  vim.notify('折叠已开启：zc 折叠 / zo 展开 / za 切换 / zR 全开 / zM 全折')
end, { desc = '折叠开关' })

-- ── 复制高亮：Neovim 自带能力，不需要插件 ────────────────
vim.api.nvim_create_autocmd('TextYankPost', {
  group = vim.api.nvim_create_augroup('yank_hl', { clear = true }),
  callback = function()
    vim.hl.on_yank({ higroup = 'IncSearch', timeout = 200 })
  end,
})

