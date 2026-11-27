# 真机安装步骤

> **警告**：以下操作会清空 NixOS 目标盘（本机为 2.05T Topmore Aquarius，当前 Arch）。
> Windows 在 1T YMTC PC300。设备编号在不同启动环境会互换（本次 live 中
> Topmore 是 `nvme0n1`，安装后重启变成 `nvme1n1`），**不要按 `nvme0n1`/`nvme1n1`
> 写死**。执行前先备份 Arch 上的数据。
>
> 重装本机时还要先备份 age 私钥（现在是 root-only，旧路径
> `~/.config/age/keys.txt` 已不再使用）：
>
> ```bash
> sudo install -m 600 /var/lib/age/keys.txt /path/to/backup/age-keys.txt
> ```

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

SSH 默认只允许密钥登录（`wzy` 和 root 的 `authorizedKeys` 在
`hosts/wujie14/default.nix`）；密码只用于本地图形登录、sudo 和 keyring 解锁。
LUKS 密码是安装时单独指定的。

系统密钥（mihomo 配置、EasyTier 网络密钥）由 agenix 加密，新机器必须在
首次启动前恢复 age 私钥，否则 activation 无法解密 `/run/agenix/*`：

```bash
install -d -m 700 -o root -g root /mnt/var/lib/age
install -m 600 -o root -g root /path/to/age-keys.txt /mnt/var/lib/age/keys.txt
```

`/var/lib/age` 在根子卷上，initrd 阶段 activation 可以直接读取，不需要把
`/home` 设为 `neededForBoot`。

这个私钥请离线备份；丢失后需要重新生成并重新加密 secrets/ 下的文件。
VM 同样需要把该文件复制到 `/var/lib/age/keys.txt`。

## 5. 重启与首次启动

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

进入 niri 后，把配置仓库放到用户目录，后续用：

```bash
git clone <仓库地址> ~/nixos-config
cd ~/nixos-config
sudo nixos-rebuild switch --flake .#wujie14
```

## 6.（可选）TPM2 自动解锁

确认系统稳定后再做。先注册密钥：

```bash
sudo systemd-cryptenroll \
  --tpm2-device=auto \
  --tpm2-pcrs=0+7 \
  /dev/disk/by-partlabel/NIXOS-LUKS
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

3. mihomo geodata 现已配置为首次启动自动从 jsDelivr 拉取（`geox-url`），
   无需手动拷 dat；jsDelivr 不可达时仍可手动放 dat 到 `/var/lib/private/mihomo/`。
   手动放的文件需要 `chmod 666`：服务以 DynamicUser 运行，root 属主的只读文件
   会让 `geo-auto-update` 报 `permission denied`。

4. **DMS 插件**（可选，需要 DMS 已启动）：手动安装所需插件，例如：

   ```bash
   dms plugins install dankNotepadModule
   ```

   当前使用 `dankNotepadModule`（Notepad 的 chroma 语法高亮）；安装后按需
   在 DMS 的 Notepad/插件设置里启用。

## 回滚到 Arch？

本方案会清空 Arch。若想保留 Arch，需改成双系统方案（缩小原 Arch 分区—
本次为 2.05T Topmore 的 p2，设备名可能变化、新增分区、复用 ESP），配置中的
`disk.nix` 设备路径也要相应调整。
