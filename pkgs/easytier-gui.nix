{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  copyDesktopItems,
  makeDesktopItem,
  webkitgtk_4_1,
  gtk3,
  libsoup_3,
  openssl,
  libayatana-appindicator,
  xdotool,
  bubblewrap,
}:

# EasyTier 官方 GUI（Tauri），nixpkgs 未收录，从官方 deb 打包。
# 连接本机 easytier-core 的 RPC 端口（默认 127.0.0.1:11011）查看/管理节点。
stdenv.mkDerivation rec {
  pname = "easytier-gui";
  version = "2.6.4";

  src = fetchurl {
    url = "https://github.com/EasyTier/EasyTier/releases/download/v${version}/easytier-gui_${version}_amd64.deb";
    sha256 = "1rfy68vb87nxzy7d414kai5mkil7yaxidig9rkhx9nqa89l6m48d";
  };

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeWrapper
    copyDesktopItems
  ];

  buildInputs = [
    webkitgtk_4_1
    gtk3
    libsoup_3
    openssl
    libayatana-appindicator
    xdotool
  ];

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb -x "$src" .
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 usr/bin/easytier-gui "$out/bin/easytier-gui"
    if [ -d usr/share/icons ]; then
      mkdir -p "$out/share"
      cp -r usr/share/icons "$out/share/"
    fi
    runHook postInstall
  '';

  # WebKit 沙箱需要 exec bwrap，不在 PATH 里会静默退出（子进程 127）。
  postInstall = ''
    wrapProgram "$out/bin/easytier-gui" \
      --prefix PATH : ${lib.makeBinPath [ bubblewrap ]}
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "easytier-gui";
      desktopName = "EasyTier";
      comment = "EasyTier mesh VPN manager";
      exec = "easytier-gui";
      icon = "easytier-gui";
      categories = [ "Network" ];
    })
  ];

  meta = {
    description = "EasyTier GUI (official Tauri app, packaged from deb)";
    homepage = "https://easytier.cn";
    license = lib.licenses.lgpl3Only;
    platforms = [ "x86_64-linux" ];
    mainProgram = "easytier-gui";
  };
}
