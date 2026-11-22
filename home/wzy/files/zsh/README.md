# zsh 配置

极简 zsh 配置，全部放在 `~/.config/zsh` 下（`ZDOTDIR` 重定向）。不依赖第三方插件管理器。

## 文件

| 文件 | 作用 |
|---|---|
| `zshenv.bootstrap` | 启动引导：把 `ZDOTDIR` 指到本目录。**装成 `~/.zshenv` 或 `/etc/zsh/zshenv`** |
| `.zshenv` | 环境变量层，每条 shell 都读（`PATH`、`EDITOR`、`MANPAGER`） |
| `.zshrc` | 交互层：历史、补全、fzf、zoxide、别名、提示符、插件 |
| `starship.toml` | starship 的官方 nerd-font 图标预设（布局保持默认） |
| `local.zsh` | 本机私有覆盖，已 gitignore |
| `plugins/` | 插件仓库，已 gitignore |

## 依赖

```bash
# Arch
sudo pacman -S zsh starship eza bat fd fzf zoxide ripgrep neovim yazi
```

全部可选：缺任何一个只会降低功能，不会导致启动报错（见 `.zshrc` 里的检测）。

还需要一个 Nerd Font 才能显示 `starship.toml` 里的图标（本机用 `Maple Mono NF CN`）。

## 部署

```bash
git clone <本仓库> ~/.config/zsh

# 二选一：
sudo install -m644 ~/.config/zsh/zshenv.bootstrap /etc/zsh/zshenv   # 系统级（推荐）
# 或者无需 sudo：cp ~/.config/zsh/zshenv.bootstrap ~/.zshenv

# 插件（目录被 gitignore，需单独拉取）
cd ~/.config/zsh
git clone --depth=1 https://github.com/zsh-users/zsh-autosuggestions plugins/zsh-autosuggestions
git clone --depth=1 https://github.com/zdharma-continuum/fast-syntax-highlighting plugins/fast-syntax-highlighting

chsh -s "$(command -v zsh)"
```

## 日常

```bash
zplugin-status   # 看插件有没有新版
zplugin-update   # 升级全部插件，并列出新增的提交
```

### 快捷键

| 键 | 作用 |
|---|---|
| `Ctrl+R` | 模糊搜索历史命令 |
| `Ctrl+T` | 模糊选文件，路径填进命令行（右侧 bat 预览） |
| `Alt+C` | 模糊选目录并 cd（右侧目录树） |
| `命令 **` + `Tab` | fzf 路径补全（必须先打 ** 才走 fzf 通道） |
| `y` | 打开 yazi，退出后 shell 跟着停在最后浏览的目录 |

### 配色

`fast-syntax-highlighting` 的配色全部用 **256 色索引**而不是颜色名或 `#hex`：
颜色名跟随终端主题的 16 色槽位（换主题就漂），`#hex` 会被 `zle` 降到 256 色。
注释里的 `#rrggbb` 是该索引对应的实际颜色。

## 设计约定

1. **可移植**：外部命令先检测再使用，缺失只降级。换机器即使没装 `starship` /
   `eza` / `bat` / `fzf`，shell 也能正常启动。
2. **有序**：`compinit` 先于依赖补全的代码；`fast-syntax-highlighting`
   必须最后加载，它接管 `zle`，后加载的 `bindkey` 会覆盖它。
3. **插件用 git 分支克隆**（不钉 tag），升级用 `zplugin-update`。
