{
  lib,
  pkgs,
  ...
}:
let
  # omarchy-swiss 的 Plymouth 主题，按 Catppuccin Macchiato 重新着色。
  swissSrc = pkgs.fetchFromGitHub {
    owner = "lagz0ne";
    repo = "omarchy-swiss";
    rev = "3de39bc54d558063351ed55772186e8775e4cee7";
    hash = "sha256-mm/ovc7gspewMRgHiXnoOHf/6Z7Uc6T/eoDqlN2LdSY=";
  };

  swissPlymouth =
    pkgs.runCommand "plymouth-swiss-macchiato"
      {
        nativeBuildInputs = [
          pkgs.imagemagick
          pkgs.python3
        ];
      }
      ''
            mkdir -p $out/share/plymouth/themes/swiss
            cp -r ${swissSrc}/plymouth/. "$out/share/plymouth/themes/swiss/"
            chmod -R u+w "$out/share/plymouth/themes/swiss"
            cd "$out/share/plymouth/themes/swiss"

            recolor() {
              magick "$1" -fill "$2" -colorize 100 -define png:color-type=6 "$1"
            }

            # Macchiato: text #cad3f5, subtext #a5adcb, red #ed8796, mauve accent #c6a0f6
            for f in heading.png heading-off.png heading-restart.png \
              sub-prompt.png sub-booting.png sub-resuming.png sub-shutdown.png \
              squircle.png squircle-fill.png trace-*.png; do
              recolor "$f" '#cad3f5'
            done
            for f in label.png label-system.png; do
              recolor "$f" '#a5adcb'
            done
            for f in sub-retry.png squircle-err.png squircle-fill-err.png; do
              recolor "$f" '#ed8796'
            done
            for f in squircle-accent.png hair.png; do
              recolor "$f" '#c6a0f6'
            done
            recolor hair-track.png '#494d64'

            # Pre-rendered 44px squircles for the native 2880x1800 panel (no runtime downscale blur)
            for name in squircle-fill squircle-fill-err squircle squircle-err squircle-accent; do
              magick "$name.png" -filter Lanczos -resize 44x44 -define png:color-type=6 "$name-44.png"
            done

            # Macchiato base (#24273a) background + text color in message callback
            sed -i 's/0\.063, 0\.075, 0\.082/0.141, 0.153, 0.227/g' swiss.script
            sed -i 's/Image\.Text(text, 0\.29, 0\.31, 0\.33)/Image.Text(text, 0.792, 0.827, 0.961)/' swiss.script

            python3 - <<'PY'
        from pathlib import Path
        p = Path("swiss.script")
        s = p.read_text()
        s = s.replace(
            "fun scaled(img) {\n  return img.Scale(Math.Int(img.GetWidth() * k), Math.Int(img.GetHeight() * k));\n}",
            "fun scaled(img) {\n  if (H == 1800) return img;\n  return img.Scale(Math.Int(img.GetWidth() * k), Math.Int(img.GetHeight() * k));\n}",
        )
        old = """key.fill_src = Image("squircle-fill.png");
        key.fill_err_src = Image("squircle-fill-err.png");
        key.outline_src = Image("squircle.png");
        key.fill = key.fill_src.Scale(KEY, KEY);
        key.fill_err = key.fill_err_src.Scale(KEY, KEY);
        key.outline = key.outline_src.Scale(KEY, KEY);
        key.outline_err = Image("squircle-err.png").Scale(KEY, KEY);
        key.outline_accent = Image("squircle-accent.png").Scale(KEY, KEY);"""
        new = """key.fill_src = Image("squircle-fill.png");
        key.fill_err_src = Image("squircle-fill-err.png");
        key.outline_src = Image("squircle.png");
        if (H == 1800) {
          key.fill = Image("squircle-fill-44.png");
          key.fill_err = Image("squircle-fill-err-44.png");
          key.outline = Image("squircle-44.png");
          key.outline_err = Image("squircle-err-44.png");
          key.outline_accent = Image("squircle-accent-44.png");
        } else {
          key.fill = key.fill_src.Scale(KEY, KEY);
          key.fill_err = key.fill_err_src.Scale(KEY, KEY);
          key.outline = key.outline_src.Scale(KEY, KEY);
          key.outline_err = Image("squircle-err.png").Scale(KEY, KEY);
          key.outline_accent = Image("squircle-accent.png").Scale(KEY, KEY);
        }"""
        assert old in s
        s = s.replace(old, new)
        p.write_text(s)
        PY

            sed -i "s|/usr/share/plymouth/themes/swiss|$out/share/plymouth/themes/swiss|g" swiss.plymouth
            sed -i 's/Cantarell 11/DejaVu Sans 11/g; s/0x101315/0x24273a/g' swiss.plymouth
      '';
in
{
  # 静默启动：平时只显示 Plymouth 主题；只保留 critical 级内核日志，
  # systemd 失败状态仍由 rd.systemd.show_status=auto 显示。
  boot = {
    consoleLogLevel = lib.mkDefault 3;
    kernelParams = [
      "quiet"
      "rd.udev.log_level=3"
      "rd.systemd.show_status=auto"
    ];

    plymouth = {
      enable = lib.mkDefault true;
      theme = "swiss";
      themePackages = [ swissPlymouth ];
    };

    # Limine 使用 Catppuccin 官方 Macchiato（pink accent）主题文件，原样不改；
    # 只清空 NixOS 默认壁纸，避免覆盖官方主题的背景色。
    loader.limine = {
      style.wallpapers = [ ];
      extraConfig = builtins.readFile ./limine-catppuccin-macchiato-pink.conf;
    };
  };
}
