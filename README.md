# NixOS 配置（通用）

对齐当前 Arch 环境的通用 NixOS 配置：共享系统模块（`modules/`）+ home-manager
用户层（`home/wzy/`），机器专属的硬件/磁盘/引导放在 `hosts/<name>/` 薄层。
先在现有机器上构建验证，再安装到真机。
桌面使用 nixpkgs 原生集成的 Dux Shell（DMS）与 Dux Greeter，不需要额外的 flake 输入。

当前主机：`wujie14`（MECHREVO 无界14 真机，manual host）；安装器生成的设备配置
放在 `hosts/<hostname>/`，提交后自动成为 `nixosConfigurations.<hostname>`。
加新机器：`nixos-generate-config` 生成 `hosts/<name>/hardware.nix`，写一个
`default.nix`（stateVersion + 少量覆盖），再在 flake 里加一个 `mkHost` 条目。

## 硬件（wujie14 真机）

| 部件 | 型号 | NixOS 支持 |
|---|---|---|
| 机型 | MECHREVO 无界14 GX4HRXL | 通用 x86_64 |
| CPU | AMD Ryzen 7 8845HS | `amd-ucode` + `linuxPackages_latest`（7.3.5） |
| GPU | Radeon 780M（HawkPoint） | `amdgpu` + Mesa |
| 内存 | 16 GiB | zram 8 GiB（zstd，无 zswap/磁盘 swap） |
| 存储 | Topmore Aquarius 2.05T（NixOS）、YMTC PC300 1T（Windows） | btrfs + LUKS；设备名可能变化，配置用 PARTLABEL |
| 有线网卡 | Motorcomm YT6801 | 7.3.5 内核 `CONFIG_DWMAC_MOTORCOMM=m` |
| 无线/蓝牙 | Intel AX200 | `iwlwifi` + 固件 |
| 声卡 | AMD ACP / HD Audio | SOF 固件 + PipeWire |

## zram / swap

- `modules/system.nix` 启用 zram（zstd，priority 100），并显式关闭 zswap：
  `boot.zswap.enable = false` + 内核参数 `zswap.enabled=0`。
- `hosts/wujie14/default.nix` 把真机 zram 上限设为 8 GiB
  （`memoryMax = 8 * 1024 * 1024 * 1024`；`memoryPercent = 100` 是为了避免
  共享模块里的 50% 上限把它压到约 7 GiB）。共享模块默认 50%。
- `swapDevices = [ ]`，没有磁盘 swap 分区或 swapfile；swap 只来自 zram。
  因此不支持休眠（hibernation），睡眠使用 s2idle。
- `vm.swappiness = 100`，优先使用压缩后的 zram。
- zram 的 8 GiB 是上限，不是开机就占用 8 GiB；按实际换出量动态使用。

## 桌面方案

nixpkgs 的 `nixos-unstable` 已原生包含 Dux 全家桶：

| 组件 | NixOS 选项 |
|---|---|
| Dux Shell（状态栏/启动器/通知/锁屏/截图/电源菜单） | `programs.dux-shell.enable` |
| Dux Greeter（niri 图形登录界面） | `services.displayManager.dux-greeter.enable` |
| Dux Files | `programs.dux-files.enable` |
| Dux Calendar | `programs.dux-calendar.enable` |
| Dux Search | `programs.dux-search.enable` |
| Dux GOP | `pkgs.dux-gop` |
| niri | `programs.niri.enable` |
| 输入法 | `i18n.inputMethod` + fcitx5-rime |

niri 的基础配置在 `home/wzy/files/niri/config.kdl`；DMS 生成的
`~/.config/niri/dms/*.kdl`（颜色、布局、输入、窗口规则、按键）通过 include 生效。
按键首次从 Arch 的 DMS 配置种下，之后由 DMS 的设置界面管理。

## 结构

```
flake.nix                      # mkHost 通用构造器 + nixos-unstable + home-manager + agenix
flake.lock                     # 已锁定输入
install.sh                     # 交互式安装器 curl bootstrap（live ISO 内 sudo bash）
installer/                     # Loom 前端（loom/ Rust 源码）+ 无 TUI 后端 + 共享库（见 docs/installer-design.md）
profiles/                      # 可选能力，由 host 显式 import
  desktop.nix                  # niri / Dux Shell / 输入法 / 字体
  mesh.nix                     # mihomo + EasyTier
hosts/                         # 机器专属薄层：硬件、磁盘、引导
  wujie14/                     # 真机：MECHREVO 无界14
    default.nix                # imports hardware/disk + profiles + modules/ssh-keys.nix
    hardware.nix               # 内核、固件、显卡（AMD）
    disk.nix                   # btrfs 子卷 + LUKS + systemd-boot
  installer/                   # 安装器模板（default/hardware/disk；不直接作为 host）
    default.nix                # host 模板：desktop + ssh-keys + installer.* 选项
    hardware.nix               # hardware.facter.reportPath（nixpkgs 内置模块）
    disk.nix                   # 参数化 disko：GPT ESP + LUKS（可选）+ btrfs 子卷
  <hostname>/                  # 安装器生成并提交的真机配置（模板副本 + 生成文件）
modules/
  system.nix                   # 本地化、网络、音频、用户、zram
  ssh-keys.nix                 # SSH 公钥 + 仅密钥登录（wujie14 与生成的 host 共用）
  secrets.nix                  # age 身份路径 + agenix secret 声明
  packages.nix                 # 系统排查/维护工具
  virtualisation.nix           # libvirt / virt-manager
  desktop.nix                  # 桌面实现（由 profiles/desktop.nix 导入）
  mihomo.nix                   # mihomo 服务（TUN + 运行时下载面板）
  easytier.nix                 # EasyTier mesh
secrets/
  agenix-rules.nix             # agenix CLI 的接收者公钥（可提交）
  mihomo-config.yaml.age       # 加密后的 mihomo 配置（可提交）
  easytier-network.env.age     # 加密后的 EasyTier 网络名/密码（可提交）
home/wzy/                      # home-manager 用户配置
  files/niri/config.kdl        # 基础 niri 配置（include DMS 运行时片段）
  files/niri/dms-binds.kdl     # DMS 按键种子（来自 Arch）
  files/kitty/                 # kitty.conf + DMS 主题种子
  files/fcitx5/                # 字体、左 Shift 切换、输入法列表
  files/nvim/                  # 迁移的 Neovim 配置
  files/dms/                   # DMS settings/session 种子（来自 Arch）
  files/starship.toml          # starship 配置
  files/zsh/                   # 精简的 .zshrc/.zshenv + local.zsh
  dms.nix / nvim.nix / zsh.nix # 种子激活与用户配置
docs/install-real-hardware.md  # 真机手工安装步骤（会清空 2.05T Topmore）
docs/installer-design.md       # 交互式安装器设计 + 实现记录（v1 已实现）
```

## 日常维护

- 首次进入仓库执行 `direnv allow`，之后自动加载 devShell：`nixd`、`nixfmt`、
  `statix`、`deadnix`、`nh`、`nix-output-monitor`、`agenix`。
- 切换：`nh os switch`，或 `sudo nixos-rebuild switch --flake .#wujie14`。
  注意 flake host 名不总是等于 hostname：`nh` 默认按本机 hostname 选 attr。
  wujie14 已转入 repo 工作流：`hosts/wujie14` 把 `NH_FLAKE` 覆盖为
  `~/nixos-config#wujie14`（2026-11 重装后该目录就是安装器生成的配置，
  与实机磁盘布局一致），改动后直接 switch，无需再同步 /etc/nixos；
  新文件要 `git add` 后 flake 才看得到。path A 新装机器默认仍指
  `/etc/nixos#<hostname>`（首启生成目录尚未 git add，且 repo 可能未导出）；
  转入 repo 工作流时照 wujie14 改 `hosts/<hostname>/default.nix` 的
  `NH_FLAKE` 一行即可，/etc/nixos 留作已知良好备份。
- 检查：`nix flake check --no-build`；格式化：`nixfmt $(git ls-files '*.nix')`。
- 系统密钥用 agenix：`cd secrets && sudo "$(command -v agenix)" -e mihomo-config.yaml.age -i /var/lib/age/keys.txt`。
  age 私钥 `/var/lib/age/keys.txt`（0600，root）务必备份；新机器必须恢复它。

## 交互式安装器（curl + Loom）

在任意 x86_64 UEFI 机器上，用官方 NixOS live ISO 启动后，一条命令进入 TUI
安装这套 desktop（+ 可选 mesh）配置。设计与实现细节见
[docs/installer-design.md](docs/installer-design.md)；手工安装步骤见
[docs/install-real-hardware.md](docs/install-real-hardware.md)。

```bash
curl -fsSL https://zhiying-326.github.io/nix | sudo bash   # Loom ratatui 前端
```

默认前端是 Loom（Rust/ratatui，源码在本仓库 `installer/loom/`，2026-12-02
由原独立仓库 subtree 合并而来，历史保留）：
问卷即时校验、密码掩码，安装时渲染**步骤清单 + 进度条 + 滚动日志**（不再交还
终端干等）。gum 前端已移除；`--loom` 保留兼容旧命令（no-op）。
二进制是全静态 musl 构建，随仓库携带（`installer/bin/loom`，用
`./installer/update-loom.sh` 从 `installer/loom` 重建），与后端 bash 同一
commit，`INSTALLER_REF` 可整体回退/复现。
在真实 TTY 上 `install.sh` 会先 `setfont` 加载随附的
`installer/fonts/loom-console.psfu`（spleen 衍生，BSD-2-Clause）；Loom 启动时
也会按 backend 旁的同一路径再尝试一次（`LOOM_CONSOLE_FONT` 可覆盖），所以
`./installer/bin/loom --backend ./installer/backend.sh` 手动运行同样有效。
live ISO 默认内核字体只有 CP437，没有圆角边框 ╭╮╰╯ 和 ✓✗ 等字形，不加载会
显示成方框；图形终端 / ssh 等 pty 上无法修改宿主字体，静默跳过。退出键为
**Ctrl+Q**（Ctrl+C 不绑定，避免“打断”误触），Esc 统一为返回。

> 短链是 GitHub Pages 上的固定转发页（仓库 `zhiying-326/zhiying-326.github.io`
> 的 `nix` 文件，写一次不再维护），永远拉取主仓库 main 的最新 `install.sh`，
> 环境变量与参数原样透传。等价长命令：
> `curl -fsSL https://raw.githubusercontent.com/zhiying-326/nixos-config/main/install.sh | sudo bash`。

- 固定用户 `wzy`；TUI 依次选择：目标整盘（显示现有分区）→ LUKS（默认开）→
  是否 mesh → hostname → age key 路径 / EasyTier 静态 IPv4（mesh）→ LUKS/wzy/root 密码 → 汇总。
- 目标盘用 `/dev/disk/by-id/`，自动排除 live 启动盘；目标盘至少 20 GiB
  （桌面闭包解包约 10.4 GiB）；发现 NTFS/ESP 会警告；最后必须输入 `ERASE`
  （或磁盘名）确认清盘。**只操作选中的整盘**，Windows 在另一块盘不受影响。
- TUI 输入的 hostname 同时作为 flake host 名：安装器生成 `hosts/<hostname>/`
  （模板副本 + settings.nix + hardware-report.json）并安装 `#<hostname>`；
  `NH_FLAKE` 指向 `/etc/nixos#<hostname>`。重装同名机器会覆盖目标
  `/etc/nixos` 里的同名 host（旧版仍在 git 历史里）。
- 安装完成后默认把 repo 复制到目标 `/home/wzy/nixos-config`，并用生成的
  `hosts/<hostname>` 覆盖同名目录；首启后 `cd ~/nixos-config && git diff`
  检查并 commit/push。安装器不自动 commit/push；`INSTALLER_EXPORT_HOME=0`
  可关闭该复制。提交后的 `hosts/*` 就是设备清单，也会被 CI 一起 eval。
  若安装时用 tag/commit 固定 ref，home repo 可能是 detached HEAD，首启后先
  `git switch -c install-<hostname>` 再提交。
- 密码只经 Loom 掩码输入收集到内存：不写文件/日志/命令行/Nix store；
  LUKS 密码经 `/run` tmpfs 0600 文件传给 disko，装完即删；wzy/root 密码经
  `nixos-enter + chpasswd` 的 stdin 设置。
- mesh 需要 age key：安装前校验公钥匹配 `secrets/agenix-rules.nix` 且能解密现有
  secrets；校验通过后先缓存到 `/run`（0600），再复制到目标 `/var/lib/age/keys.txt`
  （0600 root），首次启动自动解密。mesh + 不启用 LUKS 会警告（key 将明文落盘）。
- 硬件用 `nixos-facter` 报告（nixpkgs 内置 `hardware.facter` 模块），不生成
  `fileSystems`，与 disko 不冲突。清盘前先完整求值目标系统，配置有错不会动磁盘。
- 安装后配置在 `/etc/nixos/hosts/<hostname>`；日后升级：
  `sudo nixos-rebuild switch --flake /etc/nixos#<hostname>`（或直接 `nh os switch`）。

只打印不修改磁盘（dry-run）：

```bash
curl -fsSL https://zhiying-326.github.io/nix | sudo bash -s -- --dry-run
```

无人值守（CI/测试；config 不含密码，密码只经环境变量）：

```bash
# preflight 要求 root。在 root shell 里 export，避免密码进入命令行/ps；
# 本地也可用 read -rs 读取，CI 直接用 secret 环境变量。
sudo -i
cd /path/to/nixos-config
export INSTALLER_LUKS_PASSWORD='...'
export INSTALLER_WZY_PASSWORD='...'
export INSTALLER_ROOT_PASSWORD='...'
nix develop .#installer -c ./installer/backend.sh \
  --config installer/example-config.json \
  --disk /dev/disk/by-id/nvme-... --yes-erase
```

> `installer/example-config.json` 的 `disk` 是占位符，必须用 `--disk` 覆盖或先编辑；
> 没有显式 `--yes-erase`（或 config 里的 `"confirm": "ERASE"`）会拒绝清盘。

### 后端查询子命令（Loom 前端协议 v1.4）

`backend.sh` 为 Loom 等前端提供查询子命令：不安装、不需 root/live 环境，
只报告结果；stdout 是纯 JSON（警告走 stderr），检查失败不改退出码（结果在 JSON 里）：

```bash
./installer/backend.sh list-disks --json
# [{path,size,model,serial,tran}]：候选整盘（排除 live 启动盘，by-id/by-path 稳定路径）；
# tran 是接口（nvme/sata/usb/...），可为 ""

./installer/backend.sh validate --config installer/example-config.json
# {ok, errors:[{field,msg}]}：复用安装期校验器，一次收集多个字段错误

./installer/backend.sh preflight --json
# {checks:[{id,label,ok,detail,fatal}]}：环境面板，固定顺序 8 项
# root/arch/uefi/live/mnt/network/memory/tools；只报告不阻塞，
# fatal=true 表示该项会阻塞真实安装；memory 仅警告（fatal=false）

./installer/backend.sh plan --config installer/example-config.json --json
# {protocol, steps:[{id,label,weight}], phases:{fetch,build}}：安装步骤计划
# 前端据此渲染清单/加权 gauge，不再硬编码步骤；--dry-run 只返回前 5 步
```

`--dry-run --progress` 以 JSONL 步骤事件跑 preflight → 清盘前 eval + disko dry-run，
不产生任何磁盘修改（仍需 root/live 环境；可用来预演前端进度面板）。

`--progress` 模式下，后端把长命令输出通过随附的 `installer/bin/loom relay`
转成 JSONL（日志落盘 + fetch/build 进度），解析逻辑不再放在 bash 管线里；
旧二进制或缺 relay 时自动回退纯 bash 解析，`INSTALLER_RELAY=0` 可强制回退。

### 安装进度与实时输出（协议 v1.2）

`--progress` 模式下长命令（disko、nixos-install 等）不再只写日志文件：
stdout+stderr 合并后**逐行实时流式**转发（按 `\n` 与 `\r` 双切行以兼容 nix
进度动画，丢弃空行与除 tab 外的控制字符）。每行产生一个 log 事件：

```jsonl
{"type":"log","line":"[HH:MM:SS] <原始行>"}
```

同时把 `[HH:MM:SS] line` 追加到日志文件；nix 下载行还会解析出进度事件：

```jsonl
{"type":"progress","id":"install","done":3,"total":5}
```

解析规则（只有这两类行产生 progress，其余行仅 log）：

- `these N paths will be fetched ...` → `total=N`、`done=0`；
- `copying path '...'` → `done+1`（`total>0` 时钳制到 `total`）；
- 未出现批次头时 `total=0`，前端按不确定进度（indeterminate）渲染。

`id` 是当前运行步骤（`step_start` 记录、`step_done` 清空）；disko 若输出
同类行同样归到 disko 步骤。命令退出码经 pipefail 原样传播，失败仍触发
ERR trap 并发 `{"type":"done","ok":false,...}`。普通模式（不带 `--progress`）
行为不变。回归测试：`bash installer/test-progress.sh`（假 nix 输出 fixture，
无需 root/磁盘）。

> 状态：v1 已实现并通过本地 eval/shellcheck/格式化检查；VM 端到端
> （`backend.sh --config`，desktop + LUKS，mesh=false）已跑通；mesh=true、低内存
> 与真机全场景仍待验证。
> 建议用 tag/commit 固定 ref（`INSTALLER_REF` 支持 tag、分支和 commit SHA）：
> `curl -fsSL https://zhiying-326.github.io/nix | sudo env INSTALLER_REF=v1.0 bash`。
> 注意 `INSTALLER_REF=v1.0 curl ... | sudo bash` 的变量只作用于 curl，
> 不会传给 sudo bash，实际仍会拉 main。
> 入口依赖**主仓库与短链仓库都公开**（匿名 raw/Pages 访问）；主仓库若改回 private，curl 会 404（某些网络
> 还会把 404 拦截成 HTML 页，表现为 `bash: <!DOCTYPE html>`）。

## 真机验证记录（wujie14）

### 真机 live 环境验证结果（2026-11-23，NixOS 26.05 minimal ISO，内核 6.18.64）

在不安装、不写磁盘的前提下，用 live 环境对 `wujie14` 做了硬件与构建核对：

- DMI：MECHREVO wujie14 Series GX4HRXL / GX4HRXL，BIOS N.1.14MRO19（2025-01-17）
- Wi-Fi AX200 正常（`iwlwifi` + `iwlwifi-cc-a0-77.ucode`），蓝牙 `hci0` 固件加载
- Radeon 780M（`amdgpu`）正常，eDP 2880x1800，背光 `amdgpu_bl1` 可调
- 音频为 Conexant SN6140（`snd_hda_intel` + `snd_hda_codec_conexant`），
  扬声器/耳机/内置麦克风齐全；`speaker-test` 播放 1 秒测试音无报错
- 触摸板、键盘、摄像头、电池、k10temp/amdgpu 温度传感器均正常
- NVMe SMART：Topmore 0% 磨损 / 0 media errors；YMTC 3% 磨损 / 0 media errors
  （live 时 Topmore 是 nvme0n1，安装后重启变成 nvme1n1）
- UEFI 64-bit，Secure Boot 关闭；Windows Boot Manager 在 YMTC 的 ESP，
  当前 Linux Boot Manager 指向 Topmore 的 ESP/systemd-boot；TPM 2.0 可用
- live 6.18.64 内核不含 YT6801 驱动，但目标内核 7.3.5 已确认
  `CONFIG_DWMAC_MOTORCOMM=m`，且 `dwmac-motorcomm.ko` 带有
  `pci:v00001F0Ad00006801...` 别名（YT6801）
- 目标内核 7.3.5 已核对：`DRM_AMDGPU`、`IWLWIFI`/`IWLMVM`、HDA Conexant/Realtek、
  AMD ACP/SOF、NVMe、`DM_CRYPT`、btrfs、ext4、vfat、`KVM_AMD` 均为 `=m`/`=y`
- linux-firmware 20261019 / sof-firmware 2025.12.2 / alsa-firmware 1.2.4
  包含 AX200、Intel 蓝牙、AMD GPU（yellow_carp）、AMD CPU ucode（fam19h）等文件
- 整机 `system.build.toplevel` 求值通过（`nixos-system-wujie14-26.11.20261121`）。
  dry-run 显示完整闭包约 3.8 GiB 下载 / 10.4 GiB 解包；live 的 7.5 GiB
  内存盘不适合直接全量构建。`nixos-install` 会把 Nix 复制到目标系统并在
  `/mnt/nix/store` 中构建，安装不受这个内存盘限制；全量构建结果以实际安装验证为准
- 本机 EC 未暴露 `charge_control_end_threshold`，DMS 的电池充电上限在
  wujie14 上不会生效

### 真机安装结果（2026-11-23，NixOS 26.11 / 内核 7.3.5）

- 已安装到 Topmore Aquarius 2.05T：LUKS2 + btrfs 子卷；YMTC PC300 1T 的 Windows 保留
- systemd-boot 已安装，BootOrder 优先 NixOS；Windows 可用固件菜单选择
- root 与 `wzy` 均仅密钥 SSH；密码不在仓库，安装时在重启前用 `nixos-enter` 设置
- YT6801 由 `dwmac-motorcomm` 驱动，`enp2s0` 正常；AX200 Wi-Fi 正常
- zram 8 GiB（zstd）、zswap 关闭、无磁盘 swap，`vm.swappiness=100`
- DMS/niri/dfiles/dcal/dsearch、PipeWire、摄像头正常；无 failed user units
- **设备名会互换**：安装后 Topmore/NixOS 是 `nvme1n1`，YMTC/Windows 是 `nvme0n1`；
  配置使用 `PARTLABEL`/`by-id`，不要按 `nvme0n1` 写死
- mihomo geodata 已改为首次启动自动从 jsDelivr 下载（`geo-auto-update`）；
  jsDelivr 不可达时仍可手动把 `geosite.dat`、`geoip.dat`、`geoip.metadb`、
  `Country.mmdb` 放到 `/var/lib/private/mihomo/`（需 `chmod 666`，服务是
  DynamicUser，root 属主的只读文件会挡住自动更新）

如果 Rime 没有加载万象拼音（例如旧系统还留着 rime-ice 的 `build/` 部署），执行：

```bash
rm -rf ~/.local/share/fcitx5/rime/build
systemctl --user restart app-org.fcitx.Fcitx5@autostart.service
```

## 只验证真机配置能否构建（不安装）

在任意有 Nix 的环境（包括另一台机器）中：

```bash
nix build .#nixosConfigurations.wujie14.config.system.build.toplevel -L
```

这一步只构建，不会改动任何分区。通过后再按
[docs/install-real-hardware.md](docs/install-real-hardware.md) 安装。

## Nix 与 Dux Shell 的分工

**DMS 运行时管理（`nixos-rebuild` 和重启不会覆盖）：**

- `~/.config/dms/settings.json`、`~/.local/state/dms/session.json`
- `~/.config/niri/dms/*.kdl`（颜色、布局、输入、窗口规则、按键）
- `~/.config/kitty/dank-theme.conf`、`dank-tabs.conf`
- `~/.config/nvim/colors/dms.lua`、`~/.config/nvim/lua/lualine/themes/dms.lua`
- `~/.config/qtengine/config.json`、`~/.config/gtk-4.0/gtk.css`
- `~/.local/share/fcitx5/themes/dms/*`（DMS 生成的输入法主题资产）

在 DMS 设置界面里的改动会直接写入这些文件并持久化。Nix 不会在后续
`switch`/重启时覆盖它们。

**Nix 管理（改动需要 rebuild）：**

- 基础 niri `config.kdl`（结构、动画、启动项、include 列表）
- `kitty.conf`、Neovim 的 `init.lua` / `lua/config/*`
- fcitx5 的 `config` / `profile` / `conf/classicui.conf`
  （字体 `Noto Sans CJK SC 11`、左 Shift 切换、临时切换无快捷键、Theme=dms）
- DMS 首次种子：`files/dms/*.json`、`files/niri/dms-binds.kdl`、kitty 主题种子
- 系统包、字体、环境变量（`TERMINAL=kitty`、`BROWSER=chromium`、
  `QT_QPA_PLATFORMTHEME=qtengine`）

**首次种子规则：**

- 仅当目标文件不存在或为空时才写入种子；已有文件（包括 GUI 修改）不会被覆盖。
- 想恢复某项的种子：删除对应的运行时文件，再重新激活/登录。
- 想从零开始：删除 `~/.config/dms/settings.json`，下次登录会重新种下
  `files/dms/settings.json` 的内容。

种子中的 DMS 设置来自 Arch 当前配置，包含：Neovim 模板已开启、Papirus 图标、
电池充电上限 80%（注意：本机 EC 未暴露 `charge_control_end_threshold`，该项在
wujie14 上不会生效）、天气位置和粉色动态主题种子。另外固化了以下偏好的初始值：

- 光标：输入时隐藏，空闲 5000ms 后隐藏
- OSD：音量/亮度总是显示百分比
- 通知：历史 100 条 / 14 天，显示倒计时条
- 电源：睡眠前自动锁屏
- 键盘：启动时开启 Num Lock
- 启动器：`terminalOverride=kitty`
- 托盘：图标不染色（保持 Papirus 原色）
- 剪贴板历史：100 条 / 单条上限 10 MiB / 30 天自动清理 / 启动不清空

需要调整可直接在 DMS 里改。`screenshotAnnotate` 需要 DMS 2.2+，当前 nixpkgs 的
DMS 2.1.2 不支持，因此没有写入。

## 图标主题

- **DMS 是统一入口**：种子 `settings.json` 中
  `iconThemeDark=Papirus-Dark`、`iconThemeLight=Papirus-Light`、
  `iconThemePerMode=true`。DMS 会把图标主题同步到 GTK、Qt/qtengine
  （`~/.config/qtengine/config.json` 的 `iconTheme`）和 Quickshell
  （DMS 自己的托盘/启动器）。
- Nix 安装 `papirus-icon-theme`、`glib`、`gsettings-desktop-schemas`，并把
  schema 路径加入 `XDG_DATA_DIRS`，让 DMS 的 gsettings 读写完整。
- **不建议把整个 `settings.json` 交给 Nix 管理**。图标主题适合固化首次默认值；
  之后在 DMS 设置里的改动会持久化。如果 Nix 接管整个文件，DMS 无法在
  GTK/Qt/qtengine/Quickshell 之间统一应用，GUI 也会变成只读。
- Fcitx5 的托盘图标是 StatusNotifierItem，`IconName` 随当前输入法变化
  （例如 `fcitx-rime`）。在 Papirus-Dark 下它显示 Papirus 的 Rime Ψ 图标；
  如果希望显示“中/英”文字，可在 `classicui.conf` 开 `PreferTextIcon=True`。

## Claude Code

- 安装 nixpkgs 的 `claude-code`（unfree，已通过 `allowUnfreePredicate` 放行）。
- 非敏感配置在 `~/.claude/settings.json` 的 `env` 块（`home/wzy/claude.nix`
  种子式部署）：`ANTHROPIC_BASE_URL`、DeepSeek 模型等，只注入 Claude Code
  自己的会话，不进 shell 环境。
- API key 统一存 **gnome-keyring**，启动时经 `apiKeyHelper` 动态读取
  （`secret-tool lookup provider deepseek`）；不进 Nix store、仓库、shell 环境。
- 新机器录入（桌面终端，交互式输入，不留 shell 历史）：

  ```bash
  secret-tool store --label='DeepSeek' provider deepseek
  ```

- 验证：

  ```bash
  claude --version
  secret-tool lookup provider deepseek >/dev/null && echo KEY-OK
  ```

> keyring 只在图形登录（dms-greeter PAM）时自动解锁；纯 SSH 场景需要指向
> 用户会话的 DBus，例如先
> `export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"`，
> 再 `printf '%s' '<登录密码>' | gnome-keyring-daemon --unlock`。
> 在 home 目录启动 claude 时信任只持续当前会话（设计如此），请在项目目录启动。

## Continue（VS Code 内联补全）

- 只启用 tab 自动补全：模型固定 `deepseek-flash`（DeepSeek FIM
  `/beta/completions`），不配置 chat/agent 模型。
- key 复用 gnome-keyring 的 `provider deepseek` 条目。`home/wzy/continue.nix`
  把 nixpkgs 的 `vscode` 换成启动包装器：启动 `code` 时执行
  `secret-tool lookup provider deepseek`，命中则注入 `CONTINUE_DEEPSEEK_API_KEY`；
  Continue 从 `process.env` 解析 `~/.continue/config.yaml` 里的
  `${{ secrets.CONTINUE_DEEPSEEK_API_KEY }}`。key 不落盘、不进 Nix store。
  用专用变量名避免与工作区 `.env` 或其它工具的同名变量冲突。
- 集成终端/task 通过 `terminal.integrated.env.linux` 剔除该变量，避免终端里的
  子进程继承 key。
- key 不存在 / keyring 超时：桌面通知，并以
  `--disable-extension continue.continue` 启动本次 VS Code，避免补全反复 401。
  录入 key 后需完全退出 VS Code 再启动（已有实例不会重新读 keyring）。
- Continue 相关 VS Code 设置由激活脚本幂等合并：开启 tab 补全，关闭
  Next Edit / Quick Fix / 遥测；其他设置不动。
- 配置种子为 `~/.continue/config.yaml`。改了 `continue.nix` 里的 YAML 后，
  删掉本地文件再 `nh os switch` 重新播种。

## 用户级工具

- **DMS 插件**：用 DMS 设置里的插件管理或 `dms plugins install <id>` 手动安装/更新；
  当前使用 `dankNotepadModule`（Notepad 的 chroma 语法高亮/预览）。
- **pi / herdr**：nixpkgs 的 `pi-coding-agent` / `herdr`，随 `nix flake update` 更新
  （Nix 版不支持 `pi update` 自更新）。pi 的默认网页搜索 `web_search` 扩展由
  `home/wzy/files/pi/mmx-web-search.ts` 管理（链接到 `~/.pi/agent/extensions/`），
  底层调用 mmx-cli，改后 `nh os switch` + pi 里 `/reload`
- **pi-hermes-memory**：pi 持久记忆/会话搜索插件。`pi.nix` 把
  `npm:pi-hermes-memory@<版本>` 幂等合并进 `~/.pi/agent/settings.json` 的 `packages`，
  pi 启动时自动安装（首次需网络）；升级改 `pi.nix` 里的版本号，
  switch 后 `pi update --extensions`。记忆数据在 `~/.pi/agent/pi-hermes-memory/`，
  不进仓库；旧会话索引用 pi 里 `/memory-index-sessions`。
  **pi 的 npm 来源**：pi 本体运行时用 nix 自带 nodejs（wrapper 直接 exec store 里的 node），
  不依赖 fnm；但装 npm 包默认 spawn PATH 上的 npm（即 fnm 的）。`pi.nix` 已把 `npmCommand`
  固定为 `${pkgs.nodejs}/bin/npm`（与 pi 运行时同一 node 推导，shebang 已被 nixpkgs patch 成 store 绝对路径），
  故装包也不依赖 fnm/系统 Node。已用 `PATH=/usr/bin:/bin`（无 fnm）验证 `pi install` 成功。
  注意：`web_search` 底层调用的 mmx-cli 仍由 fnm 的 npm 全局安装，那是独立依赖。
- **mmx-cli**：`fnm install 26 && fnm default 26 && npm i -g mmx-cli`（Node 走 npmmirror）
- **视频下载**：`yt-dlp`（B站/YouTube 等）+ 系统 `ffmpeg` 合并音视频，
  `deno` 用于 YouTube 的 JS challenge。高画质/需登录内容用
  `yt-dlp --cookies-from-browser chromium <URL>`（Chromium 已登录且 keyring
  已解锁）；仅音频用 `yt-dlp -x --audio-format opus <URL>`。
- Node/Rust 工具链由 fnm/rustup 管理，Nix 只装 fnm/rustup 本身

## zsh

- `programs.zsh.dotDir = ~/.config/zsh`；`.zshrc` / `.zshenv` 已精简，只保留
  键位、补全样式、fnm、PATH/镜像/manpager。
- 插件和工具全部由 home-manager 管理，随 nixpkgs 更新，不需要手动升级：
  - `programs.zsh.autosuggestion` → zsh-autosuggestions
  - `programs.zsh.syntaxHighlighting` → zsh-syntax-highlighting
  - `programs.fzf` → fzf 键位、补全，以及 Ctrl+T 文件预览 / Alt+C 目录预览
  - `programs.zoxide`、`programs.yazi`（原生 `y` 函数）
  - `programs.starship`、`programs.bat`、`programs.eza`
- 原来的 `zplugin` 加载器、`zplugin-status` / `zplugin-update` 已删除；
  更新依赖统一用 `nix flake update` 后重新 `nixos-rebuild switch`。
- 历史文件为 `~/.local/state/zsh/history`，HISTSIZE/SAVEHIST = 50000。
- `local.zsh` 由 Nix 部署，现仅作本地覆盖占位；Claude/DeepSeek 配置已迁
  `~/.claude/settings.json`，密钥迁 gnome-keyring（见 Claude Code 一节）。
- `vim` / `vi` 都指向 `nvim`；`cat` 用 bat，`ls`/`ll`/`la`/`tree` 用 eza。
- 已验证：fzf 的 Ctrl+R / Ctrl+T / Alt+C、autosuggestions、
  zsh-syntax-highlighting、starship、zoxide、fnm、yazi、补全、
  `zsh -c` 非交互 token 读取均正常。

## mihomo

- `services.mihomo` 已启用：TUN 模式；面板运行时从 ghfast 下载到
  `/var/lib/private/mihomo/ui`，可在面板里手动更新。
- **配置加密在 `secrets/mihomo-config.yaml.age`**（agenix）。activation
  解密到 `/run/agenix/mihomo-config`，systemd 通过 `LoadCredential` 读给
  mihomo；明文不进 Nix store。
- age 私钥在 `/var/lib/age/keys.txt`（0600，root），**务必离线备份**；新机器
  必须先恢复该文件，否则 mihomo 配置无法解密。该路径在根子卷上，
  initrd 阶段 activation 可以直接读取，不依赖 `/home` 挂载。
- 修改配置：

  ```bash
  cd secrets
  sudo "$(command -v agenix)" -e mihomo-config.yaml.age -i /var/lib/age/keys.txt
  ```

  保存后重新 `nixos-rebuild switch`，secret 变化会触发 mihomo 重启。
- 服务以 `DynamicUser` 运行，状态目录是 `/var/lib/private/mihomo`；
  配置里的 `./providers/...` 相对于该目录。
- TUN 需要 `CAP_NET_ADMIN`；`auto-detect-interface` 绑定物理网卡还需要
  `CAP_NET_RAW`。防火墙把 `mihomo` 接口设为 `trustedInterfaces`，并把
  `checkReversePath` 设为 `loose`，否则 TUN 回包会被丢弃。
- 代理端口 `127.0.0.1:7890`，控制器 `127.0.0.1:9090`。
- geodata 首次启动自动从 jsDelivr 下载并每 24h 更新；不可达时手动放
  dat 到 `/var/lib/private/mihomo/`，并 `chmod 666`（DynamicUser 无法覆盖
  root 只读文件）。
- **历史提醒**：仓库已公开（安装器入口依赖公开 raw 访问）。当前 secrets 均已加密；
  早期提交曾包含明文 mihomo 订阅链接和初始密码哈希，已评估并接受该暴露。如以后
  想清理，可在服务侧轮换订阅 token 后再用 `git filter-repo` 重写历史。

## 与 Arch 环境的差异

- **Neovim**：`init.lua` / `lua/config/*` 已迁移；DMS 的 Neovim 模板在种子设置中
  已开启，登录后生成 `colors/dms.lua` 和 lualine 主题。
- **Vim/GVim**：不再安装 vim/gvim；系统只保留 Neovim。用户 zsh 里
  `vim` / `vi` 都指向 `nvim`，启动器里只有 `nvim.desktop`。
- **kitty 快捷键**：新建标签页改为 `Ctrl+Shift+T`，`Ctrl+T` 留给 zsh/fzf 的
  `fzf-file-widget`；新建窗口是 `Ctrl+Shift+N`。
- **niri blur**：niri 26.04 支持 `ext-background-effect`，kitty 的
  `background_blur 32` 直接生效，不需要额外 niri 配置。
  参考：[niri v26.04](https://github.com/niri-wm/niri/releases/tag/v26.04)、
  [Window Effects](https://github.com/niri-wm/niri/wiki/Window-Effects)。
- **Qt**：安装 `qtengine` 并设置 `QT_QPA_PLATFORMTHEME=qtengine`；DMS 负责生成
  `~/.config/qtengine/config.json`。
- **rime 词库**：`fcitx5-rime` 已合并 rime-wanxiang（万象拼音，取代原 rime-ice），
  通过 `~/.local/share/fcitx5/rime/default.custom.yaml`
  （`__include: wanxiang_suggested_default:/`）启用；首次登录后由 Rime 部署。
  语法模型 `wanxiang-lts-zh-hans.gram`（约 390 MB）不在 nixpkgs（上游反复覆盖
  同一 LTS 资产），由 `modules/desktop.nix` 固定哈希下载并装入 rime 共享数据
  目录；上游更新 LTS 后构建会报 hash 不匹配，用
  `nix store prefetch-file --json <url>` 重新取哈希更新即可。换方案后原
  `rime_ice.userdb` 的自造词不会带入 `wanxiang.userdb`，需要重新积累。
- **密钥**：AI key 统一存 gnome-keyring（`seahorse` 图形管理），各工具按需取
  （Claude apiKeyHelper / pi auth.json 的 `!command` / Continue 的 code 启动包装器）。
  Nix store 全局可读，
  不要把密钥写进本仓库；系统服务级密钥（mihomo 订阅）已评估并接受风险。

## 后续可做

- 新机器优先用[交互式安装器](#交互式安装器curl--loom)（curl + Loom）；
  手工安装见 [docs/install-real-hardware.md](docs/install-real-hardware.md)。
- 若想在 systemd-boot 菜单直接选 Windows，按 `disk.nix` 注释启用 EDK2 UEFI Shell
  并填入 `efiDeviceHandle`；否则用 F7 启动菜单。
- 需要开机免输 LUKS 密码时，按安装文档配置 TPM2。
- 检查种子中的城市（天气）、电池阈值、图标主题是否符合预期，可在 DMS 设置里改。
- 迁移 Rime 用户词典/配置：Arch 的 `~/.local/share/fcitx5/rime` 中的
  `*.userdb`、`sync/` 等可以复制到新系统同一路径。

## SSH 与账户

- `wujie14` 启用 OpenSSH（防火墙放行 22），`wzy` 和 root 都只允许密钥登录
  （`PasswordAuthentication = false`）。
- 密码不保存在仓库里：新装时在重启前用
  `nixos-enter --root /mnt -c 'passwd wzy; passwd root'` 设置；
  之后用本机 `passwd` 修改。密码同时用于图形登录、sudo 和 keyring 解锁。
- 当前允许的 Mac 公钥和 Arch 公钥已写入 `modules/ssh-keys.nix`（wujie14 与
  安装器目标机共用）；换机器时替换这些公钥即可。

## 注意

- 真机安装会清空 NixOS 目标盘（本机为 2.05T Topmore，原 Arch），Windows 在
  1T YMTC；设备名在 live 和安装后可能互换，不要按 `nvme0n1`/`nvme1n1` 写死，
  先用 `lsblk` 按型号/容量确认。
- 密码不在仓库中；安装时需用 `nixos-enter` 手动设置强密码（LUKS 密码在安装时指定）。
