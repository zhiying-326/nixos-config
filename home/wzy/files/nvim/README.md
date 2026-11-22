# nvim 配置

极简 Neovim 配置，用内置的 `vim.pack` 管理插件，不装 lazy.nvim、packer 之类的插件管理器。6 个插件，暖机启动 33–42 ms。

需要 **Neovim ≥ 0.12**（用到 `vim.pack` 与 `vim.hl.on_yank`，两者都是 0.11 引入、0.12 才稳定）。

## 文件

| 文件 | 作用 |
|---|---|
| `init.lua` | 入口：插件声明（`vim.pack.add`）+ 加载三个配置模块 |
| `lua/config/options.lua` | 编辑器选项：行号、缩进、搜索、不可见字符 |
| `lua/config/keymaps.lua` | 全部按键映射与两个 autocmd（复制高亮） |
| `lua/config/plugins.lua` | 主题、状态栏、treesitter、which-key 的 setup |
| `nvim-pack-lock.json` | 插件版本锁，记录了每个插件的 commit |
| `colors/dms.lua`、`lua/lualine/themes/dms.lua` | 桌面环境自动生成的主题文件，已 gitignore |

## 插件

| 插件 | 作用 | 启动成本 |
|---|---|---|
| [base46](https://github.com/duxlabs-dev/base46) `v3.0` | 主题引擎（NvChad 家族的独立版） | ~10 ms |
| [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter) `main` | 语法高亮与折叠 | 按需 |
| [lualine.nvim](https://github.com/nvim-lualine/lualine.nvim) | 状态栏 | ~4 ms |
| [fzf-lua](https://github.com/ibhagwan/fzf-lua) | 文件 / 内容 / 缓冲区模糊查找 | 0 ms（首次按键才加载） |
| [which-key.nvim](https://github.com/folke/which-key.nvim) | 按下前缀时列出后续按键 | ~1 ms |
| [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) | 文件类型图标 | ~0.2 ms |

没有 LSP、补全、git 集成、文件树 —— 这些按需再加，插件声明一行一个。

## 依赖

```bash
# Arch
sudo pacman -S neovim git tree-sitter-cli fzf ripgrep fd

# 可选：模糊查找里的文件预览
sudo pacman -S bat
```

`tree-sitter-cli` 只在编译 parser 时需要，运行时不需要。图标与 `listchars` 依赖一个 Nerd Font（本机用 `Maple Mono NF CN`）。

## 部署

```bash
git clone <本仓库> ~/.config/nvim
nvim          # 首次启动会自动拉取插件
```

首次启动会 clone 六个仓库，之后启动就是正常的毫秒级。装好后再跑一次 `:checkhealth` 确认 —— `vim.pack`、`nvim-treesitter` 两节应当是全绿。

### parser

编译产物不随仓库分发，换机器要重新装。**不要用 `:TSInstall all`**：它会同时发起上百个 clone，网络基本都会掐断大半。走 Lua API、限制并发：

```vim
:lua require('nvim-treesitter').install({ 'lua', 'vim', 'vimdoc', 'query', 'bash', 'json', 'yaml', 'toml', 'markdown', 'markdown_inline', 'python', 'c', 'cpp', 'rust', 'go' }, { max_jobs = 8 })
```

parser 落在 `~/.local/share/nvim/site/parser/`，装全语言约 250 MB，不占启动时间（按文件类型加载）。

## 配色

优先用桌面环境（DMS/Matugen）生成的动态主题：`colors/dms.lua` 和 `~/.config/dms/settings.json` 都在才用 `dms`（缺后者时 dms.lua 会报错后直接返回，不抛异常），否则回退到 base46 内置的 `base46-gruvchad`。回退逻辑在 `plugins.lua` 里靠 `filereadable()` 判断；若 `dms` 加载失败（如 base46 版本不对），`pcall` 再兜底到 `base46-catppuccin`，lualine 主题也跟着实际加载成功的配色走。缺文件不会导致启动报错。

换内置主题：`:colorscheme base46-<Tab>` 可补全，可选 `gruvchad` `chadracula` `tokyonight` `catppuccin` `onedark` `kanagawa` `rosepine` `gruvbox` `nord`。

`colors/dms.lua` 由桌面环境在每次换主题时重写，**不要手改**，也不入库。

## 快捷键

`<leader>` 是空格。

| 键 | 作用 |
|---|---|
| `<leader>w` / `<leader>q` | 保存 / 退出 |
| `<Esc>` | 清除搜索高亮 |
| `Ctrl-h/j/k/l` | 在窗口之间移动 |
| `Shift-h` / `Shift-l` | 上一个 / 下一个缓冲区 |
| `<leader>ff` | 查找文件 |
| `<leader>fg` | 全局搜索内容 |
| `<leader>fb` | 切换缓冲区 |
| `<leader>fh` | 搜索帮助文档 |
| `<leader>/` | 在当前文件内搜索 |
| `<leader>tf` | 语法折叠开关（默认关闭） |
| `<leader>th` | 手动开启当前缓冲区的 treesitter 高亮 |
| `>` `<`（可视模式） | 缩进并保持选中 |

按 `<leader>` 后停 200 ms，which-key 会弹窗列出该前缀下所有映射 —— 记不住键位时按空格即可。

几个容易忽略的行为：

- **Tab 插入空格**，缩进宽度 2（写 Python 就把 `options.lua` 里的 `tabstop` / `shiftwidth` / `softtabstop` 一起改成 4）。
- **不可见字符是显示出来的**：`·` 是行尾空格，`»` 是缩进里的真制表符，`░` 是不换行空格。嫌吵就 `:set nolist`。
- **折叠默认关闭**，`foldmethod` 是 `manual`，只有按 `<leader>tf` 才切到 treesitter 折叠；开启后默认全部展开（`foldlevel=99`），用 `zc`/`za` 手动折。
- **复制会闪一下高亮**，用的是 Neovim 0.11 自带的 `vim.hl.on_yank()`，不需要插件。

## 日常维护

```vim
:lua vim.pack.update()                      " 检查更新，弹出确认缓冲区，:write 应用
:lua vim.pack.update(nil, { offline = true })   " 只看本地已下载的 tag，不联网
:checkhealth                                " 排错第一步
```

`:lua vim.pack.update()` 不会直接改文件：它打开一个列出待更新插件的缓冲区，看过之后 `:write` 才真正应用、`:quit` 放弃。更新完记得把 `nvim-pack-lock.json` 一起提交，否则换机器装回来的是浮动的分支头。

`vim.pack` 不追踪插件的默认分支改名（`master` → `main` 这种）。真遇到了就 `vim.pack.del()` 再 `add()` 重装。

删插件：先从 `init.lua` 的 `vim.pack.add` 里删掉那一行 → `:restart` → `:lua vim.pack.del({ '<插件名>' })`。顺序反了会被残留的声明重新装回来。

## 启动耗时

```
nvim --headless --startuptime /tmp/st.log -c 'qa!' ; grep STARTED /tmp/st.log
```

本机暖机后 33–42 ms（冷缓存 ~80 ms）。其中约 18 ms 来自 `colors/dms.lua` 里一次同步的主题查询，是动态配色的固定成本，不是配置臃肿 —— 用内置主题能降到 20 ms 左右，但会失去跟随壁纸换色。
