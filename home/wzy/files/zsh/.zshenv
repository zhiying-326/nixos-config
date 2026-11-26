# 环境变量层：所有 zsh（含非交互脚本）都会读取。

case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac

export FNM_NODE_DIST_MIRROR="https://cdn.npmmirror.com/binaries/node"
export RUSTUP_DIST_SERVER="https://rsproxy.cn"
export RUSTUP_UPDATE_ROOT="https://rsproxy.cn/rustup"

if command -v bat >/dev/null 2>&1 && command -v col >/dev/null 2>&1; then
  export MANPAGER="sh -c 'col -bx | bat -l man -p'"
fi

# 本机临时覆盖（当前仅占位）；Claude/DeepSeek 配置见 ~/.claude/settings.json
source "${ZDOTDIR:-$HOME/.config/zsh}/local.zsh"
