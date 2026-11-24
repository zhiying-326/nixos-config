{ pkgs, lib, ... }:
let
  # pi 原生支持 auth.json 的 key 写 "!command"：首次需要时执行取输出，
  # 明文不落盘。统一从 gnome-keyring 取（录入见 claude.nix 注释）。
  # 用 store 路径，不依赖会话 PATH。
  keyFrom = name: "!${pkgs.libsecret}/bin/secret-tool lookup provider ${name}";

  authJson = pkgs.writeText "pi-auth.json" (builtins.toJSON {
    deepseek = { type = "api_key"; key = keyFrom "deepseek"; };
    minimax-cn = { type = "api_key"; key = keyFrom "minimax"; };
    qwen-token-plan-cn = { type = "api_key"; key = keyFrom "qwen"; };
    xiaomi-token-plan-cn = { type = "api_key"; key = keyFrom "mimo"; };
  });
in
{
  # 不能用只读 store 链接：pi 的凭据锁加在符号链接解析后的真实路径上
  # （auth-storage.js，issue #11655），store 只读会导致 /model 等报 EROFS。
  # 种子模式：首次激活复制为可写文件（无明文密钥），之后 /login /logout
  # 正常可用。仓库更新不会覆盖已有文件；想重新播种先删掉本地 auth.json。
  home.activation.seedPiAuth = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    auth="$HOME/.pi/agent/auth.json"
    if [ -L "$auth" ] || [ ! -s "$auth" ]; then
      ${pkgs.coreutils}/bin/mkdir -p "$HOME/.pi/agent"
      ${pkgs.coreutils}/bin/rm -f "$auth"
      ${pkgs.coreutils}/bin/install -m600 ${authJson} "$auth"
    fi
  '';
}
