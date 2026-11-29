{
  pkgs,
  lib,
  ...
}:
let
  # Continue 只启用 tab 补全，模型固定 deepseek-flash（实测支持 DeepSeek 的
  # FIM /beta/completions）。apiKey 不落文件：config.yaml 只引用模板，
  # 实际值由下面的 code 启动包装器从 gnome-keyring 注入到进程环境，
  # Continue 的 LocalPlatformClient 在 .env 找不到时会回退到 process.env。
  continueConfig = pkgs.writeText "continue-config.yaml" ''
    name: Main Config
    version: 1.0.0
    schema: v1
    models:
      - name: DeepSeek Flash (FIM)
        provider: deepseek
        model: deepseek-flash
        apiKey: ''${{ secrets.CONTINUE_DEEPSEEK_API_KEY }}
        roles:
          - autocomplete
  '';

  # 包装 nixpkgs 的 code：启动时只从 keyring 取 provider=deepseek 这一条。
  # - 有 key：注入 CONTINUE_DEEPSEEK_API_KEY，正常启动，Continue 用它跑补全。
  # - 没 key / keyring 超时：桌面通知，并在本次启动禁用 Continue，
  #   避免补全请求反复 401（VS Code 已在运行时该开关不生效，需重开）。
  # 纯 CLI 参数（--version 等）不取 key、不弹通知。
  vscodeLauncher = pkgs.writeShellScript "code" ''
    for arg in "$@"; do
      case "$arg" in
        --version|--help|--status|--list-extensions|--install-extension|--uninstall-extension|--locate-shell-integration-path)
          exec ${pkgs.vscode}/bin/code "$@"
          ;;
      esac
    done

    # 已有 DEEPSEEK_API_KEY（例如调试时手动 export）优先，其次查 keyring。
    key="''${DEEPSEEK_API_KEY:-}"
    if [ -z "$key" ]; then
      key="$(${pkgs.coreutils}/bin/timeout 3 ${pkgs.libsecret}/bin/secret-tool lookup provider deepseek 2>/dev/null || true)"
    fi
    if [ -n "$key" ]; then
      # 只注入 Continue 专用的变量名，避免和其它工具/工作区 .env 撞名。
      unset DEEPSEEK_API_KEY
      export CONTINUE_DEEPSEEK_API_KEY="$key"
      exec ${pkgs.vscode}/bin/code "$@"
    fi

    ${pkgs.libnotify}/bin/notify-send -a "VS Code" -i vscode \
      "未找到 DeepSeek API key" \
      "本次启动已禁用 Continue。录入：secret-tool store --label='DeepSeek' provider deepseek，然后重启 VS Code。" \
      2>/dev/null || true
    exec ${pkgs.vscode}/bin/code --disable-extension continue.continue "$@"
  '';

  # symlinkJoin 保留 vscode 的 desktop 文件/图标/资源，只把 bin/code
  # 换成启动包装器。desktop 项的 Exec=code 会通过 PATH 命中它。
  vscodeWrapped = pkgs.symlinkJoin {
    name = "vscode-deepseek-${pkgs.vscode.version}";
    paths = [ pkgs.vscode ];
    postBuild = ''
      rm -f "$out/bin/code"
      ln -s ${vscodeLauncher} "$out/bin/code"
    '';
    meta = pkgs.vscode.meta;
  };

  seed = import ./lib/seed.nix { inherit pkgs; };
in
{
  # vscode 由本模块安装（包装版），packages.nix 不再单列。
  home.packages = [ vscodeWrapped ];

  # Continue 全局配置。种子模式：Continue UI 运行时可能改写，删掉本地
  # ~/.continue/config.yaml 后下次激活会重新播种（同 claude.nix / pi.nix）。
  home.activation.seedContinueConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] (seed {
    source = continueConfig;
    target = ".continue/config.yaml";
    mode = "600";
  });

  # 只保留内联建议相关的 VS Code 设置，幂等合并，不覆盖其他设置。
  # terminal.integrated.env.linux 把注入的 key 从集成终端/task 环境剔除。
  home.activation.continueVscodeSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    settings="$HOME/.config/Code/User/settings.json"
    if [ ! -e "$settings" ]; then
      ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$settings")"
      echo '{}' > "$settings"
    fi
    if ${pkgs.jq}/bin/jq -e . "$settings" >/dev/null 2>&1; then
      ${pkgs.jq}/bin/jq '
        .["continue.enableTabAutocomplete"] = true
        | .["continue.enableNextEdit"] = false
        | .["continue.disableQuickFix"] = true
        | .["continue.showInlineTip"] = false
        | .["continue.telemetryEnabled"] = false
        | .["terminal.integrated.env.linux"] =
            ((.["terminal.integrated.env.linux"] // {}) + { CONTINUE_DEEPSEEK_API_KEY: null })
      ' "$settings" > "$settings.tmp" \
        && ${pkgs.coreutils}/bin/mv "$settings.tmp" "$settings"
    else
      echo "continue.nix: $settings 不是纯 JSON（可能含注释），跳过设置合并" >&2
    fi
  '';
}
