{
  pkgs,
  config,
  lib,
  ...
}:
let
  # 万象拼音的语法模型（octagram，官方标注必装）。上游反复覆盖同一个 LTS
  # 发布资产，nixpkgs 因此不打包；这里固定哈希自取，随 rimeDataPkgs 装进
  # 共享数据目录（librime 先找用户目录，再回退共享目录，无需手工放置）。
  # 哈希过期由三层自动化兜底：GitHub Actions 每日预取刷新（update-gram.yml）、
  # install.sh 安装前就地修正、手动跑 scripts/update-wanxiang-gram.sh。
  rime-wanxiang-gram = pkgs.stdenvNoCC.mkDerivation {
    pname = "rime-wanxiang-gram";
    version = "LTS";
    src = pkgs.fetchurl {
      # GitHub 直连优先，失败回退 ghfast.top 镜像。
      # 哈希校验保证内容一致，坏镜像只会被跳过。
      urls = [
        "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram"
        "https://ghfast.top/https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram"
      ];
      hash = "sha256-9SQpnjQneIPzYGjsLNA2uskdFmVsOfZieckUCKoKdCs=";
    };
    dontUnpack = true;
    installPhase = ''
      install -Dm644 $src $out/share/rime-data/wanxiang-lts-zh-hans.gram
    '';
  };
in
{
  # fcitx5 全部由 Home Manager 的 i18n.inputMethod 模块声明：
  # - ~/.config/fcitx5/{config,profile,conf/classicui.conf} 是只读 store 链接，
  #   fcitx5-configtool 的改动不会落盘（需要改配置时改本文件并 switch）。
  # - 字体/按键/输入法组与 classicui 主题选择都在这里声明；
  # - 主题文件 ~/.local/share/fcitx5/themes/noctalia/theme.conf 由 Noctalia
  #   模板渲染（见 noctalia.nix），跟随当前 palette。
  # - Rime 用 nixpkgs 的 rime-wanxiang（万象拼音）+ 固定哈希的语法模型；
  #   用户词库/自造词等运行时数据仍在可写的 ~/.local/share/fcitx5/rime/。
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5 = {
      waylandFrontend = true;
      addons = with pkgs; [
        (fcitx5-rime.override {
          rimeDataPkgs = [
            rime-data
            rime-wanxiang
            rime-wanxiang-gram
          ];
        })
        fcitx5-gtk
        qt6Packages.fcitx5-configtool
      ];

      settings = {
        globalOptions = {
          Hotkey = {
            # 临时切换输入法留空，不占用快捷键。
            AltTriggerKeys = "";
          };
          "Hotkey/TriggerKeys" = {
            "0" = "Shift+Shift_L";
            "1" = "Zenkaku_Hankaku";
            "2" = "Hangul";
          };
        };

        inputMethod = {
          GroupOrder."0" = "默认";
          "Groups/0" = {
            Name = "默认";
            "Default Layout" = "us";
            DefaultIM = "rime";
          };
          "Groups/0/Items/0".Name = "keyboard-us";
          "Groups/0/Items/1".Name = "rime";
        };

        addons.classicui.globalSection = {
          "Vertical Candidate List" = true;
          WheelForPaging = true;
          Font = "\"Noto Sans CJK SC 11\"";
          MenuFont = "\"Noto Sans CJK SC 11\"";
          TrayFont = "\"Noto Sans CJK SC Bold 11\"";
          Theme = "noctalia";
          DarkTheme = "noctalia";
          UseDarkTheme = true;
        };
      };
    };
  };

  # fcitx5 模块生成的用户服务默认挂在 graphical-session.target；与 Noctalia
  # 一样改挂 Umbriel 会话 target，避免 live switch 时早于合成器就绪启动。
  systemd.user.services.fcitx5-daemon = {
    Unit = {
      PartOf = lib.mkForce [ config.wayland.systemd.target ];
      After = lib.mkForce [ config.wayland.systemd.target ];
    };
    Install.WantedBy = lib.mkForce [ config.wayland.systemd.target ];
  };
}
