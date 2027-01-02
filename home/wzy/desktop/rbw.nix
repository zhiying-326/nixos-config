{ pkgs, ... }:
let
  # rbw 的 fzf 前端：选择条目并复制密码 / 用户名 / TOTP 到剪贴板。
  # 只依赖终端与 wl-clipboard，不引入 rofi（X11，且 Noctalia 已有启动器）。
  rbw-fzf = pkgs.writeShellApplication {
    name = "rbw-fzf";
    runtimeInputs = with pkgs; [
      rbw
      fzf
      wl-clipboard
      libnotify
      coreutils
    ];
    text = ''
      set -o pipefail

      # UUID 放第一列供取值，仅展示「名称 · 用户名 · [文件夹]」。
      # 空字段必须保留，不能用 IFS 直接 read（tab 属于空白会吞掉空列）。
      selection="$({
        rbw list --fields id,name,user,folder |
          awk -F '\t' -v OFS='\t' '{
            label = $2
            if ($3 != "") label = label " · " $3
            if ($4 != "") label = label " · [" $4 "]"
            print $1, label
          }' |
          fzf \
            --delimiter=$'\t' \
            --with-nth=2 \
            --height=60% \
            --layout=reverse \
            --border=rounded \
            --prompt='rbw> ' \
            --header='选择条目，回车或按键即复制并退出' \
            --footer='Enter: 密码  Ctrl-U: 用户名  Ctrl-T: TOTP  Esc: 取消' \
            --footer-border=rounded \
            --footer-label='快捷键' \
            --expect=ctrl-u,ctrl-t
      })" || exit 0

      key=$(printf '%s\n' "$selection" | sed -n '1p')
      line=$(printf '%s\n' "$selection" | sed -n '2p')
      [ -n "$line" ] || exit 0

      id=$(printf '%s\n' "$line" | cut -f1)

      case "$key" in
        ctrl-u) value=$(rbw get --field username "$id") ;;
        ctrl-t) value=$(rbw code "$id") ;;
        *) value=$(rbw get "$id") ;;
      esac

      [ -n "$value" ] || exit 1

      # 通过 stdin 写入剪贴板，避免密码出现在进程参数里。
      # --sensitive 附加 x-kde-passwordManagerHint，Noctalia 等剪贴板管理器
      # 会跳过历史记录（否则密码会进 Noctalia 的剪贴板历史面板）。
      # wl-copy 会 fork 常驻进程；它默认继承 stderr（指向 kitty 的 pty），
      # 而 kitty 的 close_on_child_death 默认是 no，会因此拖住窗口，
      # 所以必须把 stderr 也重定向掉。
      printf '%s' "$value" | wl-copy --type text/plain --sensitive 2>/dev/null

      # 45 秒后若剪贴板内容未被替换则清空，避免密码长期残留。
      # 忽略 SIGHUP 并关闭标准输入/输出，避免后台计时器拖住 kitty 窗口不关闭。
      (
        trap "" HUP
        sleep 45
        if [ "$(wl-paste --no-newline 2>/dev/null || true)" = "$value" ]; then
          wl-copy --clear
        fi
      ) </dev/null >/dev/null 2>&1 &

      notify-send -a rbw "rbw" "已复制到剪贴板，45 秒后自动清除"
      exit 0
    '';
  };
in
{
  # 账号与服务器地址声明式写入 ~/.config/rbw/config.json（重装后无需再手工
  # `rbw config set`）。这里只有邮箱和地址，不含任何密钥/主密码。
  programs.rbw = {
    enable = true;
    settings = {
      email = "zhiying326@outlook.com";
      base_url = "https://10.0.0.1:8443/";
      # 距上次解密使用 3600 秒后自动锁定（rbw 的限制是必须 > 0）
      lock_timeout = 3600;
      pinentry = pkgs.pinentry-qt;
    };
  };

  home.packages = [
    # Wayland 下的图形 pinentry（rbw 默认从 PATH 找 `pinentry`）
    pkgs.pinentry-qt
    rbw-fzf
  ];
}
