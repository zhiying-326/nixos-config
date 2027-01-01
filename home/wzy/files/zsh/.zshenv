# 环境变量层：所有 zsh（含非交互脚本）都会读取。

# 跳过 NixOS 生成的全局 /etc/zshrc（以及 /etc/zprofile、/etc/zlogin）：
# 它在 ~/.zshrc 之前又跑一次 compinit、`hostname --fqdn`、dircolors、
# prompt suse，和 home-manager 的配置完全重复（实测省 ~40ms）。
# 注意 /etc/zshenv 在 ~/.zshenv 之前已读，不受影响（NixOS 环境与 fpath 仍在）。
setopt no_global_rcs

case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac

export FNM_NODE_DIST_MIRROR="https://cdn.npmmirror.com/binaries/node"

if command -v bat >/dev/null 2>&1 && command -v col >/dev/null 2>&1; then
  export MANPAGER="sh -c 'col -bx | bat -l man -p'"
fi
