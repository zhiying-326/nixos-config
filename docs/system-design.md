# 系统设计

详细设计记录，从 README 迁出。快速上手与日常维护见 [README](../README.md)。


## 磁盘与引导

- GPT：4 GiB ESP（vfat）→ `/boot`，其余全部 LUKS2（默认 `cryptroot`）→
  btrfs 子卷 `@root`、`@nix`、`@home`、`@log`、`@cache`（/var/cache）、
  `@tmp`（/var/tmp）、`@swap`（/swap）；启用 virtualisation profile 时再加
  `@libvirt`（/var/lib/libvirt）。统一 `compress=zstd:3,noatime,commit=120`
  （commit=120 减少事务提交/写放大；笔记本基本不断电，代价是硬断电最多丢
  120s 未 fsync 数据）。
- Limine 引导（`enableEditor = false`，`maxGenerations = 4`），Catppuccin
  官方 Macchiato（pink accent）主题原样使用；`allowDiscards = true` 把 TRIM
  传给 LUKS（隐私与性能的取舍，已知）。
- **ESP 容量**：4 GiB（对齐 CachyOS 对 Limine 的 4096 MiB 要求），同时放
  latest/LTS 双内核的 generation（每代约 171 MB）。`modules/disk-layout.nix`
  （由 `hosts/<name>/disk.nix` 导入）的改动只影响重装，不会调整已安装的分区；
  旧 1 GiB 布局曾因 FAT 元数据与分区大小不一致导致 `fsync` 失败。
- **NOCOW 子卷**：`@cache`、`@tmp`、`@swap` 和（启用虚拟化时）
  `@libvirt/images` 关闭 CoW。btrfs 的 `nodatacow` 挂载参数全文件系统共享、
  仅第一个挂载的子卷生效，不能按子卷设置；改在 activation（systemd 启动前）
  对空目录 `chattr +C`，新文件继承 NOCOW（同时失去 data checksum 与压缩）。
  对应挂载点标记 `neededForBoot`，确保 initrd 先挂好子卷，activation 作用
  在子卷本身。`@swap/swapfile` 由 NixOS 首次启动时用 `btrfs filesystem
  mkswapfile` 创建（8 GiB，preallocated + NOCOW），作为 zram 写满后的低优先级应急兜底。
  `@libvirt` 只在启用 virtualisation profile 时生成；重装时未启用、之后
  才在现有系统上启用时，除导入 profile 并同步 `hosts/<name>/disk.nix`
  （它导入 `modules/disk-layout.nix`）外，还必须先手动创建该子卷（或重装），
  否则新 fstab 挂载 `/var/lib/libvirt` 会失败。
- **内核**：`nix-cachyos-kernel` 的 pinned overlay（带 `cache.lantian.pub`
  缓存）；模板按 facter CPU 特性选变体：AMD + AVX-512（Zen4/Zen5）→
  `linuxPackages-cachyos-bore-zen4`，其他 AVX2 机器 → `-x86_64-v3`，
  更老 CPU → 通用 baseline；LTS 作为 `specialisation."CachyOS-LTS"` 使用
  同样档位的 `linuxPackages-cachyos-lts-*`。wujie (8845HS) 用 zen4。
- **启动体验**：`modules/boot-theme.nix` 统一管理静默启动
  （`consoleLogLevel = 3` + `quiet`）、Limine 主题和 Plymouth 主题。Plymouth
  采用 omarchy-swiss（rev `3de39bc`）的 Swiss 主题并按 Catppuccin Macchiato
  重着色（base `#24273a` / text `#cad3f5` / accent `#c6a0f6` / red `#ed8796`）：
  左下角排版、密码逐字符方圆形键帽、标题描边和底部细进度线。
- `@swap` 子卷里 8 GiB swapfile（priority 10）仅作 zram 写满后的低优先级
  应急兜底；未配置 hibernate/resume，因此不支持休眠。`services.fstrim` 定期
  TRIM，`services.btrfs.autoScrub` 每月校验。
- 设备路径用 `/dev/disk/by-id/`（安装器断言）或 disko 的 PARTLABEL；
  不要写死 `nvme0n1`/`nvme1n1`，两块 NVMe 在 live 与安装后可能互换。

## 内存

- zram（zstd，priority 100）容量 = 100% RAM（uncompressed 上限），16 GiB
  机器约 15.6 GiB；磁盘 swap 由 `@swap` 子卷的 8 GiB swapfile 提供，
  priority 10 低于 zram 的 100，内核只在 zram 写满后才使用它作为应急兜底。
- 显式关闭 zswap（`boot.zswap.enable = false` + `zswap.enabled=0`），
  `vm.swappiness = 150`、`vm.page-cluster = 0`（zram 场景按 CachyOS 设置偏向
  压缩匿名页、保住 page cache）。
- CachyOS Settings 调优（`modules/system.nix`）：`vm.vfs_cache_pressure=50`、
  `vm.dirty_ratio=10` / `dirty_background_ratio=3`、`kernel.nmi_watchdog=0`、
  `net.core.netdev_max_backlog=4096`；THP 用 tmpfiles 写 sysfs
  （`defrag=madvise`、`max_ptes_none=409`，配合 CachyOS 内核默认
  `THP=always`）；黑名单硬件 watchdog；`systemd.managerEnvironment` 把
  mountinfo 限流 burst 提到 50。
- `/tmp` 挂 tmpfs（编译/解压临时文件不落盘），`boot.tmp.tmpfsSize = "6G"`
  显式封顶，避免默认 50% RAM（16G 机器 8G）在大构建时和 zram/psd 抢内存。
- `systemd.oomd` 接管 system/user slice（`enableSystemSlice` +
  `enableUserSlices`），并让 swap 压力也触发（`ManagedOOMSwap=kill`）；
  `ManagedOOMMemoryPressureLimit` 调到 90%，优先让磁盘 swap 消化压力，接近
  真正耗尽才杀进程；journal 里看 `systemd-oomd`。
- 桌面层启用 `ananicy-cpp`（`cachyos-ananicy-rules`）配合 `scx_lavd` 做进程
  优先级；与 gamemode 会抢 nice，如遇微卡顿先关 ananicy。
- 其他取舍：journald 500M（限制异常服务刷爆独立 `/var/log` 子卷）；
  启用 smartd（只写 journal）与 coredump → journal（受 500M 上限约束）。
- Chromium 减盘写：profile（`~/.config/chromium`）由 `services.psd`
  （profile-sync-daemon + fuse-overlayfs）放进 `/run/user` tmpfs，每小时及
  注销/关机时 rsync 回磁盘；`services.logind.settings.Login.RuntimeDirectorySize
  = "4G"` 避免 profile overlay 在默认 10% RAM（1.5 GiB）下 ENOSPC；
  `~/.cache` 整目录挂 2 GiB tmpfs（uid/gid=wzy；含 Chromium 缓存、kitty/mesa
  着色器缓存，重启自动清空；不要改回只挂 `~/.cache/chromium`，否则 root 建出的
  `~/.cache` 会让 HM 激活和 kitty 失败）。浏览器清单在
  `home/wzy/desktop/chromium.nix`。

## 网络

- NetworkManager 管理有线/Wi-Fi；防火墙开启，`checkReversePath = "loose"`
  供 mihomo TUN 与 EasyTier 接口回包；TCP 拥塞控制用 `bbr` + qdisc `fq`
  （`tcp_bbr` 模块由 `boot.kernelModules` 加载）。
- 时间同步用 chrony（模块自动禁用 systemd-timesyncd），只用国内服务器：
  阿里云 `ntp.aliyun.com` + 腾讯云 `ntp.tencent.com`。
- 双系统时间：Linux 保持 RTC=UTC（`time.hardwareClockInLocalTime=false`、
  chrony `rtconutc` + `rtcsync` 每 11 分钟写回 RTC，关闭 rtcfile 持续占用
  `/dev/rtc`）；同机 Windows 安装后需设
  `HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation\RealTimeIsUniversal=1`
  （DWORD），两边都按 UTC 读写 RTC。
- facter 的 DHCP 生成已关闭（`hardware.facter.detected.dhcp.enable=false`）：
  它按安装时网卡名 `wlp3s0`/`enp2s0` 生成配置，而 PCI 总线号会让 WiFi 在
  `wlp2s0`/`wlp3s0` 间变化；DHCP 统一交给 NetworkManager。
- WiFi 接口通过 `systemd.network.links."10-wlan0"` 按 `Type=wlan` 固定命名为
  `wlan0`（见 `modules/system.nix`），不受 PCI 枚举顺序影响；NetworkManager
  连接也不应绑定 `connection.interface-name`。mihomo TUN
  auto-detect-interface 会自动跟随接口名变化。
- EasyTier：`easytier0`，TCP/UDP 11010，公共中继只用于发现/打洞；网络名和
  密码在 agenix secret 中（新网络 `wzy-home`）。NAS 静态地址 `10.0.0.1/24`，
  wujie 静态地址 `10.0.0.2/24`。
- mihomo：TUN 模式，代理 `127.0.0.1:7890`，控制器 `127.0.0.1:9090`；
  `mihomo` 接口加入防火墙 trustedInterfaces。

## 桌面

- Umbriel 作为 Wayland 合成器（Noctalia 官方，flake input `umbriel` 用
  `cachix` 分支且不 follows nixpkgs，配 `noctalia.cachix.org` 缓存）：NixOS
  `programs.umbriel` 注册会话并安装 `xdg-desktop-portal-umbriel`，Home Manager
  `programs.umbriel.settings` 声明 `~/.config/umbriel/config.toml`；内置
  Xwayland 懒启动（系统装 `xwayland`，不再用 xwayland-satellite）。
  Noctalia v5（原生 C++/OpenGL ES，nixpkgs 的 `programs.noctalia`）提供状态栏、
  启动器、控制中心、通知、锁屏、剪贴板、截图和 OSD；Noctalia Greeter 负责图形登录。
- 电源管理用 TLP（替代 power-profiles-daemon）：`services.tlp.enable`，
  NetworkManager 启用时自动带 `tlp-rdw`；`tlp-pd` 提供
  `org.freedesktop.UPower.PowerProfiles` 兼容 DBus 接口，Noctalia 的电源模式
  切换仍可用。电池充电阈值统一配为 50%~70%（BAT0/BAT1 都设）：ThinkPad
  等支持的机型自动生效，本机 EC 未暴露时 TLP 自动跳过。
- 文件管理器和归档管理器统一用 Luciole（原生 Wayland，兼作压缩包浏览/解压），
  视频播放器只用 mpv，日历仍用 GNOME Calendar；XDG portal 显式配置
  `xdg.portal.config.umbriel`：FileChooser 走 Luciole（GTK 兜底），Secret 走
  gnome-keyring，截屏/录屏/全局快捷键/Inhibit 等走 xdg-desktop-portal-umbriel
  （Access/Notification 走 GTK），不再安装 xdg-desktop-portal-gnome。
  GNOME Keyring 由 login PAM 自动解锁（greetd 的 PAM 栈 `include login`
  继承 login 的 keyring 规则，Noctalia 锁屏也使用 login PAM 服务）。
- 输入法：fcitx5 + rime-wanxiang（万象拼音），由 Home Manager 的
  `i18n.inputMethod` 模块声明（`home/wzy/desktop/fcitx5.nix`）；语法模型
  `wanxiang-lts-zh-hans.gram` 在同文件固定哈希下载；上游更新 LTS 后构建会报
  hash 不匹配，用 `nix store prefetch-file --json <url>` 重新取哈希更新即可。
- 字体：Maple Mono NF CN + Noto CJK；GTK 用 adw-gtk3-dark + Papirus-Dark，
  Qt6 由 Home Manager 的 `qt` 模块生成 qt6ct 配置（`QT_QPA_PLATFORMTHEME=qt6ct`），
  两者配色由 Noctalia 模板写入 `noctalia.css` / `qt6ct/colors/noctalia.conf`。

## 监控（已停用）

原监控栈是独立项目 [Lantel](https://github.com/zhiying-326/lantel)。它已从本仓
暂时移除：flake input、`profiles/lantel.nix`、`profiles/lantel-agent.nix` 都已
删除，`hosts/0_template` 也不再默认导入它们。laptop 仓库本身保留，需要时按
git 历史（提交 `38f84ea` 之前）恢复：

- 重新加回 flake input `lantel` 和 `profiles/lantel*.nix`；
- 面板端口 8484、agent 端口 8485，都只在 `easytier0` 上放行；
- 设备清单/检查项当时集中在 `profiles/lantel.nix`，agent 侧在
  `profiles/lantel-agent.nix`；
- 旧的 Gatus/Netdata profile 与 module 已更早删除。

## 密钥

- agenix：`secrets/*.age` 在 activation 时解密到 `/run/agenix/`；mihomo 通过
  systemd `LoadCredential` 读取，EasyTier 用 `EnvironmentFile`，明文不进
  Nix store。身份 key 分两把：base `/var/lib/age/keys.txt` 只解 GitHub token
  （所有主机）；mesh `/var/lib/age/mesh-keys.txt` 只解 mihomo/EasyTier
  （仅 mesh 主机，由 `modules/mesh-secrets.nix` 追加 identityPaths）。
  两把 key 都必须在根子卷上（initrd 阶段 activation 可读，不依赖 `/home`）。
- 密钥缺失时 agenix activation 会解密失败（`age` 非零退出），不会静默跳过；
  `mihomo`/`easytier` 的 `ConditionPathExists` 只保证服务本身不进入 failed。
  正常安装器会强制复制 base/mesh 两把 key；key 丢失后必须先恢复 key 再 switch。
  GitHub token 缺失时 `!include` 可跳过，但这同样不阻止 agenix activation
  对 `github-token.age` 的失败。
- AI key 不入仓库：pi 用 `!secret-tool lookup provider <name>` 从
  gnome-keyring 动态读取（claude-code 已移除）；统一用 `secret-tool` 管理。

## Nix 与 Noctalia 的分工

**Nix 声明（只读，进 store）：**

- `home/wzy/desktop/noctalia.nix` → `~/.config/noctalia/config.toml`
  （主题 Catppuccin 深色、顶栏布局、壁纸 backdrop、锁屏、空闲策略等）；
  Home Manager 构建时调用 `noctalia config validate` 校验。
- `home/wzy/desktop/umbriel.nix`：经 Home Manager 的 `programs.umbriel.settings`
  生成只读 `~/.config/umbriel/config.toml`（输入设备、scrolling 布局/配色、
  动画、窗口/Layer 规则、全部按键，shell 操作调用 `noctalia msg ...` IPC）。
- `home/wzy/desktop/kitty.nix`：全部配置由 Home Manager 的 `programs.kitty` 声明
  （字体/按键/静态 Catppuccin fallback），仅末尾 include Noctalia 模板写入的
  `themes/noctalia.conf` 运行时配色片段。
- `home/wzy/files/nvim/`：Neovim Lua 配置（插件由 `programs.neovim.plugins`
  钉版本管理，treesitter parser 由 nixpkgs `tree-sitter-grammars` 预构建）；
  配色是静态 Catppuccin Mocha（`catppuccin-nvim`），不跟 Noctalia 同步。
- `home/wzy/desktop/fcitx5.nix`：fcitx5 由 Home Manager 的 `i18n.inputMethod`
  模块声明（profile/config/classicui 只读）；classicui 主题选择 `noctalia`，
  主题为 DMS 风格的圆角 9-slice 主题：`theme.conf` 与 `panel.svg`、
  `highlight.svg` 由 Noctalia 用户模板渲染（输入文件位于
  `home/wzy/files/noctalia/fcitx5-*`，颜色跟随当前 palette，不联网拉取）。
- 系统包、字体、环境变量（`TERMINAL=kitty`、`BROWSER=chromium`）、
  GTK（adw-gtk3-dark + Papirus-Dark）与 Qt6（qt6ct，配色由 Noctalia 模板写入）。

**Noctalia 运行时状态（不进仓库）：**

- `~/.local/state/noctalia/settings.toml`：Noctalia 设置界面/IPC 写入的
  覆盖层，优先级高于 Nix 声明的 `config.toml`；想固化就抄回
  `home/wzy/desktop/noctalia.nix`，或删除该键恢复声明值。
- `~/.local/state/noctalia/state.toml`、剪贴板/日历缓存、壁纸收藏等运行时
  数据。
- `~/.local/state/dms/`、`~/.config/dms/`、`~/.config/niri/dms/`（DMS/niri 时代）、
  `~/.config/kitty/dank-*.conf`、`~/.config/nvim/colors/dms.lua`、
  `~/.config/qtengine/`、`~/.local/share/fcitx5/themes/dms/` 等是 DMS 时代
  的残留，切换后不再使用，可在验证 Noctalia 正常后删除。
- `~/.local/share/fcitx5/themes/noctalia/{theme.conf,panel.svg,highlight.svg}`：
  Noctalia 模板渲染的圆角 fcitx5 主题（跟随当前 palette）；用户词库仍在
  可写的 `~/.local/share/fcitx5/rime/`。
- `/etc/chromium/policies/managed/dms-theme.json`（DMS 写入的
  `BrowserThemeColor` 托管策略，锁死 Chromium 主题）也属遗留；它在 `/etc`
  下不归 NixOS 管理，由 `modules/desktop.nix` 的 tmpfiles `R` 规则（递归删除）
  在每次激活/启动时幂等清理。

**首次种子规则（仍由 `lib/seed.nix` 管理）：**

- pi auth.json、Neovim pack lock、winc AppImage 等只有目标文件不存在或为空时
  才写入种子；已有内容（包括 GUI/应用修改）不会被覆盖。fcitx5 配置与 herdr
  配置已改为 Home Manager 声明式（`programs.herdr`，`mutableSettings = true`
  把声明值合并进可写文件并热重载），不再走种子。
- 想恢复某项的种子：删除对应的运行时文件，再重新激活/登录。

## SSH 与账户

- WiFi：`systemd.network.links."10-wlan0"` 按 `Type=wlan` 固定无线网卡名为
  `wlan0`（predictable name 的 `wlp2s0/wlp3s0` 会随启动变化，NM 连接配置里
  的 `interface-name=` 写死名字会导致重启后不自动连网）；同时关闭 facter
  的 DHCP 生成与 dhcpcd（DHCP 全由 NetworkManager 管理）。
- 所有 NixOS 主机启用 OpenSSH，只在 mesh 接口 `easytier0` 放行 22
  （局域网直连 22 已关闭；开发机 t14 为 `10.0.0.3`，wujie 为
  `10.0.0.2`）；**只有 `wzy` 可以密钥登录**，root 禁止 SSH
  （`PermitRootLogin = "no"`），日常运维用 `wzy` + sudo。
- SSH 公钥在 `modules/ssh-keys.nix`：`keys.wujie`（`wzy@wujie14`）与
  `keys.t14`（开发机 CachyOS 的 key）；`peers.wujie = [ "t14" ]`，即 wujie
  接受开发机经 mesh（`10.0.0.2`）的密钥登录；samsung、wujie14 等旧主机已删除。
- 密码不保存在仓库：LUKS/wzy/root 密码由安装器掩码输入设置；之后用本机
  `passwd` 修改。密码同时用于图形登录、sudo 和 keyring 解锁。

