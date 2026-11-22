# ─────────────────────────────────────────────
# .zshenv —— 环境变量层
#
# 每条 zsh 都会执行本文件，包括脚本、`zsh -c`、子 shell。
# 因此这里只放环境变量，不放任何交互功能（提示符、键位、别名等
# 只对交互 shell 有意义的东西一律放 .zshrc）。
# ─────────────────────────────────────────────

# ~/.local/bin 前置；已存在则跳过，避免每层嵌套 shell 都追加一次
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac

# fnm 下载 Node.js 使用国内镜像
export FNM_NODE_DIST_MIRROR="https://cdn.npmmirror.com/binaries/node"

# rustup 工具链下载/自更新使用国内镜像（字节 rsproxy，与 cargo 镜像配套）
export RUSTUP_DIST_SERVER="https://rsproxy.cn"
export RUSTUP_UPDATE_ROOT="https://rsproxy.cn/rustup"

# 默认编辑器：git commit、crontab、sudo -e 等会读取。
# 用 ${EDITOR:-} 保留外部已指定的值，不强行覆盖。
export EDITOR="${EDITOR:-nvim}"
export VISUAL="${VISUAL:-$EDITOR}"

# man 手册用 bat 渲染。
# 必须经过 col -bx：man 输出里的退格加粗控制字符不滤掉，bat 会原样显示
# 成 "NNAAMMEE" 这种叠字。bat 不存在时保持 man 默认行为。
if command -v bat >/dev/null 2>&1 && command -v col >/dev/null 2>&1; then
  export MANPAGER="sh -c 'col -bx | bat -l man -p'"
fi
