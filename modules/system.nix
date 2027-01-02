{
  lib,
  pkgs,
  ...
}:
{
  # ---------------------------------------------------------------------------
  # Nix
  # ---------------------------------------------------------------------------
  nix = {
    # GitHub token 走 store 外的文件（agenix 解密到 /etc/nix/access-tokens.conf，
    # 见 modules/secrets.nix），避免 access-tokens 明文进 store。
    # ! 前缀：文件不存在时静默跳过；仍需要恢复 /var/lib/age/keys.txt，
    # 否则 agenix 无法解密 github-token（只影响限流，不阻塞启动）。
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

      # 国内二进制缓存镜像：TUNA 优先，SJTUG / CQUPT 备选，USTC 排最后并降并发
      # （并发 25 时频繁 429，2026-12 真机安装日志 164 次）；NJU 2027-01 真机大量
      # 超时，不再使用。镜像同步 cache.nixos.org，签名公钥相同；官方源保留；
      # CachyOS 内核与 Umbriel/Noctalia 走专属缓存。这里是系统侧缓存列表的唯一
      # 事实来源；install.sh / Loom 安装期副本由 installer/test-caches.sh 校验同步。
      substituters = lib.mkForce [
        "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store"
        "https://mirror.sjtu.edu.cn/nix-channels/store"
        "https://mirrors.cqupt.edu.cn/nix-channels/store"
        "https://cache.nixos.org"
        # CachyOS 内核缓存（nix-cachyos-kernel）
        "https://cache.lantian.pub/lantian"
        # Umbriel/Noctalia 官方缓存（flake input 自带 nixpkgs 才命中）
        "https://noctalia.cachix.org"
        "https://mirrors.ustc.edu.cn/nix-channels/store"
      ];
      # 降低并发请求数，避免触发镜像按 IP 的 429 限流
      http-connections = 4;
      trusted-public-keys = lib.mkForce [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        # CachyOS 内核缓存（nix-cachyos-kernel）
        "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ="
        # Umbriel/Noctalia 官方缓存（noctalia.cachix.org）
        "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
      ];
    };

    # store 去重改为定时批量：auto-optimise-store 每次写 store 都做硬链接，
    # 拖慢构建；定时 optimise 效果相同且不影响构建路径。
    optimise.automatic = true;
  };

  programs = {
    # generation 清理交给 nh clean（weekly）：--keep 5 保底，避免长期不
    # rebuild 时纯按时间 GC（nix.gc --delete-older-than）把回滚 generation
    # 删光。store 兜底仍由上面 min-free/max-free 负责。
    nh = {
      enable = true;
      clean = {
        enable = true;
        extraArgs = "--keep-since 14d --keep 5";
      };
    };

    zsh.enable = true;
    nix-ld.enable = true;
  };

  # 桌面会话相关的 TERMINAL/BROWSER/Qt/XDG_DATA_DIRS 在 modules/desktop.nix；
  # EDITOR/VISUAL 由 home/wzy/core/nvim.nix 的 programs.neovim.defaultEditor 设。

  # ---------------------------------------------------------------------------
  # 本地化
  # ---------------------------------------------------------------------------
  time = {
    timeZone = "Asia/Shanghai";
    hardwareClockInLocalTime = false;
  };

  # 系统/TTY/SSH 一律英文；桌面中文只加在图形会话里（见 modules/desktop.nix）。
  # TTY console font 没有 CJK 字形，所以不在系统层设置 zh_CN。
  i18n.defaultLocale = "en_US.UTF-8";

  console = {
    useXkbConfig = true;

    # TTY 控制台字体：fonts.packages 只服务 fontconfig/GUI；虚拟控制台走
    # console.*。不设置 console.font（启动早期用内核内置字体）；
    # console-font 在 getty/Plymouth 退出后按 framebuffer 宽度自动切换
    # （1080p → 122b，2.5K/4K → 132b）。
    packages = [ pkgs.terminus_font ];
  };

  # ---------------------------------------------------------------------------
  # 系统服务
  # ---------------------------------------------------------------------------
  services = {
    # 时间同步用 chrony（模块会自动 mkForce 关闭 systemd-timesyncd）。
    # 只用国内 NTP 服务器：阿里云 + 腾讯云（不用 cn.pool.ntp.org，它的
    # 轮询结果会混入境外 anycast 节点）。
    # 双系统时间约定（未来同机装 Windows）：Linux 保持 RTC=UTC
    # （time.hardwareClockInLocalTime=false，模块生成 rtconutc）；Windows 安装后
    # 需在管理员 PowerShell 设置 RealTimeIsUniversal=1，让 Windows 也按 UTC
    # 读写 RTC（系统里仍显示本地时区时间）。
    # 用 rtcsync（内核每 11 分钟把系统时间写回 RTC）而不是 rtcfile/
    # rtcautotrim：RTC 定期写回对双系统更可靠，同时避免 chronyd 长期占用
    # /dev/rtc 导致 timedatectl 的 RTC time 显示 n/a。
    chrony = {
      enable = true;
      servers = [
        "ntp.aliyun.com"
        "ntp.tencent.com"
      ];
      enableRTCTrimming = false;
      extraConfig = "rtcsync";
    };

    xserver.xkb.layout = "us";

    fstrim.enable = true;

    # NVMe/SMART 健康监控：默认只写 journal，不向所有 TTY 刷 wall 通知。
    smartd = {
      enable = true;
      notifications.wall.enable = false;
    };

    # /var/log 是独立 btrfs 子卷；限制 journal 体积，防止异常服务刷爆日志盘
    # （easytier 节点不可达时曾每秒重试刷日志）。
    journald.settings.Journal.SystemMaxUse = "500M";

    # /run/user 默认只有 10% RAM（16G 机器约 1.5G），psd 的 Chromium profile
    # overlay 上层也在 /run/user/<uid>/psd；调到 4G 避免 profile 增长时 ENOSPC。
    logind.settings.Login.RuntimeDirectorySize = "4G";

    fwupd.enable = true;
  };

  systemd = {
    services.console-font = {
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

    # CachyOS 内核默认 THP=always（Chromium/tcmalloc/游戏的大页友好），
    # 配合 CachyOS Settings 的两个 THP 调优：
    # - defrag=madvise：只对显式 MADV_HUGEPAGE 的内存回收/压缩，避免
    #   defer+madvise 在碎片化时频繁唤醒 kswapd 挤占 page cache；
    # - max_ptes_none=409：空页超过 512 页的 80% 时拆分 THP，抑制内存膨胀。
    # 这两个是 sysfs 文件，不走 sysctl，用 tmpfiles 在启动后写入
    # （与 CachyOS Settings 的 tmpfiles.d 规则等价）。
    tmpfiles.rules = [
      "w! /sys/kernel/mm/transparent_hugepage/defrag - - - - madvise"
      "w! /sys/kernel/mm/transparent_hugepage/khugepaged/max_ptes_none - - - - 409"
    ];

    # zram + 低优先级磁盘 swap 兜底：内存压力打满后由 oomd 按 PSI 及时杀掉
    # 失控进程，避免整机长时间卡死（编译 + 浏览器 + 容器/虚拟机并发的场景）。
    # 必须显式接管 slice，否则 oomd 只监控不动手；用户 slice 超压时会整组
    # 杀掉（含桌面会话），比整机冻死强，留意 journalctl -u systemd-oomd。
    # CachyOS 还同时接管 system.slice 并用 swap 压力触发（zram 满时避免僵死）。
    # 阈值从默认 80% 调到 90%：加了磁盘 swap 后优先让 swap 吃掉压力，
    # 只有真正接近耗尽才杀进程。
    oomd = {
      enable = true;
      enableUserSlices = true;
      enableSystemSlice = true;
    };

    slices = {
      system.sliceConfig = {
        ManagedOOMSwap = "kill";
        ManagedOOMMemoryPressureLimit = "90%";
      };
      user.sliceConfig = {
        ManagedOOMSwap = "kill";
        ManagedOOMMemoryPressureLimit = "90%";
      };
    };

    # CachyOS Settings：systemd 默认对 mountinfo 事件限流 5 次/秒，btrfs 多子卷
    # 启动时会把 /boot、/home 等挂载推迟；放宽到 50/秒（systemd upstream 建议）。
    managerEnvironment.SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_BURST = "50";

    # core dump 进 journald（受 500M 上限约束），避免 /var/lib/systemd/coredump
    # 无界增长。
    coredump.settings.Coredump.Storage = "journal";

    # 无线网卡按设备类型固定命名 wlan0：predictable name 含 PCI 总线号，
    # 本机在 wlp2s0/wlp3s0 之间变化（live ISO 时是 wlp3s0，装好后可能是
    # wlp2s0）。NetworkManager 创建的 WiFi 连接默认把 `interface-name=` 写死为
    # 当时的名字，重启换名后配置不再匹配 → 不自动连 WiFi。用 systemd .link
    # 文件按 Type=wlan 匹配（先于 99-default.link），名字就恒为 wlan0。
    network.links."10-wlan0" = {
      matchConfig.Type = "wlan";
      linkConfig.Name = "wlan0";
    };
  };

  # ---------------------------------------------------------------------------
  # 内存 / 磁盘维护
  # ---------------------------------------------------------------------------
  # zram（zstd，priority 100）容量 = 100% RAM（uncompressed 上限），显式
  # 关闭 zswap。磁盘 swap 由 disk-layout.nix 的 @swap 子卷提供（8 GiB，
  # priority 10），只有 zram 写满后才会用到，作为内存即将耗尽时的应急兜底；
  # 不需要磁盘 swap 的 host 可在自己的 disk.nix 里覆盖 swapDevices。
  boot = {
    zswap.enable = false;

    # /tmp 进内存：编译/解压等临时文件不落盘。默认 50% RAM 在 16G 机器上
    # 可达 8G，容易和 zram/psd 抢内存；6G 给大构建留余量（tmpfs 按实际
    # 使用量占用内存，上限只在用满时生效）。超大构建报 ENOSPC 时调大
    # boot.tmp.tmpfsSize 或临时改回 false。
    tmp = {
      useTmpfs = true;
      tmpfsSize = lib.mkDefault "6G";
    };

    kernelModules = [ "tcp_bbr" ];

    # CachyOS Settings 的 sysctl 调优（按本机 NVMe + zram 场景取舍）：
    # - swappiness=150：zram 场景优先压缩匿名页，尽量保住 page cache；
    #   page-cluster=0 关掉 swap 预读（zram 随机读几乎零成本）。
    # - vfs_cache_pressure=50：少回收 dentry/inode 缓存。
    # - dirty_ratio=10 / dirty_background_ratio=3：限制脏页积压比例，
    #   避免大文件写入/解压时一次性刷盘卡顿（16G 机器约 1.6G/480M）。
    # - nmi_watchdog=0：关闭 NMI watchdog，少一个周期性性能事件开销。
    # - net.core.netdev_max_backlog=4096：默认 1000 的收包队列偏小。
    # - BBR + fq：丢包/高延迟网络下的吞吐与延迟优于 cubic + fq_codel。
    kernel.sysctl = {
      "vm.swappiness" = 150;
      "vm.page-cluster" = 0;
      "vm.vfs_cache_pressure" = 50;
      "vm.dirty_ratio" = 10;
      "vm.dirty_background_ratio" = 3;
      "kernel.nmi_watchdog" = 0;
      "net.core.netdev_max_backlog" = 4096;
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };

    # CachyOS Settings 默认黑名单硬件 watchdog（iTCO/sp5100_tco/wdat_wdt），
    # 少加载模块、少定时唤醒；代价是失去硬件 watchdog 兜底（本机 systemd
    # RuntimeWatchdog 本来就是关的，只影响 reboot watchdog）。
    blacklistedKernelModules = [
      "iTCO_wdt"
      "sp5100_tco"
      "wdat_wdt"
    ];

    kernelParams = [ "zswap.enabled=0" ];
  };

  zramSwap = {
    enable = true;
    memoryPercent = lib.mkDefault 100;
    algorithm = "zstd";
    priority = 100;
  };

  # ---------------------------------------------------------------------------
  # 网络 / 蓝牙
  # ---------------------------------------------------------------------------
  networking = {
    networkmanager.enable = true;

    # 显式关掉 dhcpcd，避免与 NetworkManager 抢管理权：睡眠唤醒后 dhcpcd
    # 拿不到租约会退化成 169.254 IPv4LL 并加默认路由，mihomo TUN
    # auto-detect-interface 跟着把全部流量绑到死网卡上（WiFi/有线一起断）。
    dhcpcd.enable = false;

    firewall = {
      enable = true;
      # TUN/mesh 类服务（mihomo、easytier）的回包从虚拟接口注入，
      # 需放宽反向路径过滤，否则部分流量被 nftables 丢弃。
      checkReversePath = "loose";
    };
  };

  # 不要用 facter 的 DHCP 生成：它按安装时探测到的网卡名（wlp3s0/enp2s0）
  # 生成 networking.interfaces.<name>.useDHCP 和对应 sysctl/network-addresses
  # 服务；PCI 总线号会让接口名在 wlp2s0/wlp3s0 间变化，旧名字配置不仅
  # 失效还会刷 systemd-sysctl 报错。DHCP 统一由 NetworkManager 内部客户端管。
  hardware.facter.detected.dhcp.enable = false;

  # ---------------------------------------------------------------------------
  # 用户
  # ---------------------------------------------------------------------------
  users = {
    defaultUserShell = pkgs.zsh;

    users.wzy = {
      isNormalUser = true;
      # 显式固定 uid：~/.cache 的 tmpfs 挂载选项需要 uid=/gid=（见 desktop.nix），
      # 不再依赖 activation 的动态分配（实际一直就是 1000，不会改变已有文件属主）。
      uid = 1000;
      description = "wzy";
      extraGroups = [
        "wheel"
        "networkmanager"
        "video"
        "render"
        "input"
      ];
    };
  };

  # ---------------------------------------------------------------------------
  # 系统信任的 CA
  # ---------------------------------------------------------------------------
  # NAS 上 Vaultwarden 由 Caddy 反代，Caddy 用内部 CA（Local Authority）签发
  # 证书；把根证书公钥加入系统信任链后 curl/Chromium 访问
  # https://10.0.0.1:8443 不再报证书错误。根证书有效至 2036-11，仅在
  # Caddy 重新生成 PKI 时需要替换；私钥留在 NAS，不进仓库。
  security.pki.certificateFiles = [ ../certs/caddy-local-root.crt ];

  security.sudo.wheelNeedsPassword = true;
}
