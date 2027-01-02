{
  pkgs,
  lib,
  config,
  ...
}:
let
  # pi 原生支持 auth.json 的 key 写 "!command"：首次需要时执行取输出，
  # 明文不落盘。统一从 gnome-keyring 取（录入：secret-tool store --label='<名称>' provider <name>）。
  # 用 profile 稳定路径而非 store 路径：种子文件不会随升级重写，
  # store 路径在旧 generation 被 GC 后会失效。
  keyFrom = name: "!${config.home.profileDirectory}/bin/secret-tool lookup provider ${name}";

  authJson = pkgs.writeText "pi-auth.json" (
    builtins.toJSON {
      deepseek = {
        type = "api_key";
        key = keyFrom "deepseek";
      };
      minimax-cn = {
        type = "api_key";
        key = keyFrom "minimax";
      };
      xiaomi-token-plan-cn = {
        type = "api_key";
        key = keyFrom "mimo";
      };
    }
  );

  seed = import ../../../lib/seed.nix { inherit pkgs; };
in
{
  # 不能用只读 store 链接：pi 的凭据锁加在符号链接解析后的真实路径上
  # （auth-storage.js，issue #11655），store 只读会导致 /model 等报 EROFS。
  # 种子模式：首次激活复制为可写文件（无明文密钥）。
  # 注意：对这 3 个 provider 不要用 /login（会明文写入 key 并覆盖
  # !command 引用）和 /logout（连引用一起删）；换 key 用 secret-tool store，
  # 增删 provider 改本文件后删掉本地 auth.json 重新播种。
  # /login 只用于 OAuth 类登录（token 需 pi 自行刷新写盘）。
  home.activation.seedPiAuth = lib.hm.dag.entryAfter [ "writeBoundary" ] (seed {
    source = authJson;
    target = ".pi/agent/auth.json";
    mode = "600";
  });

  # pi 的默认网页搜索：全局扩展 web_search，底层走 mmx-cli（mmx search query），
  # 认证沿用 mmx 自己的 ~/.mmx 配置。只读链接即可：pi/jiti 只读扩展源码，
  # jiti 的 fsCache 回退到 tmpdir，不写扩展目录。
  # force：替换早期手动放置的同名副本。改动后 nh os switch，pi 里 /reload 生效。
  home.file.".pi/agent/extensions/mmx-web-search.ts" = {
    source = ../files/pi/mmx-web-search.ts;
    force = true;
  };
}
