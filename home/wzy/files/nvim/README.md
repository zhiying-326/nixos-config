# nvim 配置

极简 Neovim 配置，插件由 Home Manager 的 `programs.neovim.plugins` 钉版本管理（见 `home/wzy/core/nvim.nix`），不装 lazy.nvim、packer 之类的插件管理器。6 个插件，暖机启动 ~17 ms（`--headless --startuptime`）。

需要 **Neovim ≥ 0.12**（用到 `vim.hl.on_yank` 等 0.11/0.12 才稳定的接口）。

## 文件

| 文件 | 作用 |
|---|---|
| `init.lua` | 入口：启用 `vim.loader` 字节码缓存、leader、加载三个配置模块 |
| `lua/config/options.lua` | 编辑器选项：行号、缩进、搜索、不可见字符 |
| `lua/config/keymaps.lua` | 全部按键映射与两个 autocmd（复制高亮） |
| `lua/config/plugins.lua` | Catppuccin 配色、lualine、treesitter、which-key 的 setup |

插件本身和版本（commit + hash）声明在 `home/wzy/core/nvim.nix` 的 `programs.neovim.plugins` 里，不在本目录。

## 插件

| 插件 | 作用 | 启动成本 |
|---|---|---|
| [catppuccin-nvim](https://github.com/catppuccin/nvim) | 静态 Catppuccin Mocha 配色（只开 fzf/which-key 集成） | ~1 ms |
| [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter) `main` | 语法高亮与折叠 | 按需 |
| [lualine.nvim](https://github.com/nvim-lualine/lualine.nvim) | 状态栏 | ~0.5 ms |
| [fzf-lua](https://github.com/ibhagwan/fzf-lua) | 文件 / 内容 / 缓冲区模糊查找 | 0 ms（首次按键才加载） |
| [which-key.nvim](https://github.com/folke/which-key.nvim) | 按下前缀时列出后续按键 | ~0.5 ms |
| [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) | 文件类型图标 | ~0.2 ms |

没有 LSP、补全、git 集成、文件树 —— 这些按需再加，插件声明一行一个。

## 依赖

运行时需要 `fzf`、`ripgrep`、`fd`（fzf-lua 的查找）；可选 `bat`（预览）。
图标与 `listchars` 依赖一个 Nerd Font（本机用 `Maple Mono NF CN`）。
treesitter parser 由 Nix 提供，不再需要 `tree-sitter-cli` 或本地编译。

## 部署

本目录只放 Lua 配置；Neovim 本体、插件和 `init.lua` 都由 Home Manager 的
`programs.neovim` 模块部署（见 `home/wzy/core/nvim.nix`）：

- `init.lua` → 模块的 `initLua` 生成到 `~/.config/nvim/init.lua`
- `lua/config/*.lua` → `xdg.configFile` 只读链接
- 6 个插件 + treesitter parser/queries → `programs.neovim.plugins`，Nix
  打包后链接到 `~/.local/share/nvim/site/pack/hm/start/`

切换后 `:checkhealth` 确认 `nvim-treesitter` 一节正常。

### parser / queries

全部由 Nix 提供（`home/wzy/core/nvim.nix` 的 `nvimTreesitterParsers`）：

- parser ← nixpkgs `tree-sitter-grammars.*`（Hydra 二进制缓存预编译）
- queries ← 钉版 nvim-treesitter 的 `runtime/queries/<lang>`

目前包含 16 种语言：`bash c css html javascript json lua markdown
markdown_inline nix python rust toml tsx typescript yaml`。新增语言在
`tsParsers` 里加一行、`tsQueryDirs` 里补上查询目录名，再 `nh os switch`；
不需要 `:TSInstall`，运行时不下载也不编译。旧的
`~/.local/share/nvim/site/{parser,queries}` 可删。

## 配色

静态 Catppuccin Mocha（`catppuccin-nvim`，nixpkgs 包）：
`require('catppuccin').setup({ flavour = 'mocha', default_integrations = false,
integrations = { fzf = true, which_key = true } })` + `:colorscheme catppuccin`。
lualine 用 `theme = 'auto'`（匹配 catppuccin-mocha 自带主题）。不跟 Noctalia
同步；想换配色改 `plugins.lua` 里的 `flavour`（latte/frappe/macchiato/mocha）。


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

- **更新插件**：改 `home/wzy/core/nvim.nix` 里对应插件的 `rev` 和 `hash`
  （`nix flake prefetch --json github:owner/repo/<rev>` 取 hash）→ `nh os switch`。
- **加插件**：在 `home/wzy/core/nvim.nix` 的 `plugins` 里加一个 `mkPlugin { ... }`。
- **删插件**：从 `home/wzy/core/nvim.nix` 的 `plugins` 列表删掉。
- **加 treesitter 语言**：改 `nvim.nix` 的 `tsParsers` / `tsQueryDirs`。
- `:checkhealth` 是排错第一步。

## 启动耗时

```
nvim --headless --startuptime /tmp/st.log -c 'qa!' ; grep STARTED /tmp/st.log
```

本机暖机后启动约 17 ms（冷缓存首次运行略慢，之后走 `~/.cache/nvim/luac`
字节码缓存）；配色为静态 Catppuccin Mocha。
