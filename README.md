# NixOS 配置：MECHREVO wujie14

按当前 Arch 环境整理的 NixOS 配置，先在 QEMU/KVM 虚拟机中验证，再安装到真机。
桌面使用 nixpkgs 原生集成的 Dux Shell（DMS）与 Dux Greeter，不需要额外的 flake 输入。

## 硬件

| 部件 | 型号 | NixOS 支持 |
|---|---|---|
| 机型 | MECHREVO 无界14 GX4HRXL | 通用 x86_64 |
| CPU | AMD Ryzen 7 8845HS | `amd-ucode` + `linuxPackages_latest`（7.3.5） |
| GPU | Radeon 780M（HawkPoint） | `amdgpu` + Mesa |
| 内存 | 16 GiB | zram 50% |
| 存储 | nvme0n1 1.9T（NixOS）、nvme1n1 1T（Windows） | btrfs + LUKS |
| 有线网卡 | Motorcomm YT6801 | 7.3.5 内核 `CONFIG_DWMAC_MOTORCOMM=m` |
| 无线/蓝牙 | Intel AX200 | `iwlwifi` + 固件 |
| 声卡 | AMD ACP / HD Audio | SOF 固件 + PipeWire |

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
flake.nix                      # nixos-unstable + home-manager
flake.lock                     # 已锁定的 nixpkgs / home-manager 版本
hosts/wujie14/
  default.nix                  # 真机与 VM 共用的主机配置
  hardware.nix                 # 内核、固件、显卡
  disk.nix                     # 真机 btrfs 子卷 + LUKS + systemd-boot
  vm.nix                       # VM 专用覆盖（SSH、密码、qemu guest）
  vm-hardware.nix              # 现有 VM 的 ext4/UUID/引导配置
modules/
  system.nix                   # 本地化、网络、音频、用户、zram
  desktop.nix                  # Dux Shell / Dux Greeter / Dux 应用 / fcitx5
  mihomo.nix                   # mihomo 服务（TUN + metacubexd；配置在 /etc/mihomo）
  packages.nix                 # 系统排查/维护工具
  virtualisation.nix           # libvirt / virt-manager
scripts/
  fetch-mihomo-config.sh       # 从 GitHub 私有仓库拉取 mihomo 配置
home/wzy/                      # home-manager 用户配置
  files/niri/config.kdl        # 基础 niri 配置（include DMS 运行时片段）
  files/niri/dms-binds.kdl     # DMS 按键种子（来自 Arch）
  files/kitty/                 # kitty.conf + DMS 主题种子
  files/fcitx5/                # 字体、左 Shift 切换、输入法列表
  files/nvim/                  # 迁移的 Neovim 配置
  files/dms/                   # DMS settings/session 种子（来自 Arch）
  files/starship.toml          # starship 配置（原样沿用）
  files/zsh/                   # Arch 的 .zshrc/.zshenv（原样迁移）
  dms.nix / nvim.nix / zsh.nix # 种子激活与用户配置
docs/install-real-hardware.md  # 真机安装步骤（会清空 nvme0n1）
```

## 一、在现有 NixOS VM 中验证（当前路线）

`wujie14-vm` 使用 VM 现有的 ext4 根分区 UUID、ESP UUID 和 systemd-boot 配置
（见 `hosts/wujie14/vm-hardware.nix`），不会改动磁盘布局。这些 UUID 绑定当前
这台 VM；如果重新创建 VM，需要从新 VM 的 `/etc/nixos/hardware-configuration.nix`
重新生成该文件。

1. 在 VM 里准备好 SSH（当前 VM 已开启），把仓库复制进去：

   ```bash
   tar -C ~/Documents/claude-session/hello-claude -czf - . \
     | ssh wzy@192.168.122.110 'rm -rf ~/nixos-config && mkdir -p ~/nixos-config && tar -xzf - -C ~/nixos-config'
   ```

2. 在 VM 中切换配置：

   ```bash
   ssh wzy@192.168.122.110
   cd ~/nixos-config
   sudo nixos-rebuild switch --flake .#wujie14-vm
   ```

3. 重启 VM：

   ```bash
   sudo reboot
   ```

   启动后应进入 **Dux Greeter**（niri 合成器），登录后是 niri + Dux Shell。
   如果图形会话异常，仍可用 `Ctrl+Alt+F2` 进 TTY，或 SSH 回来排查。

4. 后续修改：重新执行第 1 步复制配置，再执行第 2 步切换即可。

VM 登录信息（沿用你安装时的账户）：

- 用户：`wzy`
- 密码：安装时设置的密码
- SSH 公钥已写入 `hosts/wujie14/vm.nix`

### 当前验证结果（NixOS 26.11 / nixpkgs 2026-11-21）

- UEFI + systemd-boot 冷启动正常
- Dux Greeter → niri → Dux Shell 正常
- `dms` / `dfiles` / `dcal` / `dsearch` 用户服务均 active
- fcitx5 使用 Wayland 输入法前端，rime-ice 部署成功
  （`schema_list` 第一项为 `rime_ice`）
- 真机配置 `#wujie14` 的完整 system closure 已构建通过（在 VM 中构建，不触碰磁盘）
- 内核模块确认：`dwmac-motorcomm.ko` / `motorcomm.ko`（YT6801）
- 固件确认：AX200 `iwlwifi-cc-a0`、AMD GPU、SOF、`amd-ucode`
- DMS 动态主题链路验证：kitty 主题、niri 颜色、nvim 配色、qtengine 配置、
  GTK4 的 `gtk.css` 都由 DMS 生成
- DMS 设置界面改动跨 rebuild/reboot 保留（设置文件时间戳未变）
- `TERMINAL=kitty`、`BROWSER=chromium`、`QT_QPA_PLATFORMTHEME=qtengine` 已生效
- fcitx5 配置已固化：Noto Sans CJK SC 11、左 Shift 切换、临时切换无快捷键、
  `Theme=dms`（主题颜色随 DMS 动态更新）
- 图标主题：DMS 显式 Papirus-Dark/Light，qtengine 配置同步 `iconTheme`，
  gsettings 能正常读取 `icon-theme`；Fcitx5 托盘使用 Papirus 的 `fcitx-rime`
  （Rime Ψ）图标
- zsh 完整迁移：`~/.config/zsh/.zshrc` / `.zshenv`、fzf 键位、autosuggestions、
  fast-syntax-highlighting、starship、zoxide、fnm、补全与历史均正常；
  非交互 `zsh -c` 也能读取 `ANTHROPIC_AUTH_TOKEN`
- mihomo 1.19.34 已启用 TUN + fake-ip DNS，订阅加载、TUN 直连与
  `127.0.0.1:7890` 代理均验证通过；配置位于 `/etc/mihomo/config.yaml`
  （600），不进入 Nix store

如果 Rime 没有加载 rime-ice（旧 VM 已有旧的 `build/` 部署），执行：

```bash
rm -rf ~/.local/share/fcitx5/rime/build
systemctl --user restart app-org.fcitx.Fcitx5@autostart.service
```

## 二、从宿主机直接启动一次性 VM（可选）

需要 Arch 上安装 Nix：

```bash
sudo pacman -S --needed nix
sudo systemctl enable --now nix-daemon
sudo usermod -aG nix-users "$USER"
```

重新登录后用 `sg nix-users` 或新终端执行：

```bash
cd ~/Documents/claude-session/hello-claude
nix build .#vm -L
./result/bin/run-wujie14-vm
```

生成的一次性 VM 为 8 GiB 内存 / 4 vCPU / 40 GiB 磁盘，登录用户 `wzy`、
密码 `nixos`。该入口已通过 eval，运行需要宿主机 `/dev/kvm`。

## 三、只验证真机配置能否构建（不安装）

在任意有 Nix 的环境（包括当前 VM）中：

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
电池充电上限 80%、天气位置和粉色动态主题种子。另外固化了以下偏好的初始值：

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
- 非敏感配置在 `modules/system.nix`：`ANTHROPIC_BASE_URL` 和 DeepSeek 模型相关变量。
- API key **不写进 Nix store 或仓库**：放在
  `~/.config/secrets/anthropic.key`（目录 0700、文件 0600），zsh 启动时读取并导出
  `ANTHROPIC_AUTH_TOKEN`。
- 新机器安装时需要手动创建该密钥文件（不要提交），例如从 Arch 的
  `~/.config/zsh/local.zsh` 提取 token。
- 验证：

  ```bash
  claude --version
  zsh -ic '[[ -n $ANTHROPIC_AUTH_TOKEN ]] && echo TOKEN_SET'
  ```

> 这个 key 已经在本会话输出中出现过，建议在方便时轮换，并更新
> `~/.config/secrets/anthropic.key`。

## zsh

- `.zshrc` / `.zshenv` 原样迁移到 `home/wzy/files/zsh/`，home-manager 使用
  `programs.zsh.dotDir = ~/.config/zsh` 显式部署（不依赖 stateVersion 的默认值）。
- 插件通过 Nix store 符号链接提供，版本随 nixpkgs 更新：
  - `~/.config/zsh/plugins/zsh-autosuggestions` → `pkgs.zsh-autosuggestions`
  - `~/.config/zsh/plugins/fast-syntax-highlighting` →
    `pkgs.zsh-fast-syntax-highlighting`（整个目录，插件会 source 同目录的
    `fast-highlight` 等文件）
  - `~/.fzf/shell/{key-bindings,completion}.zsh` → `pkgs.fzf`
  - `~/.config/zsh/starship.toml` → `files/starship.toml`
- 原配置的 `zplugin-status` / `zplugin-update` 只处理带 `.git` 的目录，
  对 Nix 管理的符号链接会直接跳过；更新插件请用 `nix flake update` 后重新
  `nixos-rebuild switch`。
- 历史文件为 `~/.local/state/zsh/history`；HISTSIZE/SAVEHIST 与 `.zshrc`
  一致（50000）。
- `.zshrc` 最后会 source `$ZDOTDIR/local.zsh`（存在时）；该文件不纳入 Nix，
  可用于本机临时覆盖，不要把密钥放进去。
- `.zshenv` 对所有 zsh（含非交互脚本）生效，API key 仍从
  `~/.config/secrets/anthropic.key` 读取。
- 原配置只定义了 `vim='nvim'`；因为 NixOS 不安装 vim/vi，额外补了
  `vi='nvim'`。
- 已验证：fzf 的 Ctrl+R / Ctrl+T / Alt+C、autosuggestions、
  fast-syntax-highlighting 自定义配色、starship、zoxide、fnm、补全、
  `zsh -c` 非交互 token 读取均正常。

## mihomo

- `services.mihomo` 已启用：TUN 模式，Web UI 使用 nixpkgs 的
  `pkgs.metacubexd`。
- 配置含订阅 token，**不进入 Nix store，也不提交到本仓库**。使用
  `scripts/fetch-mihomo-config.sh` 从 GitHub 私有仓库
  `zhiying-326/mihomo-config` 拉取，安装到 `/etc/mihomo/config.yaml`
  （目录 `0700`、文件 `0600`），然后重启服务。
- 首次使用或更新配置：

  ```bash
  gh auth login
  ./scripts/fetch-mihomo-config.sh
  ```

  可用 `MIHOMO_CONFIG_REPO` / `MIHOMO_CONFIG_REF` / `MIHOMO_CONFIG_PATH`
  覆盖来源。
- 服务以 `DynamicUser` 运行，状态目录是 `/var/lib/private/mihomo`；
  配置里的 `./providers/...` 相对于该目录。脚本会去掉 Arch 专用的
  `external-ui` / `external-ui-url`，Web UI 由 `-ext-ui pkgs.metacubexd`
  提供。
- TUN 需要 `CAP_NET_ADMIN`；`auto-detect-interface` 绑定物理网卡还需要
  `CAP_NET_RAW`。防火墙把 `mihomo` 接口设为 `trustedInterfaces`，并把
  `checkReversePath` 设为 `loose`，否则 TUN 回包会被丢弃。
- 代理端口 `127.0.0.1:7890`，控制器 `127.0.0.1:9090`。
- 已验证：TUN 直连 `baidu.com` / `google.com`、HTTP 代理 204、
  fake-ip DNS 均正常。
- 首次安装时配置不存在，服务会被 `ConditionPathExists` 跳过，不会让
  `nixos-rebuild` 失败；运行拉取脚本后会自动 `restart` 启动。不要提交
  `/etc/mihomo/config.yaml`。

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
- **rime 词库**：`fcitx5-rime` 已合并 rime-ice（雾凇拼音），并通过
  `~/.local/share/fcitx5/rime/default.custom.yaml` 启用；首次登录后由 Rime 部署。
- **密钥**：`local.zsh` 里的 API token 没有复制进来。Nix store 全局可读，
  不要把密钥写进本仓库；需要时用 sops-nix / agenix。

## 后续可做

- 按 [docs/install-real-hardware.md](docs/install-real-hardware.md) 安装到真机。
- 若想在 systemd-boot 菜单直接选 Windows，按 `disk.nix` 注释启用 EDK2 UEFI Shell
  并填入 `efiDeviceHandle`；否则用 F7 启动菜单。
- 需要开机免输 LUKS 密码时，按安装文档配置 TPM2。
- 检查种子中的城市（天气）、电池阈值、图标主题是否符合预期，可在 DMS 设置里改。
- 迁移 Rime 用户词典/配置：Arch 的 `~/.local/share/fcitx5/rime` 中的
  `*.userdb`、`sync/` 等可以复制到新系统同一路径。

## 注意

- 真机安装会清空 `nvme0n1`（当前 Arch），Windows 在 `nvme1n1`，安装前务必确认盘符。
- 首次安装后用户 `wzy` 没有密码，需要在安装环境里执行 `passwd wzy`（见安装文档）。
- `vm-hardware.nix` 的 UUID 绑定当前这台 VM；重建 VM 后需重新生成。
