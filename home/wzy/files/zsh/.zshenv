# 环境变量层：所有 zsh（含非交互脚本）都会读取。

case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac

export FNM_NODE_DIST_MIRROR="https://cdn.npmmirror.com/binaries/node"
export RUSTUP_DIST_SERVER="https://rsproxy.cn"
export RUSTUP_UPDATE_ROOT="https://rsproxy.cn/rustup"

export EDITOR="${EDITOR:-nvim}"
export VISUAL="${VISUAL:-$EDITOR}"

if command -v bat >/dev/null 2>&1 && command -v col >/dev/null 2>&1; then
  export MANPAGER="sh -c 'col -bx | bat -l man -p'"
fi

# Claude/DeepSeek 环境变量；token 由 local.zsh 从私有文件读取
source "$ZDOTDIR/local.zsh"
