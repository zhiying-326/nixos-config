{
  pkgs,
  lib,
  config,
  ...
}:
let
  # pi 原生支持 auth.json 的 key 写 "!command"：首次需要时执行取输出，
  # 明文不落盘。统一从 gnome-keyring 取（录入见 claude.nix 注释）。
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
      qwen-token-plan-cn = {
        type = "api_key";
        key = keyFrom "qwen";
      };
      xiaomi-token-plan-cn = {
        type = "api_key";
        key = keyFrom "mimo";
      };
    }
  );

  seed = import ./lib/seed.nix { inherit pkgs; };

  # pi-hermes-memory 版本升级改这里，switch 后 pi update --extensions（或 /reload）。
  hermesMemoryVersion = "0.13.0";
in
{
  # 不能用只读 store 链接：pi 的凭据锁加在符号链接解析后的真实路径上
  # （auth-storage.js，issue #11655），store 只读会导致 /model 等报 EROFS。
  # 种子模式：首次激活复制为可写文件（无明文密钥）。
  # 注意：对这 4 个 provider 不要用 /login（会明文写入 key 并覆盖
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
    source = ./files/pi/mmx-web-search.ts;
    force = true;
  };

  # pi-hermes-memory（持久记忆 + 会话搜索，npm 包，含 better-sqlite3 原生依赖）。
  # 不种子插件本体：由 pi 包管理器安装到 ~/.pi/agent/npm 并负责依赖/更新；
  # 记忆数据（~/.pi/agent/pi-hermes-memory/、sessions.db）是运行时状态。
  # 声明式做法：把 packages 声明幂等合并进 settings.json，pi 启动时自动安装
  # （首次需网络；失败会警告并在下次启动//reload 重试）。
  # settings.json 由 pi 自己写（defaultModel 等），不能整文件种子或只读链接，
  # 故只合并 packages 条目、保留其余字段。pi remove 移除后下次 switch 会加回。
  #
  # npmCommand：pi 装 npm 包默认 spawn PATH 上的 npm（即 fnm 的），nix wrapper
  # 不带 npm。这里固定用 pkgs.nodejs 的 npm（与 pi 运行时同一 node 推导，
  # shebang 已被 nixpkgs patch 成 store 绝对路径），装包不依赖 fnm/系统 Node。
  # 此字段由配置声明式接管，每次激活重写（store 路径随 nixpkgs 更新）。
  home.activation.piPackages = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    f="$HOME/.pi/agent/settings.json"
    ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$f")"
    [ -s "$f" ] || echo '{}' > "$f"
    ${pkgs.jq}/bin/jq --arg pkg "npm:pi-hermes-memory@${hermesMemoryVersion}" \
      --arg npm "${pkgs.nodejs}/bin/npm" \
      '.packages = ((.packages // [])
        # 先剔除 pi-hermes-memory 的其它版本（字符串或对象条目），
        # 否则改版本号只会追加新条目，旧版本仍被 pi 优先加载。
        | map(select(
            (if type == "object" then .source else . end) as $s
            | ($s | startswith("npm:pi-hermes-memory@") | not) or $s == $pkg))
        | if any(.[]; . == $pkg or (type == "object" and .source == $pkg))
          then . else . + [$pkg] end)
      | .npmCommand = [$npm]' \
      "$f" > "$f.tmp" && ${pkgs.coreutils}/bin/mv "$f.tmp" "$f"
  '';
}
