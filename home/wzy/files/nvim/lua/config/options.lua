-- ~/.config/nvim/lua/config/options.lua
local opt = vim.opt

-- ── 行号 ────────────────────────────────────────────────
opt.number = true          -- 左侧显示当前行绝对行号
opt.relativenumber = true  -- 其余行显示相对距离，5j / 12k 这类跳转不用数
opt.signcolumn = 'yes'     -- 固定预留标记列，避免 gitsigns/诊断出现时文字左右抖动
opt.cursorline = true      -- 高亮光标所在行

-- ── 外观 ────────────────────────────────────────────────
opt.termguicolors = true   -- 24 位真彩色，主题的 hex 色才准
opt.winborder = 'rounded'  -- 0.11+：所有浮窗（补全/帮助/诊断）统一圆角细边
opt.pumheight = 10         -- 补全菜单最多 10 行，不遮半屏
opt.laststatus = 3         -- 全局单条状态栏（第 5 步 lualine 的 globalstatus 依赖它）
opt.showmode = false       -- 模式已由状态栏显示，命令行不再重复 "INSERT"

-- ── 编辑手感 ────────────────────────────────────────────
opt.scrolloff = 8          -- 光标上下永远留 8 行空白
opt.sidescrolloff = 8
opt.wrap = false           -- 长行不折行（代码场景）
opt.foldmethod = 'manual'  -- 默认不折叠；需要时按 <leader>tf 临时开启
opt.mouse = 'a'
opt.clipboard = 'unnamedplus'  -- 与系统剪贴板共用寄存器 +，你已装 wl-copy
opt.undofile = true        -- 撤销历史落盘，重开文件还能 u
opt.swapfile = false       -- 单机自用，不要 .swp
opt.confirm = true         -- :q 有未保存改动时提示，而不是直接报错
opt.updatetime = 250       -- CursorHold 更快触发（写 undo、诊断显示更跟手）
opt.timeoutlen = 400       -- 组合键等待时间，映射响应不拖沓

-- ── 缩进 ────────────────────────────────────────────────
-- 不设这些就是 Vim 默认值 tabstop=8 / 不展开 tab，写代码会很难受
opt.expandtab = true       -- Tab 键插入空格，不写真正的制表符
opt.tabstop = 2            -- 一个 \t 的显示宽度（写 Python 建议改 4）
opt.shiftwidth = 2         -- >> << 和 = 命令的缩进单位
opt.softtabstop = 2        -- 插入模式下 Tab / Backspace 的缩进粒度
opt.shiftround = true      -- 缩进对齐到 shiftwidth 的整数倍，不会越缩越歪
opt.autoindent = true      -- 新行继承上一行的缩进

-- ── 窗口与搜索 ──────────────────────────────────────────
opt.splitright = true      -- :vsplit 新窗口开在右边
opt.splitbelow = true      -- :split 新窗口开在下边
opt.list = true            -- 显示不可见字符，专治行尾空格和缩进里的 tab
opt.listchars = { tab = '» ', trail = '·', nbsp = '░', extends = '›', precedes = '‹' }
                           -- tab=缩进里的真实制表符  trail=行尾空格
                           -- nbsp=不换行空格  extends/precedes=超出一屏的行
opt.ignorecase = true
opt.smartcase = true       -- 搜索含大写字母时自动转为精确匹配
opt.inccommand = 'split'   -- :s 替换实时预览，改完再回车

