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

# 登录 shell（TTY / SSH login）兜底 NH_FLAKE：HM 生成的 .zshenv 只在非 login
# 时 source hm-session-vars.sh（NH_FLAKE 在那里），而上面的 no_global_rcs
# 又跳过了 /etc/zprofile，否则 TTY 里 `nh os switch` 会回退 /etc/nixos。
# 不写系统级 environment.sessionVariables：其中的 `#` 会被 pam_env 当注释，
# 导致每次登录报 Unterminated quoted string。
if [[ -z "${NH_FLAKE-}" ]]; then
  export NH_FLAKE="$HOME/nixos-config#${HOST}"
fi
