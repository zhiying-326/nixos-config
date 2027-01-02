{ pkgs, ... }:
{
  # OpenCode CLI：主力 harness（重活、subagent、worktree、脚本化）；
  # Pi 保留极简定位（mmx 搜索 + hermes 记忆，后续换 Hindsight）。
  #
  # 账密：OpenCode Go 通过 `/connect` 登录，凭据存 ~/.local/share/opencode/opencode.db
  # （运行时状态，HM 不碰）；不要在 Nix store 里放 key。
  # 配置与本地插件用只读链接：
  #   ~/.config/opencode/opencode.jsonc          服务端配置（权限/搜索/更新）
  #   ~/.config/opencode/cli.json                CLI/TUI 设置（主题 catppuccin）
  #   ~/.config/opencode/AGENTS.md               全局协作规则
  #   ~/.config/opencode/plugins/mmx-websearch.ts 把内置 websearch 后端换成 mmx
  # 注：`opencode plugin add` 会写配置，TUI 改设置也会写 cli.json，都与只读链接冲突；
  #     本地插件走 plugins 目录自动发现，改设置请改本仓库后重建。
  home.packages = with pkgs; [
    opencode
  ];

  home.file.".config/opencode/opencode.jsonc" = {
    source = ./files/opencode/opencode.jsonc;
    force = true;
  };

  home.file.".config/opencode/cli.json" = {
    source = ./files/opencode/cli.json;
    force = true;
  };

  home.file.".config/opencode/AGENTS.md" = {
    source = ./files/opencode/AGENTS.md;
    force = true;
  };

  home.file.".config/opencode/plugins/mmx-websearch.ts" = {
    source = ./files/opencode/mmx-websearch.ts;
    force = true;
  };
}
