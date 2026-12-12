# NixOS 配置（wujie14）

通用 NixOS 配置：共享系统模块（`modules/`）+ home-manager 用户层
（`home/wzy/`），机器专属的硬件、磁盘和引导放在 `hosts/<name>/`。
桌面使用 nixpkgs 原生集成的 niri + Dux Shell（DMS）/ Dux Greeter。
仓库同时包含交互式安装器 **Loom**（`installer/`）。

当前真机 `wujie14`（MECHREVO 无界14 GX4HRXL）和 `t14`（ThinkPad T14 Gen 4）
运行 NixOS 27.05 unstable。`hosts/wujie14/`、`hosts/t14/` 已提交并由 flake
自动发现；`hosts/0_template/` 是安装器使用的 host 模板，不是 flake host。

## 快速开始

### 已安装机器

```bash
cd ~/nixos-config
direnv allow            # 首次
nh os switch            # 或 sudo nixos-rebuild switch --flake .#wujie14
```

`hosts/wujie14/default.nix` 把 `NH_FLAKE` 指向 `~/nixos-config#wujie14`，
所以不需要先把配置同步到 `/etc/nixos`。**新文件必须先 `git add`**，flake
只看得见已跟踪文件；`/etc/nixos` 保留最后一次安装的副本作为已知良好备份。

### 新机器

用官方 NixOS live ISO 启动后：

```bash
curl -fsSL https://zhiying-326.github.io/nix | sudo bash
```

TUI 依次选择目标整盘 → LUKS → 是否桌面（desktop/headless）→ 是否虚拟化
（libvirt + virt-manager）→ 是否 mesh → hostname → base age key →（mesh）
mesh age key / EasyTier 静态 IPv4 → 密码 → 汇总确认。安装器会生成
`hosts/<hostname>/`（模板副本 + `settings.nix` + `profile.nix` +
`hardware-report.json`），安装 `#<hostname>`，并把 repo 复制到目标
`/home/wzy/nixos-config`（`INSTALLER_EXPORT_HOME=0` 可关闭）。

> claude-code（仅 desktop profile 安装）从 downloads.claude.ai 下载（大陆直连
> 403，HK 出口也被封）：旁路由需让 claude.ai/anthropic.com 走 JP/US/SG 节点
> （OpenClash 规则已配好，见 docs），或加
> `sudo HTTPS_PROXY=http://<局域网主机>:7890 bash`。安装器会在擦盘前探测；
> headless 不装 AI 工具，自动跳过探测。详见
> [docs/install-real-hardware.md](docs/install-real-hardware.md)。

所有主机都需要 U 盘上的 **base age key**（解密 GitHub token）：只读挂载到
`/tmp/usb`（不要挂 `/mnt`），在 TUI 的 “base age key” 填 `/tmp/usb/keys.txt`。
mesh 主机还需要 **mesh age key**（`/tmp/usb/mesh-keys.txt`），用于
mihomo/EasyTier secrets。完整步骤和公钥校验命令见
[docs/install-real-hardware.md](docs/install-real-hardware.md) 的
「在 live ISO 里使用 U 盘上的 age key」一节。

- **只评估不写盘**：在 Loom 汇总屏按 `d`。CLI 的 `--dry-run` 只在
  `--config` 无人值守模式下有效；裸 `install.sh --dry-run` 会被明确拒绝。
- **无人值守**（config 不含密码，密码只经环境变量）：

  ```bash
  sudo -i
  cd /path/to/nixos-config
  export INSTALLER_LUKS_PASSWORD='...'
  export INSTALLER_WZY_PASSWORD='...'
  export INSTALLER_ROOT_PASSWORD='...'
  nix develop .#installer -c ./installer/bin/loom \
    --config installer/example-config.json \
    --disk /dev/disk/by-id/nvme-... --yes-erase
  ```

  `example-config.json` 的 `disk` 是占位符，必须用 `--disk` 覆盖或先编辑；
  没有 `--yes-erase`（或 config 里的 `"confirm": "ERASE"`）会拒绝清盘。
- **固定 ref**（tag/分支/commit；变量要传给 sudo）：

  ```bash
  curl -fsSL https://zhiying-326.github.io/nix | \
    sudo env INSTALLER_REF=YOUR_TAG_OR_COMMIT bash
  ```

  入口依赖主仓库与短链仓库公开；主仓库改回 private 会让 curl 404。
- 完整安装步骤（U 盘 age key、低内存缓解、安装后指南）见
  [docs/install-real-hardware.md](docs/install-real-hardware.md)，
  安装器设计见 [docs/installer-design.md](docs/installer-design.md)。

### 只验证配置能否构建（不安装）

```bash
nix build .#nixosConfigurations.wujie14.config.system.build.toplevel -L
```

只构建，不碰分区。

## 仓库结构

```
flake.nix                      # nixos-unstable + home-manager + agenix + disko + lantel；自动发现 host
flake.lock                     # 已锁定输入
install.sh                     # curl bootstrap（live ISO 内 sudo bash）
installer/                     # Loom 前端 + 后端子命令 + Rust 源码（loom/）
installer/bin/loom             # 随仓库携带的静态 musl 二进制
# lantel/                      监控面板是独立仓库（flake input）：
#                              https://github.com/zhiying-326/lantel
hosts/
  0_template/                  # 安装器 host 模板（置顶，不直接作为 flake host）
  samsung/                     # 三星老机器 headless（安装器生成后转入 repo 工作流）
  wujie14/                     # 已提交的真机配置（安装器生成后转入 repo 工作流）
  <hostname>/                  # 安装器生成并提交的配置（settings + profile + hardware-report）
profiles/
  desktop.nix                  # niri / Dux / 输入法 / 字体 + HM 桌面层
  headless.nix                 # 无桌面 profile（预留无头配置）
  mesh.nix                     # mihomo + EasyTier
  virtualisation.nix           # 可选能力：libvirt / virt-manager（宿主机显式导入）
  lantel.nix                   # 监控：Lantel core/面板（仅常开主机导入）
  lantel-agent.nix             # 监控：Lantel 主机指标 agent（每台主机导入）
modules/
  installer.nix                # 安装器契约（options/断言/mesh 推导，mkHost 统一导入）
  system.nix                   # Nix、本地化、网络、音频、用户、zram
  ssh-keys.nix                 # SSH 公钥（wujie14 与安装器目标机共用）
  secrets.nix                  # 通用 secret：age 身份路径 + GitHub token（mkHost 统一导入）
  mesh-secrets.nix             # mesh 专用 secret：mihomo / EasyTier（profiles/mesh.nix 导入）
  desktop.nix                  # 桌面实现（由 profiles/desktop.nix 导入）
  packages.nix                 # 系统排查/维护工具
  virtualisation.nix           # libvirt / virt-manager（由 profiles/virtualisation.nix 导入）
  # lantel 的 NixOS 模块由 flakes 输入提供（nixosModules.default /
  # nixosModules.agent），本仓库只保留 profiles/lantel*.nix 里的站点配置。
  mihomo.nix                   # mihomo（TUN + 运行时下载面板）
  easytier.nix                 # EasyTier mesh
secrets/
  agenix-rules.nix             # agenix 接收者公钥（base / mesh 两把 key，可提交）
  mihomo-config.yaml.age       # 加密后的 mihomo 配置（mesh key）
  easytier-network.env.age     # 加密后的 EasyTier 网络名/密码（mesh key）
  github-token.age             # 加密后的 GitHub token（base key）
home/wzy/                      # home-manager 用户配置
  default.nix                  # core 层：CLI/开发工具
  ai.nix                       # AI 工具层：claude/pi/herdr（仅 desktop profile）
  desktop.nix                  # 桌面层：niri/kitty/DMS/输入法/GTK/mime
  packages.nix                 # core 包
  desktop-packages.nix         # 桌面 GUI/媒体包
  files/                       # niri/kitty/fcitx5/nvim/DMS/zsh 等种子或静态配置
docs/install-real-hardware.md  # 真机安装步骤（Loom）与安装后指南
docs/installer-design.md       # 安装器设计 + 历史实现记录
```

flake 的 host 自动发现规则：`hosts/<name>/` 同时有 `settings.nix` 和
`hardware-report.json` 时，自动成为 `nixosConfigurations.<name>`。新机器由
安装器生成这两个文件；缺它们的目录（如 `hosts/0_template`）不会成为 flake host。

## 日常维护

- 首次进入仓库 `direnv allow`，之后自动加载 devShell：`nixd`、`nixfmt`、
  `statix`、`deadnix`、`nh`、`nix-output-monitor`、`agenix`。
- 切换：`nh os switch`，或 `sudo nixos-rebuild switch --flake .#wujie14`。
- 检查：`nix flake check --no-build`；格式化：
  `nixfmt $(git ls-files '*.nix')`。
- 系统密钥用 agenix（两把身份 key，按用途隔离）：

  ```bash
  cd secrets
  # GitHub token（base key；所有主机）
  sudo "$(command -v agenix)" -e github-token.age -i /var/lib/age/keys.txt
  # mihomo / EasyTier（mesh key；仅 mesh 主机）
  sudo "$(command -v agenix)" -e mihomo-config.yaml.age -i /var/lib/age/mesh-keys.txt
  ```

  保存后 `nh os switch`；secret 变化会触发对应服务重启。
  `/var/lib/age/keys.txt` 与 `/var/lib/age/mesh-keys.txt`（均 0600，root）
  务必备份；新机器必须恢复 base key，mesh 主机还要恢复 mesh key。
- 安装器模板 `hosts/0_template/` 改完后，`installer/bin/loom` 若涉及路径/逻辑
  变更，需 `./installer/update-loom.sh` 重建并提交。

## 系统设计

### 磁盘与引导

- GPT：1 GiB ESP（vfat）→ `/boot`，其余全部 LUKS2（默认 `cryptroot`）→
  btrfs 子卷 `@root`、`@nix`、`@home`、`@log`，统一 `compress=zstd:3,noatime`。
- systemd-boot，`configurationLimit = 15`；`allowDiscards = true` 把 TRIM
  传给 LUKS（隐私与性能的取舍，已知）。
- 没有磁盘 swap/swapfile，因此不支持休眠；`services.fstrim` 定期 TRIM，
  `services.btrfs.autoScrub` 每月校验。
- 设备路径用 `/dev/disk/by-id/`（安装器断言）或 disko 的 PARTLABEL；
  不要写死 `nvme0n1`/`nvme1n1`，两块 NVMe 在 live 与安装后可能互换。

### 内存

- zram（zstd，priority 100）是唯一 swap：`memoryPercent = 50`，
  `memoryMax = 8 GiB`，即 `min(RAM/2, 8 GiB)`；16 GiB 机器实际约 7.5 GiB。
- 显式关闭 zswap（`boot.zswap.enable = false` + `zswap.enabled=0`），
  `vm.swappiness = 100`。
- `systemd.oomd.enableUserSlices = true`：内存压力打满时按 PSI 接管用户
  slice，避免整机长时间卡死；journal 里看 `systemd-oomd`。

### 网络

- NetworkManager 管理有线/Wi-Fi；防火墙开启，`checkReversePath = "loose"`
  供 mihomo TUN 与 EasyTier 接口回包。
- EasyTier：`easytier0`，TCP/UDP 11010，公共中继只用于发现/打洞；网络名和
  密码在 agenix secret 中。wujie14 的静态地址是 `10.126.126.1/24`。
- mihomo：TUN 模式，代理 `127.0.0.1:7890`，控制器 `127.0.0.1:9090`；
  `mihomo` 接口加入防火墙 trustedInterfaces。

### 桌面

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

### 监控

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

### 密钥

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

## 安装器（Loom）

Loom 是唯一的交互前端（Rust/ratatui，当前 0.7.4），后端也是同一个静态二进制；
`installer/bin/loom` 由 `./installer/update-loom.sh` 从 `installer/loom`
构建。gum 前端已移除；`--loom` 是兼容用的 no-op，`--gum` 会报错。

- `install.sh` 在真实 TTY 上先加载 `installer/fonts/loom-console.psfu`
  （spleen 衍生，BSD-2-Clause），否则 CP437 字体没有圆角边框和 ✓/✗ 字形。
  Loom 启动时也会再尝试一次；`LOOM_CONSOLE_FONT` 可覆盖。
- 退出键 **Ctrl+Q**；Ctrl+C 不绑定，Esc 统一为返回。
- host 模板在 `hosts/0_template/`；安装器把 `default.nix`、`hardware.nix`、
  `disk.nix` 复制到 `hosts/<hostname>/`，写入 `settings.nix` 和
  `hardware-report.json`。模板本身不满足自动发现条件，不会成为 host。
- 密码只经 Loom 掩码输入收集到内存；LUKS 密码经 `/run` tmpfs 0600 文件传给
  disko，装完即删；wzy/root 密码经 `nixos-enter + chpasswd` 的 stdin 设置。
- 清盘前先完整求值目标系统，配置有错不会动磁盘；硬件用 `nixos-facter`
  报告（`hardware.facter`），不生成 `fileSystems`，与 disko 不冲突。

### 后端查询子命令（协议 v1.4）

`installer/bin/loom` 也可直接当后端用，不需要 root/live 环境；stdout 是
纯 JSON，检查失败不改变退出码（结果在 JSON 里）：

```bash
./installer/bin/loom list-disks --json
# [{path,size,model,serial,tran}]：候选整盘（排除 live 启动盘）

./installer/bin/loom validate --config installer/example-config.json
# {ok, errors:[{field,msg}]}：一次收集多个字段错误

./installer/bin/loom preflight --json
# {checks:[{id,label,ok,detail,fatal}]}：root/arch/uefi/live/mnt/network/claude/memory/tools
# 只报告；fatal=true 表示会阻塞真实安装，memory 仅警告

./installer/bin/loom preflight --json --profile headless
# headless 不装 claude-code，跳过 claude CDN 检查

./installer/bin/loom plan --config installer/example-config.json --json
# {protocol, steps:[{id,label,weight}], phases:{fetch,build}}
# --dry-run 只返回前 5 步
```

`--progress` 模式把长命令输出在进程内转成 JSONL（日志 + fetch/build 进度），
不再经过 shell 管线；普通模式把合并输出原样写到终端与日志。progress 事件
形如 `{"type":"progress","id":"install","done":3,"total":5}`，日志事件形如
`{"type":"log","line":"[HH:MM:SS] ..."}`。Rust 测试覆盖 relay 解析/分帧、
规划/校验协议，无需 root 或磁盘。

CI（GitHub Actions）覆盖：`nix flake check --no-build`、安装器 fixture 的
encrypt × mesh 组合求值、随仓库二进制版本与 `Cargo.toml` 一致、nixfmt /
deadnix / shellcheck、Loom 的 fmt/clippy/test 和无头 TUI 冒烟。

## 用户环境

> AI 工具（Claude Code / Continue / pi / herdr）与 gnome-keyring 只在 desktop
> profile 安装；headless 不加载 `home/wzy/ai.nix`，也不启用 keyring。

### Claude Code（仅 desktop profile）

- 安装 nixpkgs 的 `claude-code`（unfree，已通过 `allowUnfreePackages` 放行）。
- 非敏感配置在 `~/.claude/settings.json` 的 `env` 块（`home/wzy/claude.nix`
  种子式部署）：`ANTHROPIC_BASE_URL`、DeepSeek 模型等，只注入 Claude Code
  自己的会话，不进 shell 环境。
- API key 存 **gnome-keyring**，启动时经 `apiKeyHelper` 动态读取
  （`secret-tool lookup provider deepseek`）；不进 Nix store、仓库、shell 环境。
- 新机器录入（桌面终端，交互式输入，不留 shell 历史）：

  ```bash
  secret-tool store --label='DeepSeek' provider deepseek
  ```

- 验证：`claude --version`；
  `secret-tool lookup provider deepseek >/dev/null && echo KEY-OK`。

> keyring 只在图形登录（login PAM；greetd 通过 `include login` 继承）时自动解锁；纯 SSH 场景需要指向
> 用户会话的 DBus，例如先
> `export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"`，
> 再 `printf '%s' '<登录密码>' | gnome-keyring-daemon --unlock`。
> 在 home 目录启动 claude 时信任只持续当前会话（设计如此），请在项目目录启动。

### Continue（VS Code 内联补全）

- 只启用 tab 自动补全：模型固定 `deepseek-flash`（DeepSeek FIM
  `/beta/completions`），不配置 chat/agent 模型。
- key 复用 gnome-keyring 的 `provider deepseek` 条目。`home/wzy/continue.nix`
  把 nixpkgs 的 `vscode` 换成启动包装器：启动 `code` 时执行
  `secret-tool lookup provider deepseek`，命中则注入 `CONTINUE_DEEPSEEK_API_KEY`；
  Continue 从 `process.env` 解析 `~/.continue/config.yaml` 里的
  `${{ secrets.CONTINUE_DEEPSEEK_API_KEY }}`。key 不落盘、不进 Nix store。
- 集成终端/task 通过 `terminal.integrated.env.linux` 剔除该变量；没有 key
  或 keyring 超时会通知并以 `--disable-extension continue.continue` 启动本次
  VS Code，避免补全反复 401。录入 key 后需完全退出 VS Code 再启动。
- Continue 相关 VS Code 设置由激活脚本幂等合并（tab 补全开、Next Edit /
  Quick Fix / 遥测关），其他设置不动。配置种子为 `~/.continue/config.yaml`；
  改了 `continue.nix` 里的 YAML 后，删掉本地文件再 `nh os switch` 重新播种。

### pi / herdr / 工具链（仅 desktop profile）

- **DMS 插件**：用 DMS 设置里的插件管理或 `dms plugins install <id>` 手动
  安装/更新；当前使用 `dankNotepadModule`（Notepad 的 chroma 语法高亮/预览）。
- **pi / herdr**：nixpkgs 的 `pi-coding-agent` / `herdr`，随 `nix flake update`
  更新（Nix 版不支持 `pi update` 自更新）。pi 的 `web_search` 扩展由
  `home/wzy/files/pi/mmx-web-search.ts` 管理，底层调用 mmx-cli；改后
  `nh os switch` + pi 里 `/reload`。
- **pi-hermes-memory**：`pi.nix` 把 `npm:pi-hermes-memory@<版本>` 幂等合并进
  `~/.pi/agent/settings.json` 的 `packages`，pi 启动时自动安装（首次需网络）；
  升级改 `pi.nix` 里的版本号，switch 后 `pi update --extensions`。记忆数据在
  `~/.pi/agent/pi-hermes-memory/`，不进仓库。`npmCommand` 固定为
  `${pkgs.nodejs}/bin/npm`，装包不依赖 fnm；`web_search` 调用的 mmx-cli 仍由
  fnm 的 npm 全局安装。
- **mmx-cli**：`fnm install 26 && fnm default 26 && npm i -g mmx-cli`（Node 走
  npmmirror）。
- **视频下载**：`yt-dlp` + 系统 `ffmpeg`；`deno` 处理 YouTube JS challenge。
  高画质/需登录内容用 `yt-dlp --cookies-from-browser chromium <URL>`；
  仅音频用 `yt-dlp -x --audio-format opus <URL>`。
- Node/Rust 工具链由 fnm/rustup 管理，Nix 只装 fnm/rustup 本身。

### zsh

- `programs.zsh.dotDir = ~/.config/zsh`；`.zshrc` / `.zshenv` 只保留键位、
  补全样式、fnm、PATH/镜像/manpager。
- 插件和工具全部由 home-manager 管理，随 nixpkgs 更新：
  zsh-autosuggestions、zsh-syntax-highlighting、fzf（Ctrl+T 文件预览 / Alt+C
  目录预览）、zoxide、yazi、starship、bat、eza。
- 历史文件 `~/.local/state/zsh/history`，HISTSIZE/SAVEHIST = 50000。
- `local.zsh` 由 Nix 部署，目前只是本地覆盖占位；`vim`/`vi` 指向 `nvim`，
  `cat` 用 bat，`ls`/`ll`/`la`/`tree` 用 eza。
- 已验证：fzf 的 Ctrl+R / Ctrl+T / Alt+C、autosuggestions、
  zsh-syntax-highlighting、starship、zoxide、fnm、yazi、补全，以及
  `zsh -c` 非交互 token 读取。

### mihomo

- `services.mihomo`：TUN 模式；面板运行时从 ghfast 下载到
  `/var/lib/private/mihomo/ui`，可在面板里手动更新。
- 配置加密在 `secrets/mihomo-config.yaml.age`（agenix），activation 解密到
  `/run/agenix/mihomo-config`，systemd 通过 `LoadCredential` 读取；明文不进
  Nix store。修改：

  ```bash
  cd secrets
  sudo "$(command -v agenix)" -e mihomo-config.yaml.age -i /var/lib/age/mesh-keys.txt
  ```

  保存后 `nh os switch`，secret 变化会触发 mihomo 重启。
- geodata（`geoip.dat`、`geosite.dat`、`country.mmdb`、`GeoLite2-ASN.mmdb`）
  全部固定走 jsDelivr 的 `meta-rules-dat@release` 镜像，不再直连 GitHub；
  `geo-auto-update: true`，每 24h 更新。jsDelivr 不可达时仍可手动把 dat
  放到 `/var/lib/private/mihomo/` 并 `chmod 666`（DynamicUser 无法覆盖 root
  只读文件）。age key 缺失时 secret 不会解密，服务通过 `ConditionPathExists`
  安静跳过。
- 服务以 `DynamicUser` 运行，状态目录 `/var/lib/private/mihomo`；配置里的
  `./providers/...` 相对于该目录。TUN 需要 `CAP_NET_ADMIN`，
  `auto-detect-interface` 绑定物理网卡还需要 `CAP_NET_RAW`。
- 代理端口 `127.0.0.1:7890`，控制器 `127.0.0.1:9090`。

### 桌面/迁移对照

- **Neovim**：`init.lua` / `lua/config/*` 已迁移；DMS 的 Neovim 模板在种子
  设置中已开启，登录后生成 `colors/dms.lua` 和 lualine 主题。系统不再安装
  vim/gvim，启动器里只有 `nvim.desktop`。
- **kitty**：新建标签页 `Ctrl+Shift+T`，`Ctrl+T` 留给 zsh/fzf；新建窗口
  `Ctrl+Shift+N`。niri 26.04 支持 `ext-background-effect`，kitty 的
  `background_blur 32` 直接生效。
- **Qt**：安装 `qtengine` 并设置 `QT_QPA_PLATFORMTHEME=qtengine`；DMS 生成
  `~/.config/qtengine/config.json`。
- **图标**：DMS 是统一入口，种子使用 Papirus-Dark / Papirus-Light；Nix 安装
  `papirus-icon-theme`、`glib`、`gsettings-desktop-schemas`，并把 schema
  路径加入 `XDG_DATA_DIRS`。不建议让 Nix 接管整个 `settings.json`，否则
  DMS 无法在 GTK/Qt/Quickshell 之间统一应用，GUI 也会只读。
- **Rime**：`fcitx5-rime` 合并万象拼音（取代 rime-ice），通过
  `~/.local/share/fcitx5/rime/default.custom.yaml`
  （`__include: wanxiang_suggested_default:/`）启用；首次登录后部署。换方案
  后原 `rime_ice.userdb` 的自造词不会带入 `wanxiang.userdb`。

## 真机与验证

| 部件 | 型号 | 当前支持 |
|---|---|---|
| 机型 | MECHREVO 无界14 GX4HRXL | 通用 x86_64 |
| CPU | AMD Ryzen 7 8845HS | `linuxPackages_latest`（7.3.7）+ amd-ucode |
| GPU | Radeon 780M（HawkPoint） | `amdgpu` + Mesa |
| 内存 | 16 GiB | zram `min(RAM/2, 8 GiB)`，实际约 7.5 GiB |
| 存储 | Topmore Aquarius 2.05T（NixOS）、YMTC PC300 1T（Windows） | LUKS2 + btrfs |
| 有线网卡 | Motorcomm YT6801 | 7.3.7 内核 `dwmac-motorcomm` |
| 无线/蓝牙 | Intel AX200 | `iwlwifi` + 固件 |
| 声卡 | AMD ACP / HD Audio（Conexant SN6140） | SOF 固件 + PipeWire |

当前系统 27.05.20261206（unstable）/ 内核 7.3.7；systemd-boot 已安装，
Secure Boot 关闭，TPM 2.0 可用。Topmore 上是 LUKS2 + btrfs，YMTC 上的
Windows 保留。两块 NVMe 在 live 与安装后可能互换，配置用 by-id/PARTLABEL。
mihomo、EasyTier（`easytier0`，10.126.126.1/24）当前均在运行；此前已验证
niri/DMS、PipeWire、摄像头和传感器正常；zram 约 7.5 GiB。本机 EC 未暴露
`charge_control_end_threshold`，DMS 的电池充电上限不会生效。更早的
live/安装验证记录（2026-11-23，26.05/26.11）保留在 git 历史中。

如果 Rime 没有加载万象拼音（例如旧系统还留着 rime-ice 的 `build/` 部署）：

```bash
rm -rf ~/.local/share/fcitx5/rime/build
systemctl --user restart app-org.fcitx.Fcitx5@autostart.service
```

## SSH 与账户

- 所有 NixOS 主机启用 OpenSSH，**只在 mesh 接口 `easytier0` 放行 22**
  （局域网不暴露），**只有 `wzy` 可以密钥登录**；root 禁止 SSH
  （`PermitRootLogin = "no"`），日常运维用 `wzy` + sudo。
- SSH 公钥在 `modules/ssh-keys.nix`：wujie14、samsung、t14 互为 peer，
  互相接受对方的 wzy key；没有专门的管理员/break-glass 主机。
- 密码不保存在仓库：LUKS/wzy/root 密码由安装器掩码输入设置；之后用本机
  `passwd` 修改。密码同时用于图形登录、sudo 和 keyring 解锁。

## 注意

- 真机安装会清空选中的整盘（wujie14 的 NixOS 盘是 2.05T Topmore；
  Windows 在 1T YMTC）。不要按 `nvme0n1`/`nvme1n1` 写死，先用 `lsblk` 按
  型号/容量确认。
- 仓库是公开的（安装器入口依赖公开 raw/Pages）。当前 secrets 均为 `*.age`；
  早期历史曾包含明文 mihomo 订阅链接和初始密码哈希，已评估并接受该暴露；
  如以后清理，先轮换订阅 token，再用 `git filter-repo` 重写历史。
- `/var/lib/age/keys.txt` 或 `/var/lib/age/mesh-keys.txt` 丢失会导致对应
  secret 无法解密（GitHub token / mesh），务必备份。
- 没有磁盘 swap，不能休眠；睡眠使用 s2idle。

## 后续可做

- 需要开机免输 LUKS 密码时，按安装文档配置 TPM2。
- 想在 systemd-boot 菜单直接选 Windows，启用
  `boot.loader.systemd-boot.edk2-uefi-shell.enable` 并用 `extraEntries` 经
  UEFI Shell 链载 Windows 的 `bootmgfw.efi`；否则用 F7 启动菜单。
- 迁移 Rime 用户词典/配置：Arch 的 `~/.local/share/fcitx5/rime` 中的
  `*.userdb`、`sync/` 等可复制到新系统同一路径。
- 检查 DMS 种子中的城市（天气）、电池阈值、图标主题是否符合预期；可随时
  在 DMS 设置里修改。
