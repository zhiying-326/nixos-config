-- ~/.config/nvim/lua/config/plugins.lua

-- ── ① 配色：静态 Catppuccin Mocha（catppuccin-nvim）────────
-- 不跟 Noctalia 同步；只装默认集成里用得到的两个，其余全关（省启动时间）。
require('catppuccin').setup({
  flavour = 'mocha',
  background = { light = 'latte', dark = 'mocha' },
  transparent_background = false,
  term_colors = true,
  default_integrations = false,
  integrations = {
    fzf = true,        -- fzf-lua
    which_key = true,  -- which-key.nvim
  },
})
vim.cmd.colorscheme('catppuccin')

-- ── ② lualine：状态栏 ───────────────────────────────────
-- theme = 'auto'：vim.g.colors_name 是 catppuccin-mocha，lualine 会加载
-- catppuccin-nvim 自带的 lualine theme（lualine/themes/catppuccin-mocha.lua）。
require('lualine').setup({
  options = {
    theme = 'auto',
    globalstatus = true,     -- 全局单条状态栏（依赖 options.lua 的 laststatus=3）
    section_separators = '', -- 去掉箭头式分隔符，扁平风格更耐看
    component_separators = '|',
    icons_enabled = true,    -- 你有 Maple Mono NF CN，图标可放心开
  },
  sections = {
    lualine_a = { 'mode' },
    lualine_b = { 'branch', 'diff' },
    lualine_c = { { 'filename', path = 1 } },  -- path=1：显示相对路径
    lualine_x = { 'filetype' },
    lualine_y = { 'progress' },
    lualine_z = { 'location' },
  },
})

-- ── ③ treesitter：按文件类型开高亮 ─────────────────────
-- parser 和 queries 全部由 Nix 预构建：nixpkgs 的 tree-sitter-grammars
-- （Hydra 二进制缓存，不用本机编译）+ nvim-treesitter 的 runtime/queries，
-- 打包在 nvim.nix 的 nvimTreesitterParsers 里，通过 rtp 自动找到。
-- 加上新语言只改 nvim.nix（tsParsers / tsQueryDirs），不用 :TSInstall。
vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('ts_start', { clear = true }),
  callback = function(ev)
    -- parser 没装的语言 start() 会抛错（比如 gitcommit），pcall 兜住就静默跳过
    pcall(vim.treesitter.start, ev.buf)
  end,
})


-- ── ④ which-key：按键提示 ────────────────────────────────
require('which-key').setup({
  preset = 'modern',  -- 圆角弹窗 + 图标（classic | modern | helix）
  delay = 200,        -- 按下前缀后等多久弹窗，毫秒
})

-- 给前缀贴分组名：按空格后显示「查找」「工具」两个分组
require('which-key').add({
  { '<leader>f', group = '查找' },
  { '<leader>t', group = '工具' },
})
