# 真机安装步骤

> **警告**：以下操作会清空目标盘（本机为 2.05T Topmore Aquarius，当前是
> NixOS `wujie14`，`/home` 也在这块盘上）。Windows 在 1T YMTC PC300，不受影响。
> 设备编号在不同启动环境会互换（如安装后 Topmore 是 `nvme1n1`，live 中可能变回
> `nvme0n1`），**不要按 `nvme0n1`/`nvme1n1` 写死**，安装器用 by-id 选盘。
> 执行前先备份当前 NixOS 上的数据：`/home/wzy` 个人文件、git 推送 SSH 私钥
> （`~/.ssh/id_ed25519`）、`~/.mmx` 认证、keyring、`~/nixos-config` 未提交改动等
> （AI 密钥/mmx/gh 装完可按 §8/§9 重新录入/登录）。
>
> 重装本机时还要先备份 age 私钥（现在是 root-only，旧路径
> `~/.config/age/keys.txt` 已不再使用）：
>
> ```bash
> sudo install -m 600 /var/lib/age/keys.txt /path/to/backup/age-keys.txt
> age-keygen -y /path/to/backup/age-keys.txt  # 公钥应与 secrets/agenix-rules.nix 一致
> ```

## 选择安装路径

两条路径，装出的**主机不同**，按需求选：

| 路径 | 主机 | 硬件 | 适用 |
|---|---|---|---|
| **A 交互式安装器**（推荐） | `<hostname>`（TUI 输入值） | nixos-facter 自动探测 | 快速重装、新机器 |
| **B 手工安装**（备选） | `wujie14` | 手写机型调优 | 保留本机 AMD 调优 |

- 安装器生成的 host 也按 facter 报告做**机型自适应调优**：CPU 厂商→
  `amd_pstate=active`/microcode/kvm（facter 自动）+ 显式 kvm-amd/kvm-intel，
  自带 sof/alsa 固件，zram=min(RAM/2, 8 GiB)。`wujie14` 是手写同类调优。
- **分区标签不同**：disko（路径 A）用 `disk-main-ESP`/`disk-main-root`，
  wujie14（路径 B）用 `NIXOS-ESP`/`NIXOS-LUKS`。装完后**不能直接互换主机**：
  路径 A 用 `/etc/nixos#<hostname>`（目录 `hosts/<hostname>`），路径 B 用
  `#wujie14`。
- 调优已大致对齐；主要剩余差异是分区标签与 flake host 名。仍可按需走路径 B。

## 在 live ISO 里使用 U 盘上的 age key

mesh（mihomo/EasyTier）需要 `/var/lib/age/keys.txt`。私钥不在仓库里，安装时从
离线备份提供。Live ISO 不会自动挂载 U 盘，手动只读挂到 `/tmp/usb`（tmpfs）；
**不要挂到 `/mnt`**：`/mnt` 是安装目标，`install.sh` 也会拒绝已挂载的 `/mnt`。

1. 先确认 U 盘的数据分区和文件系统：

   ```bash
   lsblk -f
   ```

   Ventoy U 盘通常有一个 exfat 的 `Ventoy` 数据分区（另一个 `VTOYEFI` 不要用）；
   label 不唯一时用 `/dev/disk/by-id/usb-...-part1`。密钥文件按本例在根目录。

2. 只读挂载并确认文件：

   ```bash
   mkdir -p /tmp/usb
   mount -o ro /dev/disk/by-label/Ventoy /tmp/usb
   ls -l /tmp/usb/keys.txt
   ```

3. （可选）确认备份公钥与仓库接收者一致。先进入仓库（路径 A 的安装器会自动
   clone；手工路径 B 已经克隆/复制了 repo）：

   ```bash
   cd /path/to/nixos-config
   nix shell nixpkgs#age -c age-keygen -y /tmp/usb/keys.txt
   grep -o 'age1[0-9a-z]*' secrets/agenix-rules.nix | head -1
   ```

   两行输出应相同。安装器在 TUI 提交后也会自动做这项校验。

4. 两条安装路径的用法：

   - **路径 A（Loom）**：TUI 的 “age key 路径” 填 `/tmp/usb/keys.txt`。校验通过
     后安装器先缓存到 `/run`（0600），再复制到目标 `/var/lib/age/keys.txt`
     （0600 root）；之后可以拔掉 U 盘。
   - **路径 B（手工）**：在首次启动前执行（`nixos-install` 之后也可以）：

     ```bash
     install -d -m 700 -o root -g root /mnt/var/lib/age
     install -m 600 -o root -g root /tmp/usb/keys.txt /mnt/var/lib/age/keys.txt
     ```

不启用 mesh 时不需要 age key。使用完可以 `umount /tmp/usb`。不要把 `keys.txt`
复制进仓库或 Nix store。

## 路径 A：交互式安装器（curl + Loom）

**前提**：x86_64 + **UEFI** 启动 + 联网 + **Secure Boot 关闭** + 内存 ≥8 GiB
（低内存见下方）+ 目标盘 ≥20 GiB（桌面闭包解包约 10.4 GiB）。先备份目标盘数据与
age 私钥。只清空选中的目标盘，Windows 在另一块盘不受影响。

1. 官方 NixOS live ISO（minimal 即可）以 UEFI 启动，`nmtui` 联网。
2. 运行：

   ```bash
   curl -fsSL https://zhiying-326.github.io/nix | sudo bash
   ```

   默认即 Loom ratatui 前端（安装进度面板），唯一交互前端（gum 已移除）。
   高分屏（帧缓冲像素高 ≥1200，如 2560×1600）自动加载原生 16×32 控制台字体
   （圆弧平滑，非像素翻倍）；`LOOM_FONT_SCALE=1/2` 可强制指定。

   > **claude-code 下载需要代理（部分地区直连 403）**：`claude-code` 的源码包
   > 只能从 `downloads.claude.ai` 下载（无国内镜像），中国大陆直连会被 403
   > 拒绝。安装器 preflight 会在**擦盘前**探测该 CDN，被拒绝时直接报错退出，
   > 不会清盘。三种解决方式任选：
   >
   > **方式 1：显式 HTTP 代理（推荐）**。用局域网里已开代理的机器（如 Arch
   > 本机的 mihomo，需 `allow-lan: true` 且监听 `0.0.0.0`）：
   >
   > ```bash
   > curl -fsSL https://zhiying-326.github.io/nix | sudo HTTPS_PROXY=http://192.168.110.85:7890 bash
   > ```
   >
   > 安装器会自动把代理注入 live 环境的 nix-daemon 并重启它（固定输出下载
   > 发生在 daemon 里，客户端环境变量传不进去）。`INSTALLER_PROXY` 是等价别名。
   >
   > **方式 2：旁路由透明代理**。改网关即可、无需环境变量，但注意几个坑：
   > - **ping 通 ≠ TCP 被代理**：ICMP 和 TCP 443 走不同路径，ping 通 Google
   >   不能证明 HTTPS 代理生效。
   > - **规则漏配**：旁路由的分流规则若没把 `downloads.claude.ai`（或
   >   anthropic/claude 类别）划进代理，会走 DIRECT 然后 403。Google 能通
   >   不代表这个域名也通。
   > - **IPv6 绕过**：旁路由通常只接管 IPv4；live ISO 若从主路由拿到 IPv6，
   >   curl 会优先走 IPv6 直连。可临时禁用：
   >   `sysctl -w net.ipv6.conf.all.disable_ipv6=1`。
   >
   > 在 live ISO 里用这条命令看实际结果（安装器的报错也会带 remote_ip）：
   >
   > ```bash
   > curl -sS -o /dev/null -w 'code=%{http_code} ip=%{remote_ip}\n' --max-time 10 \
   >   -I https://downloads.claude.ai/claude-code-releases/stable
   > ```
   >
   > `code=200` 才算通；403 说明出口仍被区域封锁（查规则/出口节点）；
   > `ip=198.18.x.x` 是 fake-ip（正常，需旁路由接管 TCP）；超时/解析失败
   > 查 DNS 与 IPv6。
   >
   > **方式 3：U 盘离线缓存（不依赖 live 环境的网络）**。在能下载的机器
   > （如 Arch 本机）上把 claude-code 闭包拷进 U 盘的二进制缓存：
   >
   > ```bash
   > cd ~/nixos-config   # 用仓库锁定的 nixpkgs，版本才与安装时一致
   > nix copy --to file:///path/to/usb/nix-cache \
   >   .#nixosConfigurations.wujie14.pkgs.claude-code
   > ```
   >
   > live ISO 里挂载 U 盘后（见上一节，`/tmp/usb`）：
   >
   > ```bash
   > curl -fsSL https://zhiying-326.github.io/nix | \
   >   sudo INSTALLER_EXTRA_SUBSTITUTERS=file:///tmp/usb/nix-cache \
   >        INSTALLER_SKIP_CLAUDE_CHECK=1 bash
   > ```
   >
   > 固定输出 derivation 按哈希匹配，nix 会直接从 U 盘缓存取 claude.zst，
   > 不再访问 CDN。`INSTALLER_SKIP_CLAUDE_CHECK=1` 跳过擦盘前的 CDN 探测
   > （配置里已去掉 claude-code 时也可用它）。

3. TUI 依次选择：目标盘（选 2.05T Topmore，by-id；会显示现有分区）→ LUKS（默认开）
   → 是否 mesh → hostname → age key 路径 / EasyTier IP（mesh）→ LUKS/wzy/root 密码
   → 汇总 → 输入 `ERASE` 确认清盘。
   **hostname 同时也是 flake host 名**；安装器生成 `hosts/<hostname>/` 并安装
   `#<hostname>`。不要拿它去切 repo 里旧的 manual `#wujie14`（磁盘布局不同）。
4. 后端自动：facter 报告 → **清盘前 eval** → disko 分区/LUKS/btrfs → 复制配置到
   `/mnt/etc/nixos` →（mesh）复制 age key → `nixos-install` → `chpasswd` → umount。
5. 重启，UEFI 启动菜单选 `Linux Boot Manager`/`NixOS`，输 LUKS 密码，登录 `wzy`。

> **重装本机（hostname 仍填 `wujie14`）**：安装器会用生成版（facter 模板 + disko）
> **替换** `/etc/nixos` 与 `~/nixos-config` 里手写的 `hosts/wujie14`：分区标签从
> `NIXOS-ESP/NIXOS-LUKS` 变为 `disk-main-ESP/disk-main-root`，手写调优仍在 git
> 历史里。首启后 `cd ~/nixos-config && git diff` 审查再 commit/push。若曾 enroll
> TPM2 自动解锁，重装后需重新 enroll（§6，LUKS 容器是新的）。EasyTier IP 保持
> `10.126.126.1/24`（约定 wujie14=.1）。mesh=true 尚未做过安装器真机端到端，
> 建议先跑一遍 dry-run（不动磁盘）：Loom 汇总屏按 `d` 切换 Dry run 再 Enter。

**mesh 需要 age 私钥**：私钥不在仓库里，安装时从离线备份提供。U 盘的挂载方式
见上一节「在 live ISO 里使用 U 盘上的 age key」；在 TUI 的 “age key 路径” 填
该文件路径（例如 `/tmp/usb/keys.txt`）。安装器会校验公钥匹配
`secrets/agenix-rules.nix` 且能解密现有 secrets，通过后先缓存到 `/run`
（0600）再复制到目标 `/var/lib/age/keys.txt`（0600 root）；即使源 U 盘中途
拔掉也不会影响安装。不装 mesh 则不需要。mesh + 不启用 LUKS 会警告（key 将
明文落盘）。

**低内存（≲8 GiB）会 OOM**：minimal ISO 的可写 store 是 ~50%RAM 的 tmpfs 且无 swap。
安装器 preflight 会检测并警告；运行前先手动缓解（或加内存）：

```bash
modprobe zram
zramctl /dev/zram0 --algorithm zstd --size 8G
mkswap /dev/zram0 && swapon /dev/zram0
mount -o remount,size=10G /nix/.rw-store
```

装的是 `<hostname>` 主机，配置在目标盘 `/etc/nixos/hosts/<hostname>`；生成目录里
的 `default.nix`/`hardware.nix`/`disk.nix` 来自 `hosts/template` 模板，`settings.nix`
和 `hardware-report.json` 是现场生成。`NH_FLAKE` 已覆盖为
`/etc/nixos#<hostname>`，日后升级：

```bash
nh os switch
# 等价于（未用 nh 时）：
sudo nixos-rebuild switch --flake /etc/nixos#<hostname>
```

安装完成后安装器还会把 repo 复制到 `/home/wzy/nixos-config`，并用生成的
`hosts/<hostname>` 覆盖同名目录；首启后 `git diff` 检查并 commit/push。安装器
不会自动 commit/push；设置 `INSTALLER_EXPORT_HOME=0` 可关闭这一步。

设计与实现细节见 [installer-design.md](installer-design.md)。

## 路径 B：手工安装（wujie14，保留机型调优）

以下为原手工步骤，装 `wujie14` 主机。若用路径 A 可跳过本节。

## 0. 确认磁盘

从 NixOS 安装 U 盘启动后：

```bash
lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,PARTLABEL,MOUNTPOINTS
ls -l /dev/disk/by-id | grep -iE 'topmore|ymtc'
```

确认：

- 2.05T Topmore Aquarius（SERIAL `DTMCJLGW10AN1227`）是原来的 Arch 盘 → 将被清空
- 1T YMTC PC300-1TB-B（SERIAL `YMA21T0KA234420789`）是 Windows 盘 → 保留
- Windows ESP 在 1T YMTC 上（200 MiB vfat）；本次不同启动环境里可能是
  `nvme0n1p1` 或 `nvme1n1p1`，配置不使用它，不要写死

设置稳定的目标盘路径（by-id，live/安装后都不会变）：

```bash
DISK=/dev/disk/by-id/nvme-Topmore_Aquarius_DTMCJLGW10AN1227
readlink -f "$DISK"
lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,PARTLABEL "$(readlink -f "$DISK")"
```

## 1. 分区目标盘

```bash
DISK=/dev/disk/by-id/nvme-Topmore_Aquarius_DTMCJLGW10AN1227
# 确认 readlink -f "$DISK" 指向 2.05T Topmore 后再执行
sgdisk --zap-all "$DISK"

sgdisk \
  --new=1:0:+1G   --typecode=1:EF00 --change-name=1:NIXOS-ESP \
  --new=2:0:0     --typecode=2:8309 --change-name=2:NIXOS-LUKS \
  "$DISK"
```

- p1：1 GiB EFI 系统分区
- p2：剩余空间，LUKS 容器

## 2. 创建 LUKS 与 btrfs 子卷

```bash
cryptsetup luksFormat --type luks2 --label cryptroot /dev/disk/by-partlabel/NIXOS-LUKS
cryptsetup open /dev/disk/by-partlabel/NIXOS-LUKS cryptroot

mkfs.fat -F 32 -n NIXOS-ESP /dev/disk/by-partlabel/NIXOS-ESP
mkfs.btrfs -L nixos /dev/mapper/cryptroot

# 先挂临时目录创建子卷
mount /dev/mapper/cryptroot /mnt
btrfs subvolume create /mnt/@root /mnt/@nix /mnt/@home /mnt/@log
umount /mnt
```

## 3. 挂载目标系统

```bash
OPTS="compress=zstd:3,noatime"

mount -o "subvol=@root,$OPTS" /dev/mapper/cryptroot /mnt
mkdir -p /mnt/{nix,home,var/log,boot}

mount -o "subvol=@nix,$OPTS"  /dev/mapper/cryptroot /mnt/nix
mount -o "subvol=@home,$OPTS" /dev/mapper/cryptroot /mnt/home
mount -o "subvol=@log,$OPTS"  /dev/mapper/cryptroot /mnt/var/log

mount /dev/disk/by-partlabel/NIXOS-ESP /mnt/boot
```

确认挂载：

```bash
findmnt -R /mnt
```

## 4. 放置配置并安装

把本仓库复制到安装环境（U 盘、scp、或临时 `git clone`），然后：

```bash
mkdir -p /mnt/etc/nixos
cp -r /path/to/nixos-config/. /mnt/etc/nixos/

# nixos-install 会在目标盘的 /mnt/nix/store 中构建；国内网络建议带镜像参数。
# 配置里不再保存密码哈希；--no-root-passwd 跳过安装器的 root 密码交互，
# wzy/root 的密码统一在安装完成后用 nixos-enter 设置（见下）。
nixos-install --flake /mnt/etc/nixos#wujie14 --no-root-passwd \
  --option substituters "https://mirrors.ustc.edu.cn/nix-channels/store https://mirrors.nju.edu.cn/nix-channels/store https://cache.nixos.org"
```

安装完成后、重启前，必须设置 wzy/root 的登录密码（配置里没有密码，不设置
的话图形登录、sudo 和 keyring 解锁都不可用）：

```bash
nixos-enter --root /mnt -c 'passwd wzy; passwd root'
```

SSH 只允许 `wzy` 密钥登录（公钥在 `modules/ssh-keys.nix`，wujie14 与生成的
host 共用）；root 禁止 SSH 登录（`PermitRootLogin = "no"`），日常运维用
`wzy` + sudo。密码只用于本地图形登录、sudo 和 keyring 解锁。
LUKS 密码是安装时单独指定的。

系统密钥（mihomo 配置、EasyTier 网络密钥）由 agenix 加密，新机器必须在
首次启动前恢复 age 私钥，否则 activation 无法解密 `/run/agenix/*`（U 盘挂载
见前文「在 live ISO 里使用 U 盘上的 age key」，下面以 `/tmp/usb/keys.txt` 为例）：

```bash
install -d -m 700 -o root -g root /mnt/var/lib/age
install -m 600 -o root -g root /tmp/usb/keys.txt /mnt/var/lib/age/keys.txt
```

`/var/lib/age` 在根子卷上，initrd 阶段 activation 可以直接读取，不需要把
`/home` 设为 `neededForBoot`。

这个私钥请离线备份；丢失后需要重新生成并重新加密 secrets/ 下的文件。
其他新机器/测试环境同样需要把该文件复制到 `/var/lib/age/keys.txt`。

## 5. 重启与首次启动

> 路径 A 的安装器已自动 umount 并提示重启；以下首次启动说明两路径通用，
> 但 rebuild 的 flake attr 不同（路径 A 用 `#<hostname>`，路径 B 用 `#wujie14`）。

```bash
umount -R /mnt
cryptsetup close cryptroot
reboot
```

UEFI 启动顺序中应该出现 `NixOS`。Windows 位于另一块硬盘的独立 ESP 上，
systemd-boot 不会自动探测，默认按 **F7** 使用固件启动菜单选择
`Windows Boot Manager`。如果希望 systemd-boot 菜单直接显示 Windows，
按 `hosts/wujie14/disk.nix` 里的注释启用 EDK2 UEFI Shell 并填入
`efiDeviceHandle`。

首次启动会要求：

1. 输入 LUKS 密码
2. 在 Dux Greeter（运行在 niri 中）登录：`wzy` + 上一步设置的密码

路径 A 已自动把 repo 复制到 `~/nixos-config`（含生成的 `hosts/<hostname>`），
首启后审查并提交：

```bash
cd ~/nixos-config
git diff    # 确认生成的 host（settings.nix / hardware-report.json 等）
git add -A && git commit -m "hosts: regenerate <hostname> via installer" && git push
```

路径 B 才需要自己取仓库：`git clone <仓库地址> ~/nixos-config`。
日常升级用 `nh os switch`（等价 `sudo nixos-rebuild switch --flake /etc/nixos#<attr>`，
路径 A attr 为 `<hostname>`，路径 B 为 `wujie14`；转入 repo 工作流后见第 9 节第 7 项）。

## 6.（可选）TPM2 自动解锁

确认系统稳定后再做。先注册密钥：

```bash
sudo systemd-cryptenroll \
  --tpm2-device=auto \
  --tpm2-pcrs=0+7 \
  /dev/disk/by-partlabel/NIXOS-LUKS   # 路径 A（安装器生成）为 disk-main-root
```

然后在 `hosts/wujie14/disk.nix` 的 LUKS 配置里加：

```nix
boot.initrd.luks.devices."cryptroot".crypttabExtraOpts = [ "tpm2-device=auto" ];
```

再 `sudo nixos-rebuild switch --flake .#wujie14`。

> PCR 7 与 Secure Boot 状态绑定；以后开启/关闭 Secure Boot 会导致 TPM 解锁失效，
> 仍可用密码解锁，然后重新 enroll。

## 7.（可选）btrfs 快照

当前 root 子卷已经独立（`@root`），但未配置自动快照。需要时可以加
`snapper` 或 `btrbk`，并把快照放在 `/.snapshots` 或独立子卷。NixOS 自身的
generation 回滚（systemd-boot 菜单里选择旧 generation）已经可用。

## 8. 安装后必做的手工步骤

以下运行时状态不进 Nix store，新机器需一次性完成：

1. **EasyTier 入网密钥**：已由 agenix 管理
   （`secrets/easytier-network.env.age`）。恢复 age key（见第 4 节）后随
   activation 自动解密，无需手工创建 `/var/lib/easytier/network.env`。
   需要修改网络名/密码时：

   ```bash
   cd secrets
   sudo "$(command -v agenix)" -e easytier-network.env.age -i /var/lib/age/keys.txt
   ```

2. **AI 密钥录入 keyring**（桌面终端，交互式输入；keyring 只在图形登录时
   自动解锁，纯 SSH 场景见 README 的 Claude Code 一节）：

   ```bash
   secret-tool store --label='DeepSeek' provider deepseek
   secret-tool store --label='MiniMax'  provider minimax
   secret-tool store --label='Qwen'     provider qwen
   secret-tool store --label='MiMo'     provider mimo
   ```

3. mihomo geodata（`geoip.dat`、`geosite.dat`、`country.mmdb`、
   `GeoLite2-ASN.mmdb`）已配置为首次启动自动从 jsDelivr 的
   `meta-rules-dat@release` 镜像拉取（`geox-url`），不再直连 GitHub；
   无需手动拷 dat。jsDelivr 不可达时仍可手动放 dat 到 `/var/lib/private/mihomo/`。
   手动放的文件需要 `chmod 666`：服务以 DynamicUser 运行，root 属主的只读文件
   会让 `geo-auto-update` 报 `permission denied`。

4. **DMS 插件**（可选，需要 DMS 已启动）：手动安装所需插件，例如：

   ```bash
   dms plugins install dankNotepadModule
   ```

   当前使用 `dankNotepadModule`（Notepad 的 chroma 语法高亮）；安装后按需
   在 DMS 的 Notepad/插件设置里启用。

## 9. 开发工具链与 mmx-cli（安装后）

`fnm` / `rustup` / `uv` / `deno` 等**二进制已由 home-manager 装好**（见
`home/wzy/packages.nix`），且国内镜像已在 `home/wzy/files/zsh/.zshenv` 配好
（Node 走 npmmirror、Rust 走 rsproxy）。新机器只需装具体工具链/版本：

1. **Node.js（fnm）**——mmx-cli 等需要 Node ≥18：

   ```bash
   fnm install --lts          # 走 FNM_NODE_DIST_MIRROR（npmmirror）
   fnm default lts-latest     # 设默认版本
   node --version && npx --version
   ```

   zsh 已 `eval "$(fnm env --use-on-cd ...)"`，进带 `.node-version`/`.nvmrc`
   的目录会自动切版本。

2. **Rust（rustup）**：

   ```bash
   rustup default stable      # 走 RUSTUP_DIST_SERVER（rsproxy.cn）
   rustc --version && cargo --version
   ```

   `gcc` / `pkg-config` 已在系统里，编译 `*-sys` crate 可用。

3. **mmx-cli（MiniMax CLI）**——pi 的 `web_search` 扩展底层调它，认证存 `~/.mmx`。
   参考官方文档 <https://platform.minimax.cn/docs/m-plan/minimax-cli>（手动安装）：

   ```bash
   npm install -g mmx-cli                 # 需先装好 Node（上一步）
   mmx auth login --api-key sk-xxxxx      # 订阅 Key：platform.minimax.cn/console/plan
   mmx quota                              # 能看到 M Plan 用量即成功
   # 可选：让 AI Agent 了解 mmx 用法
   npx skills add MiniMax-AI/cli -y -g
   ```

   > 订阅 Key 是 secret：只在本机终端输入，不要发给 Agent/写进仓库/日志。
   > 调用返回 401 时见官方文档的 troubleshooting。

4. **AI 密钥入 keyring**：见第 8 节第 2 项（`secret-tool store ...`）。
   keyring 只在图形登录时自动解锁；纯 SSH 场景见 README 的 Claude Code 一节。

5. **gh（GitHub CLI）与 git SSH 密钥**：`gh` 已装。git 只把
   `https://github.com/zhiying-326/` 的 **push** 改走 SSH（fetch/clone 仍走
   HTTPS，nvim 插件等第三方公开仓库不受影响），所以需要一把
   **git 推送用的 SSH 私钥**（与安装器复制的 age key 是两回事）：

   ```bash
   gh auth login        # GitHub.com → SSH → 浏览器登录；可让 gh 生成/上传 SSH key
   gh auth status
   ```

   新机器要么从备份恢复 `~/.ssh/id_ed25519`（及对应公钥已在 GitHub 账户），
   要么让 `gh auth login` 生成新 key 并上传。注意 `modules/ssh-keys.nix` 里的
   公钥是“SSH 登录本机”用的 authorized_keys，与 git 推送 key 不同。

6. **VSCode**：`vscode` 已装（含 nixd 供 nix-ide 扩展）。启动后开
   **Settings Sync**（左下账户图标 → 打开设置同步 → 用 GitHub 登录），
   拉取设置/扩展/键位；nix-ide 扩展直接用系统 nixd，无需额外装。

7. **转入 repo 工作流（可选，建议放在最后）**：安装器默认把 `NH_FLAKE`
   钉在 `/etc/nixos#<hostname>`，日常改配置要先 rsync 同步过去。等上面的
   gh/SSH 推送密钥配好、生成的 host 已 commit/push（见首启一节）后，
   可照 `hosts/wujie14/default.nix` 把本机 `hosts/<hostname>/default.nix`
   里的 `NH_FLAKE` 改为指向仓库：

   ```nix
   home-manager.users.wzy.home.sessionVariables.NH_FLAKE =
     lib.mkForce "${config.users.users.wzy.home}/nixos-config#${config.networking.hostName}";
   ```

   这一次仍按旧流程生效：`sudo rsync -a --delete --exclude='.git'
   --exclude='.direnv' --exclude='result*' ~/nixos-config/ /etc/nixos/`
   后 `nh os switch`，再开新终端。此后直接改仓库 → `nh os switch` →
   commit/push，不再 rsync；新文件须先 `git add` 才被 git flake 看见，
   `/etc/nixos` 留作已知良好备份。安装器模板（`hosts/template`）不改，
   新装机仍默认 `/etc/nixos`。

## 清盘范围与双系统

安装器只清空选中的目标整盘（当前是 2.05T Topmore 上的 NixOS `wujie14`）；
1T YMTC 上的 Windows 不受影响。想在同盘与其他系统双启动，需缩小分区/复用
ESP 并相应调整 `disk.nix`——安装器只支持整盘安装。
