# NixOS 配置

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
docs/system-design.md          # 系统设计详解（磁盘/内存/网络/桌面/监控/密钥/DMS/SSH）
docs/user-environment.md       # 用户环境与真机详解（Claude/Continue/pi/zsh/mihomo）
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

设计要点摘要，完整内容见 [docs/system-design.md](docs/system-design.md)。

- **磁盘与引导**：GPT → 1 GiB ESP（`/boot`）+ LUKS2 → btrfs 子卷
  （`@root`/`@nix`/`@home`/`@log`，`compress=zstd:3,noatime`）；systemd-boot
  （`configurationLimit = 15`）；设备路径用 by-id/PARTLABEL，不写死盘符。
- **内存**：zram（zstd）是唯一 swap，`min(RAM/2, 8 GiB)`；显式关闭 zswap；
  `systemd-oomd` 按 PSI 接管用户 slice。没有磁盘 swap，不支持休眠。
- **网络**：NetworkManager + 防火墙；EasyTier mesh（`easytier0`）+ mihomo TUN
  （代理 `127.0.0.1:7890`），`checkReversePath = "loose"` 供 TUN/mesh 回包。
- **桌面**：niri + Dux Shell/Greeter；fcitx5 + rime-wanxiang（万象拼音）；
  Maple Mono NF CN + Noto CJK；adw-gtk3-dark + Papirus-Dark。
- **监控**：[Lantel](https://github.com/zhiying-326/lantel)（独立仓库，flake
  input），每台 mesh 主机各跑独立 core/panel，单机离线不影响其余面板。
- **密钥**：agenix 两把身份 key（base 解 GitHub token / mesh 解
  mihomo、EasyTier），明文不进 Nix store；AI key 统一放 gnome-keyring。
- **SSH**：只在 `easytier0` 放行 22，仅 `wzy` 密钥登录，root 禁止 SSH。
- **Nix 与 DMS 分工**：DMS 运行时管理主题/布局类配置，Nix 管基础配置与首次
  种子；种子只在目标文件缺失或为空时写入，不覆盖 GUI 修改。

## 安装器（Loom）

Loom（Rust/ratatui，当前 0.7.4）是唯一的交互安装前端，前后端是同一个静态二进制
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

- **Claude Code**：API key 存 gnome-keyring，`apiKeyHelper` 动态读取；
  录入用 `secret-tool store --label='DeepSeek' provider deepseek`。
- **Continue**（VS Code）：仅 tab 补全（DeepSeek FIM）；key 经 VS Code 启动
  包装器注入环境变量，不落盘、不进 Nix store。
- **pi / herdr / mmx-cli**：pi 自动装 pi-hermes-memory 扩展（`pi.nix` 管版本）；
  mmx-cli 走 fnm/npm；Node/Rust 工具链由 fnm/rustup 管理。
- **zsh**：home-manager 管插件（fzf/zoxide/starship/eza…），历史 50000 条。
- **mihomo**：TUN 模式，配置加密（agenix），geodata 走 jsDelivr 镜像自动更新。
- **桌面/迁移对照**：Neovim/kitty/fcitx5 基础配置由 Nix 管，DMS 生成的运行时
  文件（主题/布局）不被 switch 覆盖；Rime 用万象拼音（取代 rime-ice）。

## 真机

`wujie14`（MECHREVO 无界14 GX4HRXL）：Ryzen 7 8845HS + Radeon 780M，16 GiB，
双 NVMe——NixOS 盘（Topmore 2.05T）LUKS2 + btrfs，另一块（YMTC 1T）保留
Windows。硬件支持明细与验证记录见
[docs/user-environment.md](docs/user-environment.md) 的「真机与验证」一节。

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
