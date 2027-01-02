# NixOS 交互式安装器设计文档（v1）

> 状态：v1 已实现（`install.sh` + `installer/` + `hosts/0_template/`）；VM 端到端
> （Rust `loom --config`，desktop + LUKS）与真机端到端（2026-12 wujie14 重装，
> mesh=true）均已跑通。当前 Loom **0.8.9**，后端协议 **v1.5**。
>
> **全盘加密已移除（0.8.8，2027-01-02）**：模板/安装器不再支持 LUKS；问卷
> 不再询问加密，`settings.nix` 无 `encrypt`/`luksKeyFile`，preflight 与
> installer devShell 不再依赖 `cryptsetup`。下文 §2–§13 中与 LUKS 相关的 v1
> 设计描述和 §15 的历史验证记录仅作存档，现行行为以最新代码与 §15 末条为准。
> 日期：2026-11-28；2026-12-02 后端迁移到 Rust（v0.5.0）；2026-12-03→06 0.6.x
> 真机调试轮（见 §15 末条）
> 目标：为这份 flake 提供一个类似发行版安装器的交互式安装体验
> 实现记录与对 §13 待验证问题的结论见文末 §15。
>
> **v1.1 变更**：安装器现在生成 `hosts/<hostname>/`（不再固定使用
> `hosts/0_template`），flake 自动发现带 `settings.nix` + `hardware-report.json`
> 的目录并暴露为 `nixosConfigurations.<hostname>`；安装使用 `#<hostname>`，
> 安装后还会把 repo 复制到目标 `~/nixos-config` 并覆盖同名 host 目录。
> 下文部分早期名称/路径按 v1 记录，以 §15 和当前代码为准。
>
> **前端切换（2026-11-30）**：Loom（ratatui）是唯一交互前端；gum TUI 已移除
> （tui.sh/ui.sh/--gum；backend 单独运行的密码提示先改 bash read -s，
> Rust 化后为 `install_cmd.rs` 原生 /dev/tty 双输入）；
> `--loom` 保留兼容（no-op），`--config` 无人值守直连 backend.sh。
> 下文早期 gum 流程描述按 v1 记录，现行行为以 install.sh 与 §15 为准。
>
> **仓库合并（2026-12-02）**：Loom 源码已并入本仓库 `installer/loom/`
> （subtree 合并，保留 git 历史）；静态二进制仍随仓库携带
> （`installer/bin/loom`），用 `./installer/update-loom.sh` 重建。
>
> **协议 v1.4 / relay（2026-12-03）**：`plan --json` 把步骤清单、权重和阶段
> 权重交给前端；`--progress` 模式在 `loom` 进程内解析命令输出。
>
> **后端 Rust 化（2026-12-02，v0.5.0）**：`list-disks` / `preflight` / `validate` /
> `plan` / 安装编排全部迁入 `installer/loom` 的同一个静态二进制
> （`installer/bin/loom`）；`installer/backend.sh` 与 `installer/lib/*.sh` 已删除。
> 无人值守入口变为 `loom --config FILE ...`，查询子命令为
> `loom list-disks|preflight|validate|plan`。

## 1. 背景

设计时（2026-11）的真机手工安装流程是（现已被安装器完全取代，手工路径
已从安装文档移除，旧步骤见 git 历史）：

1. 启动 NixOS live ISO；
2. 手工执行 `sgdisk`、`cryptsetup`、`mkfs.btrfs`、挂载；
3. 复制仓库到 `/mnt/etc/nixos`；
4. `nixos-install --flake ...`；
5. `nixos-enter` 设置密码；
6. 把 age 私钥放到 `/mnt/var/lib/age/keys.txt`；
7. 重启。

disko 已在安装器 VM 测试中验证过；真机 `wujie14` 于 2026-12-05 由安装器重装，
转为生成的 disko 配置。v1 不做 `nixos-anywhere` 远程安装。

本项目的目标不是做通用 NixOS 发行版安装器，而是：

> **在任意 x86_64 UEFI 机器上，通过一个 curl 脚本进入 gum TUI，选择少量选项后安装这套 desktop + 可选 mesh 配置。**

用户固定为 `wzy`，只服务本人，不追求任意用户名/任意桌面/双启动。

## 2. v1 范围

### 支持

- x86_64 + UEFI
- 官方 NixOS live ISO，不需要自定义 ISO
- 单块目标盘整盘安装（GPT + ESP + btrfs 子卷）
- LUKS 可选，默认启用
- systemd-boot
- 固定用户 `wzy`
- `desktop` / `headless` profile，可选 mesh、virtualisation（libvirt + virt-manager）
- 可选 age key，用于 mihomo / EasyTier secrets
- 联网安装
- 交互式 TUI + 可无人值守的后端
- 安装完成后首次启动自动解密 secrets

### 不支持

- BIOS/legacy boot
- ARM
- 同一块盘上的 Windows 双启动、分区缩容
- 任意用户名
- 任意桌面环境
- 离线安装
- 自定义 ISO
- `nixos-anywhere` 远程安装
- TPM2 / Secure Boot 自动解锁

Windows 在另一块盘上的场景可以支持：安装器只操作选中的目标盘，BIOS 启动顺序由用户自己调整。

## 3. 已确定的设计决策

| 项目 | 决策 |
|---|---|
| 用户 | 固定 `wzy`，不参数化 Home Manager 用户 |
| LUKS | 支持，TUI 可选，默认启用 |
| 硬件检测 | `nixos-facter`，避免 `nixos-generate-config` 生成 `fileSystems` 与 disko 冲突 |
| 安装器形态 | 官方 live ISO + `curl ... | sudo bash` |
| 自定义 ISO | v1 不做 |
| 双启动 | v1 不做 |
| TUI | `gum`；不需要 Go 开发环境，Nix 包直接提供二进制 |
| 远程安装 | v1 不做，后续可考虑 `nixos-anywhere` |
| 后端 | 独立于 TUI，可用于无人值守测试 |

## 4. 用户流程

```text
官方 NixOS live ISO
        │
        ▼
curl -fsSL https://zhiying-326.github.io/nix | sudo bash
        │
        ▼
bootstrap：
  - 检查 live 环境 / UEFI / root / TTY / 网络
  - clone 固定 ref 的配置仓库
  - 进入 installer devShell
        │
        ▼
gum TUI：
  1. 目标磁盘
  2. LUKS 开关 + 密码
  3. hostname
  4. 是否安装 mesh
  5. age key 路径（mesh）
  6. EasyTier 静态 IPv4（mesh）
  7. wzy 密码 / root 密码
  8. 汇总确认
        │
        ▼
后端：
  - 生成 settings.nix
  - nixos-facter 生成 hardware-report.json
  - disko 分区 / LUKS / btrfs / mount
  - 复制 age key 到目标 /var/lib/age/keys.txt
  - nixos-install --flake /mnt/etc/nixos#<hostname>
  - nixos-enter 设置密码
        │
        ▼
umount + reboot
```

## 5. TUI 选项

### 5.1 目标磁盘

- 从 `lsblk --json` 枚举块设备。
- 展示：`by-id` 路径、model、serial、容量、现有分区（含文件系统/标签/挂载点）。
- 排除当前 live 启动盘。
- 目标盘容量小于 20 GiB 直接拒绝（桌面闭包解包约 10.4 GiB）。
- 如果目标盘存在 Windows/NTFS/ESP，明确警告，但不自动禁止。
- 使用 `/dev/disk/by-id/...` 作为 disko 的 `device`。
- 最后要求输入 `ERASE` 或磁盘名确认。

### 5.2 LUKS

- `gum confirm`：是否启用磁盘加密，默认 yes。
- 密码输入两次，使用 `gum input --password`，不显示、不写日志。
- 空密码不允许。
- 密码只用于安装阶段和启动时的 cryptsetup，不进入 Nix store。

### 5.3 主机与 mesh

- hostname：默认 `wujie`，允许修改；同时作为 flake host 名（生成
  `hosts/<hostname>/`，安装 `#<hostname>`）。首字符必须是字母（用于 attr 名）。
- 是否安装 mesh：如果选择是，必须有 age key。
- age key 路径：从 U 盘或临时挂载点选择；校验可读。
- mesh 静态 IPv4：新网段 `10.0.0.0/24`，默认按 hostname 分配；nas=.1 /
  wujie=.2，新节点从 .3 起（`installer/loom/src/mesh.rs` 的 `NODES`）。
- 不安装 mesh 时，`installer.mesh = false`（mesh 模块被 mkIf 丢弃），不复制 age key，mihomo/EasyTier 不会安装/启动。

### 5.4 密码

- wzy 密码、root 密码分别输入两次。
- 不保存到配置文件、环境变量、日志或命令行参数。
- 安装完成后通过 `nixos-enter` + `chpasswd` 设置。

### 5.5 汇总确认

显示：

- 目标磁盘 model/serial/by-id
- 是否 LUKS
- hostname
- desktop / headless（可叠加 mesh）
- mesh IPv4
- age key 路径（只显示路径，不显示内容）
- 不显示任何密码

确认方式：输入 `ERASE`，或者再次输入磁盘名。

## 6. 仓库结构（建议）

```text
install.sh                         # curl bootstrap（stdin 切回 /dev/tty）
installer/
  bin/loom                         # 随仓库携带的静态 Loom（前端 + 后端）
  loom/                            # Rust 源码（ratatui 前端、查询、安装编排）
  fonts/                           # 控制台字体
  example-config.json              # 无人值守答案示例（不含密码）
  update-loom.sh                   # 重建 installer/bin/loom
  test-frontend.sh                 # install.sh 分派回归
  test-backend.sh                  # 后端协议回归
hosts/0_template/                   # 模板（不直接作为 flake host）
  default.nix                      # 模板：imports + stateVersion
  hardware.nix                     # 导入 modules/hardware.nix + facter.reportPath
  disk.nix                         # 导入 modules/disk-layout.nix（单机可覆盖）
hosts/<hostname>/                  # 安装时生成并提交的真机配置
  default.nix                      # 模板副本
  hardware.nix                     # 模板副本
  disk.nix                         # 模板副本
  hardware-report.json             # nixos-facter 现场生成
  settings.nix                     # hostname/disk/encrypt/profile/virtualisation/mesh（无密码/key）
modules/installer.nix              # installer.* 契约（options/断言/mesh 推导，mkHost 统一导入）
modules/ssh-keys.nix               # wujie14 与生成的 host 共用 SSH 公钥/策略
modules/hardware.nix               # 通用硬件调优（CachyOS 内核/firmware/KVM）
modules/disk-layout.nix            # 通用磁盘布局（disko/LUKS/btrfs/Limine/swap）
docs/installer-design.md
```

`hosts/0_template/` 只是模板；`hosts/<hostname>/` 由安装器生成，提交后 flake
自动把它暴露为 `nixosConfigurations.<hostname>`。
`hosts/0_template/` 是模板；安装器生成 `hosts/<hostname>/settings.nix` 与
`hardware-report.json`，这些生成目录应提交到仓库（作为设备配置）。

## 7. Bootstrap 设计

### 7.1 入口

推荐入口（短链）：

```bash
curl -fsSL https://zhiying-326.github.io/nix | sudo bash
```

短链是 GitHub Pages 固定转发页：`zhiying-326/zhiying-326.github.io` 仓库的 `nix`
文件（`set -o pipefail` + 一行 `curl 主仓库 main/install.sh | bash -s -- "$@"`，
写一次不再维护），永远取 main 的最新 bootstrap，env/参数原样透传。需要固定
bootstrap 本身时用长 URL：

```bash
curl -fsSL https://raw.githubusercontent.com/zhiying-326/nixos-config/<ref>/install.sh | sudo bash
```

`<ref>` 建议使用 tag 或 commit SHA，而不是永远拉 `main`；bootstrap 应打印实际
commit hash。注意 env 要传给 `sudo` 后的 bash：
`curl ... | sudo env INSTALLER_REF=v1.0 bash`（`INSTALLER_REF=v1.0 curl ... | sudo bash`
只给 curl 设了变量，不会传给 sudo）。

### 7.2 关键点：`curl | bash` 的 stdin

`curl | bash` 时脚本的 stdin 是管道，gum 无法从终端读取输入。bootstrap 整体包在
`main()` 里，并在 main 内仅在 TUI 模式、且 `(: </dev/tty)` 可打开时
`exec </dev/tty`。**不要**在脚本顶层直接 `exec </dev/tty`：bash 会从管道增量
读取脚本，顶层重定向会让它转去键盘读剩余脚本而卡死（见 §15.1）。

### 7.3 检查

- `[ "$EUID" -eq 0 ]`
- `[ -d /sys/firmware/efi ]`
- root 文件系统是 live 环境（squashfs/iso9660/overlay），不是已安装系统
- `/mnt` 未挂载
- `curl` 可用
- 网络可用；失败时提示运行 `nmtui`
- 存在 TTY

### 7.4 获取仓库

- `git clone` 到临时目录，例如 `/tmp/nixos-install-src`。
- 如果 live ISO 没有 git，用 `nix shell nixpkgs#git -c git clone ...`。
- 记录并显示 commit hash。
- 不把 age key 或密码写入仓库。

### 7.5 进入 devShell

flake 增加 `devShells.installer`，包含：

```nix
gum
disko
nixos-facter
age
git
jq
util-linux
cryptsetup
btrfs-progs
parted
nixos-install-tools   # 如果 nixpkgs 提供
```

然后：

```bash
nix develop .#installer -c ./installer/tui.sh
```

## 8. 配置生成

### 8.1 `hosts/<hostname>/default.nix`（模板 `hosts/0_template/default.nix`）

固定部分（从模板复制）：

- 导入 `hardware.nix`（再导入 `modules/hardware.nix`）与 facter 报告
- 导入 `disk.nix`（再导入 `modules/disk-layout.nix`）与 settings
- `system.stateVersion`

`installer.*` 选项、断言与 mesh 推导、profile 模块激活、SSH authorized keys、
`NH_FLAKE`、通用系统模块不随模板复制：由 `flake.nix` 的 `mkHost` 统一导入/设置。
`mkHost` 无条件导入 `profiles/*.nix`，各 profile 与功能模块内部按
`installer.profile` / `installer.virtualisation` / `installer.mesh` 用 `mkIf`
决定是否生效，因此 host 只需 `settings.nix`，不再生成静态 `profile.nix`。

可变部分全部来自该目录的 `settings.nix`：

> **hostname 就是 flake attribute**：生成目录 `hosts/<hostname>/`，安装器
> 使用 `nixos-install --flake /mnt/etc/nixos#<hostname>`；模板把 `NH_FLAKE`
> 覆盖为 `${config.users.users.wzy.home}/nixos-config#<hostname>`（安装器会把
> 仓库复制到 `/home/wzy/nixos-config`），`nh os switch` 默认按本机 hostname 选
> attr，两者一致；`/etc/nixos` 仅作安装期副本/兜底。repo 里同名的旧 manual
> host 在提交新目录前不会被 git flake 看到。

```nix
{
  installer = {
    disk = "/dev/disk/by-id/...";
    encrypt = true;
    profile = "desktop";
    mesh = true;
    meshIpv4 = "10.0.0.2/24";
  };
}
```

### 8.2 `hosts/<hostname>/settings.nix`

TUI 生成，例如：

```nix
{ ... }:
{
  networking.hostName = "wujie";

  installer = {
    disk = "/dev/disk/by-id/nvme-...";
    encrypt = true;
    profile = "desktop";
    virtualisation = false;
    mesh = true;
    meshIpv4 = "10.0.0.2/24";
  };

  services.easytier.instances.main.settings.ipv4 = "10.0.0.2/24";
}
```

具体写法可以在实现时调整，原则是：

- 不支持的组合在 eval 阶段报错；
- 生成文件不包含密码或 age key 内容；
- 不把 LUKS 密码写进 settings。

### 8.3 `disk.nix`

参数化布局：

```nix
disko.devices.disk.main = {
  type = "disk";
  device = config.installer.disk;
  content = {
    type = "gpt";
    partitions = {
      ESP = {
        size = "4G";
        type = "EF00";
        content = {
          type = "filesystem";
          format = "vfat";
          mountpoint = "/boot";
          mountOptions = [ "fmask=0077" "dmask=0077" ];
        };
      };
      root = {
        size = "100%";
        type = "8309";
        content = {
          type = "luks";
          name = "cryptroot";
          content = {
            type = "btrfs";
            subvolumes = {
              "@root" = { mountpoint = "/"; mountOptions = [ "compress=zstd:3" "noatime" "commit=120" ]; };
              "@nix" = { mountpoint = "/nix"; mountOptions = [ "compress=zstd:3" "noatime" "commit=120" ]; };
              "@home" = { mountpoint = "/home"; mountOptions = [ "compress=zstd:3" "noatime" "commit=120" ]; };
              "@log" = { mountpoint = "/var/log"; mountOptions = [ "compress=zstd:3" "noatime" "commit=120" ]; };
              "@cache" = { mountpoint = "/var/cache"; mountOptions = [ "compress=zstd:3" "noatime" "commit=120" ]; };
              "@tmp" = { mountpoint = "/var/tmp"; mountOptions = [ "compress=zstd:3" "noatime" "commit=120" ]; };
              # 仅 config.virtualisation.libvirtd.enable 时添加：
              # "@libvirt" = { mountpoint = "/var/lib/libvirt"; ... };
            };
          };
        };
      };
    };
  };
};
```

不加密时，`root.content` 直接是 btrfs。@cache/@tmp（及启用虚拟化时的
@libvirt/images）用 activation + `chattr +C` 关 CoW（btrfs 的 nodatacow
挂载参数不能按子卷生效），对应挂载点置 `neededForBoot`；细节见
`modules/disk-layout.nix`。**LUKS 密码注入已验证**：`content.passwordFile`
指向 live 环境 `/run` tmpfs 上的 0600 密码文件（disko 只在 luksFormat/open
阶段用它），disko 生成 `cryptsetup luksFormat/open --key-file ...`，密码不进
命令行/日志/store。`settings` 只放 `allowDiscards = true`，不再放 keyFile——
disko 会把 `luks.settings` 原样合并进 `boot.initrd.luks.devices`，用 `passwordFile`
可从结构上避免安装期路径漏进 initrd；最终系统的 settings.nix 仍去掉
`luksKeyFile` 保持干净（见 §15）。无需 TUI 手动 cryptsetup。

### 8.4 硬件报告

使用 `nixos-facter`：

```bash
nixos-facter -o /tmp/hardware-report.json
```

目标系统：

```text
/mnt/etc/nixos/hosts/<hostname>/hardware-report.json
```

生成的 `hosts/<hostname>/hardware.nix`（模板来自 `hosts/0_template/hardware.nix`；
通用调优在 `modules/hardware.nix`，模块是 **nixpkgs 内置**的 `hardware.facter`，
无需额外 flake input）：

```nix
{ ... }:
{
  imports = [ ../../modules/hardware.nix ];
  hardware.facter.reportPath = ./hardware-report.json;
}
```

flake **不需要**增加 `nixos-facter` input，也不需要 `specialArgs`：
`hardware.facter` 模块已在 nixpkgs 的 module-list 里，`nixos-facter` CLI 由
`pkgs.nixos-facter`（当前 0.4.4）提供，放进 `devShells.installer` 即可。

由于 `settings.nix` 和 `hardware-report.json` 是安装时生成的，flake 不静态
列出安装 host，而是自动发现带这两个文件的目录：

```nix
generatedHostNames = builtins.filter (
  name:
  builtins.pathExists (./hosts + "/${name}/settings.nix")
  && builtins.pathExists (./hosts + "/${name}/hardware-report.json")
) (builtins.attrNames (builtins.readDir ./hosts));

nixosConfigurations = builtins.listToAttrs (
  map (name: {
    name = name;
    value = mkHost { hostname = name; extraModules = [ (./hosts + "/${name}") ]; };
  }) generatedHostNames
);
```

安装器把生成文件写入目标副本后，再对 `/mnt/etc/nixos#<hostname>` 求值。

## 9. 后端安装流程

前端只负责收集答案并生成配置；后端负责执行。

```text
1. 校验 settings / disk / LUKS / age key
2. 生成 /tmp/installer-src 的副本
3. 从 hosts/0_template 模板生成 hosts/<hostname>/，写入 settings.nix
4. 运行 nixos-facter 生成 hosts/<hostname>/hardware-report.json
5. disko --mode destroy,format,mount
6. 复制 install source 到 /mnt/etc/nixos
7. 复制 age key 到 /mnt/var/lib/age/keys.txt
8. nixos-install --flake /mnt/etc/nixos#<hostname> --no-root-passwd
9. nixos-enter --root /mnt 设置密码
10. 把 repo + 生成的 hosts/<hostname> 复制到目标 ~/nixos-config
11. umount -R /mnt
12. 提示重启
```

### 9.1 age key

如果选择 mesh：

- 要求 key 存在且可读；
- 用 `age-keygen -y` 输出公钥，与 `secrets/agenix-rules.nix` 中的 recipient 对比；
- 用 `age -d` 解密一个 secret 到 `/dev/null`，确认 key 能解开现有 secrets；
- 校验通过后先缓存到 `/run/nixos-installer/age.key`（tmpfs，0600），清盘后从
  该副本复制到目标；避免 key 源在目标盘/网络盘上时清盘后不可读；
- 复制到目标：

```bash
install -d -m 700 -o root -g root /mnt/var/lib/age
install -m 600 -o root -g root "$KEY_PATH" /mnt/var/lib/age/keys.txt
```

如果不选择 mesh：

- 不复制 key；
- `installer.mesh = false`，mesh 相关模块被 `mkIf` 丢弃；
- 安装后的系统没有 mihomo/EasyTier。

### 9.2 密码

- 安装时 `--no-root-passwd`；
- 安装完成后通过 `nixos-enter --root /mnt` 执行 `passwd` 或 `chpasswd`；
- 密码通过 stdin 传递，不进入命令行参数；
- 日志中不记录密码。

### 9.3 LUKS

- TUI 记录密码到内存变量；
- 通过安全方式传给 cryptsetup/disko；
- 不写入 `/tmp` 明文文件；如必须写临时文件，使用 `/run` tmpfs 0600 并立即清理；
- 安装日志中不能出现密码。

### 9.4 查询子命令（前端协议 v1.1 起，现行 v1.5）

`installer/bin/loom` 在 TUI 之外的模式里短路分发查询子命令（不安装、
不需 root/live 环境）；stdout 纯 JSON，警告走 stderr，检查失败不改退出码
（结果由 JSON 携带）：

| 子命令 | 输出 | 说明 |
|---|---|---|
| `list-disks --json` | `[{path,size,model,serial,tran}]` | 复用 `list_disks`（排除 live 启动盘，by-id/by-path 稳定路径）；`tran` 是接口（nvme/sata/usb/...），可为 `""` |
| `validate --config FILE` | `{ok, errors:[{field,msg}]}` | 复用安装期校验器，一次收集多个字段错误 |
| `preflight --json [--profile P]` | `{checks:[{id,label,ok,detail,fatal}]}` | 查询版 preflight：镜像安装期判断，但只报告、绝不 die；`--profile` 仅保留 CLI 兼容 |
| `plan --config FILE [--dry-run] --json` | `{protocol:"1.5", steps:[{id,label,weight}], phases:{fetch,build}}` | v1.4+：步骤顺序/标签/权重与 fetch/build 阶段权重由后端下发；前端校验协议 major，旧后端无 `plan` 时回退内置清单 |

`preflight` 固定输出 8 项：`root` / `arch` / `uefi` / `live` /
`mnt` / `network` / `memory` / `tools`（desktop/headless 相同；claude-code
已从配置移除，原 CDN 预检也已删除）。`fatal=true` 表示该项会阻塞真实安装；
`memory` 仅警告（`fatal=false`，低内存 live /nix tmpfs OOM 风险）；
`tools` 只查基础命令集（mesh 的 age/age-keygen 由 `validate`/安装路径校验）。
`INSTALLER_ALLOW_INSTALLED=1` 会让 `live` 项通过（detail 注明 override）。
安装路径的 `preflight()` 与安装行为不受影响。

`--dry-run --progress` 以 JSONL 步骤事件跑 preflight → 清盘前 eval + disko
dry-run，不修改目标盘（仍需 root/live 环境；facter 报告、缓存的 age key 与
日志会写到 `/run`、`/tmp` 临时文件）。

### 9.5 安装进度事件与实时输出（协议 v1.3 起，现行 v1.5）

`--progress` 模式下安装器把每条命令的 stdout+stderr **实时合并流式**输出，
按 `\n` 与 `\r` 双切行（nix 在 TTY 用 `\r` 进度动画，非 TTY 输出 plain
行），去掉除 tab 外的控制字符，丢弃空行。每行：

1. 追加 `[HH:MM:SS] line` 到 `$LOG`；
2. stdout 发 `{"type":"log","line":"[HH:MM:SS] line"}`；
3. 对原始行解析 nix **两阶段**进度，发
   `{"type":"progress","id":"<当前步骤>","phase":"fetch|build","done":<int>,"total":<int>}`：
   - fetch：`these N paths will be fetched` / `this path will be fetched` →
     `PF_T` 累加；`copying path '…' from 'http…'`（网络下载）与
     `copying path '…' to '…'`（本地 store→目标复制）→ `PF_D+1`。
     现代 nixos-install 用 `nix build --store /mnt` 直接写目标，本地复制
     计入 fetch 批次头总数（`these N paths will be fetched` = 网络 + 本地复制），
     故 fetch = 获取预构建包、build = 本地编译，两批合计即全部包；
   - build：`these N derivations will be built` / `this derivation will be
     built` → `PB_T` 累加；`building '/nix/store/….drv'…` → `PB_D+1`；
   - 各阶段 `done` 钳制到 `total`；`total=0` 时前端按不确定进度渲染。
   v1.2 的无 `phase` 事件仍被旧前端兼容；Loom M3.3 起按阶段加权混合。

`id` 取自当前步骤（`step_start` 记录、`step_done` 清空）；计数在每条命令
开始时清零。实现位于 `installer/loom/src/relay.rs` 与 `install_cmd.rs`：
分帧、时间戳、JSON 序列化都在同一个进程内，**不逐行 fork**（nixos-install
有数千行）；命令非零退出会向上传播并发 `{"type":"done","ok":false}`。
普通模式（非 `--progress`）把合并输出原样写到终端与日志。密码仍绝不进
argv、子进程环境（读入后立即移除）或流式输出。回归测试：`installer/loom`
的 `cargo test`（relay 解析/分帧单元测试）。

## 10. 安全与错误处理

### 必须做

- live 环境检查，防止在已安装系统上误运行；
- 目标盘使用 by-id，且排除 live 启动盘；
- 发现 Windows 分区时警告；
- 输入 `ERASE` 二次确认；
- `set -Eeuo pipefail`；
- 所有长步骤有日志，但不含 secret；
- 安装失败时不要自动重启，保留 shell；
- 失败后提示日志路径和恢复方式；
- 锁文件防止重复运行；
- `--dry-run` 只打印命令，不修改磁盘。

### 禁止

- 自动选择磁盘；
- 自动确认清盘；
- 把 age key 写入 Nix store 或镜像；
- 把密码写入配置文件、日志或命令行；
- 在非 live 环境无提示地运行。

## 11. 测试计划

### 11.1 VM 测试环境

在 libvirt/QEMU 虚拟机上加一块空白磁盘（如 `/dev/vdb`），使用官方 NixOS live ISO 启动，然后测试：

1. 正常安装：desktop + LUKS + age key + mesh
2. 不加密安装
3. 不安装 mesh（无 age key）
4. 目标盘选择，确认 live 盘不会被选中
5. 目标盘带 NTFS/ESP 时的警告
6. 错误 age key（安装前应拒绝）
7. `--dry-run` 不修改目标盘（仅 `/run`、`/tmp` 临时文件）
8. 安装中断/失败后的日志和恢复
9. 安装完成首次启动：mihomo / EasyTier 状态
10. `curl | sudo bash` 下 TUI 的 stdin/TTY 行为

### 11.2 验证点

- `nix flake check --no-build` 通过；
- `shellcheck` 通过；
- 安装后 `sudo nixos-rebuild switch --flake /home/wzy/nixos-config#<hostname>`
  与 `/etc/nixos#<hostname>` 均可用（`NH_FLAKE` 默认指向前者）；
- `/etc/nixos/hosts/<hostname>` 与 `~/nixos-config/hosts/<hostname>` 内容一致
  （后者为 untracked/modified，等待用户 commit）；
- 目标系统 `/var/lib/age/keys.txt` 权限为 0600 root:root；
- 首次启动 initrd 阶段 agenix 成功解密；
- 没有 `/home` 的 boot 依赖；
- 安装器不残留明文 secret。

## 12. 里程碑

| 阶段 | 内容 |
|---|---|
| M0 | 设计文档、仓库骨架、preflight、磁盘枚举、dry-run |
| M1 | disko + btrfs + systemd-boot + nixos-install 在 VM 跑通 |
| M2 | LUKS、nixos-facter、hosts/0_template 模板 |
| M3 | age key、mesh、密码设置 |
| M4 | gum TUI、curl bootstrap、错误处理 |
| M5 | VM 全场景测试、文档 |
| M6 | 真机 trial（备份后） |

M0-M2 不需要写 TUI，可以先用后端配置文件驱动；这样能先解决磁盘和 secrets 的风险，再做界面。

## 13. 待实现时验证的问题

1. disko 的 LUKS 密码注入方式是否足够干净；如果不干净，是否改成 TUI 手动 `cryptsetup`。
2. `nixos-facter` 在当前 live ISO 和 nixpkgs 版本下的实际模块选项、报告路径。
3. `nixos-install` 在 `/mnt/etc/nixos` 内生成 host 的 eval 行为，以及 disko 生成的 `fileSystems` 是否与 facter 报告冲突。
4. mesh 静态 IP 的默认值和冲突检查。
5. `curl` bootstrap 的 ref/tag 策略和 commit 展示。
6. 安装后 `/mnt/etc/nixos` 是否保留、如何迁移到用户仓库。
7. SSH authorized keys 是固定在安装器模板里，还是提取成 common module。
8. 是否需要一个 `--config` 无人值守接口用于 CI；建议有，但可以后置。

## 14. 非目标提醒

这不是一个通用 NixOS 安装器。它不会：

- 支持任意 flake；
- 支持任意桌面环境；
- 自动处理任意硬件；
- 替代 NixOS 官方的安装流程；
- 保证在非 UEFI/非 x86_64 环境工作。

它的目标是：**让本人这套配置在 UEFI 机器上，从 live ISO 到可用桌面，只需要一个 curl 命令和几个 TUI 选项。**

## 15. 实现记录（v1，对 §13 的结论）

实现于 2026-11-28，以下问题已在当前 nixpkgs（26.11pre）/ disko v1.13.0 上验证：

1. **LUKS 密码注入**：用 `disko.devices.disk.main.content.partitions.root.content.settings.keyFile`
   指向 `/run/nixos-installer/luks.key`（tmpfs、0600、`printf '%s'` 无尾随换行）。
   生成的脚本为 `cryptsetup -q luksFormat ... --key-file ...` 与
   `cryptsetup open ... --allow-discards --key-file ...`，密码不出现在命令行/日志/store。
   **关键坑**：disko 的 `luks._config` 把 `settings` 原样合并进
   `boot.initrd.luks.devices.<name>`，所以 `keyFile`/`allowDiscards` 都会进 initrd 配置。
   `allowDiscards` 正好需要（启动时 TRIM）；`keyFile` 则必须去掉，否则 initrd 启动时
   会引用一个不存在的文件。最初对策是**双副本**（工作副本带 `installer.luksKeyFile`，
   复制到 `/mnt/etc/nixos` 前重新生成不带 keyFile 的版本）。2027-01-02 起改用
   disko 的 `content.passwordFile`，`settings` 不再包含 keyFile，结构上就不会
   漏进 initrd；Loom 仍保留双副本去掉最终 settings 的 `luksKeyFile`。

2. **nixos-facter**：模块已并入 nixpkgs（`hardware.facter.reportPath`，在 module-list 中），
   **无需新增 flake input / specialArgs**。CLI 用 `pkgs.nixos-facter`（0.4.4，需 root）。
   报告只产生内核模块/固件/CPU 等，不生成 `fileSystems`，与 disko 不冲突。
   注意：报告为空 `{}` 会在 `hardware.cpu` 断言处失败，必须真机生成。

3. **副本必须是 path flake**：nix 对 git 树只纳入已跟踪文件，现场生成的
   settings.nix / hardware-report.json 在 `/mnt/etc/nixos` 中通过删除 `.git`
   成为 path flake（所有文件参与求值）。安装器另把 repo + 生成的
   `hosts/<hostname>` 复制到目标 `~/nixos-config`；这里仍是 git clone，生成目录
   是 untracked/modified，需要用户 `git add`/commit 后 flake 才能看到。

4. **清盘前先求值**：`run_install` 在 disko destroy 之前先
   `nix eval ...#nixosConfigurations.<hostname>...drvPath`，配置有错就在这一步失败，
   磁盘尚未动。已验证 encrypt=true/false、mesh=true/false 四种组合均能完整求值。

5. **密码设置**：`nixos-enter --root /mnt -c chpasswd`，密码经 stdin
   （`printf 'wzy:%s\nroot:%s\n'`）传入，不进命令行/日志。已确认目标系统
   `/run/current-system/sw/bin/chpasswd` 存在（shadow 在系统 PATH 中）。

6. **SSH 公钥**：提取为 `modules/ssh-keys.nix`，wujie14 与生成的 host 共用。

7. **无人值守接口**：`loom --config FILE`（JSON，不含密码）+ `--yes-erase`
   或 `confirm:"ERASE"` 显式确认；密码经 `INSTALLER_*_PASSWORD` 环境变量（CI 权衡，
   读入后立即从环境移除）或 `/dev/tty` 掩码双输入。禁止自动确认清盘。

8. **/etc/nixos 与 home repo**：安装期配置在
   `/etc/nixos/hosts/<hostname>`；安装后 repo（含生成的 host）复制到
   `~/nixos-config/hosts/<hostname>`（`INSTALLER_EXPORT_HOME=0` 可关闭），
   模板把 `NH_FLAKE` 指向 `~/nixos-config#<hostname>`，日后 `nh os switch`
   直接用 home repo；settings.nix 不含 keyFile。

9. **磁盘枚举**：`lsblk --json` + jq 过滤 type=disk，排除 zram/dm/loop 与挂载了
   /iso|/ventoy 的盘；live 启动盘经 `findmnt /iso` + `lsblk -s`（反向 slave 链路）
   向上回溯到整盘排除。by-id 优先、by-path 兜底。已挂载/只读/非整盘/非 by- 路径均拒绝；
   NTFS/ESP 只警告不禁止。`parent_disk` 用 `lsblk -s` 而非默认树（默认向下显示依赖）。

10. **dry-run**：`disko --dry-run` 的 stdout 含版本行，取最后一行才是脚本路径；
    脚本全文写入日志，不执行、不动磁盘。

### 已通过的本地检查

- `nix flake check --no-build`（wujie14 + installer devShell）；
- `shellcheck -x`（install.sh + installer/*.sh + lib/*.sh）；
- `nixfmt --check`；
- 生成的 host 四种组合完整求值 + disko destroy,format,mount 脚本审查；
- 校验函数（ipv4/hostname）与磁盘枚举/安全拦截在真机上的只读测试。

### 仍待做（M5/M6）

- VM 加空白盘 + 官方 live ISO 跑 §11 全场景（含 `curl | sudo bash` 的 TTY 行为、
  首次启动 agenix 解密、mihomo/EasyTier 状态）；
- 真机 trial（备份 age key 与数据后）。

### VM 实测记录（2026-11-28，nixos-installer VM）

q35 + OVMF（非安全启动）UEFI、官方 minimal ISO、空白 virtio 盘 vda（64G）。
`backend.sh --config`（desktop + LUKS，mesh=false）端到端跑通：
preflight → facter → 清盘前 eval → disko destroy,format,mount → 复制到 /mnt/etc/nixos
→ nixos-install（EFI 启动项创建）→ chpasswd → umount。挂载验证：LUKS 密码一致、
目标 settings.nix 无 keyFile、wzy/root yescrypt 哈希、ESP/systemd-boot 启动项、
btrfs 四子卷、mesh=false 无 age key。

实测中发现并修复/注意：

1. **`/dev/tty` bug（已修）**：两层问题。(a) `[ -c /dev/tty ]` 在无控制终端时仍为真，
   `exec </dev/tty` 会 ENXIO（SSH 非 tty 的 `curl|bash --config`）——改为仅 TUI 模式且试开成功才重定向。
   (b) **curl|bash 下顶层 `exec </dev/tty` 会卡死 TUI**：bash 从管道增量读脚本，重定向后
   转去键盘读剩余脚本（内核栈 n_tty_read）。修复：整个 bootstrap 包进 `main()`，bash 先
   从管道解析完函数体再执行，重定向只影响交互子进程。PTY 下 `cat install.sh|bash` 验证不再卡死。
2. **低内存 live ISO 会 OOM**：minimal ISO 的可写 store 是 `size=50%RAM` 的 tmpfs
   （/nix/.rw-store）且无 swap；3.8G RAM 的 VM 装桌面闭包被 OOM kill（退出 137）。
   临时对策：`zramctl` 建 zstd zram swap + `mount -o remount,size=10G /nix/.rw-store`。
   可考虑让安装器在低内存 live 环境自动做这件事（待讨论）。
3. **raw `main` ref 有 CDN 传播延迟**：刚 push 后 `raw.../main/install.sh` 可能仍是旧版；
   测试/发布用 **commit SHA 或 tag** 的 raw URL（不可变、即时生效）。
4. **virtio 盘无 by-id**：libvirt virtio 盘无序列号时只有 by-path，安装器 fallback 正常。
5. 首次启动验证受限于 LUKS 控制台输密码 + 安装后仅密钥 SSH，需控制台/截图或授权私钥。

### Rust 后端 VM 实测（2026-12-02，v0.5.0）

q35 + OVMF（非安全启动）UEFI、官方 NixOS 27.05pre minimal ISO
（`c555305`）、空白 virtio 盘 48G、6G RAM。仓库通过 9p 只读挂载，
在 `nix develop .#installer` 内用随附的 `installer/bin/loom` 运行。

1. **dry-run**（`--config ... --dry-run --progress`）：
   preflight → validate → prepare → facter → eval 五步全部 done，
   最后 `{"type":"done","ok":true,"msg":"dry-run complete"}`；
   磁盘保持空白（disko 只输出脚本），LUKS keyfile 不生成。
2. **完整安装**（desktop + LUKS，mesh=false）：
   11 步全部 start/done，退出码 0；JSONL 事件与 `plan` 完全一致。
   disko 建立 1G ESP + LUKS/btrfs 四子卷并挂载；`nixos-install` 使用
   `nix build --store /mnt` 直接写目标（fetch 1557 paths / build 459 drvs，
   relay 的进度事件正常）；`chpasswd`（stdin）、导出、`umount -R`、
   `cryptsetup close` 均成功。结束后 `/mnt` 未挂载、cryptroot inactive、
   `/run/nixos-installer/*.key` 已删除。
3. **目标校验**：LUKS 用测试密码可重新打开；目标
   `hosts/vm/settings.nix` 无 `luksKeyFile`；wzy/root 均为 yescrypt 哈希；
   ESP 有 systemd-boot、`EFI/nixos` 内核/initrd 和 Generation 1 启动项；
   btrfs 子卷 `@root/@nix/@home/@log` 齐全。
4. **首次启动**：移除 ISO 后从磁盘启动，systemd-boot 自动进入 Generation 1，
   initrd 提示 LUKS 密码，输入后正常启动；`wzy` 用安装时密码在 tty2 登录，
   `hostname` 输出 `vm`，sshd 监听 22（仅公钥，符合配置）。

测试环境注意：

- 9p 源挂在 `/mnt/repo`，被 disko 的目标 `/mnt` 挂载遮蔽，export 步骤按设计
  警告并保留 `/etc/nixos/hosts/vm`（真实 `install.sh` 的源在 `/tmp`，
  不会出现该问题；本次未重跑完整安装验证 export 的 cp/chown）。
- 6G RAM 低于 8 GiB：按既有做法加 zstd zram swap 并把 `/nix/.rw-store`
  remount 到 12G，安装未 OOM。
- VSCode 的 fixed-output 下载（约 410MB，来自 update.code.visualstudio.com）
  期间 nix 不输出可解析的行，gauge 停在 444/459 约 9 分钟；这是既有行为，
  不是本次迁移的回归。

### 机型自适应调优与安装后流程（2026-11-28 补充）

- `hosts/0_template/hardware.nix`（模板，复制到生成的 host）从 facter 报告读 CPU 厂商做自适应：
  facter 在裸机已自动设 `amd_pstate=active`（内核≥6.3）/amd·intel microcode/
  按 vmx·svm 加载 kvm；另显式补 `kvm-amd`/`kvm-intel`、自带 sof/alsa 固件。
  CachyOS 内核按 facter CPU 指令集选档（AMD+AVX-512 → zen4，其他 AVX2 →
  x86_64-v3，更老 → 通用）；zram=100% RAM（`modules/system.nix`），另有
  `@swap` 子卷 8 GiB 低优先级应急 swap。已 eval 验证 AMD→kvm-amd、
  Intel→kvm-intel。
- 安装后开发流程记入 `docs/install-real-hardware.md` §5：fnm 装 Node、Rust
  不装全局也不用 rustup（编译器由项目 flake devShell 提供，如 `.#loom`）、
  mmx-cli（`npm i -g mmx-cli` + `mmx auth login`，pi web_search 依赖）、
  AI 密钥入 keyring。

### 后端查询协议 v1.1（2026-11-29，Loom M3）

- `list-disks --json` 不再丢弃 `list_disks` TSV 的第 5 列：行输出变为
  `{path,size,model,serial,tran}`（tran 可为 `""`）；排除 live 盘/稳定路径/排序不变。
- 新增 `preflight --json`：`lib/checks.sh` 的 `preflight_report()` 镜像安装期
  `preflight()` 的判断但只报告不 die，固定顺序 8 项（见 §9.4）；供前端在
  安装前展示环境面板。安装路径 `preflight()` 未动。
- 本机（非 root、非 live）实测：root/live 报 ok:false，uefi 因本机确有
  `/sys/firmware/efi` 而 ok:true，tools 列出 devShell 外缺失的命令——符合
  “只报告现实”的契约；`INSTALLER_ALLOW_INSTALLED=1` 时 live 项带 override 说明通过。

### 安装进度协议 v1.2（2026-11-30，Loom M3.1）

- `run()` 在 `--progress` 模式实时流式输出长命令（见 §9.5）：前端不再看到
  “$ nixos-install ...”后数分钟沉默；每行一个 `log` 事件，nix 下载行另产
  `progress` 事件（`these N paths will be fetched` / `copying path '`）。
- 实测依据：nix 2.34 非 TTY stderr 输出 plain 批次头 + copying 行；TTY 动画
  的 `\r` 统一切行处理。`id` 为当前步骤（CURRENT_STEP），disko 若输出同类
  行同样适用。
- 逐行 JSON 转义为纯 bash（不 fork jq）；5000 行 fixture 实测 ≈0.6s。退出码
  经 pipefail 传播，ERR trap 行为不变；普通模式行为不变。
- 新增 `installer/test-progress.sh`：假 nix 输出 fixture 覆盖逐行 log、
  0/5→5/5 序列、total=0 不确定进度、钳制、步骤 id 跟随、\r/控制字符/转义、
  失败退出码传播（exit 7 + ERR trap + done ok:false）、普通模式不变。
- 验证：shellcheck -x、ci-eval、nix flake check --no-build、test-progress 全过。

### 安装进度协议 v1.3 + 加权 gauge（2026-11-30，Loom M3.3）

- 动机：v1.2 只解析下载行，install 步内下载完成后 gauge 卡在 ≈73%（8/11 等权），
  构建（`these N derivations will be built` / `building …`）与复制到 /mnt
  （`copying N paths…`）全程无进度；构建完几秒内冲 100%。
- 后端：`progress` 事件带 `phase`（fetch/build）两套独立计数（§9.5）；
  批次头累加、done 钳制，单调不回退；to 行（本地复制）计入 fetch。
  环境探测两镜像 curl 改并行（最坏 16s→6s）。
- Loom：步骤加权（preflight/validate/target/agekey/passwords=1，prepare=2，
  cleanup=3，facter/export=4，disko=6，eval=10，install=66，和≈100）；install
  内部 fetch 45% / build 55%；无构建时 fetch 单独承载、无 fetch 时 build
  单独承载；nix 的 build 头先于 fetch 头，build 进行中且 fetch 未出现时
  保留 fetch 权重（不预完成，防单调地板锁死膨胀值吞掉 fetch 区间）；
  分数单调地板防批次头累加导致回退。gauge label 未完成批次同显
  `NN% · r/t · fetch 400/565 · build 51/329`（完成阶段自动隐去控宽，
  头未到的不确定 total 显 ?）；
  install 步下方包名行兼容 `building …drv`（去 .drv 后缀）。
- 验证：test-progress 29 断言（含 H 用例 build/单数头/to 行入 fetch、I 用例本地复制钳制）、Loom 26 测试（含 build 头先于 fetch 头顺序用例）、
  冒烟三模式（断言 build 阶段 label + 权重边界间分数帧）、shellcheck、
  loom-test VM 真安装（nixos-minimal + 强制构建包）截图验证构建期 gauge 前进。

### 前端默认切换：Loom 默认，gum 降为回退（2026-11-30）

- 动机：Loom 已过 loom-test VM 真安装验证（协议 v1.3 + 加权 gauge），功能与
  gum 对齐（密码自收经 env 传后端、dry-run 开关、装完重启）；双前端意味着
  每个选项/校验/i18n 变更要在 bash 与 Rust 各做一遍，是持续维护税。
- install.sh：默认走 Loom；`--gum` 回退旧 gum TUI（逃生门，后续版本移除）；
  `--loom` 保留兼容（no-op）；`--config` 直连 backend.sh（不再经 tui.sh 转发）；
  `-h/--help` 打印 bootstrap 用法；旧 ref 缺 `installer/bin/loom` 时警告并自动
  回退 gum。Loom CLI 不接受 `--dry-run`（是 UI 汇总屏的 'd' 开关），bootstrap
  显式拒绝，防止用户以为在评估模式而实际真装。
- 不变：backend.sh（含其单独运行时的 TTY gum 密码回退）、tui.sh/ui.sh、
  devShell 的 pkgs.gum。
- 验证：shellcheck -x 全过；新增 installer/test-frontend.sh 12 用例（默认
  Loom/--gum/--loom no-op/--config 直连/旧 ref 回退/--dry-run 拒绝等，假 nix
  桩测分派，不需 root/网络）。

### gum 退役完成（2026-11-30）

- 前提：第一步（Loom 默认 + --gum 逃生门）过 VM 全量回归——默认 Loom 真安装
  （desktop+LUKS，18m43s，gauge/滚动日志正常）+ 启动验证（LUKS 解锁、wzy 登录、
  hostname/disko 分区布局、/etc/nixos 与 ~/nixos-config 导出均正确）；dry-run、
  --config 直连、--loom no-op、TTY setfont 渲染（像素级）均过。
- 移除：installer/tui.sh、installer/lib/ui.sh、devShell 的 pkgs.gum、install.sh
  的 --gum（改显式报错）与缺二进制时的 gum 回退（改显式报错提示升级 ref）。
- 拆分：t() i18n → lib/common.sh（disks.sh 续用）；prompt_secret_twice →
  lib/secrets.sh，改 bash 原生 read -s 双输入（提示 stderr、密码 stdout、
  空/不一致重试），backend 单独 TTY 密码回退不再依赖 gum。
- 验证：shellcheck -x 全过；test-frontend 9 用例；ci-eval 4 组合；devShell
  无 gum；VM 复测默认 Loom dry-run + --gum 报错。
- 下一步（VM 再回归一轮后）：移除 tui.sh/ui.sh 与 devShell 的 gum，backend
  单独运行的密码提示改 bash 原生 `read -rs`，docs 收敛单路径。

### 0.6.x 真机调试轮（2026-12-03→06，Arch 侧调试，0.6.5）

v0.5.0 完成 Rust 化、v1.4/relay（见头部注记与 §9.4/§9.5）之后，在 Arch
真机环境继续打磨到 0.6.5，主要增量：

- **HiDPI 控制台字体**：帧缓冲像素高 ≥1200 时自动改用原生
  `installer/fonts/loom-console-16x32.psfu`（Spleen 16x32，不再 `setfont -d`
  像素加倍，圆弧平滑）；`LOOM_FONT_SCALE=1/2` 强制，缺 16x32 变体回退 8x16。
  Loom 自身在真实 VT 上加载字体（`main.rs`），手动运行仓库二进制也有字形。
- **代理链路**：`INSTALLER_PROXY` 别名规范化为 http(s)_proxy（大小写补齐，
  `backend_cmd.rs::normalize_proxy_env`）；安装期把代理写进 nix-daemon 的
  systemd override 并重启（`install_cmd.rs::inherit_proxy_to_nix_daemon`），
  否则 FOD 下载在 daemon 侧拿不到客户端代理。
- **preflight 第 9 项 `claude`**（fatal）：HEAD downloads.claude.ai，403/451
  判定区域封锁并提示 JP/US/SG 出口（HK 被 Anthropic 封锁）；
  `INSTALLER_SKIP_CLAUDE_CHECK=1` 逃生门。（claude-code 移除后该项已删除）
- **mesh 校验收紧**：`meshIpv4` 严格 CIDR（拒绝前导零掩码 `/024`、`/33`、
  缺掩码/双斜杠等）；mesh=true 必须提供 age key 与
  mihomo/easytier 两个 secrets。mesh=true 已在 2026-12 wujie14 真机重装中
  端到端验证（`hosts/wujie14/settings.nix` 即该次生成）。
- 回归：`installer/test-backend.sh`（plan v1.4/查询形状/校验顺序/显式确认
  保护）、`installer/test-frontend.sh`（install.sh 分派）、loom `cargo test`
  （relay/加权 gauge/HiDPI/字体路径）、`scripts/smoke-drive.py` 三模式。

### 0.6.6（2026-12-09）：低内存自动化 + 失败日志 U 盘救援

- **低内存自动缓解**：真实安装 preflight 检到 RAM < 8 GiB 时自动建 8G zstd
  zram swap（已有 swap 跳过；zram0 已配置则不重复 zramctl）+ 把
  `/nix/.rw-store` remount 到 10G（`install_cmd.rs::setup_low_memory`）。
  尽力而为：失败仅警告，与 memory 检查的非 fatal 定位一致；dry-run 不做。
  此前是文档里的手工步骤（install-real-hardware.md）。
- **失败日志拷 U 盘**：`on_error` 在发 `done:false` 前把安装日志拷到 USB
  挂载目录（`copy_log_to_usb`）：/proc/mounts 解析 + sysfs 判 USB backing，
  优先 `/tmp/usb`（文档约定），排除 live 介质（iso9660/squashfs）与
  `/`、`/mnt*`、`/nix*`、`/iso*`；只读挂载临时 remount rw，拷完 sync 并恢复
  只读；无 U 盘/写不进则跳过，绝不改变安装结果。动机：live /tmp 重启即失，
  失败现场只有 U 盘能带走（成功时目标盘本身可查，不拷）。
- 回归：cargo test 50（新增 USB 挂载解析用例）、test-backend 37、
  test-frontend 9、冒烟三模式；二进制已同步重建（CI 逐字节一致）。

### 0.6.7（2026-12-09）：Summary 页答案导出

- Summary 页新增 `e` 热键（与 d/r 同样仅在确认输入为空时生效，磁盘名含
  'e' 仍可输入）：把问卷答案写成 `loom-answers-<hostname>.json`（CWD，
  与 example-config.json 同形状，confirm=ERASE）；主机名非法时用 draft。
  密码绝不进文件（InstallConfig 本就不含），重跑时 TTY/INSTALLER_* env
  重新提供。用途：失败后无人值守重跑、问题复现、答案留档。
- UI：新增绿色 notice 槽（与 error 同位置，error 优先，下一次按键清除）；
  Summary 键 bar 加 `e export`。
- 回归：cargo test 52（导出 roundtrip/无密码/draft 文件名/热键守卫）、
  冒烟 dry-run 模式新增导出断言（提示行 + 文件形状 + 无密码）；
  二进制同步重建。

### 0.7.0（2026-12-09）：nix internal-json 接入（协议 v1.5）+ Activity 动态面板

- 动机：文本解析 nix 人类可读行跨版本脆弱，且 FOD（固定输出下载，如
  VSCode 410MB）无行可解析，gauge 干等（§15 v0.5.0 实测记录在案）。
  nh 的动态显示实为 nom（Haskell）消费 `--log-format internal-json`；
  我们直接消费同一数据源，自己用 Rust 解析 + ratatui 渲染，静态二进制
  保持自包含，live ISO 零新增运行时依赖。
- 后端：nixos-install 加 `--log-format internal-json -v`（脚本确认转发给
  nix build）；新增 `nixjson.rs`：relay 按行自动识别 `@nix {…}`，其余
  （disko/bash）仍走文本路径。语义对齐 v1.3：msg 批次头定 total，
  actCopyPath(100)/actBuild(105) start 计 done（含本地复制入 fetch），
  gauge 协议不变。新增增量 `activity` 事件（id/kind/name/state/done/total，
  kind=copy/build/download）；resBuildLogLine(101)/postBuildLogLine(107)
  实时进日志；actFileTransfer(101) 非 narinfo 即 FOD/下载，resProgress(105)
  字节进度按整百分比节流上报。raw_msg 也可能带 ANSI：JSON 路径统一
  sanitize（去 ANSI/控制字符）。枚举依据 nix logging.hh（actCopyPath=100…
  resProgress=105，字段 [done,total,running,failed]）。
- 前端：ProgressEvent 加 Activity 变体（未知类型旧前端本就忽略）；
  gauge 与日志之间新增 Activity 卡片（无活动隐藏，最新优先 4 行 +
  “+N more”，行格式 `build 包名 · 12s` / `dl 文件名 · 51% · 8s`，耗时
  前端本地计时）；安装结束/重启清空。
- fixture：`tests/fixtures/` 四份真实 nix 2.35.6 输出（hello 拉取、强制
  本地构建、--store 复制、FOD 下载含 hash-mismatch 错误），单测直接回放。
- 回归：cargo test 61（nixjson 6 + relay 混合流 + app 活动状态 + ui 面板
  渲染）、test-backend 37（protocol 1.5）、test-frontend 9、冒烟三模式
  （假后端发 activity 事件，断言 Activity 面板 + 长存活下载行）；
  二进制同步重建。
- **VM 真安装端到端（2026-12-09，loom-test 重建）**：q35 + OVMF（新版 edk2
  为 CODE+VARS 合并单镜像，qemu share/qemu/edk2-x86_64-code.fd 直接作
  pflash）、6G RAM（触发低内存自动化）、48G virtio 盘 serial LOOMTEST01、
  官方 minimal ISO c555305（与 v0.5.0 实测同款）、测试靶
  ~/Projects/nixos-minimal（本仓库精简版：去 desktop/packages/virtualisation，
  HM 只留 stateVersion）。dry-run 5 步全过；真安装 135s 完成：
  zram 8G zstd 自动建立 + /nix/.rw-store 扩到 10G（日志可见）；
  gauge 真实计数 fetch 25/772、build 259/391；Activity 面板渲染真实
  构建活动（glibc-locales/initrd/system-path 等 + 耗时）；装完从磁盘
  启动：LUKS（disk-main-root）testpw 解锁、wzy 登录、hostname 正确、
  /etc/nixos/hosts/wujie14 导出齐全、settings.nix 无 luksKeyFile、
  目标系统自带 zram swap。

### 0.7.1（2026-12-09）：下载行 nom 风格进度条 + 字节数

- 动机：VSCode/claude-code 等 FOD 下载慢且字节已知，Activity 面板原来只显
  百分比；nom 的下载条用 Unicode 块元素（非 Nerd Font）。实测两种 psfu 的
  unicode 表均含 U+2580–259F 全集（▏▎▍▌▋▊▉█░），故直接用 1/8 格字形条
  （8 格 = 1.25% 粒度），零字体风险；数字（12.3M/410.1M）给精确精度，
  条给观感。total=0（无 content-length）时只显已下字节 + 耗时。
- copy/build 不加条：一闪而过无意义，nom 同样只对 >1s 构建计时——面板
  统一、按 kind 分渲染。
- 后端字节进度节流从整百分比改为 1/400 分数步（≤400 事件/下载，比条的
  1/64 分辨率更细）。
- 回归：cargo test 62（fmt_bytes/download_bar 边界：0%/50%/100%/1⁄8 边界/
  越界钳制/total=0）、冒烟假后端改 410MB 下载并断言 M/391.0M 渲染；
  二进制同步重建。

### 0.7.2（2026-12-09）：curl-builder FOD 下载条（VSCode/claude-code 真场景）

- 发现：VSCode/claude-code 的 src 是 **pkgs.fetchurl（curl builder）**，不是
  builtins.fetchurl——字节进度不在 actFileTransfer 事件里，而在构建器输出的
  curl progress-meter 行（resBuildLogLine，\r 刷新被 nix 逐行转发）。
  本地实验 + VM 日志双重确认（` 19 143.7M  19 28.03M …`）。
- nixjson：builds 改 HashMap<id, name>；解析 meter 行（百分比/尺寸校验，
  curl 1024 进制 k/M/G 后缀）→ 该行所属 build 活动转成 download 进度
  （kind/name 随 progress 事件切换，前端同 id 行从 build 变 dl），1/400 节流；
  stop 时统一清理三类活动。meter 行照旧进人读日志。
- UI：Activity 面板改**最久运行优先**（原来最新优先会把慢下载挤进
  “+N more”——VM 截图实测发现）；下载行 = 字形条 + X.XM/Y.YM + 耗时。
- 验证：cargo test 64（curl meter 解析边界 + fixture curl-fetchurl.jsonl
  回放 + build→download 行切换 + 最久优先渲染）；VM 真安装截到
  `dl claude.zst █ 143.7M/143.7M · 4s`（~/Pictures/loom-download-bar-claude.png，
  日志含 48%→96%→100% meter 推进）；二进制同步重建。

### profile 完整化（2026-12-11）：静态 profile.nix + VM 端到端

- 背景：`hosts/0_template` 与 `wujie14` 的 installer 契约逐字节重复；`profiles/`
  只负责系统桌面模块，Home Manager 桌面层仍被无条件加载。目标：
  `host → profile → system modules + Home Manager modules`，且不依赖 `config`
  做条件 import（nixpkgs 模块系统会无限递归）。
- 实现：`installer.profile`（desktop/headless）写入 `settings.nix`；安装器按
  答案生成静态 `hosts/<name>/profile.nix`（desktop → `profiles/desktop.nix`，
  headless → `profiles/headless.nix`）；`profiles/desktop.nix` 同时导入
  `modules/desktop.nix` 与 HM 桌面层，并断言 profile 一致；HM 拆为
  `home/wzy/core/` + `home/wzy/desktop/`（后进一步分出 `home/wzy/ai/`）；
  系统桌面服务（pipewire/bluetooth/Qt/dconf/scx 等）移入 `modules/desktop.nix`，
  gnome-keyring 当时留在 core（claude/pi 的 secret-tool 依赖；同日随后移入
  desktop，见下）。
- 回归：cargo test 65（新增 settings/profile 生成文本单测）；test-backend 37、
  test-frontend 9、冒烟三模式；`ci-eval.sh` 扩到 profile×encrypt×mesh 8 组，
  并双向断言 desktop 有 Umbriel/Noctalia/pipewire/HM 桌面变量、headless 全部关闭。
- **VM 端到端（2026-12-11，loom-test）**：6G RAM/48G virtio/LUKS。dry-run
  5/5（14s eval），生成 `profile.nix → desktop`、`settings.nix profile="desktop"`；
  真安装 11/11，约 8m43s；目标 `/etc/nixos` 与 `~/nixos-config` 均含
  `profile.nix`/`profile="desktop"`，最终 `settings.nix` 无 `luksKeyFile`；
  低内存自动 zram 8G + `/nix/.rw-store` 10G；USTC 镜像 429/timeout 时回退
  cache.nixos.org，安装仍成功。

### AI 层与 headless 解耦（2026-12-11）

- 背景：headless 没有输入法和 CJK 控制台字形，也没有图形登录自动解锁
  gnome-keyring；claude/pi/herdr 实际不可用，却仍随 core 层安装。
- 实现：HM 新增 `home/wzy/ai/default.nix`（claude.nix / pi.nix / herdr.nix +
  claude-code/pi-coding-agent/herdr/libsecret），只由 `profiles/desktop.nix`
  导入；`gnome-keyring` 从 `modules/system.nix` 移到 `modules/desktop.nix`。
- 安装器：`preflight --json` 增加 `--profile`（默认 desktop）；headless
  跳过 `claude` CDN 检查；安装路径的 claude 预检也只在 desktop 执行。
- 回归：cargo test 65；test-backend 40（新增 headless 无 claude、非法
  profile）；ci-eval 8 组新增 keyring 与 AI 种子脚本的双向断言；README/docs
  同步。

### 0.7.3（2026-12-12）：安装器新增可选虚拟机

- 背景：`modules/virtualisation.nix` 原先由 `mkHost` 无条件导入，headless
  也会启用 libvirt/virt-manager；改为可选 profile 后，需要宿主机能力的机器
  必须显式导入 `profiles/virtualisation.nix`。手工 host 可以在 `profile.nix`
  里加，但 Loom 安装流程没有对应选项。
- 实现：Loom 问卷在 Profile 之后新增 **Virtualisation** 开关（默认关）；
  `Answers.virtualisation` → `InstallConfig.virtualisation`（旧 config 缺省
  false）→ `--virtualisation true|false` CLI；生成 `profile.nix` 时若为 true，
  imports 追加 `../../profiles/virtualisation.nix`（desktop/headless 都可叠加）。
  Summary 新增 `VMs` 行；`validate` 校验该字段为布尔。
- 回归：cargo test 65（生成文本单测断言默认不出现 virtualisation、开启时
  同时导入 desktop/virtualisation）；test-backend 新增非法值字段校验；
  冒烟脚本问卷多一次 Enter；示例 config 同步。`nix flake check --no-build`
  与 `ci-eval.sh` 继续覆盖 host 默认不启用虚拟化。

### 0.7.4（2026-12-12）：age 身份拆分（base + mesh）

- 背景：原先 `secrets/agenix-rules.nix` 把 github-token、mihomo、
  EasyTier 三份密文都加密给同一个 `age1...` 公钥；恢复
  `/var/lib/age/keys.txt` 就能解密全部。secrets 模块拆分只控制了
  “哪些主机声明”，没有密码学隔离。
- 密钥模型：基础 key `/var/lib/age/keys.txt` 只负责 `github-token.age`，
  所有主机都需要（mkHost 导入 `modules/secrets.nix`）；mesh key
  `/var/lib/age/mesh-keys.txt` 只负责 mihomo/EasyTier 两份密文，仅 mesh
  主机安装（`modules/mesh-secrets.nix` 追加 identityPaths）。非 mesh 主机
  的 key 无法解密 mesh 密文。
- 安装器：Loom 问卷始终询问 base age key，mesh=true 时再问 mesh key；
  `InstallConfig` 增加 `meshAgeKey`（旧 config 缺省 null）、CLI 增加
  `--mesh-age-key`；两把 key 各自校验能解密对应 secret 后缓存到 `/run`
  并复制到目标；`agekey` 步骤始终存在（非 mesh 12 步），mesh 标签为
  “Copy age keys”。validate 按 `BASE_SECRETS` / `MESH_SECRETS` 分别检查。
- 迁移：曾用一次性脚本 `secrets/setup-mesh-key.sh` 安装 mesh 私钥、备份旧
  密文、`agenix -r` 按新 rules 重加密并验证两把 key 的边界；迁移完成后脚本
  已从工作树删除（需要时查 git 历史）。
- 回归：cargo test 65；test-backend plan/weights 改为 12 步；冒烟脚本
  问卷增加 base/mesh key 输入；ci-eval 仍覆盖所有 host 组合。

### 0.7.5（2026-12-14）：mesh 约定收拢 + t14=.3 + 模板默认 lantel

- 背景：EasyTier 静态 IP 约定（`wujie14=.1` / `samsung=.2` / `t14=.3`，
  新节点从 `.4`）之前散在三处硬编码（`app.rs` 的 `default_ipv4`、
  `install_cmd.rs` 的 `reserved_owner`、UI 提示文案 / 警告文案）；每改一次
  节点名单都要四处同步，且 `Arch=.3` 已过时（原 Arch 笔记本换装 NixOS 后
  hostname 为 `t14`，见 `hosts/t14/`）。
- 实现：新模块 `installer/loom/src/mesh.rs` 作为唯一事实来源：`NODES` 表 +
  `default_ipv4`（问卷默认）/ `reserved_owner`（安装前冲突警告）/
  `convention_hint`（UI 提示与警告文案）；`app.rs`（默认值）、`ui.rs`
  （MeshIpv4 提示）、`install_cmd.rs`（冲突警告）全部改为调用它；
  `reserved_owner` 改为比较末段八位组（不再靠 `".1/24"` 后缀匹配，
  畸形输入不 panic）。`Arch=.3` 更名为 `t14=.3`。
- 模板：`hosts/0_template/default.nix` 默认导入 `profiles/lantel.nix` +
  `profiles/lantel-agent.nix`——重装不再丢监控面板/agent（原先只在各 host
  的 `profile.nix` 手工导入，安装器重写 `profile.nix` 时会丢）；
  `ci-eval.sh` 增加两条断言（desktop/headless × mesh 组合下两个 service
  均启用）。
- 回归：cargo test 67（新增 mesh 约定 4 个单测：默认值/占用归属/提示文案/
  新节点默认值空闲）；clippy 干净；`ci-eval.sh` 8 组合全通过；`loom-static`
  重建并提交 `installer/bin/loom`。

### 0.8.0（2026-12-30）：内存缓解无条件化 + Ventoy dm 设备的 U 盘识别

- 背景：2026-12 真机重装 `wujie`（≥ 8 GiB 内存）失败，`nixos-install` 报
  `error: nixos-install failed (exit status: 137)`，日志停在 `patchPhase`
  附近。137 = SIGKILL：live ISO 根与 `/nix/.rw-store` 是 tmpfs、无 swap，
  nix 默认按核数并行构建，本地要编 592 个 derivation（C++ 的
  `xdg-desktop-portal-umbriel`、glibc 2.44、两份 `linux-src-patched`、tlp、
  mpv、7 个 vimplugin…），峰值内存被 OOM killer 截杀；同时 0.6.6 的
  `RAM < 8 GiB` 门槛让 ≥ 8 GiB 主机完全跳过缓解。USTC 镜像 429 限流 164 次
  导致 substituter 拉取慢，进一步放大了本地编译的比例（但 429 不是失败原因）。
- 实现（a）：`install_cmd.rs` 的 `setup_low_memory` 更名为
  `setup_live_memory`，`preflight` 无条件调用（不再读 `read_mem_total_kib`
  比较 8 GiB），日志改为打印实际 RAM；dry-run 仍只提示。`preflight --json`
  的 memory 项文案同步（≥ 8 GiB 也提示会做缓解）。zram 8G zstd + 已有 swap
  跳过 + `/nix/.rw-store` remount 10G 行为不变。
- 实现（b）：日志救援 `usb_backed()` 沿 `/sys/class/block/<dev>/slaves`
  递归（深度上限 4）追底层设备。动机：Ventoy 的 exfat 数据分区挂载源是
  `/dev/mapper/VentoyPart`（dm-linear 套在 sda1 上），其自身 sysfs 路径为
  `/sys/devices/virtual/block/dm-N`，不含 `/usb`，导致已挂载的 `/tmp/usb`
  被过滤、报 “no USB mount found；log stays in the live environment only”。
  本次日志是用户手动从 live 环境拷出来的。
- 回归：`cargo test` 68（新增 `usb_backed_follows_dm_slaves`：用假 sysfs 树
  验证 dm-0→sda1(USB) 为真、dm-1→nvme0n1p2 为假、缺失设备为假）；
  README 路线图与 install-real-hardware.md 同步（含重跑时
  `max-jobs=1 cores=2 TMPDIR=/mnt/var/tmp` 的降峰手段）。
- 未包含（可选后续）：安装器按内存自动限制 `max-jobs`/`cores`、把构建临时
  目录（`build-dir`/TMPDIR）指到 `/mnt`、USTC 429 时更快切镜像。

### 0.8.1（2027-01-02）：安装期二进制缓存补齐 + 镜像顺序调整

- 背景：本地 dry-run 复现 2026-12 `wujie` 安装的 568 个本地构建后定位：
  `modules/system.nix`/`modules/desktop.nix` 给装好的系统配了 lantian
  （CachyOS 内核）与 noctalia cachix（Umbriel）两个缓存，但安装期
  `build_nix_config()` 的 NIX_CONFIG 只写了 ustc/nju/cache.nixos.org，且
  `trusted-public-keys` 缺失，导致 `linux-src-patched` ×2、两份
  `linux-cachyos-*-zen4` 内核链与 `xdg-desktop-portal-umbriel` 全部本地编译
  （592 个本地构建里的绝对大头，也是 OOM 诱因）。用 root 加上两个缓存复跑
  dry-run：568 → 549 个 derivation，减少的 19 个正是整条内核 + Umbriel 链。
- 实现：`install_cmd.rs` 抽出纯函数 `nix_config(existing, extra)`，
  `INSTALLER_PUBLIC_KEYS` 含 cache.nixos.org-1 / lantian / noctalia 三把公钥
  （`trusted-public-keys` 会覆盖默认值）；substituters 顺序改为
  NJU → cache.nixos.org → lantian → noctalia → USTC（安装日志 164 次、
  dry-run 48 次 HTTP 429，降为兜底）；`http-connections = 8` 降低并发 narinfo
  查询触发按 IP 限流的概率。INSTALLER_EXTRA_SUBSTITUTERS（U 盘离线缓存）
  仍排最前。`modules/system.nix` 的 substituters 顺序/上限同步。
- preflight 网络探测（`backend_cmd.rs::network_check`）第二个镜像从 USTC
  改为 NJU（USTC 429 时 `curl -f` 会误报无网）。
- 回归：`cargo test` 69（新增 `nix_config_has_all_caches_and_keys` 断言
  U 盘缓存最先、USTC 最后、三把公钥齐全）；`loom-static` 重建并提交。
- 剩下的本地构建：自定义 override（`fcitx5-rime` 万象语法模型、
  `glibc-locales` 3 个 locale、`tlp` 带 tlp-rdw、Neovim 包装、`winc`、
  `rime-wanxiang-gram` FOD）以及 nixpkgs 快照太新 Hydra 未追平的 `nodejs`
  （来自 `home/wzy/ai/pi.nix` 的 npmCommand，不是 fnm）与 `mpv`。

### 0.8.2（2027-01-02）：lantian 公钥拼写修复 + install.sh NIX_CONFIG 同步

- 0.8.1 的 `INSTALLER_PUBLIC_KEYS` 把 lantian 公钥抄漏了一个字符（`h7L7`
  应为 `h7Lp7`，base64 只 43 字符），真机装到 disko 步骤即 `error: public
  key is not valid`；现与 `modules/system.nix` 对齐并加单测校验三把钥匙均
  为合法 base64（44 字符）。install.sh 的 NIX_CONFIG 同步缓存列表/公钥/
  NJU 优先顺序与 `http-connections = 8`（之前 Loom 之前 prefetch 万象语法
  模型时仍是 USTC 优先，会 429）；网络探测第二镜像也从 USTC 改为 NJU。

### 0.8.3（2027-01-02）：镜像换血（TUNA/SJTUG/CQUPT）+ 降低并发

- 2027-01 真机安装：`mirror.nju.edu.cn` 满屏
  `Timeout was reached (28) Operation too slow. Less than 1 bytes/sec`，
  USTC 在默认 25 并发下继续 429。实测常见国内 nix-channels 镜像后调整：
  NJU 移除；顺序 TUNA（`mirrors.tuna.tsinghua.edu.cn/nix-channels/store`）→
  SJTUG（`mirror.sjtu.edu.cn/nix-channels/store`）→ CQUPT
  （`mirrors.cqupt.edu.cn/nix-channels/store`）→ `cache.nixos.org` →
  lantian → noctalia → USTC 兜底；`http-connections = 4`（不并发打 USTC）。
- install.sh / modules/system.nix / preflight 网络探测（第二镜像改 TUNA）同步。

### 0.8.4（2027-01-02）：pre-wipe eval 并行预热 flake 输入 + 进度反馈

- 现象：`pre-wipe eval check` 在真机上要 1m45s 且进度条不动。日志显示时间
  几乎全花在串行 unpack flake.lock 的 10 个输入（github tarballs + nixpkgs
  channel tarball，每个 4–24s），实际求值只 ~15s。
- 实现：eval 步骤先读 `workdir/flake.lock`（`flake_input_refs`：github →
  `github:owner/repo/rev?narHash=…`，tarball → `url?narHash=…`，narHash
  百分号编码），用 4 线程跑 `nix flake prefetch` 预热同一 Git/tarball 缓存
  （实测 prefetch 后 eval 不再 unpack）；并行结果通过 mpsc 回到主线程，
  emit `progress`（id=eval, phase=fetch, total=输入数+1，最后一格留给 eval）
  和 Activity 行（kind=download，名字为输入名），日志记
  `flake input ready: … (n/10)`。失败仅警告，eval 会照常重下。
- `nix eval` 带 `--log-format internal-json -v`（仅 --progress 模式），
  `nixjson.rs` 新增 type 0 `unpacking '…' into the Git cache` → Activity
  copy 行（github → repo 名，tarball → 文件名）。
- 回归：`cargo test` 71（新增 `flake_input_refs_cover_github_and_tarball`、
  `eval_unpacking_becomes_copy_activity`）；loom-static 重建并提交。

### 0.8.5（2027-01-02）：修复安装后 /home/wzy 属主 + TTY 登录 shell 的 NH_FLAKE

- 现象：全新安装首启后 `nh os switch` 报 `creating directory
  "/home/wzy/.cache/nix/fetcher-locks": Permission denied`（并回退
  `/etc/nixos`）；TTY 里 `kitty` 在 `kitty/config.py:48`（`cache_dir()`
  创建 `~/.cache/kitty`）崩溃，桌面上同样打不开。根因是 `/home/wzy` 或
  `~/.cache` 内存在 root 属主：安装器 export 用 root `install -d
  /mnt/home/wzy` 建目录，之后只 `chown -R wzy /home/wzy/nixos-config`
  （既没修 home 本身，组也留在 root）。
- 修复：export 的 nixos-enter 改为
  `chown wzy:users /home/wzy && chown -R wzy:users /home/wzy/nixos-config`。
  `NH_FLAKE` 在 `home/wzy/files/zsh/.zshenv` 里兜底导出（`${NH_FLAKE:-$HOME/nixos-config#$HOST}`）：
  TTY 登录是 login shell，HM 生成的 .zshenv 仅非 login 才 source
  hm-session-vars.sh，`setopt no_global_rcs` 又跳过 /etc/zprofile，
  导致 `nh os switch` 找不到 flake；不能改用系统级
  `environment.sessionVariables.NH_FLAKE`——值里的 `#` 会被 pam_env 当注释，
  每次登录报 `Unterminated quoted string`（2027-01-02 实测）。
- 回归：cargo test 71；loom-static 重建并提交（loom 0.8.5）。

### 0.8.6（2027-01-02）：移除静态 profile.nix，profile 改为 mkIf 驱动

- 背景：`hosts/<name>/profile.nix` 由安装器按答案静态生成，再靠 assertions
  与 `settings.nix` 的 `installer.profile` 校验一致；mesh 也通过 settings.nix
  条件 `imports` 导入 `profiles/mesh.nix`，模板/真机重复维护 profile 文件。
- 实现：`installer` 新增 `virtualisation` 布尔选项；`mkHost` 无条件导入
  `profiles/{desktop,headless,mesh,virtualisation}.nix`，各 profile/功能模块
  （desktop、virtualisation、mesh-secrets、mihomo、easytier）内部用
  `lib.mkIf` 按 `installer.profile` / `installer.virtualisation` /
  `installer.mesh` 激活，删除对应 assertions 和 `profile.nix` 文件/生成逻辑。
  Loom 只复制模板的 `default.nix`/`hardware.nix`/`disk.nix`，`settings.nix`
  写入 `profile`/`virtualisation`/`mesh` 开关；二进制升到 0.8.6。
- 回归：`cargo test`（settings 内容断言 profile/virtualisation/mesh 与
  luksKeyFile 行为）、`ci-eval.sh` 去掉 profile.nix 生成并覆盖 9 种组合、
  `nix flake check --no-build`、wujie toplevel 构建、`loom-static` 重建。

### 0.8.7（2027-01-02）：默认 age key 路径与问卷交互打磨

- age key 输入框直接预填默认路径：`/tmp/usb/keys.txt`、
  `/tmp/usb/mesh-keys.txt`（Enter 直接接受，U 盘挂载在别处时再编辑）。
- 磁盘页 `r` 重新扫描候选磁盘（U 盘热插拔 / 首次 list-disks 失败可重试）；
  去掉 lsblk model/serial 尾部空格，无 serial 时不再渲染尾随 `·`。
- 修改 hostname 时，未手改过的 mesh IPv4 默认值会跟随新 hostname 重算；
  手填的地址保持不变。
- Summary 在矮终端（80x24）自动把 Environment 面板压成一行摘要，保住
  Review/校验错误/ERASE 确认框；底部键条缩短到 80 列内（去掉与确认框标题
  重复的 ERASE 提示）。
- 日志高亮识别 nix 小写 `error:`。
- 回归：`cargo fmt`、`cargo clippy`、`cargo test`、smoke-drive
  （success/dry-run/fail）；`loom-static` 重建并提交。

### 0.8.8（2027-01-02）：移除全盘加密（LUKS），降低维护成本

- 决定：个人机没有需要防窃取的重要资料，Secure Boot 也未开启，关闭全盘
  加密减少启动/安装/维护负担。
- 配置：`modules/installer.nix` 删除 `encrypt`/`luksKeyFile` 选项；
  `modules/disk-layout.nix` 根分区固定为普通 btrfs（PARTTYPE 8300，不再
  包 LUKS，也去掉 `allowDiscards`/cryptroot）；`hosts/wujie/settings.nix`
  移除 `encrypt = true`；`modules/packages.nix` 与 `flake.nix` 的 installer
  devShell 移除 `cryptsetup`。
- Loom：删掉 Encrypt / LuksPass 问卷屏与 Answers 的 encrypt/luks_pass；
  InstallConfig 与用法示例去掉 `encrypt`；安装编排去掉
  `INSTALLER_LUKS_PASSWORD`、`/run/nixos-installer/luks.key`、disko 前后
  的 keyfile 读写和 `cryptsetup close cryptroot`，preflight 不再检查
  cryptsetup；settings.nix 不再写 encrypt/luksKeyFile。旧 config/导出答案中
  多余的 `encrypt` 字段由 serde/解析器忽略，保持兼容。版本升到 0.8.8。
- 测试/文档：`ci-eval.sh` 改成 profile × mesh 4 组并断言根 content.type 为
  btrfs、`boot.initrd.luks.devices` 为空；`test-backend.sh` 更新字段顺序；
  smoke/vm-drive 脚本减少一屏与一次密码输入（LuksPass 删除）；README /
  install-real-hardware / system-design / user-environment 同步。当前已装
  `wujie` 仍是旧 LUKS2 盘，必须经 Loom 重装后才会变成无加密 btrfs 布局；
  改配置后不要直接 `nh os switch`（fstab/initrd 将不再映射 cryptroot）。
- 回归：`cargo fmt`、`cargo clippy --all-targets -- -D warnings`、`cargo test`
  （77）、smoke-drive 三模式、`test-backend.sh`、`ci-eval.sh`、
  `nix flake check --no-build`；`loom-static` 重建并提交。

### 0.8.9（2027-01-02）：export 的 home 属主修复改为硬失败

- 复查 `/home/wzy` root 属主问题：0.8.5 已把 chown 改成
  `chown wzy:users /home/wzy && chown -R wzy:users /home/wzy/nixos-config`，
  但当时直接用 `Command::new("nixos-enter").output()`，失败只 `warn`，
  安装仍会继续完成；若 chown 失败会再次留下 root 属主的 home/repo。
- 修复：改用 `self.run_cmd("nixos-enter", [...])?`，失败即中止安装并保留
  `/mnt` 现场；命令与目标路径不变。`modules/desktop.nix` 的
  `/home/wzy/.cache` tmpfs 挂载仍是 `uid=1000,gid=users`，不产生 root 属主
  父目录。版本升到 0.8.9，重建 `installer/bin/loom`。
- 回归：`cargo test`、clippy、`loom-static` 重建。
