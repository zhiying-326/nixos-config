{ pkgs, lib, ... }:
let
  # Winc（https://github.com/DEEIX-AI/Winc，GPL-3.0-or-later）：Rust + 自研 CPUI
  # 的桌面编辑器。官方只发 AppImage / deb / rpm / Arch 包，nixpkgs 里没有，
  # 这里解包官方 linux-x64 deb 并自动修补动态库。
  #
  # 注意：
  # - 二进制本身只链 glibc，X11 / Wayland / fontconfig / xkbcommon 是运行时
  #   dlopen 的，autoPatchelf 看不到，所以显式放进 runtimeDependencies。
  # - 应用内更新要写自身二进制，在 Nix store 里不可用；升级时改 version + hash
  #   后 `nh os switch`。
  winc = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "winc";
    version = "0.3.1030";

    src = pkgs.fetchurl {
      url = "https://github.com/DEEIX-AI/Winc/releases/download/v${finalAttrs.version}/Winc-${finalAttrs.version}-linux-x64.deb";
      hash = "sha256-071xUvAqCVmR6C9MLl006e6ah+T3Leqix1vZLuk+bv0=";
    };

    nativeBuildInputs = [
      pkgs.dpkg
      pkgs.autoPatchelfHook
    ];

    # dlopen 的运行时依赖（写进 RUNPATH）。
    # libX11 顺带提供 libX11-xcb，libxkbcommon 顺带提供 libxkbcommon-x11。
    buildInputs = [
      pkgs.libgcc # libgcc_s.so.1
      pkgs.libx11
      pkgs.libxcb
      pkgs.libxkbcommon
      pkgs.libxcursor
      pkgs.wayland
      pkgs.fontconfig
    ];

    # .deb 不是 tar 包，自定义解包方式（不设 dontUnpack，否则 unpack 阶段会被跳掉）。
    unpackPhase = ''
      runHook preUnpack
      dpkg-deb -x "$src" .
      runHook postUnpack
    '';

    installPhase = ''
      runHook preInstall

      install -Dm755 usr/bin/winc "$out/bin/winc"
      install -Dm755 usr/bin/winc-pty "$out/bin/winc-pty"

      install -Dm644 usr/share/applications/winc.desktop \
        "$out/share/applications/winc.desktop"
      install -Dm644 usr/share/applications/winc-url-handler.desktop \
        "$out/share/applications/winc-url-handler.desktop"
      install -Dm644 usr/share/icons/hicolor/256x256/apps/winc.png \
        "$out/share/icons/hicolor/256x256/apps/winc.png"
      install -Dm644 usr/share/icons/hicolor/scalable/mimetypes/application-x-winc-project.svg \
        "$out/share/icons/hicolor/scalable/mimetypes/application-x-winc-project.svg"

      runHook postInstall
    '';

    # X11 / Wayland / xkbcommon / fontconfig 是运行时 dlopen 的，autoPatchelf
    # 扫不到，所以要靠 appendRunpaths 手动写进 RUNPATH。
    appendRunpaths = [
      (lib.makeLibraryPath [
        pkgs.libx11
        pkgs.libxcb
        pkgs.libxkbcommon
        pkgs.libxcursor
        pkgs.wayland
        pkgs.fontconfig
      ])
    ];

    # winc 从 PATH 找 winc-pty；Nix store 里两个二进制同目录，写不进 PATH 也行。
    postFixup = ''
      for f in "$out/share/applications/"*.desktop; do
        substituteInPlace "$f" --replace-quiet "Exec=winc" "Exec=$out/bin/winc"
      done
    '';

    meta = {
      description = "A lighter, faster, more comfortable desktop editor";
      homepage = "https://winc.si";
      license = lib.licenses.gpl3Plus;
      sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
      platforms = [ "x86_64-linux" ];
      mainProgram = "winc";
    };
  });
in
{
  home.packages = [ winc ];

  # 首次启动会弹出设置页（外观/主题/语言/模块），不需要预先写配置文件。
  # 界面语言、字体、键位都在 Winc 自己的设置里改，不经过 Home Manager。
}
