# 本机 Claude Code / DeepSeek 环境变量。
# 这个文件由 Nix 管理；API key 不在这里，仍从私有文件读取。

export ANTHROPIC_BASE_URL="https://api.deepseek.com/anthropic"
export ANTHROPIC_MODEL='deepseek-flash[1m]'
export ANTHROPIC_DEFAULT_OPUS_MODEL='deepseek-flash[1m]'
export ANTHROPIC_DEFAULT_SONNET_MODEL='deepseek-flash[1m]'
export ANTHROPIC_DEFAULT_HAIKU_MODEL='deepseek-flash'
export CLAUDE_CODE_SUBAGENT_MODEL='deepseek-flash'
export CLAUDE_CODE_EFFORT_LEVEL=max
export CLAUDE_CODE_AUTO_COMPACT_WINDOW=786432

if [[ -r "$HOME/.config/secrets/anthropic.key" ]]; then
  export ANTHROPIC_AUTH_TOKEN="$(<"$HOME/.config/secrets/anthropic.key")"
fi
