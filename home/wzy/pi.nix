{ pkgs, ... }:
let
  # pi 原生支持 auth.json 的 key 写 "!command"：首次需要时执行取输出，
  # 明文不落盘。统一从 gnome-keyring 取（录入见 claude.nix 注释）。
  # 用 store 路径，不依赖会话 PATH。
  keyFrom = name: "!${pkgs.libsecret}/bin/secret-tool lookup provider ${name}";
in
{
  # 文件里只有命令引用、无明文密钥，可声明式管理。
  # 注意：/login /logout 会写 auth.json，只读链接下会失败——
  # 增删 provider 请改本文件；确需运行时写入时再换种子模式。
  home.file.".pi/agent/auth.json".text = builtins.toJSON {
    deepseek = { type = "api_key"; key = keyFrom "deepseek"; };
    minimax-cn = { type = "api_key"; key = keyFrom "minimax"; };
    qwen-token-plan-cn = { type = "api_key"; key = keyFrom "qwen"; };
    xiaomi-token-plan-cn = { type = "api_key"; key = keyFrom "mimo"; };
  };
}
