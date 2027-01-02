# Loom

> weave your system —— 把磁盘、配置、密钥……编织成一台可用的系统。

Loom 是 [nixos-config](https://github.com/zhiying-326/nixos-config) 安装器的
**ratatui 前端**，用 Rust 写，给安装过程更好的体验（步骤清单 + 进度条 +
滚动日志，不再交还终端干等）。

> 2026-12-02 起 Loom 已并入 nixos-config 仓库的 `installer/loom/`
> （subtree 合并，保留全部 git 历史）；原独立仓库已归档。

## 定位（明确边界）

- **只做 nixos-config 的安装前端**，不做"通用安装器"，不接其他配置，不支持 Arch。
- 前端与后端（`installer/bin/loom`，同一个 Rust 二进制）在同一仓库、同一 commit 下演进。
- NixOS 配置高度私人化，"适配任意 flake"是伪命题；Loom 的复用性体现在
  前端/协议层，而非吞下任意配置。

## 架构

```text
Loom（installer/loom/，ratatui 前端）
  ├─ 问卷渲染 / 即时校验 / 密码掩码 / 进度面板
  ├─ M3：主题化 UI（阶段面包屑 / 磁盘卡片 / 密码强度计 / 环境面板）+ dry-run
  └─ 通过后端协议调用 ↓

nixos-config/installer/bin/loom（NixOS 后端，Rust；Loom 前端也调用它）
  ├─ list-disks --json        候选磁盘（v1.1 含 tran 传输类型）
  ├─ preflight --json         环境检查（v1.1，无需 root）
  ├─ validate --config FILE   权威校验（与安装期同一套校验器）
  ├─ plan --config FILE ...   步骤计划（v1.4）
  └─ --config FILE --yes-erase --progress [--dry-run]
                              执行安装，stdout 流式 JSONL 进度事件
```

密码只走 `INSTALLER_*_PASSWORD` 环境变量（`Zeroizing<String>`），配置 JSON 不含密码。

## 后端协议（v1.5）

| 命令 | 输出 |
|---|---|
| `loom list-disks --json` | `[{path,size,model,serial,tran}]`（tran 为 v1.1 新增，缺省 `""` 兼容旧后端） |
| `loom preflight --json` | `{checks:[{id,label,ok,detail,fatal}]}`；id = root/arch/uefi/live/mnt/network/memory/tools，除 memory（仅警告）外均 fatal |
| `loom validate --config FILE` | `{ok, errors:[{field,msg}]}` |
| `loom plan --config FILE [--dry-run] --json` | `{protocol:"1.5", steps:[{id,label,weight}], phases:{fetch,build}}`；前端据此渲染清单/加权 gauge，旧后端无 `plan` 时回退内置清单 |
| `loom --config FILE --yes-erase --progress` | 执行安装，stdout 流式 JSONL：`{type:step,id,label,state}` / `{type:log,line}` / `{type:progress,id,phase,done,total}`（v1.3；v1.2 无 phase 仍兼容）/ `{type:activity,id,kind,name,state,done,total}`（v1.5）/ `{type:done,ok,msg}`；step state = start/done/skip/fail |
| 同上 + `--dry-run` | 只跑 preflight/validate/prepare/facter/eval 五步，done msg `dry-run complete`，不修改目标盘（`/run`、`/tmp` 临时文件除外） |

v1.4：`plan` 把步骤顺序/标签/权重和 fetch/build 阶段权重交给后端；Loom
启动安装前取 plan，协议 major 不兼容会明确报错，旧后端（无 plan）回退到
内置 12 步清单。

v1.5（增量，旧前端忽略未知事件类型）：nixos-install 带
`--log-format internal-json -v`（nixos-install 转发给 nix build），nix 吐
机器可读事件流（nom 同源数据，但我们自己解析渲染，静态二进制保持自包含，
live ISO 零新增依赖）。relay 按行自动识别 `@nix {…}`：批次头/计数语义与
v1.3 文本解析一致（gauge 不变），另发 `activity` 事件（kind=copy/build/
download，state=start/progress/stop，download 带字节 done/total）驱动
nom 风格动态面板；构建器输出（resBuildLogLine）实时进日志，FOD 下载
（actFileTransfer，narinfo 查询除外）有字节进度——修复文本解析时代 FOD
下载期 gauge 干等的问题（现在面板可见下载活动）。下载行渲染 nom 风格
1/8 格字形条（▏▎▍▌▋▊▉█ + ░ 轨道，两种 psfu 均含该字形集，零 Nerd Font
依赖）+ 精确字节数（如 12.3M/410.1M）+ 耗时；copy/build 一闪而过，仅显
耗时（nom 同样只对 >1s 的构建计时）。字节进度按 1/400 分数步节流上报。ANSI/控制字符在 JSON
路径同样过滤。真实 nix 输出 fixture 在 `tests/fixtures/`，单测直接回放。

安装期 backend 在 `--progress` 模式下把命令输出接入进程内的 relay：
CR/LF 分帧、控制字符过滤、日志落盘、fetch/build 进度事件都在 Rust 里完成，
不再经过 shell 管线或额外子进程。

v1.3：运行中的步骤内按 **fetch/build 两阶段**持续发 `progress` 事件
（fetch = 获取预构建包：网络下载 + 本地 store 复制，nix 把两者都计入 fetch
批次头；build = 本地编译 derivation；两批合计即全部包。total=0 表示不确定）。
前端步骤加权（install 占大头）+ 阶段加权混合（fetch 45% / build 55%；
无构建时 fetch 单独承载、无 fetch 时 build 单独承载；build 头先于 fetch 头时
保留 fetch 权重不预完成，fetch 区间可见），分数单调不回退——
修复 v1.2 只解析下载行导致构建期 gauge 卡 ≈73% 的问题。`log` 同时流式转发命令
实时输出（如 `copying path '/nix/store/…-name-version' from 'https…'…` /
`building '/nix/store/…-name-version.drv'…`，保留 500 行环形缓冲）。

安装期间 TUI 不退出：工作线程读 JSONL，UI 渲染步骤清单 + 进度条 + 日志。
失败时停留在进度面板供排查（✗ 步骤 + 错误日志 + 日志滚动），成功后才进 Done（reboot 提示）。
Summary 页后台线程跑 preflight（与安装同样的 mpsc 模式）：fatal 失败红色并阻止安装，
memory 不足仅黄色警告；`r` 重跑校验 + 环境检查，`d` 切换 dry-run（免 ERASE 确认），
`e` 导出答案 JSON（`loom-answers-<hostname>.json`，不含密码，可 `loom --config` 无人值守重跑）。
问卷含 disk / **profile（desktop|headless）** / **virtualisation** / hostname /
mesh / **base age key**（默认预填 `/tmp/usb/keys.txt`） /
**mesh age key（仅 mesh，默认预填 `/tmp/usb/mesh-keys.txt`）** / wzy/root 密码；
无全盘加密步骤（LUKS 已于 0.8.8 移除）。答案全部写入
`settings.nix` 的 `installer.*`（profile / virtualisation / mesh 等），由 mkHost
导入的 profile 模块通过 mkIf 激活；不再生成 `profile.nix`。

## 运行

在 nixos-config 仓库根目录：

```bash
nix build .#loom-static          # 全静态 musl 二进制（result/bin/loom）
./installer/update-loom.sh       # 重建并覆盖仓库携带的 installer/bin/loom
./installer/bin/loom --backend ./installer/bin/loom   # 用仓库自带二进制直接跑
```

开发运行（默认后端 `~/nixos-config/installer/bin/loom`）：

```bash
cd installer/loom
nix develop ../..#loom -c cargo run -- --backend ../bin/loom
```

live ISO 上最简入口：

```bash
curl -fsSL https://zhiying-326.github.io/nix | sudo bash
```

内存缓解自 0.8.0 起**无条件生效**（旧版只在 RAM < 8 GiB 时触发）：真实安装时
自动建 8G zstd zram swap + remount `/nix/.rw-store` 到 10G（已有 swap 跳过，
dry-run 不做，失败仅警告）。动机：2026-12 真机装 `wujie`（≥ 8 GiB 内存）时
本地并行编译 592 个 derivation（含 C++ 的 xdg-desktop-portal-umbriel、glibc 2.44、
打补丁的内核源码）被 OOM kill（137）。

控制台字体：install.sh 与 **Loom 自身**都会在真实 VT 上尝试 `setfont` 加载
backend 旁的 `installer/fonts/loom-console.psfu`（`LOOM_CONSOLE_FONT` 可覆盖
路径）；帧缓冲像素高 ≥1200（HiDPI）时改用原生 `loom-console-16x32.psfu`
（`LOOM_FONT_SCALE=1/2` 强制）；pty（图形终端 / ssh）上静默跳过。因此手动
运行仓库自带二进制也能拿到 ╭╮╰╯/✓✗ 字形，不必经过 install.sh。

## 路线

- [x] **M1** 问卷流程替代 gum（已 VM 端到端验证：loomvm，LUKS+btrfs）
- [x] **M2** 安装进度面板（JSONL 事件 + 步骤清单 + 进度条 + 日志，与仓库后端协同；
      无头冒烟 + VM 真安装端到端通过：loomvm，LUKS+btrfs，装完可启动）
- [x] **M3** 体验打磨 + dry-run + 环境面板（协议 v1.1 客户端）：
      主题化 UI（仅索引色，live ISO Linux console 可渲染）——LOOM 品牌头 +
      阶段面包屑（Disk─Options─Identity─Security─Review）、磁盘富卡片
      （型号/传输徽章/相对容量条/USB 警告）、分段式 yes/no 开关、输入提示、
      密码强度计 + 重复实时匹配提示、Summary 分区回顾 + preflight 环境面板
      （fatal 阻止安装）、dry-run 模式（`d` 切换，免 ERASE，只评估不动盘）、
      安装面板 ASCII spinner + 已用时间 + 单步耗时 + 失败横幅/日志滚动、
      Done 绿卡（reboot/拔盘/登录三步）、最小终端尺寸守卫（60×20）
- [x] **M3.1** 安装进度连续化（协议 v1.2）：`progress` 事件驱动进度条在 install
      步骤内连续推进（总比例 = 已完成步骤 + 当前步骤批次分数，标签
      `66% · 8/12 · 3/8`）；日志高亮 `/nix/store` 包名（hash/前缀弱化、
      name-version 加粗），install 步骤下方显示正在复制的包名；
      冒烟断言步间分数百分比帧 + 包名日志
- [x] **M3.2** TTY 视觉对齐图形终端参考图 + 键位收尾：圆角边框在真实 live TTY
      落地——nixos-config 随附 `installer/fonts/loom-console.psfu`（spleen BDF
      衍生，`installer/fonts/make-font.py` 生成；内核 CP437 与 kbd/terminus
      全部控制台字体均无 ╭╮╰╯/✓✗ 字形），`install.sh`（Loom 现为默认且唯一前端）
      检测到真实 VT 时 setfont 加载（不依赖 TERM）；底部键bar 改为浅色条 + 加粗蓝键帽 + 黑字（console
      属性字节背景仅 3 bit，暗灰条会 wrap 成黑）；退出键 **Ctrl+Q**（Ctrl+C
      不绑定），Esc 统一返回（首屏 no-op）；loom-test VM 真 TTY 截图验证
      （字形/圆角/键bar/Ctrl+Q 退出）
- [x] **M3.3** 真进度（协议 v1.3）：后端按阶段（fetch/build）报计数，
      前端步骤加权 + 阶段加权混合 + 单调地板，gauge 在下载/构建期持续前进
      （标签未完成批次同显 `NN% · r/t · fetch 400/565 · build 51/329`，
      完成阶段自动隐去），install 步下方包名行兼容 `building …drv`
      （去 .drv 后缀）；环境探测两镜像并行 curl（最坏 16s→6s）；
      冒烟断言 build 阶段 label + 权重边界间分数帧；loom-test VM 真安装
      （nixos-minimal + 强制构建包）真 TTY 截图验证构建期 gauge 前进
- [x] **M4** 单二进制 + 协议 v1.4（2026-12-02→03）：后端（查询/校验/安装编排）
      全部迁入同一静态 Rust 二进制，backend.sh/lib/*.sh 删除；`plan --json`
      下发步骤清单/权重/fetch·build 阶段权重（major 不兼容显式报错，旧后端
      回退内置清单）；进程内 relay（CR/LF 分帧/控制字符过滤/日志落盘/进度
      解析）替代 shell 管线，不逐行 fork
- [x] **0.6.x 真机打磨**（2026-12-03→06，Arch 侧调试，0.6.5）：HiDPI 原生
      16x32 控制台字体（fb ≥1200px 自动，`LOOM_FONT_SCALE` 强制）；代理链路
      （`INSTALLER_PROXY` 规范化 + 代理注入 nix-daemon systemd override，FOD
      下载走代理）；preflight 新增 claude CDN 检查（fatal，区域封锁识别 +
      出口建议）；meshIpv4 严格 CIDR 校验 + mesh 强制 age key/secrets；
      mesh=true 经 2026-12 wujie14 真机重装端到端验证
- [x] **0.6.6**（2026-12-09）：低内存自动缓解（RAM < 8 GiB 时真实安装自动
      8G zstd zram swap + /nix/.rw-store 扩到 10G，已有 swap 跳过，失败仅警告）；
      失败日志自动拷 U 盘（优先 /tmp/usb，sysfs 判 USB，只读临时 rw、拷完
      sync 恢复只读，无 U 盘跳过）——live /tmp 重启即失，失败现场能带走
- [x] **0.6.7**（2026-12-09）：Summary 页 `e` 导出答案 JSON（与 example-config
      同形状，确认输入非空时 'e' 仍是普通字符）；不含密码，重跑时 TTY/env
      重新提供；失败重跑/问题复现不必重新填问卷；冒烟 dry-run 模式断言
      导出提示 + 文件形状 + 无密码
- [x] **0.7.0**（2026-12-09）：nix internal-json 接入（协议 v1.5）——
      nom 同源数据自己解析（不引入 nom/Haskell 依赖）；nom 风格 Activity
      动态面板（正在 copy/build/download 的包名 + 耗时 + 下载字节百分比，
      最新优先，最多 4 行 +N more）；构建器输出实时进日志；FOD 下载可见；
      4 份真实 nix 输出 fixture 回放测试（fetch/build/copy-to-store/FOD）；
      loom-test VM 真安装端到端验证（135s，Activity 面板/真实 gauge 计数/
      低内存自动化/装完可启动均确认，见 design doc §15）
- [x] **0.7.1**（2026-12-09）：下载行 nom 风格进度条——8 格字形条带 1/8 格
      精度（▏▎▍▌▋▊▉█/░，psfu 已含，非 Nerd Font）+ X.XM/Y.YM 精确数字 +
      耗时；copy/build 保持仅耗时；字节节流 1%→1/400；冒烟断言 MB 格式
- [x] **0.7.2**（2026-12-09）：curl-builder FOD（VSCode/claude-code 的
      pkgs.fetchurl）下载条——解析构建器输出里的 curl progress-meter 行
      （字节进度不在 actFileTransfer 里），build 行中途转 dl 行；Activity
      面板改最久运行优先（慢下载不被短 copy 挤出）；VM 真安装截图验证
      `dl claude.zst 143.7M/143.7M`
- [x] **0.7.3**（2026-12-12）：安装问卷新增 Virtualisation 开关（默认关）——
      启用 libvirt/virt-manager（当时通过 profile.nix 追加虚拟化导入）；
      desktop/headless 都可叠加，Summary 显示 `VMs` 行；config JSON /
      `--virtualisation true|false` 同步，旧 config 缺省 false
- [x] **0.7.6**：节点表精简——`NODES` 只剩 `t14=.3`（wujie14 / samsung 已不是
      NixOS，从本仓删除；`.1`/`.2` 保留不用），新节点仍从 `.4` 起；问卷默认
      hostname 改为 `t14`
- [x] **0.7.4**（2026-12-12）：age 身份拆分为 base + mesh——所有主机都要求
      base key（`--age-key`，解密 GitHub token），mesh=true 额外要求
      `--mesh-age-key`（解密 mihomo/EasyTier）；两者分别缓存到 `/run` 并复制
      为 `/var/lib/age/keys.txt`、`/var/lib/age/mesh-keys.txt`；install 步骤
      的 agekey 变为始终存在（12 步），mesh 时标签为 “Copy age keys”；
      validate 按各自 secret 校验两把 key；EasyTier 静态 IP 约定改为
      wujie14=.1 / **samsung=.2** / t14=.3
- [x] **0.7.5**（2026-12-14）：mesh 约定收拢 + t14=.3——静态 IP 约定从
      三处硬编码（前端问卷默认值、后端冲突警告、问卷提示文案）收拢到
      `src/mesh.rs` 的单一 `NODES` 表（`default_ipv4` / `reserved_owner` /
      `convention_hint`）；`Arch=.3` 更名为 `t14=.3`（原 Arch 笔记本已
      换装 NixOS，hostname 为 t14）；新增/改名节点只改 `NODES` 一处，
      单测覆盖默认值/占用归属/提示文案/新节点默认值空闲
- [x] **0.7.7**：移除 claude-code 遗留的 `downloads.claude.ai` 桌面 preflight
      探测与 `INSTALLER_SKIP_CLAUDE_CHECK` 逻辑；desktop/headless 统一为 8 项
      检查（root/arch/uefi/live/mnt/network/memory/tools），同步更新测试与文档
- [x] **0.7.8**：EasyTier mesh 迁到新网段 `10.0.0.0/24`（nas=.1 / wujie=.2，
      新节点从 .3 起）；`reserved_owner` 改为只比较 `10.0.0.0/24` 内末段
- [x] **0.7.9**：问卷默认 hostname 从 `t14` 改为 `wujie`（当前唯一真机；
      仍可手动修改）
- [x] **0.8.0**（2026-12-30）：2026-12 `wujie` 真机装失败（nix 被 OOM kill，
      退出码 137）后的两个修复：(a) 内存缓解去掉 `RAM < 8 GiB` 门槛，真实安装
      无条件建 8G zstd zram swap + 把 `/nix/.rw-store` 扩到 10G（旧门槛在
      ≥ 8 GiB 主机上跳过，592 个本地并行构建把内存打满）；(b) 失败日志拷 U 盘
      修复：Ventoy exfat 分区是 `/dev/mapper/VentoyPart`（dm-linear 套在 sda1），
      旧 `usb_backed()` 只查 dm 设备自己的 sysfs 路径永远不含 `/usb`，已挂载的
      `/tmp/usb` 被过滤掉而报 “no USB mount found”；现沿
      `/sys/class/block/dm-N/slaves` 递归追到底层设备（单测覆盖）
- [x] **0.8.1**（2027-01-02）：安装期二进制缓存补齐 + 镜像顺序调整：
      `build_nix_config()` 的 substituters 加入 `cache.lantian.pub/lantian`
      （CachyOS 内核）与 `noctalia.cachix.org`（Umbriel），并补全
      `trusted-public-keys`（缓存公钥会覆盖默认值，必须带 cache.nixos.org-1）；
      顺序改为 NJU → cache.nixos.org → lantian → noctalia → USTC（后者频繁
      429 限流，降为兜底），`http-connections = 8`；新单测
      `nix_config_has_all_caches_and_keys`。装好的系统镜像顺序同步
      （modules/system.nix）。期待效果：不再在 live 环境从源码编 CachyOS 内核
      与 xdg-desktop-portal-umbriel（592 个本地构建的大头）。
- [x] **0.8.2**（2027-01-02）：修 0.8.1 的 lantian 公钥漏写一个字符
      （`h7L7` → 应为 `h7Lp7`，43 字符），nix 报 `error: public key is not valid`
      直接卡在 disko；install.sh 的 NIX_CONFIG 也补上相同缓存/公钥/顺序
      （之前 USTC 排第一，Loom 之前 prefetch 万象语法模型时也会 429）；
      单测断言每个公钥是合法 base64（44 字符含 padding）。
- [x] **0.8.3**（2027-01-02）：真机 14:50 安装时 NJU 镜像大量超时
      （`Timeout was reached` / `less than 1 bytes/sec`）、USTC 并发 429：
      镜像顺序改为 TUNA → SJTUG → CQUPT → cache.nixos.org → lantian →
      noctalia → USTC 兜底，并移除 NJU；`http-connections` 从 8 降到 4
      （不经并发打 USTC）；install.sh / modules/system.nix / preflight 网络
      探测（改 TUNA）同步。
- [x] **0.8.4**（2027-01-02）：pre-wipe eval 提速 + 进度可见：live 环境无 flake
      输入缓存时 nix 在 `nix eval` 里串行下载 10 个输入（~85s，真机实测
      1m45s），现先读 `flake.lock` 提取所有 github/tarball 输入，用 4 个并行
      `nix flake prefetch` 预热同一 Git/tarball 缓存（实测可复用），并在
      eval 步骤发 `progress`（fetch n/n+1，最后一格留给 eval 本身）与
      Activity 行；`nix eval` 带 `--log-format internal-json -v`，relay 把
      漏网的 `unpacking '…' into the Git cache` 转成 copy 活动行。
- [x] **0.8.5**（2027-01-02）：真机首启后 `nh os switch` 报
      `~/.cache/nix/fetcher-locks` 权限拒绝、kitty 在 `config.py:48`
      （`cache_dir()` 建 `~/.cache/kitty`）PermissionError——真正元凶是
      Chromium 缓存 tmpfs 挂在 `~/.cache/chromium`，systemd mount unit 用 root
      建了父目录 `~/.cache`，导致 tmpfiles unsafe path transition、HM 激活
      在 `ln ~/.cache/.keep` 失败（XDG 目录 Downloads 等都没建）。
      (a) desktop.nix 改把 tmpfs 挂在 `~/.cache` 本身（2G，uid/gid=wzy，
      system.nix 固定 `users.users.wzy.uid=1000`）；
      (b) 安装器 export 的 chown 改为 `wzy:users /home/wzy` + 递归仓库；
      (c) home/wzy/files/zsh/.zshenv 兜底导出 `NH_FLAKE="$HOME/nixos-config#$HOST"`
      （TTY 登录 shell 不 source hm-session-vars；不能改用系统级
      environment.sessionVariables，`#` 会被 pam_env 当注释报错）。
- [x] **0.8.6**（2027-01-02）：移除静态 `profile.nix`——Loom 只从模板复制
      `default.nix`/`hardware.nix`/`disk.nix`，把 `profile` / `virtualisation` /
      `mesh` 等全部写入 `settings.nix` 的 `installer.*`；mkHost 无条件导入
      profiles/*.nix，模块内部用 mkIf 按 installer 选项激活。
- [x] **0.8.7**（2027-01-02）：默认 age key 路径与问卷交互打磨——两个 age key
      输入框直接预填 `/tmp/usb/keys.txt`、`/tmp/usb/mesh-keys.txt`（Enter 接受，
      挂载点不同再编辑）；磁盘页 `r` 重新扫描（热插拔/首次失败重试）；改
      hostname 时未手改的 mesh IPv4 默认值自动重算；Summary 矮终端把 Environment
      压成一行保住 Review/校验/ERASE 确认框，键条缩到 80 列内；日志小写
      `error:` 也标红。
- [x] **0.8.8**（2027-01-02）：完全移除全盘加密（LUKS）支持——问卷删掉
      Encrypt 与 LuksPass 两屏，config/CLI 去掉 `encrypt`/`--encrypt`，
      `INSTALLER_LUKS_PASSWORD` 与 `/run/nixos-installer/luks.key` 全部删除，
      安装器不再要求/调用 `cryptsetup`，`settings.nix` 不再生成
      `encrypt`/`luksKeyFile`；`modules/disk-layout.nix` 根分区直接 btrfs。
      旧 config/导出答案里的 `encrypt` 字段仍被忽略兼容。回归：
      `cargo test`、clippy、smoke-drive（success/dry-run/fail）、
      `ci-eval.sh`（profile × mesh 4 组 + virtualisation）、`test-backend.sh`；
      `loom-static` 重建并提交。
- [x] **0.8.9**（2027-01-02）：export 收尾的 `nixos-enter chown` 改为通过
      `run_cmd` 执行并传播失败——之前 chown 失败只警告仍会继续完成安装，
      可能留下 root 属主的 `/home/wzy`；现在失败即中止安装并保留现场供排查。
      `/home/wzy` 与 `/home/wzy/nixos-config` 仍统一 chown 为 `wzy:users`
      （配合 `~/.cache` tmpfs `uid=1000,gid=users`）。回归：`cargo test`、
      clippy、`loom-static` 重建并提交。

## 开发 / 验证

```bash
cd installer/loom
cargo fmt && cargo clippy --all-targets -- -D warnings && cargo test
cargo build && python3 scripts/smoke-drive.py          # 无头全流程冒烟（假后端）
python3 scripts/smoke-drive.py --fail                  # 失败路径：面板停留 + 错误日志
python3 scripts/smoke-drive.py --dry-run               # dry-run：免 ERASE，5 步评估

# 在仓库根目录：
nix flake check --no-build
nix build .#loom-static
```

测试靶：`~/Projects/nixos-minimal`（nixos-config 结构精简版，装得快）+
libvirt VM `loom-test`（UEFI/KVM/OpenGL，见 `~/VMs`）。真机/VM 安装现在要求
base age key：`vm-loom-drive.py` 会使用 VM 内的 `/root/keys.txt`，需提前放入
能解密仓库 `secrets/github-token.age` 的私钥；mesh 场景再加 `/root/mesh-keys.txt`。
