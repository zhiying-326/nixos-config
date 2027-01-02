{ ... }:
{
  # mpv 默认 hwdec=no；Radeon 780M 走 VA-API，auto-safe 失败时自动回退软件解码。
  programs.mpv = {
    enable = true;
    config = {
      hwdec = "auto-safe";
    };
  };
}
