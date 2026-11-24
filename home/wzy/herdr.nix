{ pkgs, lib, ... }:
{
  # herdr（AI agent 终端多路复用器）：nixpkgs 只提供包，无官方模块，
  # 这里自管 config.toml。默认配置迁移自 Arch 上验证过的设置：
  # system 桌面通知（niri 可用）、声音提醒、重启后自动恢复 agent 会话。
  #
  # 种子模式而非只读链接：herdr 会自己写 config.toml（channel set、
  # config reset-keys 等）。改默认配置后想重新播种，先删本地文件再激活；
  # 日常小改直接编辑 ~/.config/herdr/config.toml，
  # 然后 herdr server reload-config 热生效。
  home.activation.seedHerdrConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    cfg="$HOME/.config/herdr/config.toml"
    if [ -L "$cfg" ] || [ ! -s "$cfg" ]; then
      ${pkgs.coreutils}/bin/mkdir -p "$HOME/.config/herdr"
      ${pkgs.coreutils}/bin/rm -f "$cfg"
      ${pkgs.coreutils}/bin/install -m644 ${./files/herdr/config.toml} "$cfg"
    fi
  '';
}
