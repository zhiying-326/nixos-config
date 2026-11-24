{
  pkgs,
  lib,
  config,
  ...
}:
let
  # 密钥统一存放在 gnome-keyring（登录密码加密，PAM 登录自动解锁）。
  # 录入（桌面终端里执行一次，交互式输入，不留 shell 历史）：
  #   secret-tool store --label='DeepSeek' provider deepseek
  # Claude Code 启动时通过 apiKeyHelper 动态取 key，
  # 密钥不进 shell 环境、不进 Nix store、不落明文文件。
  # 用 profile 稳定路径（同 pi.nix）：种子文件不随升级重写，store 路径会被 GC。
  settingsJson = pkgs.writeText "claude-settings.json" (
    builtins.toJSON {
      env = {
        ANTHROPIC_BASE_URL = "https://api.deepseek.com/anthropic";
        ANTHROPIC_MODEL = "deepseek-flash[1m]";
        ANTHROPIC_DEFAULT_OPUS_MODEL = "deepseek-flash[1m]";
        ANTHROPIC_DEFAULT_SONNET_MODEL = "deepseek-flash[1m]";
        ANTHROPIC_DEFAULT_HAIKU_MODEL = "deepseek-flash";
        CLAUDE_CODE_SUBAGENT_MODEL = "deepseek-flash";
        CLAUDE_CODE_EFFORT_LEVEL = "max";
        CLAUDE_CODE_AUTO_COMPACT_WINDOW = "786432";
      };
      apiKeyHelper = "${config.home.profileDirectory}/bin/secret-tool lookup provider deepseek";
    }
  );
in
{
  # 种子模式而非只读链接：/plugin、/config 等运行时会写 settings.json，
  # 只读 store 链接会撞 EROFS（pi auth.json 同款问题）。
  # 改默认配置后想重新播种，先删本地 ~/.claude/settings.json 再激活。
  home.activation.seedClaudeSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    cfg="$HOME/.claude/settings.json"
    if [ -L "$cfg" ] || [ ! -s "$cfg" ]; then
      ${pkgs.coreutils}/bin/mkdir -p "$HOME/.claude"
      ${pkgs.coreutils}/bin/rm -f "$cfg"
      ${pkgs.coreutils}/bin/install -m644 ${settingsJson} "$cfg"
    fi
  '';
}
