# 真机安装步骤

> **警告**：以下操作会清空目标盘（本机 `wujie` 为 1T YMTC PC300，NixOS 与
> `/home` 都在上面；已按新布局重装：ESP 4 GiB + `@cache`/`@tmp`/`@swap`/
> `@libvirt` 子卷与 8 GiB 应急 swapfile）。另一块 2.05T Topmore Aquarius 当前未使用，
> 但重装前仍请按实际 `lsblk` 确认目标盘。设备编号在不同启动环境会互换，
> **不要按 `nvme0n1`/`nvme1n1` 写死**，安装器用 by-id 选盘。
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
CPU 厂商/特性→ `amd_pstate=active`/microcode/kvm（facter 自动）+ 显式
kvm-amd/kvm-intel，自带 sof/alsa 固件；CachyOS 内核按 CPU 指令集选档
（AMD+AVX-512 → zen4，其他 AVX2 → x86_64-v3，更老 → 通用）；
zram=100% RAM + `@swap` 子卷 8 GiB 低优先级应急 swap。

旧的「手工安装」路径（sgdisk/cryptsetup 手工分区，`NIXOS-ESP`/`NIXOS-LUKS`
标签）已于 2026-12 移除：`wujie` 由安装器重装，`hosts/wujie/` 就是安装器生成的
disko 布局（`disk-main-ESP`/`disk-main-root`），与模板一致。模板默认引导已从
systemd-boot 换成 Limine（3 秒菜单、4 个 generation、Catppuccin 官方主题），
Plymouth 使用 Swiss（Macchiato 配色）。需要旧手工步骤时查 git 历史。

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
（低内存见下方）+ 目标盘 ≥20 GiB（桌面闭包解包约 10.4 GiB；模板另有 8 GiB
swapfile，20 GiB 会很紧，建议 ≥32 GiB）。先备份目标盘数据与
age 私钥。只清空选中的目标盘，Windows 在另一块盘不受影响。

1. 官方 NixOS live ISO（minimal 即可）以 UEFI 启动，`nmtui` 联网。
2. 运行：

   ```bash
   curl -fsSL https://zhiying-326.github.io/nix | sudo bash
   ```

   默认即 Loom ratatui 前端（安装进度面板），唯一交互前端（gum 已移除）。
   高分屏（帧缓冲像素高 ≥1200，如 2560×1600）自动加载原生 16×32 控制台字体
   （圆弧平滑，非像素翻倍）；`LOOM_FONT_SCALE=1/2` 可强制指定。

   > 如果国内直连 Nix cache 不稳定，可用显式代理或 U 盘离线缓存：
   >
   > - 代理：`sudo HTTPS_PROXY=http://<局域网主机>:7890 bash`（会自动注入
   >   nix-daemon；旁路由混合端口通常要认证，建议用开了 allow-lan 的机器）
   > - U 盘缓存：`INSTALLER_EXTRA_SUBSTITUTERS=file:///tmp/usb/nix-cache`

3. TUI 依次选择：目标盘（按型号/容量确认，如 wujie 的 YMTC PC300 1T；会显示现有分区）→ LUKS（默认开）
   → 是否桌面（desktop 默认；headless 不装图形会话和 AI 工具，也不启用
   gnome-keyring）→ 是否虚拟化（libvirt + virt-manager，默认关）→ 是否 mesh
   → hostname → base age key →（mesh）mesh age key / EasyTier IP →
   LUKS/wzy/root 密码 → 汇总 → 输入 `ERASE` 确认清盘。
   **hostname 同时也是 flake host 名**；安装器生成 `hosts/<hostname>/` 并安装
   `#<hostname>`。当前仓库只有 `wujie`，重装本机填 `wujie`（Loom 默认值也是 `wujie`）。
4. 后端自动：facter 报告 → **清盘前 eval** → disko 分区/LUKS/btrfs → 复制配置到
   `/mnt/etc/nixos` → 复制 age key(s) → `nixos-install` → `chpasswd` → umount。
5. 重启，UEFI 启动菜单选 `Limine`，输 LUKS 密码，登录 `wzy`。

> **重装本机（hostname 填 `wujie`）**：安装器会用 `hosts/0_template` 覆盖
> `hosts/wujie/` 的 `default.nix`/`hardware.nix`/`disk.nix`（含注释；其中
> `hardware.nix`/`disk.nix` 只是导入共享的 `modules/hardware.nix` /
> `modules/disk-layout.nix`），并重新
> 生成 `settings.nix`/`hardware-report.json`；磁盘布局仍为 disko 的
> `disk-main-ESP`（4 GiB）/`disk-main-root`（btrfs 子卷含 `@swap`，首次启动
> 自动创建 8 GiB 低优先级 swapfile）。模板默认把 `NH_FLAKE` 指向
> `~/nixos-config#<hostname>`（安装器同时把 repo 复制到 `/home/wzy/nixos-config`），
> `/etc/nixos` 仅作安装期副本/兜底；
> 审查 `git diff` 后 commit/push。若曾 enroll TPM2 自动解锁，重装后需重新 enroll（§2）。
> EasyTier IP 填 `10.0.0.2/24`（NAS 为 `10.0.0.1/24`）；mesh=true 已在
> 2026-12 重装中真机端到端验证；求稳可先跑 dry-run（Loom 汇总屏按 `d`）。

**age 私钥**：base key 所有主机都需要（GitHub token）；mesh 额外需要 mesh key。
私钥不在仓库里，安装时从离线备份提供。U 盘的挂载方式见上一节「在 live ISO 里
使用 U 盘上的 age key」；在 TUI 的 “base age key” / “mesh age key” 填对应路径
（例如 `/tmp/usb/keys.txt`、`/tmp/usb/mesh-keys.txt`）。安装器会校验每把 key
能解密自己的 secrets，通过后先缓存到 `/run`（0600）再复制到目标
`/var/lib/age/{keys,mesh-keys}.txt`（0600 root）；即使源 U 盘中途拔掉也不会
影响安装。mesh + 不启用 LUKS 会警告（key 将明文落盘）。

**内存不足会 OOM**：minimal ISO 的可写 store 是 ~50%RAM 的 tmpfs 且无 swap，
而 nix 默认按核数并行构建。自 0.8.0 起安装器在真实安装时**无条件缓解**（不再只
看 RAM < 8 GiB）：建 8G zstd zram swap（已有 swap 则跳过）并把 `/nix/.rw-store`
remount 到 10G，失败仅警告不阻断；dry-run 不做（只提示）。

> 2026-12 真机装 `wujie` 的教训：主机 ≥ 8 GiB 内存，旧版 `RAM < 8 GiB` 门槛未触发，
> `nixos-install` 在本地并行编译 592 个 derivation（含 C++ 项目
> `xdg-desktop-portal-umbriel`、glibc 2.44、两份打补丁的内核源码、tlp、mpv 等）
> 时被 OOM kill（退出码 137），日志停在 `Running phase: patchPhase`。
> 失败日志也没自动拷到 U 盘：Ventoy 的 exfat 数据分区是 `/dev/mapper/VentoyPart`
> （dm-linear 套在 sda1 上），旧版只看 dm 设备的 sysfs 路径（永远不含 `/usb`）；
> 0.8.0 起 `usb_backed()` 会沿 `/sys/class/block/dm-N/slaves` 追到底层设备。

安装期二进制缓存（0.8.3）：安装器写入的 `NIX_CONFIG` 带全与系统配置相同的缓存与公钥：
`mirrors.tuna.tsinghua.edu.cn`（TUNA）→ `mirror.sjtu.edu.cn`（SJTUG）→
`mirrors.cqupt.edu.cn`（重邮）→ `cache.nixos.org` → `cache.lantian.pub/lantian`
（CachyOS 内核）→ `noctalia.cachix.org`（Umbriel）→ `mirrors.ustc.edu.cn`
（并发请求易 429，放最后兜底），`http-connections = 4` 避免触发按 IP 限流。
NJU（mirror.nju.edu.cn）在 2027-01 真机安装时大量 `Timeout was reached` / `less than 1 bytes/sec` 超时，已从列表中移除。`install.sh` 的 `NIX_CONFIG` 与
Loom 保持一致（之前只改 Loom 导致进 TUI 前 prefetch 万象语法模型时仍打
USTC 并 429）。旧版漏了 lantian / noctalia 两个缓存和公钥，导致安装时从
源码编两份 CachyOS 内核 + xdg-desktop-portal-umbriel（C++，OOM 主因）。

想手动控制或自动缓解失败时的等价命令：

```bash
modprobe zram
zramctl /dev/zram0 --algorithm zstd --size 8G
mkswap /dev/zram0 && swapon /dev/zram0
mount -o remount,size=10G /nix/.rw-store
```

重跑（已格式化的目标盘无需再 disko）时还可以进一步降低内存峰值：

```bash
mkdir -p /mnt/var/tmp
NIX_CONFIG=$'max-jobs = 1\ncores = 2' TMPDIR=/mnt/var/tmp \
  nixos-install --flake /mnt/etc/nixos#<hostname> --no-root-passwd \
  --log-format internal-json -v --no-channel-copy
```

装的是 `<hostname>` 主机，安装期配置在目标盘 `/etc/nixos/hosts/<hostname>`；生成目录里
的 `default.nix`/`hardware.nix`/`disk.nix` 来自 `hosts/0_template` 模板（后两者
导入共享模块），`settings.nix` 和 `hardware-report.json` 是现场生成。`NH_FLAKE` 已覆盖为
`~/nixos-config#<hostname>`（安装器同时把 repo 复制到 `/home/wzy/nixos-config`），
日后升级：

```bash
cd ~/nixos-config
nh os switch
# 等价于（未用 nh 时）：
sudo nixos-rebuild switch --flake /home/wzy/nixos-config#<hostname>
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

UEFI 启动顺序中应该出现 `Limine`（NixOS）。共享的 `modules/disk-layout.nix`
（由 host 的 `disk.nix` 导入）已启用 `boot.loader.limine`（3 秒菜单，保留 4 个 generation）；启动画面为
Limine 的 Catppuccin 官方主题 + Plymouth 的 Swiss 主题（Macchiato 配色）。
如果需要在 Limine 菜单链载 Windows，可在 `boot.loader.limine.extraEntries`
里用 `protocol: efi` 指向 Windows ESP 的 `bootmgfw.efi`。

首次启动会要求：

1. 输入 LUKS 密码
2. 在 Noctalia Greeter 登录：`wzy` + 安装器 TUI 里设置的密码

安装器已自动把 repo 复制到 `~/nixos-config`（含生成的 `hosts/<hostname>`），
首启后审查并提交：

```bash
cd ~/nixos-config
git diff    # 确认生成的 host（settings.nix / hardware-report.json 等）
git add -A && git commit -m "hosts: regenerate <hostname> via installer" && git push
```

日常升级用 `nh os switch`（`NH_FLAKE` 默认指向 `~/nixos-config#<hostname>`，
等价 `sudo nixos-rebuild switch --flake /home/wzy/nixos-config#<hostname>`；
不再需要先同步 `/etc/nixos`）。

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
generation 回滚（Limine 菜单里选择旧 generation；默认保留 4 代）已经可用。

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

2. **AI 凭据录入 keyring**（桌面终端，交互式输入；keyring 只在图形登录时
   自动解锁，纯 SSH 场景见 docs/user-environment.md 的 AI 密钥一节；claude-code
   已移除，目前 pi / OpenCode 使用的凭据如下）：

   | provider key（`provider <name>`） | 用途 | 从哪里取 |
   |---|---|---|
   | `deepseek` / `minimax` / `mimo` | pi 的 `auth.json`（`!secret-tool lookup` 动态读取） | 各平台控制台的 API key（或 NAS 上的 Vaultwarden） |
   | `hindsight` | OpenCode 连 NAS Hindsight 的 MCP token（`zsh.nix` 启动时读出并导出为 `HINDSIGHT_API_KEY`） | NAS 上 `/vol1/1000/docker/hindsight/.env` 的 `HINDSIGHT_API_TENANT_API_KEY`；见下方命令 |

   录入（交互式输入，不进 shell 历史）：

   ```bash
   secret-tool store --label='DeepSeek'   provider deepseek   # Pi
   secret-tool store --label='MiniMax'    provider minimax    # Pi（也是 mmx-cli 背后的 key，mmx 登录见第 5 节）
   secret-tool store --label='MiMo'       provider mimo       # Pi
   secret-tool store --label='Hindsight MCP' provider hindsight # OpenCode → NAS 记忆
   ```

   从 NAS 取 Hindsight token 并直接写入 keyring（重装机器后 mesh 已通
   `10.0.0.1`；不把明文留在 shell 历史/输出里）：

   ```bash
   ssh wzy@10.0.0.1 'grep ^HINDSIGHT_API_TENANT_API_KEY= /vol1/1000/docker/hindsight/.env' \
     | cut -d= -f2 | tr -d '\r\n' | secret-tool store --label='Hindsight MCP' provider hindsight
   ```

   验证（不打印明文）：

   ```bash
   for p in deepseek minimax mimo hindsight; do
     secret-tool lookup provider "$p" >/dev/null 2>&1 && echo "$p OK" || echo "$p MISSING"
   done
   ```

   其他凭据不走 keyring：
   - **OpenCode Go 订阅**：在 OpenCode 里 `/connect` 选 OpenCode 登录，凭据存
     `~/.local/share/opencode/opencode.db`（运行时状态，HM 不碰）。
   - **mmx-cli**：`mmx auth login --api-key ...` 存 `~/.mmx/config.json`（见第 5 节）。
   - **NAS 本身**：Hindsight 部署/备份在 NAS 的 `/vol1/1000/docker/hindsight/`
     （compose、`.env`、`backup.sh` + `wzy` crontab 每日 03:30），MCP 端点
     `http://10.0.0.1:8888/mcp/wzy/`（bank `wzy`）。

3. mihomo geodata（`geoip.dat`、`geosite.dat`、`country.mmdb`、
   `GeoLite2-ASN.mmdb`）已配置为首次启动自动从 jsDelivr 的
   `meta-rules-dat@release` 镜像拉取（`geox-url`），不再直连 GitHub；
   无需手动拷 dat。jsDelivr 不可达时仍可手动放 dat 到 `/var/lib/private/mihomo/`。
   手动放的文件需要 `chmod 666`：服务以 DynamicUser 运行，root 属主的只读文件
   会让 `geo-auto-update` 报 `permission denied`。

4. **Noctalia 设置**：默认配置由 `home/wzy/desktop/noctalia.nix` 声明；
   登录后可在 Noctalia 设置页调整顶栏、主题、壁纸和键盘快捷键（改动写入
   `~/.local/state/noctalia/settings.toml`）。需要固化时把对应值抄回
   `home/wzy/desktop/noctalia.nix` 再 `nh os switch`。

## 5. 开发工具链与 mmx-cli（安装后）

`fnm` / `uv` / `deno` 等**二进制已由 home-manager 装好**（见
`home/wzy/core/packages.nix`），Node 镜像已在 `home/wzy/files/zsh/.zshenv` 配好
（npmmirror）。新机器只需装具体工具链/版本：

1. **Node.js（fnm）**——mmx-cli 等需要 Node ≥18：

   ```bash
   fnm install --lts          # 走 FNM_NODE_DIST_MIRROR（npmmirror）
   fnm default lts-latest     # 设默认版本
   node --version && npx --version
   ```

   zsh 已 `eval "$(fnm env --use-on-cd ...)"`，进带 `.node-version`/`.nvmrc`
   的目录会自动切版本。

2. **Rust**——不装全局也不用 rustup，编译器由项目自己的 flake devShell 提供：

   ```bash
   cd installer/loom                 # direnv 自动加载 .#loom；或手动：
   nix develop ../..#loom -c rustc --version && cargo --version
   nix shell nixpkgs#rustc nixpkgs#cargo -c cargo --version   # 临时用
   ```

   `rustc`/`cargo`/`clippy`/`rustfmt`/`rust-analyzer` 与 `flake.nix` 里
   `buildRustPackage` 构建 loom 用的是同一个 nixpkgs 版本，不存在版本漂移。
   `gcc` / `pkg-config` 已在系统里，编译 `*-sys` crate 可用。

   新项目自己写一个 devShell flake（或照搬 `.#loom` 那段），
   进门 `direnv allow` 即可。个别项目若需要 nightly 或钉定旧版本，
   用 rust-overlay / fenix 在 flake 里声明，不要引入 rustup。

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
   keyring 只在图形登录时自动解锁；纯 SSH 场景见 docs/user-environment.md 的 AI 密钥一节。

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

6. **编辑器**：当前用 Winc（见 docs/user-environment.md）与 Neovim；不再安装 VS Code。

7. **repo 工作流（已默认）**：模板 `NH_FLAKE` 已指向
   `~/nixos-config#<hostname>`，安装器也会把 repo 复制到
   `/home/wzy/nixos-config`。配好 gh/SSH 推送密钥并审查/提交生成的 host 后，
   直接改仓库 → `nh os switch` → commit/push，新文件须先 `git add`；
   `/etc/nixos` 保留最后一次安装副本作为已知良好备份。

## 清盘范围与双系统

安装器只清空选中的目标整盘；当前 `wujie` 使用 1T YMTC PC300，另一块
2.05T Topmore 未被安装器使用。想在同盘与其他系统双启动，需缩小分区/复用
ESP 并相应调整 `disk.nix`——安装器只支持整盘安装；模板 ESP 为 4 GiB
（对齐 CachyOS Limine 要求），`maxGenerations` 保持 4。
