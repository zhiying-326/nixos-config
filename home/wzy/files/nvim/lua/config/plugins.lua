-- ~/.config/nvim/lua/config/plugins.lua

-- ── ① base46：主题引擎 ──────────────────────────────────
require('base46').setup({
  transparency = false,  -- true = 背景透明（想透出壁纸就改这里）
  term_colors = true,    -- 同时定义终端 16 色，:terminal 里配色一致
  set_background = true, -- 按主题自动设 vim.o.background（自己别设，会打架）
})

-- ── ② 配色方案：优先用 DMS 动态主题，没有就退回内置主题 ──
local cfg = vim.fn.stdpath('config')                    -- = ~/.config/nvim
local xdg = vim.env.XDG_CONFIG_HOME
if not xdg or xdg == '' then
  xdg = vim.fs.joinpath(vim.env.HOME, '.config')
end
-- dms.lua 还依赖桌面环境的 settings.json，缺了它 colors/dms.lua 会
-- 报错后直接 return（不抛异常），所以两个文件都在才敢用 dms
local has_dms = vim.fn.filereadable(cfg .. '/colors/dms.lua') == 1
  and vim.fn.filereadable(vim.fs.joinpath(xdg, 'dms', 'settings.json')) == 1
local has_dms_lualine = vim.fn.filereadable(cfg .. '/lua/lualine/themes/dms.lua') == 1

local scheme = has_dms and 'dms' or 'base46-gruvchad'
if not pcall(vim.cmd.colorscheme, scheme) then
  vim.cmd.colorscheme('base46-catppuccin')  -- dms 加载失败（如 base46 版本不对）也兜底
end
-- 内置主题随便换，:colorscheme base46-<Tab> 可补全。常用的：
--   base46-gruvchad   base46-chadracula   base46-tokyonight
--   base46-catppuccin base46-onedark      base46-kanagawa
--   base46-rosepine   base46-gruvbox       base46-nord

-- ── ③ lualine：状态栏 ───────────────────────────────────
-- lualine 主题名跟随实际加载成功的配色：dms 需要动态主题文件；
-- base46 的内置主题都有同名 lualine 主题，直接复用 colors_name 即可。
local lualine_theme = (has_dms_lualine and vim.g.colors_name == 'dms') and 'dms'
  or (vim.g.colors_name ~= 'dms' and vim.g.colors_name)
  or 'base46-catppuccin'

require('lualine').setup({
  options = {
    -- base46 为每个内置主题都配了同名 lualine 主题（已确认 base46-catppuccin 存在）
    theme = lualine_theme,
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

-- ── ④ treesitter：首次启动自动装常用 parser，按文件类型开高亮 ──
-- parser 由插件自己管理（编译安装到 ~/.local/share/nvim/site/parser，
-- 需要 gcc，已在 Nix 配置里）。升级用 :TSUpdate，不走 Nix。
local ts = require('nvim-treesitter')
local ts_want = {
  'bash', 'c', 'css', 'html', 'javascript', 'json', 'lua',
  'markdown', 'markdown_inline', 'nix', 'python', 'rust',
  'toml', 'tsx', 'typescript', 'yaml',
}
local ts_installed = ts.get_installed()
local ts_missing = vim.tbl_filter(function(lang)
  return not vim.list_contains(ts_installed, lang)
end, ts_want)
if #ts_missing > 0 then
  -- 异步编译安装，不阻塞启动；装完前对应文件类型暂无高亮
  ts.install(ts_missing)
end

vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('ts_start', { clear = true }),
  callback = function(ev)
    -- parser 没装时 start() 会抛错（比如 gitcommit），pcall 兜住就静默跳过
    pcall(vim.treesitter.start, ev.buf)
  end,
})


-- ── ⑤ which-key：按键提示 ────────────────────────────────
require('which-key').setup({
  preset = 'modern',  -- 圆角弹窗 + 图标（classic | modern | helix）
  delay = 200,        -- 按下前缀后等多久弹窗，毫秒
})

-- 给前缀贴分组名：按空格后显示「查找」「工具」两个分组
require('which-key').add({
  { '<leader>f', group = '查找' },
  { '<leader>t', group = '工具' },
})

