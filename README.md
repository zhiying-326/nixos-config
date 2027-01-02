# NixOS 配置

通用 NixOS 配置：共享系统模块（`modules/`）+ home-manager 用户层
（`home/wzy/`），机器专属的硬件、磁盘和引导放在 `hosts/<name>/`。
桌面使用 Umbriel（Noctalia 官方 Wayland 合成器）+ Noctalia v5 / Noctalia Greeter。
仓库同时包含交互式安装器 **Loom**（`installer/`）。

当前只有真机 `wujie` 运行 NixOS 27.05 unstable。
`hosts/wujie/` 已提交并由 flake 自动发现；`hosts/0_template/` 是安装器使用的
host 模板，不是 flake host。（`t14`、`samsung` 已不再跑 NixOS，目录已删除；
Lantel 监控也暂时停用。）

## 快速开始

### 已安装机器

```bash
cd ~/nixos-config
direnv allow            # 首次
nh os switch            # 或 sudo nixos-rebuild switch --flake .#wujie
```

安装器生成的 `hosts/<name>/default.nix` 默认把 `NH_FLAKE` 指向
`~/nixos-config#<name>`，所以重装后直接 `cd ~/nixos-config` + `nh os switch`
即可，不需要先把配置同步到 `/etc/nixos`。**新文件必须先 `git add`**，flake
只看得见已跟踪文件；`/etc/nixos` 保留最后一次安装的副本作为已知良好备份。

### 新机器

用官方 NixOS live ISO 启动后：

```bash
curl -fsSL https://zhiying-326.github.io/nix | sudo bash
```

TUI 依次选择目标整盘 → 是否桌面（desktop/headless）→ 是否虚拟化
（libvirt + virt-manager）→ hostname → 是否 mesh → base age key →（mesh）
mesh age key / EasyTier 静态 IPv4 → wzy/root 密码 → 汇总确认。模板不使用
全盘加密（2027-01 起移除 LUKS）。安装器会生成
`hosts/<hostname>/`（模板副本 + `settings.nix` + `hardware-report.json`），安装 `#<hostname>`，并把 repo 复制到目标
`/home/wzy/nixos-config`（`INSTALLER_EXPORT_HOME=0` 可关闭）。生成的 host 默认
把 `NH_FLAKE` 指向 `~/nixos-config#<hostname>`，首启后直接在该目录 `nh os switch`。
新 host 的 SSH `authorized_keys` 默认为空（防火墙也只经 EasyTier mesh 放行），
需在 `modules/ssh-keys.nix` 的 `keys`/`peers` 中登记后再 `nh os switch`。

所有主机都需要 U 盘上的 **base age key**（解密 GitHub token）：只读挂载到
`/tmp/usb`（不要挂 `/mnt`），在 TUI 的 “base age key” 填 `/tmp/usb/keys.txt`。
mesh 主机还需要 **mesh age key**（`/tmp/usb/mesh-keys.txt`），用于
mihomo/EasyTier secrets。完整步骤和公钥校验命令见
[docs/install-real-hardware.md](docs/install-real-hardware.md) 的
「在 live ISO 里使用 U 盘上的 age key」一节。

- **只评估不写盘**：在 Loom 汇总屏按 `d`。CLI 的 `--dry-run` 只在
  `--config` 无人值守模式下有效（不修改目标盘；facter 报告、缓存的 age key
  与日志仍会写到 `/run`、`/tmp` 临时文件）；裸 `install.sh --dry-run` 会被明确拒绝。
- **无人值守**（config 不含密码，密码只经环境变量）：

  ```bash
  sudo -i
  cd /path/to/nixos-config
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
nix build .#nixosConfigurations.wujie.config.system.build.toplevel -L
```

只构建，不碰分区。

## 仓库结构

```
flake.nix                      # nixos-unstable + home-manager + agenix + disko；自动发现 host
flake.lock                     # 已锁定输入
install.sh                     # curl bootstrap（live ISO 内 sudo bash）
installer/                     # Loom 前端 + 后端子命令 + Rust 源码（loom/）
installer/bin/loom             # 随仓库携带的静态 musl 二进制
# lantel/                      监控面板是独立仓库，https://github.com/zhiying-326/lantel
#                              （已暂时从本仓移除，仓库本身保留）
hosts/
  0_template/                  # 安装器 host 模板（置顶，不直接作为 flake host）
  wujie/                       # 真机 host（安装器生成后转入 repo 工作流）
  <hostname>/                  # 安装器生成并提交的配置（settings + hardware-report）
profiles/
  # 全部由 mkHost 无条件导入，按 settings.nix 的 installer.* 用 mkIf 激活；
  # 不再生成静态 profile.nix，也不存在 profile 与 settings 不一致的问题。
  desktop.nix                  # installer.profile = "desktop"（Umbriel/Noctalia + HM 桌面/AI 层）
  headless.nix                 # installer.profile = "headless"（无桌面，合盖不挂起）
  mesh.nix                     # installer.mesh = true（mihomo + EasyTier）
  virtualisation.nix           # installer.virtualisation = true（libvirt / virt-manager）
  # 监控 Lantel（profiles/lantel.nix、lantel-agent.nix）已暂时停用，
  # 仓库 https://github.com/zhiying-326/lantel 保留，需要时再作为 flake input 加回。
modules/
  installer.nix                # 安装器契约（options/断言/mesh 推导，mkHost 统一导入）
  system.nix                   # Nix、本地化、网络、用户、zram、系统服务
  disk-layout.nix              # 通用磁盘布局：disko/btrfs 子卷/Limine/swap/NOCOW
  hardware.nix                 # 通用硬件调优：CachyOS 内核按 CPU 选档/firmware/KVM
  boot-theme.nix               # Limine 主题 + Plymouth Swiss（Macchiato 重着色）
  limine-catppuccin-macchiato-pink.conf  # Catppuccin 官方 Limine 主题（原样）
  ssh-keys.nix                 # SSH 公钥（各 NixOS 主机共用，互为 peer，mkHost 统一导入）
  secrets.nix                  # 通用 secret：age 身份路径 + GitHub token（mkHost 统一导入）
  mesh-secrets.nix             # mesh 专用 secret：mihomo / EasyTier（installer.mesh 控制）
  desktop.nix                  # 桌面实现（installer.profile = desktop 控制）
  packages.nix                 # 系统排查/维护工具
  virtualisation.nix           # libvirt / virt-manager（installer.virtualisation 控制）
  mihomo.nix                   # mihomo（TUN + 运行时下载面板，installer.mesh 控制）
  easytier.nix                 # EasyTier mesh（installer.mesh 控制）
secrets/
  agenix-rules.nix             # agenix 接收者公钥（base / mesh 两把 key，可提交）
  mihomo-config.yaml.age       # 加密后的 mihomo 配置（mesh key）
  easytier-network.env.age     # 加密后的 EasyTier 网络名/密码（mesh key）
  github-token.age             # 加密后的 GitHub token（base key）
home/wzy/                      # home-manager 用户配置（按层分目录）
  default.nix                  # HM 入口：core 层 + 用户基础设置
  core/                        # core 层（所有主机加载）
    default.nix                # CLI/终端/编辑器入口
    packages.nix               # core 包
    zsh.nix / nvim.nix / git.nix / direnv.nix
  desktop/                     # 桌面层（仅 desktop profile）
    default.nix                # 入口：GTK/Qt/光标/mime/会话环境
    packages.nix               # 桌面 GUI/媒体包
    umbriel.nix                # Umbriel（HM 模块生成 ~/.config/umbriel/config.toml）
    noctalia.nix / kitty.nix / fcitx5.nix / btop.nix / ...
  ai/                          # AI 工具层（仅 desktop profile）
    default.nix
    pi.nix / herdr.nix / opencode.nix
  files/                       # 各应用静态配置、模板或种子（nvim/noctalia/opencode/pi/winc/zsh）
lib/
  desktop.nix                  # 图形会话共享值（locale/Qt/光标；系统与 HM 共用）
  seed.nix                     # 首次激活种子文件辅助（auth.json / Winc AppImage）
docs/install-real-hardware.md  # 真机安装步骤（Loom）与安装后指南
docs/installer-design.md       # 安装器设计 + 历史实现记录
docs/system-design.md          # 系统设计详解（磁盘/内存/网络/桌面/监控/密钥/Noctalia/SSH）
docs/user-environment.md       # 用户环境与真机详解（pi/zsh/mihomo/启动主题）
```

flake 的 host 自动发现规则：`hosts/<name>/` 同时有 `settings.nix` 和
`hardware-report.json` 时，自动成为 `nixosConfigurations.<name>`。新机器由
安装器生成这两个文件；缺它们的目录（如 `hosts/0_template`）不会成为 flake host。

## 日常维护

- 首次进入仓库 `direnv allow`，之后自动加载 devShell：`nixd`、`nixfmt`、
  `statix`、`deadnix`、`nh`、`nix-output-monitor`、`agenix`。
- 切换：`nh os switch`，或 `sudo nixos-rebuild switch --flake .#wujie`。
- 检查：`nix flake check --no-build`、`statix check .`；格式化：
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

设计要点摘要，完整内容见 [docs/system-design.md](docs/system-design.md)。

- **磁盘与引导**：GPT → 4 GiB ESP（`/boot`）+ btrfs 子卷（无全盘加密，
  2027-01 起移除 LUKS；`@root`/`@nix`/`@home`/`@log`/`@cache`/`@tmp`/`@swap`，
  启用 virtualisation profile 时再加 `@libvirt`；`@cache`/`@tmp`/`@swap`/
  `@libvirt/images` 关 CoW），统一 `compress=zstd:3,noatime,commit=120`；
  Limine（`maxGenerations = 4`）；设备路径用 by-id/PARTLABEL，不写死盘符。
- **启动体验**：Limine 用 Catppuccin 官方 Macchiato（pink accent）主题，
  Plymouth 用 omarchy-swiss 的 Swiss 主题并重着色为 Macchiato；静默启动
  （`consoleLogLevel = 3`，Plymouth 动画 + 错误才显示文字），ESP 上保留
  generation 回滚菜单（每个 generation 可选 CachyOS latest / LTS）。
- **内核**：`nix-cachyos-kernel` flake input（pinned overlay + 二进制缓存），
  模板按 facter 的 CPU 特性自动选档：AMD + AVX-512（Zen4/Zen5）用
  `linuxPackages-cachyos-bore-zen4`，其他 AVX2 机器用 `-x86_64-v3`，更老
  CPU 用通用 baseline；LTS specialisation 同步选择。wujie(8845HS) 命中 zen4。
- **内存**：zram（zstd，priority 100）容量 100% RAM；另有 `@swap` 里
  8 GiB 低优先级（priority 10）swapfile，只有 zram 写满后应急使用；显式
  关闭 zswap，`systemd-oomd` 阈值调到 90%。未配置休眠/resume（8G < RAM）。
- **网络**：NetworkManager + 防火墙；EasyTier mesh（`easytier0`）+ mihomo TUN
  （代理 `127.0.0.1:7890`），`checkReversePath = "loose"` 供 TUN/mesh 回包。
- **桌面**：Umbriel + Noctalia v5 / Noctalia Greeter；fcitx5 + rime-wanxiang（万象拼音）；
  Maple Mono NF CN + Noto CJK；adw-gtk3-dark + Papirus-Dark；Qt 用 qt6ct。
- **监控**：暂未启用。之前用的 [Lantel](https://github.com/zhiying-326/lantel)
  （独立仓库）已从本仓移除，需要时重新加回 flake input + `profiles/lantel*.nix`。
- **密钥**：agenix 两把身份 key（base 解 GitHub token / mesh 解
  mihomo、EasyTier），明文不进 Nix store；AI key 统一放 gnome-keyring。
- **SSH**：只在 `easytier0` 放行 22，仅 `wzy` 密钥登录，root 禁止 SSH。
- **Nix 与 Noctalia 分工**：`home/wzy/desktop/noctalia.nix` 声明式生成只读的
  `~/.config/noctalia/config.toml`（构建时校验），Noctalia 设置页改动写到
  `~/.local/state/noctalia/settings.toml`（优先级更高，不覆盖声明式文件）；
  Umbriel 按键/布局/输入/窗口规则由 `home/wzy/desktop/umbriel.nix` 经 HM 模块声明。
  Noctalia 模板只把当前 palette 渲染成可写片段（kitty/GTK/Qt/Umbriel/btop/fcitx5），
  主配置仍由 HM 模块声明并 include/import，不用模板自带的 post_hook 改写
  只读的 Nix 管理文件；单独片段可用 `noctalia msg templates-apply` 重渲染。

## 安装器（Loom）

Loom（Rust/ratatui，当前 0.8.8）是唯一的交互安装前端，前后端是同一个静态二进制
（`installer/bin/loom`，`./installer/update-loom.sh` 重建，CI 逐字节校验）：

- live ISO 里 `curl -fsSL https://zhiying-326.github.io/nix | sudo bash`；
  退出键 **Ctrl+Q**，Esc 统一为返回。支持 dry-run（汇总屏按 `d`）与
  `--config` 无人值守。
- 清盘前先完整求值目标系统，配置有错不动磁盘；硬件用 `nixos-facter`。
  密码只经内存/`/run` tmpfs 传递，配置 JSON 不含密码。
- 安装器从 `hosts/0_template/` 生成 `hosts/<hostname>/`（`settings.nix` +
  `hardware-report.json`），flake 自动发现为 host。
- 后端查询子命令（`list-disks` / `preflight` / `validate` / `plan`）与 JSONL
  协议见 [installer/loom/README.md](installer/loom/README.md)；设计与实现记录见
  [docs/installer-design.md](docs/installer-design.md)；真机安装步骤见
  [docs/install-real-hardware.md](docs/install-real-hardware.md)。

## 用户环境

详细配置见 [docs/user-environment.md](docs/user-environment.md)。要点
（AI 工具与 gnome-keyring 只在 desktop profile 安装）：

- **AI 凭据**：存 gnome-keyring（deepseek / minimax / mimo 给 pi，`hindsight`
  给 OpenCode → NAS 记忆 MCP）；录入用 `secret-tool store --label='DeepSeek' provider deepseek`，
  详见 docs/install-real-hardware.md 安装后必做步骤。OpenCode Go 订阅用 `/connect`
  登录（存 `~/.local/share/opencode/opencode.db`）；NAS Hindsight 部署在
  `/vol1/1000/docker/hindsight/`，MCP 端点 `http://10.0.0.1:8888/mcp/wzy/`。
- **pi / herdr / mmx-cli**：pi 只保留声明的 mmx 搜索扩展；
  mmx-cli 走 fnm/npm；Node 工具链由 fnm 管理，Rust 不装全局也不用 rustup
  （编译器由项目 flake devShell 提供，见 `.#loom`）。
- **zsh**：home-manager 管插件（fzf/zoxide/starship/eza…），历史 50000 条。
- **mihomo**：TUN 模式，配置加密（agenix），geodata 走 jsDelivr 镜像自动更新。
- **桌面/迁移对照**：Neovim/kitty/fcitx5/Noctalia 配置由 Nix 管（kitty/GTK/
  Qt/btop/fcitx5 配色由 Noctalia 模板联动；Neovim 用静态 Catppuccin Mocha）；
  Rime 用万象拼音。

## 真机

`wujie`（MECHREVO 无界 14，Ryzen 7 8845HS）：NixOS 装在 YMTC PC300 1TB
（btrfs，无全盘加密；仓库配置已移除 LUKS，当前已安装盘仍是旧版 LUKS2，
需经 Loom 重装后才变为明文布局；ESP 4 GiB + `@cache`/`@tmp`/`@swap`/
`@libvirt` 子卷与 8 GiB 应急 swapfile），EasyTier mesh 静态地址
`10.0.0.2/24`（NAS 为 `10.0.0.1/24`）；默认内核
CachyOS BORE + zen4，Limine generation 子菜单可切 LTS。硬件支持明细与验证
记录见 [docs/user-environment.md](docs/user-environment.md)。

> `t14` 与 `wujie14` 已不再是 NixOS，相关目录已删除；历史记录见 `docs/`
> 与 git 历史。

## 注意

- 真机安装会清空选中的整盘（如 wujie 的 YMTC PC300 1T）。不要按
  `nvme0n1`/`nvme1n1` 写死，先用 `lsblk` 按 型号/容量确认。
- ESP 模板为 4 GiB（对齐 CachyOS 的 Limine 要求，双内核 generation
  余量充足；`modules/disk-layout.nix` 的改动只影响重装，不会调整已装分区）。旧的 1 GiB
  安装同时放 latest/LTS 双内核 generation（每代约 171 MB）过于紧张，曾出现
  FAT 元数据与分区大小不一致导致 `sync` 失败；若仍在旧布局，先确认 `/boot`
  余量，必要时重装到新模板。
- `@libvirt` 只在 `settings.nix` 的 `installer.virtualisation = true`
  （Loom 选 virtualisation=true）时创建。重装时未启用、之后想在现有系统上
  启用：除设置 `virtualisation = true` 并同步 `hosts/<name>/disk.nix`
  （它导入 `modules/disk-layout.nix`）外，还必须先手动建好 `@libvirt` 子卷
  （或重装），否则新 fstab 挂载 `/var/lib/libvirt` 会失败。
- 仓库是公开的（安装器入口依赖公开 raw/Pages）。当前 secrets 均为 `*.age`；
  早期历史曾包含明文 mihomo 订阅链接和初始密码哈希，已评估并接受该暴露；
  如以后清理，先轮换订阅 token，再用 `git filter-repo` 重写历史。
- `/var/lib/age/keys.txt` 或 `/var/lib/age/mesh-keys.txt` 丢失会导致对应
  secret 无法解密（GitHub token / mesh），务必备份。
- 磁盘 swap 只有 `@swap` 里的 8 GiB 低优先级应急 swapfile（未配置
  hibernate/resume），不能休眠；睡眠使用 s2idle。

## 后续可做

- Limine 菜单目前只放 NixOS（latest/LTS + 回滚 generation）；如需从菜单
  链载 Windows，可用 `boot.loader.limine.extraEntries` 的 `efi_chainload`
  指向 Windows ESP 的 `bootmgfw.efi`。
- 迁移 Rime 用户词典/配置：Arch 的 `~/.local/share/fcitx5/rime` 中的
  `*.userdb`、`sync/` 等可复制到新系统同一路径。
- 检查 Noctalia 的天气位置、主题、顶栏组件是否符合预期；可在 Noctalia 设置
  里修改（写入 `~/.local/state/noctalia/settings.toml`，需要固化时抄回
  `home/wzy/desktop/noctalia.nix`）。
