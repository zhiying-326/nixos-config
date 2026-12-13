{ pkgs, lib, ... }:
{
  # VS Code 启动时会按 telemetry 设置重写 argv.json 里的
  # enable-crash-reporter / crash-reporter-id。用 programs.vscode.argvSettings
  # 生成的只读 Nix 链接会触发 EROFS（VS Code 报“无法写入文件 argv.json”）。
  # 改为激活时幂等合并：文件保持可写，只强制 password-store / locale，
  # 其余键（crash reporter 等）留给 VS Code 自己维护。
  home.activation.vscodeArgv = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        set -eu
        f="$HOME/.vscode/argv.json"
        ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$f")"

        if [ ! -e "$f" ]; then
          cat > "$f" <<'JSON'
    {
      "password-store": "gnome-libsecret",
      "locale": "zh-cn"
    }
    JSON
        elif ${pkgs.jq}/bin/jq -e . "$f" >/dev/null 2>&1; then
          ${pkgs.jq}/bin/jq '.["password-store"] = "gnome-libsecret" | .["locale"] = "zh-cn"' "$f" > "$f.tmp" \
            && ${pkgs.coreutils}/bin/mv "$f.tmp" "$f"
        else
          # JSONC（带注释）或损坏：备份后用最小纯 JSON 重建。
          ${pkgs.coreutils}/bin/cp -a "$f" "$f.bak"
          ${pkgs.coreutils}/bin/rm -f "$f"
          cat > "$f" <<'JSON'
    {
      "password-store": "gnome-libsecret",
      "locale": "zh-cn"
    }
    JSON
        fi
  '';
}
