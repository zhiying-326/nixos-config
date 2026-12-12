# 系统设计

详细设计记录，从 README 迁出。快速上手与日常维护见 [README](../README.md)。


## 磁盘与引导

- GPT：1 GiB ESP（vfat）→ `/boot`，其余全部 LUKS2（默认 `cryptroot`）→
  btrfs 子卷 `@root`、`@nix`、`@home`、`@log`，统一 `compress=zstd:3,noatime`。
- systemd-boot，`configurationLimit = 15`；`allowDiscards = true` 把 TRIM
  传给 LUKS（隐私与性能的取舍，已知）。
- 没有磁盘 swap/swapfile，因此不支持休眠；`services.fstrim` 定期 TRIM，
  `services.btrfs.autoScrub` 每月校验。
- 设备路径用 `/dev/disk/by-id/`（安装器断言）或 disko 的 PARTLABEL；
  不要写死 `nvme0n1`/`nvme1n1`，两块 NVMe 在 live 与安装后可能互换。

## 内存

- zram（zstd，priority 100）是唯一 swap：`memoryPercent = 50`，
  `memoryMax = 8 GiB`，即 `min(RAM/2, 8 GiB)`；16 GiB 机器实际约 7.5 GiB。
- 显式关闭 zswap（`boot.zswap.enable = false` + `zswap.enabled=0`），
  `vm.swappiness = 100`。
- `systemd.oomd.enableUserSlices = true`：内存压力打满时按 PSI 接管用户
  slice，避免整机长时间卡死；journal 里看 `systemd-oomd`。

## 网络

- NetworkManager 管理有线/Wi-Fi；防火墙开启，`checkReversePath = "loose"`
  供 mihomo TUN 与 EasyTier 接口回包。
- EasyTier：`easytier0`，TCP/UDP 11010，公共中继只用于发现/打洞；网络名和
  密码在 agenix secret 中。wujie14 的静态地址是 `10.126.126.1/24`。
- mihomo：TUN 模式，代理 `127.0.0.1:7890`，控制器 `127.0.0.1:9090`；
  `mihomo` 接口加入防火墙 trustedInterfaces。

## 桌面

- niri 作为 Wayland 合成器；Dux Shell 提供状态栏、启动器、通知、锁屏、
  截图和电源菜单；Dux Greeter 负责图形登录；Dux Files/Calendar/Search/GOP
  为日常应用。
- XDG portal 的文件选择器指向 Dux Files；GNOME Keyring 由 login PAM 自动
  解锁（greetd 的 PAM 栈 `include login`，故继承 login 的 keyring 规则）；
  xwayland-satellite 提供 XWayland。
- 输入法：fcitx5 + rime-wanxiang（万象拼音）。语法模型
  `wanxiang-lts-zh-hans.gram` 由 `modules/desktop.nix` 固定哈希下载；上游
  更新 LTS 后构建会报 hash 不匹配，用
  `nix store prefetch-file --json <url>` 重新取哈希更新即可。
- 字体：Maple Mono NF CN + Noto CJK；GTK 用 adw-gtk3-dark + Papirus-Dark，
  Qt 用 `qtengine`。

## 监控

监控栈现在是独立项目 [Lantel](https://github.com/zhiying-326/lantel)：

- `profiles/lantel.nix` 在所有 mesh NixOS 主机（wujie14、samsung、t14）上启用
  独立的 core/panel：
  - 面板与 API：wujie14 为 `http://10.126.126.1:8484`，samsung 为
    `http://10.126.126.2:8484`，t14 为 `http://10.126.126.3:8484`
  - 每台主机各自发现 EasyTier 节点、轮询 agent、执行检查并保存自己的
    SQLite 历史（`/var/lib/lantel/lantel.db`，默认保留 30 天）；实例之间
    不做数据复制，页面结果会有少量时间差
  - 任何一台主机在线时，都能从它自己的面板看到整个 mesh；三星关机时
    wujie14 的实例继续工作，三星仍会显示为离线
  - 三星目前暂时关机，`profiles/lantel.nix` 里三星的 TCP/HTTP 检查已被
    注释，避免拉低 24h 可用率；恢复开机后取消注释即可
  - 设备清单和原生 TCP/HTTP 检查项都集中在这个文件里；所有 `agentUrl`
    和 agent 检查目标都使用 mesh IP，避免每个 core 把本机的 8485 误认成
    其他主机
  - EasyTier 提供设备在线/路径延迟；Lantel 负责主机指标、检查与历史
- `profiles/lantel-agent.nix` 在 wujie14、samsung 和 t14 上启用主机 agent：
  - mesh 内只读接口：`http://<mesh-ip>:8485`
  - 采集 CPU/内存/磁盘/温度/网络/uptime，core 每 10 秒拉取一次
  - 手机跑不了 agent，只通过 EasyTier 出现在设备列表（仅有链路质量）
- 旧的 Gatus/Netdata profile 与 module 已删除；需要对照旧数据时从 git
  历史恢复对应提交即可。
- 以上端口都只在 `easytier0` 上放行，不暴露到局域网/公网。Lantel 自身
  没有登录认证，安全边界是 mesh + 防火墙；不要把端口开到其他接口。
- 升级面板：`nix flake update lantel`（或让 input 跟随分支后
  `nix flake update`）。服务器代码、NixOS 模块、API 文档都在 lantel 仓库。

## 密钥

- agenix：`secrets/*.age` 在 activation 时解密到 `/run/agenix/`；mihomo 通过
  systemd `LoadCredential` 读取，EasyTier 用 `EnvironmentFile`，明文不进
  Nix store。身份 key 分两把：base `/var/lib/age/keys.txt` 只解 GitHub token
  （所有主机）；mesh `/var/lib/age/mesh-keys.txt` 只解 mihomo/EasyTier
  （仅 mesh 主机，由 `modules/mesh-secrets.nix` 追加 identityPaths）。
  两把 key 都必须在根子卷上（initrd 阶段 activation 可读，不依赖 `/home`）。
- 服务级密钥缺失时（例如 mesh 主机还没恢复 mesh key），mihomo 与 EasyTier
  都通过 `ConditionPathExists` 安静跳过，不会把 systemd 单元标成 failed；
  GitHub token 缺失只影响 nix 的 API 限流，`!include` 会跳过空文件。
- AI key 不入仓库：Claude Code 用 gnome-keyring + `apiKeyHelper`，Continue 用
  启动包装器，pi 用 `!command` 引用；统一用 `secret-tool` 管理。

## Nix 与 DMS 的分工

**DMS 运行时管理（`switch` 和重启不会覆盖）：**

- `~/.config/dms/settings.json`、`~/.local/state/dms/session.json`
- `~/.config/niri/dms/*.kdl`（颜色、布局、输入、窗口规则、按键）
- `~/.config/kitty/dank-theme.conf`、`dank-tabs.conf`
- `~/.config/nvim/colors/dms.lua`、`~/.config/nvim/lua/lualine/themes/dms.lua`
- `~/.config/qtengine/config.json`、`~/.config/gtk-4.0/gtk.css`
- `~/.local/share/fcitx5/themes/dms/*`

**Nix 管理（改动需要 rebuild）：**

- 基础 niri `config.kdl`、`kitty.conf`、Neovim 的 `init.lua` / `lua/config/*`
- fcitx5 的 `config` / `profile` / `conf/classicui.conf`
  （字体 `Noto Sans CJK SC 11`、左 Shift 切换、Theme=dms）
- DMS 首次种子：`files/dms/*.json`、`files/niri/dms-binds.kdl`、kitty 主题种子
- 系统包、字体、环境变量（`TERMINAL=kitty`、`BROWSER=chromium`、
  `QT_QPA_PLATFORMTHEME=qtengine`）

**首次种子规则：**

- 仅当目标文件不存在或为空时才写入种子；已有文件（包括 GUI 修改）不会被覆盖。
- 想恢复某项的种子：删除对应的运行时文件，再重新激活/登录。
- 想从零开始：删除 `~/.config/dms/settings.json`，下次登录会重新种下
  `files/dms/settings.json`。

种子中的 DMS 设置来自 Arch 配置，包含 Papirus 图标、天气位置和粉色动态
主题；另外固化了光标隐藏、OSD 百分比、通知历史 100 条/14 天、锁屏、Num
Lock、启动器 `terminalOverride=kitty`、剪贴板历史 100 条/30 天等偏好。
需要调整直接在 DMS 设置里改。`screenshotAnnotate` 需要 DMS 2.2+，当前
nixpkgs 的 DMS 2.1.2 不支持，因此没有写入。本机 EC 未暴露
`charge_control_end_threshold`，电池充电上限在 wujie14 上不会生效。

## SSH 与账户

- 所有 NixOS 主机启用 OpenSSH，**只在 mesh 接口 `easytier0` 放行 22**
  （局域网不暴露），**只有 `wzy` 可以密钥登录**；root 禁止 SSH
  （`PermitRootLogin = "no"`），日常运维用 `wzy` + sudo。
- SSH 公钥在 `modules/ssh-keys.nix`：wujie14、samsung、t14 互为 peer，
  互相接受对方的 wzy key；没有专门的管理员/break-glass 主机。
- 密码不保存在仓库：LUKS/wzy/root 密码由安装器掩码输入设置；之后用本机
  `passwd` 修改。密码同时用于图形登录、sudo 和 keyring 解锁。

