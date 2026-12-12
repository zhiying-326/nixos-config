# 真机安装步骤

> **警告**：以下操作会清空目标盘（本机为 2.05T Topmore Aquarius，当前是
> NixOS `wujie14`，`/home` 也在这块盘上）。Windows 在 1T YMTC PC300，不受影响。
> 设备编号在不同启动环境会互换（如安装后 Topmore 是 `nvme1n1`，live 中可能变回
> `nvme0n1`），**不要按 `nvme0n1`/`nvme1n1` 写死**，安装器用 by-id 选盘。
> 执行前先备份当前 NixOS 上的数据：`/home/wzy` 个人文件、git 推送 SSH 私钥
> （`~/.ssh/id_ed25519`）、`~/.mmx` 认证、keyring、`~/nixos-config` 未提交改动等
> （AI 密钥/mmx/gh 装完可按 §4/§5 重新录入/登录）。
>
> 重装本机时还要先备份两把 age 私钥（现在都是 root-only，旧路径
> `~/.config/age/keys.txt` 已不再使用）：
>
> ```bash
> sudo install -m 600 /var/lib/age/keys.txt /path/to/backup/age-keys.txt
> sudo install -m 600 /var/lib/age/mesh-keys.txt /path/to/backup/mesh-keys.txt
> age-keygen -y /path/to/backup/age-keys.txt   # 应匹配 agenix-rules.nix 的 base key
> age-keygen -y /path/to/backup/mesh-keys.txt # 应匹配 agenix-rules.nix 的 mesh key
> ```

## 安装路径：只有 Loom 安装器

唯一安装路径是交互式安装器 **Loom**（curl 入口，见下文「安装步骤」）。
生成的 host（flake attr = hostname）按 facter 报告做**机型自适应调优**：
CPU 厂商→ `amd_pstate=active`/microcode/kvm（facter 自动）+ 显式
kvm-amd/kvm-intel，自带 sof/alsa 固件，zram=min(RAM/2, 8 GiB)。

旧的「手工安装」路径（sgdisk/cryptsetup 手工分区，`NIXOS-ESP`/`NIXOS-LUKS`
标签）已于 2026-12 移除：`wujie14` 在 2026-12-05 由安装器重装，
`hosts/wujie14/` 现在就是安装器生成的 disko 布局
（`disk-main-ESP`/`disk-main-root`），与模板一致。需要旧手工步骤时查 git 历史。

## 在 live ISO 里使用 U 盘上的 age key

所有主机都需要 **base age key**（`/var/lib/age/keys.txt`，解密 GitHub token）；
mesh 主机（mihomo/EasyTier）额外需要 **mesh age key**
（`/var/lib/age/mesh-keys.txt`）。两把私钥都不在仓库里，安装时从离线备份
提供。Live ISO 不会自动挂载 U 盘，手动只读挂到 `/tmp/usb`（tmpfs）；
**不要挂到 `/mnt`**：`/mnt` 是安装目标，`install.sh` 也会拒绝已挂载的 `/mnt`。

1. 先确认 U 盘的数据分区和文件系统：

   ```bash
   lsblk -f
   ```

   Ventoy U 盘通常有一个 exfat 的 `Ventoy` 数据分区（另一个 `VTOYEFI` 不要用）；
   label 不唯一时用 `/dev/disk/by-id/usb-...-part1`。密钥文件按本例在根目录。

2. 只读挂载并确认文件（mesh 安装还需要 `mesh-keys.txt`）：

   ```bash
   mkdir -p /tmp/usb
   mount -o ro /dev/disk/by-label/Ventoy /tmp/usb
   ls -l /tmp/usb/keys.txt /tmp/usb/mesh-keys.txt
   ```

3. （可选）确认备份公钥与仓库接收者一致。先进入仓库（安装器会自动 clone）：

   ```bash
   cd /path/to/nixos-config
   nix shell nixpkgs#age -c age-keygen -y /tmp/usb/keys.txt
   nix shell nixpkgs#age -c age-keygen -y /tmp/usb/mesh-keys.txt
   grep -o 'age1[0-9a-z]*' secrets/agenix-rules.nix
   ```

   前两行输出应出现在第三行列出的接收者中。安装器在 TUI 提交后也会自动做
   这项校验。

4. 在 Loom TUI 的 “base age key” 填 `/tmp/usb/keys.txt`；若启用 mesh，
   在 “mesh age key” 填 `/tmp/usb/mesh-keys.txt`。校验通过后安装器先缓存到
   `/run`（0600），再复制到目标 `/var/lib/age/keys.txt` 和
   `/var/lib/age/mesh-keys.txt`（0600 root）；之后可以拔掉 U 盘。

base key 所有主机都需要（GitHub token）；不启用 mesh 时只是不需要 mesh key。
使用完可以 `umount /tmp/usb`。不要把私钥复制进仓库或 Nix store。两把私钥
务必离线备份：丢失后需要重新生成并重新加密对应 secrets。

> 失败日志救援（0.6.6+）：安装失败时安装器会自动把 `/tmp/nixos-installer.log`
> 拷到 U 盘挂载目录（优先 `/tmp/usb`，其余 USB 挂载自动探测；只读挂载临时
> remount rw，拷完 sync 并恢复只读），文件名 `loom-install-<hostname>-<时间戳>.log`。
> live 环境的 /tmp 重启即失，插着 U 盘失败后日志能带走排查；无 U 盘则跳过。
> 想让失败现场可救援，安装期间别急着拔 U 盘/umount。

## 安装步骤（curl + Loom）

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

   > **claude-code 需要不被 Anthropic 封锁的代理出口**：nixpkgs 原版包从
   > `downloads.claude.ai` 下载（无国内镜像；版本/哈希随 nixpkgs 自动更新，
   > 零维护）。中国大陆直连 403；**HK 出口节点也被 Anthropic 封锁**（JP/US/SG
   > 实测 200）。安装器会在**擦盘前**探测该 CDN，失败直接报错退出，不会清盘。
   >
   > 本环境的旁路由（OpenWrt/OpenClash）已配好 Hysteria2 分组与钉节点逻辑，
   > 全部在 `/etc/openclash/custom/openclash_custom_overwrite.sh` 钩子里动态生成
   > （每次配置生成/订阅更新后执行，按协议类型收集，节点改名不失效）：
   >
   > - `⚡ Hysteria2`：全部 hy2 节点，url-test 自动选最快，已加入主选择组
   > - `🇺🇸 Hysteria2`：仅 US 的 hy2（无则回退全部 US 节点），
   >   `DOMAIN-SUFFIX,claude.ai` / `anthropic.com` 规则钉在这个组上
   >
   > 注意：claude 规则必须在钩子里注入，不能写在 openclash_custom_rules.list——
   > OpenClash 先校验注入自定义规则、后跑钩子，引用尚不存在的组会被丢弃。
   > 默认自动选择组会选延迟最低的 HK 节点（被 Anthropic 封锁），所以必须钉住。
   >
   > 备选：显式代理 `sudo HTTPS_PROXY=http://<局域网主机>:7890 bash`（自动
   > 注入 nix-daemon；旁路由混合端口通常要认证，建议用开了 allow-lan 的
   > 机器）；U 盘离线缓存 `INSTALLER_EXTRA_SUBSTITUTERS=file:///tmp/usb/nix-cache`
   > （先在能下载的机器上 `nix copy --to file://... .#nixosConfigurations.wujie14.pkgs.claude-code`）。
   > 配置里去掉 claude-code 时可 `INSTALLER_SKIP_CLAUDE_CHECK=1` 跳过探测。
   >
   > **headless profile 不安装 AI 工具**（claude/pi/herdr，也不启用
   > gnome-keyring），安装器会自动跳过 claude CDN 探测，不需要
   > `INSTALLER_SKIP_CLAUDE_CHECK`。

3. TUI 依次选择：目标盘（选 2.05T Topmore，by-id；会显示现有分区）→ LUKS（默认开）
   → 是否桌面（desktop 默认；headless 不装图形会话和 AI 工具，也不启用
   gnome-keyring）→ 是否虚拟化（libvirt + virt-manager，默认关）→ 是否 mesh
   → hostname → base age key →（mesh）mesh age key / EasyTier IP →
   LUKS/wzy/root 密码 → 汇总 → 输入 `ERASE` 确认清盘。
   **hostname 同时也是 flake host 名**；安装器生成 `hosts/<hostname>/` 并安装
   `#<hostname>`。重装本机时 hostname 仍填 `wujie14`，与 repo 已提交的 host 同名。
4. 后端自动：facter 报告 → **清盘前 eval** → disko 分区/LUKS/btrfs → 复制配置到
   `/mnt/etc/nixos` → 复制 age key(s) → `nixos-install` → `chpasswd` → umount。
5. 重启，UEFI 启动菜单选 `Linux Boot Manager`/`NixOS`，输 LUKS 密码，登录 `wzy`。

> **重装本机（hostname 仍填 `wujie14`）**：安装器会用 `hosts/0_template` 覆盖
> `hosts/wujie14/` 的 `default.nix`/`hardware.nix`/`disk.nix`（含注释），并重新
> 生成 `settings.nix`/`hardware-report.json`——这是文档化的正常流程，磁盘布局
> 不变（同为 disko 的 `disk-main-ESP`/`disk-main-root`）。首启后
> `cd ~/nixos-config && git diff` 审查：按 §5 第 7 项恢复 `NH_FLAKE` 指向
> `~/nixos-config` 的覆盖与真机注释（对照 git HEAD 版本），再 commit/push。
> 若曾 enroll TPM2 自动解锁，重装后需重新 enroll（§2，LUKS 容器是新的）。
> EasyTier IP 保持 `10.126.126.1/24`（约定 wujie14=.1）。mesh=true 已在
> 2026-12 重装中真机端到端验证；求稳可先跑 dry-run（不动磁盘）：Loom 汇总屏
> 按 `d` 切换 Dry run 再 Enter。

**age 私钥**：base key 所有主机都需要（GitHub token）；mesh 额外需要 mesh key。
私钥不在仓库里，安装时从离线备份提供。U 盘的挂载方式见上一节「在 live ISO 里
使用 U 盘上的 age key」；在 TUI 的 “base age key” / “mesh age key” 填对应路径
（例如 `/tmp/usb/keys.txt`、`/tmp/usb/mesh-keys.txt`）。安装器会校验每把 key
能解密自己的 secrets，通过后先缓存到 `/run`（0600）再复制到目标
`/var/lib/age/{keys,mesh-keys}.txt`（0600 root）；即使源 U 盘中途拔掉也不会
影响安装。mesh + 不启用 LUKS 会警告（key 将明文落盘）。

**低内存（≲8 GiB）会 OOM**：minimal ISO 的可写 store 是 ~50%RAM 的 tmpfs 且无 swap。
自 0.6.6 起安装器在真实安装时**自动缓解**：检测到 RAM < 8 GiB 就建 8G zstd zram
swap（已有 swap 则跳过）并把 `/nix/.rw-store` remount 到 10G，失败仅警告不阻断；
dry-run 不做（只提示）。自动缓解失败或想手动控制时，等价命令：

```bash
modprobe zram
zramctl /dev/zram0 --algorithm zstd --size 8G
mkswap /dev/zram0 && swapon /dev/zram0
mount -o remount,size=10G /nix/.rw-store
```

装的是 `<hostname>` 主机，配置在目标盘 `/etc/nixos/hosts/<hostname>`；生成目录里
的 `default.nix`/`hardware.nix`/`disk.nix` 来自 `hosts/0_template` 模板，`settings.nix`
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

## 1. 重启与首次启动

> 安装器已自动 umount 并提示重启；以下首次启动说明适用于所有安装器生成的 host。

```bash
umount -R /mnt
cryptsetup close cryptroot
reboot
```

UEFI 启动顺序中应该出现 `Linux Boot Manager`（NixOS）。Windows 位于另一块
硬盘的独立 ESP 上，systemd-boot 不会自动探测，默认按 **F7** 使用固件启动菜单
选择 `Windows Boot Manager`。如果希望 systemd-boot 菜单直接显示 Windows，
可启用 `boot.loader.systemd-boot.edk2-uefi-shell.enable = true`，再用
`boot.loader.systemd-boot.extraEntries` 经 UEFI Shell 链载 Windows ESP 上的
`bootmgfw.efi`（fs 编号因机器而异，先在 Shell 里确认）。

首次启动会要求：

1. 输入 LUKS 密码
2. 在 Dux Greeter（运行在 niri 中）登录：`wzy` + 安装器 TUI 里设置的密码

安装器已自动把 repo 复制到 `~/nixos-config`（含生成的 `hosts/<hostname>`），
首启后审查并提交：

```bash
cd ~/nixos-config
git diff    # 确认生成的 host（settings.nix / hardware-report.json 等）
git add -A && git commit -m "hosts: regenerate <hostname> via installer" && git push
```

日常升级用 `nh os switch`（等价 `sudo nixos-rebuild switch --flake /etc/nixos#<hostname>`；
转入 repo 工作流后见第 5 节第 7 项，不再需要先同步 `/etc/nixos`）。

## 2.（可选）TPM2 自动解锁

确认系统稳定后再做。先注册密钥：

```bash
sudo systemd-cryptenroll \
  --tpm2-device=auto \
  --tpm2-pcrs=0+7 \
  /dev/disk/by-partlabel/disk-main-root
```

然后在 `hosts/<hostname>/disk.nix` 的 LUKS 配置里加：

```nix
boot.initrd.luks.devices."cryptroot".crypttabExtraOpts = [ "tpm2-device=auto" ];
```

再 `nh os switch`。

> PCR 7 与 Secure Boot 状态绑定；以后开启/关闭 Secure Boot 会导致 TPM 解锁失效，
> 仍可用密码解锁，然后重新 enroll。

## 3.（可选）btrfs 快照

当前 root 子卷已经独立（`@root`），但未配置自动快照。需要时可以加
`snapper` 或 `btrbk`，并把快照放在 `/.snapshots` 或独立子卷。NixOS 自身的
generation 回滚（systemd-boot 菜单里选择旧 generation）已经可用。

## 4. 安装后必做步骤

以下运行时状态不进 Nix store，新机器需一次性完成：

1. **EasyTier 入网密钥**：已由 agenix 管理
   （`secrets/easytier-network.env.age`，mesh key）。恢复 mesh key（见前文 U 盘
   age key 一节）后随 activation 自动解密，无需手工创建
   `/var/lib/easytier/network.env`。需要修改网络名/密码时：

   ```bash
   cd secrets
   sudo "$(command -v agenix)" -e easytier-network.env.age -i /var/lib/age/mesh-keys.txt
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

## 5. 开发工具链与 mmx-cli（安装后）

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

4. **AI 密钥入 keyring**：见第 4 节第 2 项（`secret-tool store ...`）。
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
   `/etc/nixos` 留作已知良好备份。安装器模板（`hosts/0_template`）不改，
   新装机仍默认 `/etc/nixos`。

## 清盘范围与双系统

安装器只清空选中的目标整盘（当前是 2.05T Topmore 上的 NixOS `wujie14`）；
1T YMTC 上的 Windows 不受影响。想在同盘与其他系统双启动，需缩小分区/复用
ESP 并相应调整 `disk.nix`——安装器只支持整盘安装。
