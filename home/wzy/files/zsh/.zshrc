# 交互层。插件、补全、fzf、zoxide、yazi、starship 都由 home-manager/Nix 管理。
# 这里只保留少量 zsh 本身的设置。

bindkey -e

# Home / End / Delete / Ctrl+左右（kitty 与常见 xterm 序列）
bindkey '\eOH'    beginning-of-line
bindkey '^[[H'    beginning-of-line
bindkey '^[[1~'   beginning-of-line
bindkey '\eOF'    end-of-line
bindkey '^[[F'    end-of-line
bindkey '^[[4~'   end-of-line
bindkey '^[[3~'   delete-char
bindkey '^[[1;5C' forward-word
bindkey '^[[1;5D' backward-word

# 补全菜单与大小写不敏感匹配
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'
zstyle ':completion:*' group-name ''
zstyle ':completion:*:descriptions' format '%B%F{176}%d%f%b'

# fnm：进入带 .node-version / .nvmrc 的目录自动切 Node 版本
if (( $+commands[fnm] )); then
  eval "$(fnm env --use-on-cd --version-file-strategy=recursive --shell zsh)"
fi
