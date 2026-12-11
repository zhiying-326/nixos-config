{ lib, pkgs, ... }:
{
  # ---------------------------------------------------------------------------
  # Nix
  # ---------------------------------------------------------------------------
  nix = {
    # GitHub token 走 store 外的文件（agenix 解密到 /etc/nix/access-tokens.conf，
    # 见 modules/secrets.nix），避免 access-tokens 明文进 store。
    # ! 前缀：文件不存在时静默跳过（如重装后尚未恢复 age 私钥）。
    extraOptions = "!include /etc/nix/access-tokens.conf";

    # 纯 flakes 环境：关掉 nix-channel（~/.nix-channels 与 nix-channel.service），
    # 避免误 `nix-channel --update` 拉回一份旧 nixpkgs。`nix shell nixpkgs#...`
    # 与 nixPath 已由 flake.nix 指向锁定的 nixpkgs，不依赖 channel。
    channel.enable = false;

    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [
        "root"
        "@wheel"
      ];

      # /nix 剩余空间低于 min-free 时，构建前自动 GC 到 max-free，
      # 避免构建中途磁盘写满失败（weekly gc 之外的兜底）。
      min-free = 5 * 1024 * 1024 * 1024;
      max-free = 10 * 1024 * 1024 * 1024;

      # 镜像挂掉时快速 fallback 到 cache.nixos.org，不死等
      connect-timeout = 5;
      stalled-download-timeout = 30;
      download-attempts = 3;

      # 国内二进制缓存镜像（与 Arch 的 pacman 镜像一致，USTC 优先）。
      # 镜像同步 cache.nixos.org，签名公钥相同；官方源保留作兜底。
      substituters = lib.mkForce [
        "https://mirrors.ustc.edu.cn/nix-channels/store"
        "https://mirror.nju.edu.cn/nix-channels/store"
        "https://cache.nixos.org"
      ];
    };

  };

  # generation 清理交给 nh clean（weekly）：--keep 5 保底，避免长期不
  # rebuild 时纯按时间 GC（nix.gc --delete-older-than）把回滚 generation
  # 删光。store 兜底仍由上面 min-free/max-free 负责。
  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      extraArgs = "--keep-since 14d --keep 5";
    };
  };

  # store 去重改为定时批量：auto-optimise-store 每次写 store 都做硬链接，
  # 拖慢构建；定时 optimise 效果相同且不影响构建路径。
  nix.optimise.automatic = true;

  # 只放行必需的 unfree 包
  nixpkgs.config.allowUnfreePackages = [
    "claude-code"
    "obsidian"
    "vscode"
    "vscode-deepseek" # continue.nix 里包装过的 vscode
  ];

  # 桌面会话相关的 TERMINAL/BROWSER/Qt/XDG_DATA_DIRS 在 modules/desktop.nix。
  environment.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
  };

  # ---------------------------------------------------------------------------
  # 本地化
  # ---------------------------------------------------------------------------
  time.timeZone = "Asia/Shanghai";
  time.hardwareClockInLocalTime = false;

  # 系统/TTY/SSH 一律英文；桌面中文只加在图形会话里（见 modules/desktop.nix）。
  # TTY console font 没有 CJK 字形，所以不在系统层设置 zh_CN。
  i18n.defaultLocale = "en_US.UTF-8";

  console.useXkbConfig = true;
  services.xserver.xkb.layout = "us";

  # TTY 控制台字体：fonts.packages 只服务 fontconfig/GUI；虚拟控制台走
  # console.*。启动早期由 systemd-vconsole-setup 应用 ter-122b 兜底；
  # console-font 在 getty/Plymouth 退出后再按 framebuffer 宽度换字号
  # （1080p → 122b，2.5K/4K → 132b）。
  console.font = "ter-122b";
  console.packages = [ pkgs.terminus_font ];
  systemd.services.console-font = {
    description = "Select Terminus console font by framebuffer width";
    wantedBy = [ "multi-user.target" ];
    after = [
      "systemd-vconsole-setup.service"
      "plymouth-quit-wait.service"
      "getty.target"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      res=""
      if [ -r /sys/class/graphics/fb0/virtual_size ]; then
        read -r res < /sys/class/graphics/fb0/virtual_size || true
      fi
      if [ -z "$res" ]; then
        for f in /sys/class/drm/card*-*/modes; do
          [ -r "$f" ] || continue
          read -r res < "$f" || true
          [ -n "$res" ] && break
        done
      fi
      width=''${res%%[x,]*}
      case "$width" in
        "" | *[!0-9]*)
          font=ter-122b
          ;;
        *)
          if [ "$width" -ge 2560 ]; then
            font=ter-132b
          elif [ "$width" -ge 1920 ]; then
            font=ter-122b
          elif [ "$width" -ge 1280 ]; then
            font=ter-120b
          else
            font=ter-116b
          fi
          ;;
      esac
      for tty in /dev/tty[1-9] /dev/tty[1-5][0-9] /dev/tty6[0-3]; do
        [ -c "$tty" ] || continue
        if ! ${pkgs.kbd}/bin/setfont -C "$tty" "/etc/kbd/consolefonts/$font.psf.gz"; then
          echo "console-font: setfont failed on $tty (font=$font)" >&2
        fi
      done
    '';
  };

  # ---------------------------------------------------------------------------
  # 内存 / 磁盘维护
  # ---------------------------------------------------------------------------
  # 仅使用 zram 作为 swap：不配置磁盘 swap/swapfile，也显式关闭 zswap。
  # 共享模块默认 50%；wujie14 在 hosts/wujie14/hardware.nix 覆盖为 8 GiB 上限。
  boot.zswap.enable = false;
  boot.kernelParams = [ "zswap.enabled=0" ];

  # /tmp 进内存（默认上限 RAM 的 50%）：编译/解压等临时文件不落盘。
  # 超大构建报 ENOSPC 时调 boot.tmp.tmpfsSize 或临时改回 false。
  boot.tmp.useTmpfs = true;

  zramSwap = {
    enable = true;
    memoryPercent = lib.mkDefault 50;
    algorithm = "zstd";
    priority = 100;
  };

  # zram 需要更积极的换出策略；page-cluster=0 关掉 swap 预读
  # （zram 随机读几乎零成本，预读只会白白增加换入延迟）。
  boot.kernel.sysctl = {
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
  };

  # 只有 zram swap：内存压力打满后由 oomd 按 PSI 及时杀掉失控进程，
  # 避免整机长时间卡死（编译 + 浏览器 + 容器/虚拟机并发的场景）。
  # 必须显式接管 slice，否则 oomd 只监控不动手；用户 slice 超压时
  # 会整组杀掉（含桌面会话），比整机冻死强，留意 journalctl -u systemd-oomd。
  systemd.oomd = {
    enable = true;
    enableUserSlices = true;
  };

  services.fstrim.enable = true;

  # /var/log 是独立 btrfs 子卷；限制 journal 体积，防止异常服务刷爆日志盘
  # （easytier 节点不可达时曾每秒重试刷日志）。
  services.journald.settings.Journal.SystemMaxUse = "500M";

  # ---------------------------------------------------------------------------
  # 网络 / 蓝牙
  # ---------------------------------------------------------------------------
  networking.networkmanager.enable = true;
  # facter 会给探测到的网卡设 interfaces.<name>.useDHCP = mkDefault true，
  # 从而拉起 dhcpcd 与 NetworkManager 抢管理权：睡眠唤醒后 dhcpcd 拿不到
  # 租约会退化成 169.254 IPv4LL 并加默认路由，mihomo TUN auto-detect-interface
  # 跟着把全部流量绑到死网卡上（WiFi/有线一起断）。显式关掉，NM 独占 DHCP。
  networking.dhcpcd.enable = false;
  networking.firewall.enable = true;
  # TUN/mesh 类服务（mihomo、easytier）的回包从虚拟接口注入，
  # 需放宽反向路径过滤，否则部分流量被 nftables 丢弃。
  networking.firewall.checkReversePath = "loose";

  # ---------------------------------------------------------------------------
  # 固件
  # ---------------------------------------------------------------------------
  services.fwupd.enable = true;

  # ---------------------------------------------------------------------------
  # 用户
  # ---------------------------------------------------------------------------
  programs.zsh.enable = true;
  users.defaultUserShell = pkgs.zsh;

  programs.nix-ld.enable = true;

  # 登录密钥环：claude/pi 的 apiKeyHelper 通过 secret-tool 取 key。
  # 图形登录时自动解锁：gnome-keyring 模块会设
  # security.pam.services.login.enableGnomeKeyring = true，而 greetd 的四个
  # PAM 栈都是 substack/include `login`，规则直接继承，日志里真实登录也是
  # pam_unix(greetd:session)。
  # 反例（勿踩）：不要挂到 security.pam.services.dms-greeter 上。greetd 的 toml
  # 没设 [general] service，默认用 `greetd` 这个栈，dms-greeter 那段根本不会被
  # 调用（pam_unix(dms-greeter:…) 在 journal 里一次都不出现）。
  # headless 主机没有图形登录，需要自行启动/解锁 keyring，或改用环境变量。
  services.gnome.gnome-keyring.enable = true;

  users.users.wzy = {
    isNormalUser = true;
    description = "wzy";
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "render"
      "input"
      "libvirtd"
      "kvm"
    ];
  };

  security.sudo.wheelNeedsPassword = true;
}
