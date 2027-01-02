{
  pkgs,
  lib,
  config,
  ...
}:
let
  # Winc（https://github.com/DEEIX-AI/Winc，GPL-3.0-or-later）：Rust + 自研 CPUI
  # 的桌面编辑器。官方只发 AppImage / deb / rpm / Arch 包，nixpkgs 里没有。
  #
  # 用官方 AppImage + appimage-run（见 modules/desktop.nix 的 programs.appimage）：
  # - AppImage 放在用户可写目录，由 winc 内建的签名更新器替换自身，升级无需改
  #   Nix 配置、无需重建系统。Nix store 是只读的，所以不能用
  #   appimageTools.wrapType2 放进 home.packages（那样应用内更新会失败）。
  # - appimage-run 会解包到 ~/.cache/appimage-run/<sha256> 并导出 APPIMAGE/APPDIR，
  #   winc 因此识别为 AppImage 安装并启用自更新；运行不依赖 FUSE 挂载。
  version = "0.4.0";
  appimage = pkgs.fetchurl {
    url = "https://github.com/DEEIX-AI/Winc/releases/download/v${version}/Winc-${version}-linux-x64.AppImage";
    hash = "sha256-12wHO65jUA0CWRkJkirTF68ZK5zTic9gFH6bNIcFq3s=";
  };

  seed = import ../../../lib/seed.nix { inherit pkgs; };

  appimagePath = "${config.home.homeDirectory}/.local/share/winc/Winc.AppImage";

  # 终端和桌面入口共用：经 appimage-run 运行（首次按哈希解包到缓存）。
  # 不直接依赖 binfmt，binfmt 只用于 winc 更新后自重启直接 exec AppImage 的场景。
  winc-cli = pkgs.writeShellApplication {
    name = "winc";
    runtimeInputs = [ pkgs.appimage-run ];
    text = ''
      if [ ! -x "${appimagePath}" ]; then
        echo "winc: AppImage not found at ${appimagePath}; run nh os switch to reseed" >&2
        exit 1
      fi
      exec appimage-run "${appimagePath}" "$@"
    '';
  };
in
{
  # 种子模式（不是只读链接）：首次激活复制一份可写 AppImage，之后由 winc 的
  # 应用内更新接管；已有本地文件（包括已更新的版本）不会被覆盖，
  # 删掉 ~/.local/share/winc/Winc.AppImage 后下次激活会重新播种。
  home.activation.seedWincAppImage = lib.hm.dag.entryAfter [ "writeBoundary" ] (seed {
    source = appimage;
    target = ".local/share/winc/Winc.AppImage";
    mode = "755";
  });

  home.packages = [ winc-cli ];

  # 桌面集成：AppImage 里的 .desktop 只解包到用户缓存，不进入 XDG 目录；
  # 这里声明式生成主入口和 winc:// 处理器，图标/MIME 定义取自官方 deb 包。
  xdg.desktopEntries.winc = {
    name = "Winc";
    comment = "A lighter, faster desktop code editor";
    exec = "${config.home.profileDirectory}/bin/winc %F";
    icon = "winc";
    categories = [
      "Development"
      "TextEditor"
    ];
    mimeType = [
      "text/plain"
      "inode/directory"
      "application/json"
      "application/javascript"
      "application/x-shellscript"
      "application/x-yaml"
      "application/toml"
      "application/xml"
      "text/xml"
      "text/html"
      "text/css"
      "text/csv"
      "text/markdown"
      "text/javascript"
      "text/x-csrc"
      "text/x-chdr"
      "text/x-c++src"
      "text/x-c++hdr"
      "text/rust"
      "text/x-python"
      "text/x-go"
      "text/x-java"
      "application/pdf"
      "application/epub+zip"
      "application/x-winc-project"
    ];
    startupNotify = true;
    settings.StartupWMClass = "winc";
    actions.new-window = {
      name = "New Window";
      exec = "${config.home.profileDirectory}/bin/winc";
    };
  };

  xdg.desktopEntries.winc-url-handler = {
    name = "Winc";
    comment = "Open winc:// links in Winc";
    exec = "${config.home.profileDirectory}/bin/winc %u";
    icon = "winc";
    noDisplay = true;
    mimeType = [ "x-scheme-handler/winc" ];
  };

  xdg.mimeApps.defaultApplications = {
    "application/x-winc-project" = "winc.desktop";
    "x-scheme-handler/winc" = "winc-url-handler.desktop";
  };

  xdg.dataFile = {
    "mime/packages/winc.xml".source = ../files/winc/winc.xml;
    "icons/hicolor/256x256/apps/winc.png".source = ../files/winc/winc.png;
    "icons/hicolor/scalable/mimetypes/application-x-winc-project.svg".source =
      ../files/winc/application-x-winc-project.svg;
  };

  # 刷新用户 MIME / desktop 数据库，文件管理器才能识别 .winc-project 和入口。
  home.activation.wincXdgDatabase = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ -d "$HOME/.local/share/mime/packages" ]; then
      ${pkgs.shared-mime-info}/bin/update-mime-database "$HOME/.local/share/mime" >/dev/null 2>&1 || true
    fi
    if [ -d "$HOME/.local/share/applications" ]; then
      ${pkgs.desktop-file-utils}/bin/update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
    fi
  '';

  # 首次启动会弹出设置页（外观/主题/语言/模块），不需要预先写配置文件。
  # 界面语言、字体、键位都在 Winc 自己的设置里改，不经过 Home Manager。
}
