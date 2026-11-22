# ─────────────────────────────────────────────────────────────
# ~/.config/zsh/.zshrc —— 交互层（只在交互式 shell 里执行）
#
# 本目录的文件分工：
#   .zshenv       环境变量层，每条 shell 都读（含脚本、非交互）
#   .zshrc        交互层，也就是本文件
#   starship.toml starship 官方 nerd-font 图标预设（保持默认布局）
#   plugins/      git 克隆的插件，已被 .gitignore 排除
#   local.zsh     本机私有覆盖，已被 .gitignore 排除
#
# 前置条件：ZDOTDIR 必须指向本目录。由仓库里的 zshenv.bootstrap 负责，
#   装到 /etc/zsh/zshenv（首选）或 ~/.zshenv（无 sudo 时的替代）。见 README。
#
# 两条硬性约定：
#   1. 可移植 —— 外部命令一律先检测再用，缺失只降级、不报错。换台机器
#      即使没装 starship / eza / bat / fzf，shell 也能正常启动。
#   2. 有序   —— compinit 先于依赖补全的代码；语法高亮插件必须最后加载，
#      因为它要接管整个行编辑器（zle），后加载的 bindkey 会覆盖它。
# ─────────────────────────────────────────────────────────────


# ─── 1. 历史 ─────────────────────────────────────────────────
# 放到 XDG state 而不是 $HOME；父目录不存在时 mkdir，否则写历史会静默失败
HISTFILE="${XDG_STATE_HOME:-$HOME/.local/state}/zsh/history"
HISTSIZE=50000
SAVEHIST=50000
mkdir -p "${HISTFILE:h}" 2>/dev/null

setopt APPEND_HISTORY        # 追加写，不覆盖上一次的记录
setopt SHARE_HISTORY         # 多个终端共享同一份历史
setopt HIST_IGNORE_ALL_DUPS  # 重复命令只保留最新一条
setopt HIST_IGNORE_SPACE     # 空格开头的命令不记录（临时密码等）
setopt HIST_REDUCE_BLANKS    # 压掉命令里的多余空格
setopt HIST_FIND_NO_DUPS     # 上下翻历史时跳过重复项，不会来回撞同一条


# ─── 2. Shell 行为 ───────────────────────────────────────────
setopt AUTOCD               # 直接输目录名即 cd，不用打 cd
setopt NOBEEP               # 出错不响铃
setopt INTERACTIVE_COMMENTS # 命令行里也能写 # 注释
setopt NO_FLOW_CONTROL      # Ctrl+S 不再冻结终端（误按不用 Ctrl+Q 救）
setopt COMPLETE_IN_WORD     # 光标在词中间也能补全
setopt ALWAYS_TO_END        # 补全后光标自动跳到词尾

# 命令名打错时提示纠正：zsh: correct 'gti' to 'git' [nyae]?
# 只纠命令名，不碰参数（那是 CORRECT_ALL，连 ls /tmpp 都会拦，日常太烦）。
# 只在交互式命令行生效，脚本和 $(...) 里不受影响；候选只来自 $PATH/builtin/
# 别名/函数，名字差太远时不会提示（那时候只能退原样跑，走 command not found）。
# 按 n 照原样跑、y 改成候选跑、a 整行废弃、e 退回编辑。
setopt CORRECT              # 拼写纠正（别名 spelling correction）


# ─── 3. 键位 ─────────────────────────────────────────────────
# 必须显式指定 emacs 键位。zsh 默认会在启动时看 $EDITOR/$VISUAL：
# 值里含 "vi" 就把主键位表切成 viins（nvim / vim / vi 都会触发），
# 于是 Alt+B、Alt+F、Ctrl+Backspace 全部变成 undefined-key，
# 而配置里一个字都没提 vi —— 这种隐式切换很容易让人以为终端坏了。
bindkey -e

# Home / End / Delete / Ctrl+←→。zsh 不会从 terminfo 自动绑这几个，
# 默认全是 undefined-key。同一个键在不同终端发的序列不一样，所以都绑上：
#   kitty 的 terminfo：khome=\EOH  kend=\EOF  kdch1=\E[3~
#   xterm 常见序列：   ^[[H      ^[[F      ^[[3~（Home/End 也可能是 ^[[1~ / ^[[4~）
#   Ctrl+方向键没有 terminfo 条目，序列在各终端里基本一致，直接写死
bindkey '\eOH'    beginning-of-line    # Home
bindkey '^[[H'    beginning-of-line    # Home（xterm）
bindkey '^[[1~'   beginning-of-line    # Home（linux console 风格）
bindkey '\eOF'    end-of-line          # End
bindkey '^[[F'    end-of-line          # End（xterm）
bindkey '^[[4~'   end-of-line          # End（linux console 风格）
bindkey '^[[3~'   delete-char          # Delete
bindkey '^[[1;5C' forward-word         # Ctrl+→
bindkey '^[[1;5D' backward-word        # Ctrl+←


# ─── 4. 补全 ─────────────────────────────────────────────────
# zcompdump 缓存到 XDG cache：首次全量构建约 160ms，之后约 11ms
ZCOMPDUMP="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump"
mkdir -p "${ZCOMPDUMP:h}" 2>/dev/null
autoload -Uz compinit && compinit -d "$ZCOMPDUMP"

zstyle ':completion:*' menu select                       # 候选列表可上下选择
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'   # 小写输入匹配大写目录

# 候选列表按类型分组并显示标题（目录 / 可执行文件 / 别名 ...）。
# 标题颜色必须给数字：%F{magenta} 发的是 ANSI 35，而终端主题把 35 号槽位
# 改成 #723339（暗棕），在深色背景上等于看不见 —— 实测标题是隐形的。
zstyle ':completion:*' group-name ''
zstyle ':completion:*:descriptions' format '%B%F{176}%d%f%b'

# 候选列表配色。前提是 LS_COLORS 有值：Arch 不自带 /etc/DIR_COLORS，
# 必须用 dircolors 生成，否则 list-colors 指向空数组、完全没有颜色。
# 只在 TERM 可用时生成；非 tty 场景下拿不到就不生成，只是没颜色，不影响功能。
if (( $+commands[dircolors] )) && [[ -n "${TERM-}" && ${TERM-} != dumb ]]; then
  eval "$(dircolors -b 2>/dev/null)"
fi

# dircolors 只输出 ANSI 色名（di=01;34 这种），而 ANSI 槽位被终端主题改过：
# 本机 dank 主题里 34 是粉、32 是淡黄、35 是暗棕。补全菜单里最常看的几种
# 改写成 256 色索引，跟命令行高亮同一套色；其余条目保持 dircolors 原样。
# 这里是字面替换，换了 coreutils 版本后 dircolors 若改了写法就会静默失效 ——
# 届时用 `TERM=xterm-256color dircolors -b` 看实际值再改这几行。
if [[ -n "${LS_COLORS-}" ]]; then
  LS_COLORS="${LS_COLORS//di=01;34/di=38;5;211}"   # 目录   粉（同 path）
  LS_COLORS="${LS_COLORS//ln=01;36/ln=38;5;73}"    # 符号链接 青灰（同选项）
  LS_COLORS="${LS_COLORS//ex=01;32/ex=38;5;78}"    # 可执行 绿（同命令）
  LS_COLORS="${LS_COLORS//so=01;35/so=38;5;140}"   # 套接字 紫（暗棕看不见）
  zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
fi

# 补全命令时复用哈希表，避免每次都重扫 $PATH（装了新命令仍能被找到）
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompcache"


# ─── 5. fzf：Ctrl+R 历史 / Ctrl+T 文件 / Alt+C 目录 / **<Tab> 补全 ──
# 仅在真终端加载：fzf 脚本会保存并还原全部 option，非 tty 时无法还原
# `zle`，会打印 "can't change option: zle"（zsh -i -c 会踩到）
if [[ -o interactive && -t 1 ]]; then
  # 各发行版放置路径不同，按顺序找第一个存在的
  for _fzf in /usr/share/fzf/key-bindings.zsh \
              /usr/share/doc/fzf/examples/key-bindings.zsh \
              "$HOME/.fzf/shell/key-bindings.zsh"; do
    [[ -r $_fzf ]] && { source $_fzf; break }
  done
  # completion.zsh 提供 **<Tab> 模糊路径补全，和 key-bindings 是两个文件
  for _fzf in /usr/share/fzf/completion.zsh \
              /usr/share/doc/fzf/examples/completion.zsh \
              "$HOME/.fzf/shell/completion.zsh"; do
    [[ -r $_fzf ]] && { source $_fzf; break }
  done
  unset _fzf
fi

if (( $+commands[fd] )); then
  export FZF_DEFAULT_COMMAND='fd --type f --hidden --strip-cwd-prefix'
fi

# ── 预览：只在"挑文件"的场景有意义 ──────────────────────────
# 不能写进 FZF_DEFAULT_OPTS —— 那是所有 fzf 调用共用的，包括 Ctrl+R 历史搜索。
# 历史项是一条命令字符串，fzf 会把它塞进 {}，bat 就当文件名去打开，于是右边
# 60% 宽全是这一行红字（真实测到的）：
#   [bat error]: 'git status -sb': No such file or directory (os error 2)
# 正确位置是各控件自己的 *_OPTS：fzf 会把它们追加在 DEFAULT_OPTS 之后。
#   目录 → 目录树；文件 → bat 高亮内容（bat 缺了就退化 head）
_fzf_dir='ls -A --group-directories-first --color=always'
if (( $+commands[eza] )); then
  _fzf_dir='eza --tree --level=2 --icons=auto --color=always --group-directories-first'
fi
if (( $+commands[bat] )); then
  _fzf_file='bat --color=always --style=numbers --line-range=:200'
elif (( $+commands[batcat] )); then
  _fzf_file='batcat --color=always --style=numbers --line-range=:200'
else
  _fzf_file='head -n 100'
fi
# 同一条预览命令兼顾两种条目：目录显示树，文件显示内容
_fzf_preview="if [ -d {} ]; then $_fzf_dir {}; else $_fzf_file {}; fi"

export FZF_DEFAULT_OPTS='--height=60% --layout=reverse --border=rounded'
export FZF_CTRL_T_OPTS="--preview='$_fzf_preview' --preview-window=right:60%"   # 文件
export FZF_ALT_C_OPTS="--preview='$_fzf_dir {}' --preview-window=right:50%"    # 目录
export FZF_COMPLETION_OPTS="--preview='$_fzf_preview' --preview-window=right:50%"  # **<Tab> 路径补全
# 历史搜索不需要预览（选中项本身就是一条命令）。这行也是兜底：以后谁又往
# FZF_DEFAULT_OPTS 里加了 --preview，Ctrl+R 这里也会把它关掉。
export FZF_CTRL_R_OPTS='--preview-window=hidden'
unset _fzf_dir _fzf_file _fzf_preview


# ─── 6. 工具钩子：zoxide 跳转 / fnm 切 Node 版本 ─────────────
# 两者套路相同：命令存在才初始化，没装的机器不报错。eval 生成的都是
# 交互功能（补全、chpwd 钩子），所以放 .zshrc 而非 .zshenv。

# zoxide：z 目录名 智能跳转
if (( $+commands[zoxide] )); then
  eval "$(zoxide init zsh)"
fi

# fnm：cd 进带 .node-version / .nvmrc 的目录时自动切换 Node 版本。
# --version-file-strategy=recursive：默认 local 只看当前目录，在项目子目录里
# 找不到上层的版本文件；recursive 会向上找到仓库根，等价于 nvm 的行为。
if (( $+commands[fnm] )); then
  eval "$(fnm env --use-on-cd --version-file-strategy=recursive --shell zsh)"
fi

# ─── 7. 别名 ─────────────────────────────────────────────────
# 每条都先确认目标命令存在；环境里没有就保持原生行为，不产生坏别名
#
# 注意不给 grep 设别名。rg 的选项和 grep 不兼容且会静默出错：
#   grep -r 递归        → rg -r 是 --replace（匹配被替换成参数）
#   grep -E 扩展正则    → rg 直接报错
#   grep --include=*.c  → rg 不认
# 另外 rg 默认跳过 .gitignore 里的文件，grep 不会。想用 rg 直接敲 rg。
if (( $+commands[eza] )); then
  alias ls='eza --icons=auto'
  alias ll='eza -lh --icons=auto --git'
  alias la='eza -lah --icons=auto --git'
  alias tree='eza --tree --icons=auto'
elif (( $+commands[exa] )); then
  alias ls='exa' ll='exa -lh' la='exa -lah' tree='exa --tree'
fi

# cat 用 bat：必须 --paging=never，否则输出到 tty 时 bat 会进分页器，
# cat bigfile 直接卡在 pager 里，和 cat 的语义完全不同。
# 不加 --style=plain：保留行号和语法高亮，人工查看时更有用；
# 管道场景 bat 自动关掉装饰（非 tty 输出）。
if (( $+commands[bat] )); then
  alias cat='bat --paging=never'
fi

if (( $+commands[nvim] )); then
  alias vim='nvim'
  # NixOS 不安装 vim/vi，保留 vi 习惯
  alias vi='nvim'
fi

alias df='df -h'
alias -- -='cd -'          # -- 防止 - 被当成选项解析


# ─── 8. 函数 ─────────────────────────────────────────────────
# y —— 用 yazi 浏览，退出时把停留的目录带回当前 shell（不用再手动 cd）。
# 原理：--cwd-file 让 yazi 在退出时把最终路径写进临时文件；读完删掉。
# 实测（yazi 26.9.1）：文件内容就是路径本身，结尾既没有换行也没有 NUL，
# 所以 read -d '' 一定读不到分隔符、返回非零 —— 这是正常的，只看 $cwd 有没有值。
# 只有当路径存在、且和当前目录不同才 cd，避免无谓的 cd 触发钩子。
function y() {
  local tmp cwd
  # 拿不到临时文件时不要硬跑：yazi 收到空的 --cwd-file= 会直接报错退出
  # （实测：error: a value is required）。退化成普通启动，至少还能浏览。
  if ! tmp="$(mktemp -t "yazi-cwd.XXXXXX" 2>/dev/null)"; then
    print -u2 "y: 创建临时文件失败，yazi 照常打开，但退出后不会切换目录"
    command yazi "$@"
    return
  fi
  command yazi "$@" --cwd-file="$tmp"
  IFS= read -r -d '' cwd < "$tmp"
  [ -n "$cwd" ] && [ "$cwd" != "$PWD" ] && [ -d "$cwd" ] && builtin cd -- "$cwd" || builtin true
  command rm -f -- "$tmp"
}


# ─── 9. 提示符 ───────────────────────────────────────────────
# starship.toml 用的是官方 nerd-font 图标预设，布局保持 starship 默认
if [[ -r "$ZDOTDIR/starship.toml" ]]; then
  export STARSHIP_CONFIG="$ZDOTDIR/starship.toml"
fi

if (( $+commands[starship] )); then
  eval "$(starship init zsh)"
else
  PROMPT='%B%F{211}%~%f%b %# '   # 退化为内置提示符：路径 + 提示符（211 是粉，不用 magenta）
fi


# ─── 10. 插件加载器 ──────────────────────────────────────────
# 不引第三方插件管理器：仓库由 git 克隆，这里只负责 source。
PLUGIN_DIR="${ZDOTDIR:-$HOME/.config/zsh}/plugins"

# 用法：_zplugin 用户/仓库名
_zplugin() {
  local repo=$1 name=${1:t}
  local pdir="$PLUGIN_DIR/$name"   # 别叫 path：zsh 里 path 与 $PATH 是绑定数组
  if [[ ! -r "$pdir/$name.plugin.zsh" ]]; then
    print -u2 "插件缺失: $name"
    print -u2 "  git clone --depth=1 https://github.com/$repo \"$pdir\""
    return 1
  fi
  source "$pdir/$name.plugin.zsh"
}


# ─── 11. 插件升级（跟踪上游分支，不钉 tag）───────────────────
# 只看有没有新版，不改动任何文件
zplugin-status() {
  local d b cur new   # local 声明放在循环外：zsh 的 local 是函数作用域，
                      # 未开 TYPESET_SILENT 时在循环里重复声明会打印旧值
  for d in "$PLUGIN_DIR"/*/; do
    [[ -d "$d/.git" ]] || continue
    b=$(git -C "$d" symbolic-ref --short -q HEAD)
    if [[ -z "$b" ]]; then
      print -r -- "${d:t}  跳过（不在分支上）"
      continue
    fi
    git -C "$d" fetch -q origin "$b" 2>/dev/null
    cur=$(git -C "$d" rev-parse --short HEAD)
    new=$(git -C "$d" rev-parse --short "origin/$b" 2>/dev/null)
    if [[ -z "$new" ]]; then
      print -r -- "${d:t}  无法读取远端（网络问题？）"
    elif [[ $cur == $new ]]; then
      print -r -- "${d:t}  已最新 ($cur)"
    else
      print -r -- "${d:t}  $cur → $new  ($(git -C "$d" rev-list --count "HEAD..origin/$b") 个新提交)"
    fi
  done
}

# 升级全部插件，并列出每个进了哪些提交
zplugin-update() {
  local d b old new url
  for d in "$PLUGIN_DIR"/*/; do
    [[ -d "$d/.git" ]] || continue
    b=$(git -C "$d" symbolic-ref --short -q HEAD)
    if [[ -z "$b" ]]; then
      print -r -- "${d:t}  跳过（不在分支上）"
      continue
    fi
    old=$(git -C "$d" rev-parse --short HEAD)
    if git -C "$d" pull -q --ff-only origin "$b" 2>/dev/null; then
      new=$(git -C "$d" rev-parse --short HEAD)
      if [[ $old == $new ]]; then
        print -r -- "${d:t}  已最新 ($old)"
      else
        print -r -- "${d:t}  $old → $new"
        git -C "$d" log --oneline --no-decorate "$old..$new" 2>/dev/null | head -10 | sed 's/^/    /'
      fi
    else
      url=$(git -C "$d" remote get-url origin)
      print -u2 "${d:t}  升级失败（上游改写了历史），重新克隆："
      print -u2 "  rm -rf \"$d\" && git clone \"$url\" \"$d\""
    fi
  done
}


# ─── 12. 插件本体 ────────────────────────────────────────────
# 自动建议的配置变量必须在 source 之前设：插件内部用 ${+VAR} 判断是否
# 已有值，先设才不会被它的默认值顶掉
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=241'       # 建议文字灰，比正文暗一档但看得清
ZSH_AUTOSUGGEST_STRATEGY=(history completion)  # 先查历史，没有再取补全结果
ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=40             # 命令行过长不再建议，防卡顿
_zplugin zsh-users/zsh-autosuggestions

# 语法高亮最后加载：它接管 zle，之前的 bindkey 会被它重置
_zplugin zdharma-continuum/fast-syntax-highlighting

# fsh 的配色数组由插件自己创建，所以要在 source 之后设；加载失败时跳过。
#
# 全部用 256 色索引，不写颜色名也不写 #hex：
#   颜色名走终端的 16 色槽位，换主题时槽位一变配色就漂；
#   #hex 会被 zle 降到 256 色再显示（实测 fg=#00cd00 显示成 #00d700）。
# 索引是绝对的。注释里的 #rrggbb 是该索引对应的实际颜色，方便对照改色。
if (( ${+FAST_HIGHLIGHT_STYLES} )); then
  # 命令位：绿，唯一加粗的一类，视线先落在命令上
  FAST_HIGHLIGHT_STYLES[command]='fg=78,bold'          # #5fd787
  FAST_HIGHLIGHT_STYLES[alias]='fg=78'                 # 别名跟命令同色
  FAST_HIGHLIGHT_STYLES[builtin]='fg=78'               # cd / set 等内建
  FAST_HIGHLIGHT_STYLES[function]='fg=78'              # 自定义函数
  FAST_HIGHLIGHT_STYLES[hashed-command]='fg=78'        # 走哈希表的命令
  FAST_HIGHLIGHT_STYLES[suffix-alias]='fg=78'
  # sudo / doas / command / exec / noglob —— 命令之前的包装词，压暗一档，
  # 免得和后面真正的命令撞成两个绿
  FAST_HIGHLIGHT_STYLES[precommand]='fg=65'            # #5f875f

  # 关键字：紫（if / then / [[ ... ]]）
  FAST_HIGHLIGHT_STYLES[reserved-word]='fg=176'        # #d787d7
  FAST_HIGHLIGHT_STYLES[subcommand]='fg=176'

  # 路径：粉
  FAST_HIGHLIGHT_STYLES[path]='fg=211'                 # #ff87af
  FAST_HIGHLIGHT_STYLES[path-to-dir]='fg=211,underline'   # 存在的目录加下划线

  # 选项与重定向：青灰，最不抢眼的一档
  FAST_HIGHLIGHT_STYLES[single-hyphen-option]='fg=73'  # #5fafaf
  FAST_HIGHLIGHT_STYLES[double-hyphen-option]='fg=73'
  FAST_HIGHLIGHT_STYLES[redirection]='fg=73'           # 2>&1  >  <

  # 引号内文本：米黄（单引号 / 双引号 / $'...' 一致）
  FAST_HIGHLIGHT_STYLES[single-quoted-argument]='fg=187'   # #d7d7af
  FAST_HIGHLIGHT_STYLES[double-quoted-argument]='fg=187'
  FAST_HIGHLIGHT_STYLES[dollar-quoted-argument]='fg=187'

  # 变量：紫，比关键字暗一档（$HOME / ${VAR}）
  FAST_HIGHLIGHT_STYLES[variable]='fg=140'             # #af87d7

  # glob：橙，跟字符串米黄分开（*.c  /  ~/**/*.zsh）
  FAST_HIGHLIGHT_STYLES[globbing]='fg=180'             # #d7af87
  FAST_HIGHLIGHT_STYLES[globbing-ext]='fg=179'         # #d7af5f

  # 注释：中灰。默认的 black 在深色主题里等于背景色，会整段消失
  FAST_HIGHLIGHT_STYLES[comment]='fg=245'              # #8a8a8a

  # 报错：红。语法错 / 不存在的命令都走这里，必须醒目
  FAST_HIGHLIGHT_STYLES[unknown-token]='fg=203,bold'   # #ff5f5f
  FAST_HIGHLIGHT_STYLES[incorrect-subtle]='fg=203'
  FAST_HIGHLIGHT_STYLES[matherr]='fg=203'

  # 杂项
  FAST_HIGHLIGHT_STYLES[commandseparator]='fg=243'     # | ; & 分隔符，压暗
  FAST_HIGHLIGHT_STYLES[subtle-separator]='fg=243'
  FAST_HIGHLIGHT_STYLES[history-expansion]='fg=176'    # !! / !$ 等
  FAST_HIGHLIGHT_STYLES[back-dollar-quoted-argument]='fg=73'
  FAST_HIGHLIGHT_STYLES[back-or-dollar-double-quoted-argument]='fg=73'
  FAST_HIGHLIGHT_STYLES[mathvar]='fg=140'
  FAST_HIGHLIGHT_STYLES[mathnum]='fg=187'
  FAST_HIGHLIGHT_STYLES[exec-descriptor]='fg=179'
  FAST_HIGHLIGHT_STYLES[assign-array-bracket]='fg=78'
  FAST_HIGHLIGHT_STYLES[correct-subtle]='fg=78'
  FAST_HIGHLIGHT_STYLES[bracket-level-1]='fg=211,bold'
  FAST_HIGHLIGHT_STYLES[bracket-level-2]='fg=176,bold'
  FAST_HIGHLIGHT_STYLES[bracket-level-3]='fg=73,bold'
fi


# ─── 13. 本机私有覆盖（不进版本库）───────────────────────────
[[ -r "$ZDOTDIR/local.zsh" ]] && source "$ZDOTDIR/local.zsh"
