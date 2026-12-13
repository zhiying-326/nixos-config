{ ... }:
{
  # VS Code 的 argv.json 由 home-manager 声明式生成。
  # niri 下 XDG_CURRENT_DESKTOP=niri，Electron 的自动检测不认识，会退回
  # basic（明文混淆）而不是系统 keyring；显式指定 gnome-libsecret，让
  # GitHub 登录等 secret storage 走已由 PAM 自动解锁的 gnome-keyring。
  programs.vscode = {
    enable = true;
    argvSettings = {
      "password-store" = "gnome-libsecret";
      locale = "zh-cn";
      # argv.json 是只读的 Nix 链接；关闭 crash reporter，避免 VS Code
      # 需要往里面写 crash-reporter-id。
      "enable-crash-reporter" = false;
    };
  };

  # 已有机器上的 argv.json 是 VS Code 自己写的普通文件；强制替换成
  # home-manager 的声明式链接（原文件会被备份为 .hm-backup）。
  home.file.".vscode/argv.json".force = true;
}
