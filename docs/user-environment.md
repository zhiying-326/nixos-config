# 用户环境

用户环境配置与 wujie14 真机记录，从 README 迁出。快速上手见 [README](../README.md)。


> AI 工具（Claude Code / pi / herdr）与 gnome-keyring 只在 desktop
> profile 安装；headless 不加载 `home/wzy/ai.nix`，也不启用 keyring。

## Claude Code（仅 desktop profile）

- 安装 nixpkgs 的 `claude-code`（unfree，已通过 `allowUnfreePackages` 放行）。
- 非敏感配置在 `~/.claude/settings.json` 的 `env` 块（`home/wzy/claude.nix`
  种子式部署）：`ANTHROPIC_BASE_URL`、DeepSeek 模型等，只注入 Claude Code
  自己的会话，不进 shell 环境。
- API key 存 **gnome-keyring**，启动时经 `apiKeyHelper` 动态读取
  （`secret-tool lookup provider deepseek`）；不进 Nix store、仓库、shell 环境。
- 新机器录入（桌面终端，交互式输入，不留 shell 历史）：

  ```bash
  secret-tool store --label='DeepSeek' provider deepseek
  ```

- 验证：`claude --version`；
  `secret-tool lookup provider deepseek >/dev/null && echo KEY-OK`。

> keyring 只在图形登录（login PAM；greetd 通过 `include login` 继承）时自动解锁；纯 SSH 场景需要指向
> 用户会话的 DBus，例如先
> `export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"`，
> 再 `printf '%s' '<登录密码>' | gnome-keyring-daemon --unlock`。
> 在 home 目录启动 claude 时信任只持续当前会话（设计如此），请在项目目录启动。

## Winc（取代 VS Code）

- 已删除 `vscode`（及 `home/wzy/vscode.nix` 的 argv.json 激活脚本、
  `allowUnfreePackages` 里的 `vscode`），改用 **Winc**
  （<https://github.com/DEEIX-AI/Winc>，GPL-3.0-or-later，Rust + CPUI）。
- Winc 官方无 Nix 支持，也没有 nixpkgs 包；`home/wzy/winc.nix` 直接解包官方
  `linux-x64.deb`：autoPatchelf 补 libgcc，X11/Wayland/xkbcommon/fontconfig
  这些 dlopen 的库用 `appendRunpaths` 写进 RUNPATH，并修正 .desktop 的 Exec。
- 升级：改 `winc.nix` 里的 `version` + `hash`（`nix store prefetch-file --json <url>`
  取 hash），再 `nh os switch`。应用内更新写不了 Nix store，不要用。
- 首次启动会走设置页（主题/语言/模块）；字体跟系统 fontconfig 走。

## pi / herdr / 工具链（仅 desktop profile）

- **DMS 插件**：用 DMS 设置里的插件管理或 `dms plugins install <id>` 手动
  安装/更新；当前使用 `dankNotepadModule`（Notepad 的 chroma 语法高亮/预览）。
- **pi / herdr**：nixpkgs 的 `pi-coding-agent` / `herdr`，随 `nix flake update`
  更新（Nix 版不支持 `pi update` 自更新）。pi 的 `web_search` 扩展由
  `home/wzy/files/pi/mmx-web-search.ts` 管理，底层调用 mmx-cli；改后
  `nh os switch` + pi 里 `/reload`。
- **pi-hermes-memory**：`pi.nix` 把 `npm:pi-hermes-memory@<版本>` 幂等合并进
  `~/.pi/agent/settings.json` 的 `packages`，pi 启动时自动安装（首次需网络）；
  升级改 `pi.nix` 里的版本号，switch 后 `pi update --extensions`。记忆数据在
  `~/.pi/agent/pi-hermes-memory/`，不进仓库。`npmCommand` 固定为
  `${pkgs.nodejs}/bin/npm`，装包不依赖 fnm；`web_search` 调用的 mmx-cli 仍由
  fnm 的 npm 全局安装。
- **mmx-cli**：`fnm install 26 && fnm default 26 && npm i -g mmx-cli`（Node 走
  npmmirror）。
- **视频下载**：`yt-dlp` + 系统 `ffmpeg`；`deno` 处理 YouTube JS challenge。
  高画质/需登录内容用 `yt-dlp --cookies-from-browser chromium <URL>`；
  仅音频用 `yt-dlp -x --audio-format opus <URL>`。
- Node/Rust 工具链由 fnm/rustup 管理，Nix 只装 fnm/rustup 本身。

## zsh

- `programs.zsh.dotDir = ~/.config/zsh`；`.zshrc` / `.zshenv` 只保留键位、
  补全样式、fnm、PATH/镜像/manpager。
- 插件和工具全部由 home-manager 管理，随 nixpkgs 更新：
  zsh-autosuggestions、zsh-syntax-highlighting、fzf（Ctrl+T 文件预览 / Alt+C
  目录预览）、zoxide、yazi、starship、bat、eza。
- 历史文件 `~/.local/state/zsh/history`，HISTSIZE/SAVEHIST = 50000。
- `local.zsh` 由 Nix 部署，目前只是本地覆盖占位；`vim`/`vi` 指向 `nvim`，
  `cat` 用 bat，`ls`/`ll`/`la`/`tree` 用 eza。
- 已验证：fzf 的 Ctrl+R / Ctrl+T / Alt+C、autosuggestions、
  zsh-syntax-highlighting、starship、zoxide、fnm、yazi、补全，以及
  `zsh -c` 非交互 token 读取。

## mihomo

- `services.mihomo`：TUN 模式；面板运行时从 ghfast 下载到
  `/var/lib/private/mihomo/ui`，可在面板里手动更新。
- 配置加密在 `secrets/mihomo-config.yaml.age`（agenix），activation 解密到
  `/run/agenix/mihomo-config`，systemd 通过 `LoadCredential` 读取；明文不进
  Nix store。修改：

  ```bash
  cd secrets
  sudo "$(command -v agenix)" -e mihomo-config.yaml.age -i /var/lib/age/mesh-keys.txt
  ```

  保存后 `nh os switch`，secret 变化会触发 mihomo 重启。
- geodata（`geoip.dat`、`geosite.dat`、`country.mmdb`、`GeoLite2-ASN.mmdb`）
  全部固定走 jsDelivr 的 `meta-rules-dat@release` 镜像，不再直连 GitHub；
  `geo-auto-update: true`，每 24h 更新。jsDelivr 不可达时仍可手动把 dat
  放到 `/var/lib/private/mihomo/` 并 `chmod 666`（DynamicUser 无法覆盖 root
  只读文件）。age key 缺失时 secret 不会解密，服务通过 `ConditionPathExists`
  安静跳过。
- 服务以 `DynamicUser` 运行，状态目录 `/var/lib/private/mihomo`；配置里的
  `./providers/...` 相对于该目录。TUN 需要 `CAP_NET_ADMIN`，
  `auto-detect-interface` 绑定物理网卡还需要 `CAP_NET_RAW`。
- 代理端口 `127.0.0.1:7890`，控制器 `127.0.0.1:9090`。

## 桌面/迁移对照

- **Neovim**：`init.lua` / `lua/config/*` 已迁移；DMS 的 Neovim 模板在种子
  设置中已开启，登录后生成 `colors/dms.lua` 和 lualine 主题。系统不再安装
  vim/gvim，启动器里只有 `nvim.desktop`。
- **kitty**：新建标签页 `Ctrl+Shift+T`，`Ctrl+T` 留给 zsh/fzf；新建窗口
  `Ctrl+Shift+N`。niri 26.04 支持 `ext-background-effect`，kitty 的
  `background_blur 32` 直接生效。
- **Qt**：安装 `qtengine` 并设置 `QT_QPA_PLATFORMTHEME=qtengine`；DMS 生成
  `~/.config/qtengine/config.json`。
- **图标**：DMS 是统一入口，种子使用 Papirus-Dark / Papirus-Light；Nix 安装
  `papirus-icon-theme`、`glib`、`gsettings-desktop-schemas`，并把 schema
  路径加入 `XDG_DATA_DIRS`。不建议让 Nix 接管整个 `settings.json`，否则
  DMS 无法在 GTK/Qt/Quickshell 之间统一应用，GUI 也会只读。
- **Rime**：`fcitx5-rime` 合并万象拼音（取代 rime-ice），通过
  `~/.local/share/fcitx5/rime/default.custom.yaml`
  （`__include: wanxiang_suggested_default:/`）启用；首次登录后部署。换方案
  后原 `rime_ice.userdb` 的自造词不会带入 `wanxiang.userdb`。


## 真机与验证（wujie14）

| 部件 | 型号 | 当前支持 |
|---|---|---|
| 机型 | MECHREVO 无界14 GX4HRXL | 通用 x86_64 |
| CPU | AMD Ryzen 7 8845HS | `linuxPackages_6_18`（6.18 LTS）+ amd-ucode |
| GPU | Radeon 780M（HawkPoint） | `amdgpu` + Mesa |
| 内存 | 16 GiB | zram `min(RAM/2, 8 GiB)`，实际约 7.5 GiB |
| 存储 | Topmore Aquarius 2.05T（NixOS）、YMTC PC300 1T（Windows） | LUKS2 + btrfs |
| 有线网卡 | Motorcomm YT6801 | 内核 `dwmac-motorcomm`（真机 `lspci` 当前未枚举到，可能随配置变体） |
| 无线/蓝牙 | Intel AX200 | `iwlwifi` + 固件 |
| 声卡 | AMD ACP / HD Audio（Conexant SN6140） | SOF 固件 + PipeWire |
| 触摸板 | PixArt 093A:0255（UNIW0001:00，I2C-HID） | **钉 6.18 LTS**：7.3.8 上卡顿（见下） |

当前系统 27.05.20261206（unstable）/ 内核 **6.18.67**（`pkgs.linuxPackages_6_18`）；
systemd-boot 已安装，
Secure Boot 关闭，TPM 2.0 可用。Topmore 上是 LUKS2 + btrfs，YMTC 上的
Windows 保留。两块 NVMe 在 live 与安装后可能互换，配置用 by-id/PARTLABEL。
mihomo、EasyTier（`easytier0`，10.126.126.1/24）当前均在运行；此前已验证
niri/DMS、PipeWire、摄像头和传感器正常；zram 约 7.5 GiB。本机 EC 未暴露
`charge_control_end_threshold`，DMS 的电池充电上限不会生效。更早的
live/安装验证记录（2026-11-23，26.05/26.11）保留在 git 历史中。

**内核钉 6.18 的原因（触摸板，2026-12-14）**：模板默认 `linuxPackages_latest`
（7.3.8）下，本机触摸板 `UNIW0001:00 093A:0255` 光标明显卡顿；journal 里
`libinput error: ... Touch jump detected and discarded`（libinput 1.31 对
`tp_detect_jumps()` 的单帧 >20mm 位移整帧丢弃，该日志限流 5 条/24h）。
已排除配置因素（删光 niri/DMS 触摸板配置仍卡）；驱动链 `i2c_hid_acpi →
hid-multitouch`，内核 quirk 两个版本都有 `MT_CLS_WIN_8_KEEP_LATENCY_ON_CLOSE`。
A/B 换 6.18.67 后流畅，故钉在 6.18。7.3.8 官方 changelog 无相关修复，
同期仅有 i2c-designware 超时/恢复重构与 ACPI PM 改动（后者 7.3.8 已知会让
部分 I2C-HID 触摸板 probe 失败，但本机无 ACPI power resource，症状也不同）。
`hosts/wujie14/hardware.nix` 里已写明；重新安装会从 `hosts/0_template`
重新生成该文件，需手动改回 `pkgs.linuxPackages_6_18`。

> 该 host 已在 2026-12 删除（机器不再是 NixOS）。现在仅剩的 `t14` 也钉同一
> 个 6.18 LTS（`hosts/t14/hardware.nix`，现为 6.18.67），理由同上并避开 7.3.8
> 的 i2c-hid/ACPI PM 回归；等 7.x 修好后再重测改回 `linuxPackages_latest`。

如果 Rime 没有加载万象拼音（例如旧系统还留着 rime-ice 的 `build/` 部署）：

```bash
rm -rf ~/.local/share/fcitx5/rime/build
systemctl --user restart app-org.fcitx.Fcitx5@autostart.service
```

