{ pkgs, ... }:
let
  # 密钥统一存放在 gnome-keyring（登录密码加密，PAM 登录自动解锁）。
  # 录入（桌面终端里执行一次，交互式输入，不留 shell 历史）：
  #   secret-tool store --label='DeepSeek' provider deepseek
  # Claude Code 启动时通过 apiKeyHelper 动态取 key，
  # 密钥不进 shell 环境、不进 Nix store、不落明文文件。
  apiKeyHelper = pkgs.writeShellScript "claude-api-key-helper" ''
    exec ${pkgs.libsecret}/bin/secret-tool lookup provider deepseek
  '';
in
{
  # 非敏感配置声明式管理；env 块只注入 Claude Code 自己的会话。
  # Claude 的权限规则等运行时写入走 settings.local.json，不冲突。
  home.file.".claude/settings.json".text = builtins.toJSON {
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
    apiKeyHelper = "${apiKeyHelper}";
  };
}
