# 用户环境

用户环境配置与 wujie 真机记录，从 README 迁出。快速上手见 [README](../README.md)。


> AI 工具（pi / herdr）与 gnome-keyring 只在 desktop profile 安装；headless
> 不加载 `home/wzy/ai.nix`，也不启用 keyring。claude-code 已移除。

## AI 密钥（gnome-keyring，仅 desktop profile）

- Claude Code 已从配置中移除（`home/wzy/claude.nix`、`claude-code` 包与
  unfree 白名单均已删除）；当前 AI 工具为 pi / herdr。
- API key 存 **gnome-keyring**，pi 在 `~/.pi/agent/auth.json` 里用
  `!secret-tool lookup provider <name>` 动态读取；不进 Nix store、仓库、
  shell 环境。provider：`deepseek`、`minimax`、`mimo`。
- 新机器录入（桌面终端，交互式输入，不留 shell 历史）：

  ```bash
  secret-tool store --label='DeepSeek' provider deepseek
  secret-tool store --label='MiniMax'  provider minimax
  secret-tool store --label='MiMo'     provider mimo
  ```

- 验证：`secret-tool lookup provider deepseek >/dev/null && echo KEY-OK`。

> keyring 只在图形登录（login PAM；greetd 通过 `include login` 继承）时自动解锁；纯 SSH 场景需要指向
> 用户会话的 DBus，例如先
> `export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"`，
> 再 `printf '%s' '<登录密码>' | gnome-keyring-daemon --unlock`。
> 在 home 目录启动 pi 时信任只持续当前会话（设计如此），请在项目目录启动。

## Winc（取代 VS Code）

- 已删除 `vscode`（及 `home/wzy/vscode.nix` 的 argv.json 激活脚本、
  `allowUnfreePackages` 里的 `vscode`），改用 **Winc**
  （<https://github.com/DEEIX-AI/Winc>，GPL-3.0-or-later，Rust + CPUI）。
- Winc 官方无 Nix 支持，也没有 nixpkgs 包；`home/wzy/winc.nix` 改用官方
  AppImage（`~/.local/share/winc/Winc.AppImage`，0.4.0 作为首次播种版本），
  经 NixOS `programs.appimage`（appimage-run + binfmt）解包运行，不依赖
  FUSE；.desktop / 图标 / MIME 由 Home Manager 声明式安装。
- 升级：直接用 Winc 应用内更新（签名校验后下载新 AppImage，原子替换
  `~/.local/share/winc/Winc.AppImage`），不需要改配置、不需要 `nh os switch`。
  只有删掉本地 AppImage 或换新机器时才会重新播种；想重新播种就删掉该文件再
  `nh os switch`。不要把 AppImage 放进 Nix store（只读，应用内更新会失败）。
- 首次启动会走设置页（主题/语言/模块）；字体跟系统 fontconfig 走。

## pi / herdr / 工具链（仅 desktop profile）

- **Noctalia 插件**：通过 Noctalia 设置里的插件管理或内置插件仓库安装；
  当前未启用额外插件。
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
- Node 工具链由 fnm 管理，Nix 只装 fnm 本身；Rust 不装全局也不用 rustup，
  编译器由各项目的 flake devShell 提供（如 `.#loom`：rustc/cargo/clippy/
  rustfmt/rust-analyzer）；临时编译用 `nix shell nixpkgs#rustc nixpkgs#cargo`。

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

- **Neovim**：`init.lua` / `lua/config/*` 已迁移；主题使用 base46 内置
  `base46-catppuccin`（与 Noctalia 一致），不再依赖桌面环境生成主题文件。
  系统不再安装 vim/gvim，启动器里只有 `nvim.desktop`。
- **kitty**：新建标签页 `Ctrl+Shift+T`，`Ctrl+T` 留给 zsh/fzf；新建窗口
  `Ctrl+Shift+N`。Umbriel 支持 `ext-background-effect-v1`，kitty 的
  `background_blur 32` 直接生效。
- **Qt**：由 Home Manager 的 `qt` 模块生成 `qt6ct/qt6ct.conf`（`QT_QPA_PLATFORMTHEME=qt6ct`
  由 Umbriel environment 与 HM sessionVariables 设置），配色方案路径指向
  Noctalia 模板写入的 `qt6ct/colors/noctalia.conf`；不再安装 `qtengine` 或依赖
  DMS 生成的配色。
- **图标/GTK**：Nix 安装 `adw-gtk3`、`papirus-icon-theme`、`glib`、
  `gsettings-desktop-schemas`，并把 schema 路径加入 `XDG_DATA_DIRS`；
  Home Manager 声明 GTK 主题 `adw-gtk3-dark`、图标 `Papirus-Dark`。
- **Noctalia**：`home/wzy/noctalia.nix` 声明式生成只读
  `~/.config/noctalia/config.toml`；设置页改动写入
  `~/.local/state/noctalia/settings.toml`（优先级更高），需要固化时抄回
  `home/wzy/noctalia.nix` 并 `nh os switch`。模板用 `theme.templates.user.*`
  把 palette 写入各应用可写的片段文件（kitty/GTK/Qt/Umbriel/btop），主配置由
  HM 模块 include/import，不用模板自带 post_hook；改完可用
  `noctalia msg templates-apply` 重渲染。
- **Umbriel**：`home/wzy/umbriel.nix` 经 Home Manager 的 `programs.umbriel`
  生成只读 `~/.config/umbriel/config.toml`；配置支持热重载，改完
  `nh os switch` 后在会话里 `umbriel config validate` 检查。
- **Rime**：`fcitx5-rime` 合并万象拼音（取代 rime-ice），通过
  `~/.local/share/fcitx5/rime/default.custom.yaml`
  （`__include: wanxiang_suggested_default:/`）启用；首次登录后部署。换方案
  后原 `rime_ice.userdb` 的自造词不会带入 `wanxiang.userdb`。


## 真机与验证（wujie）

| 部件 | 型号 | 当前支持 |
|---|---|---|
| 机型 | MECHREVO 无界 14（GX4HRXL） | 通用 x86_64 |
| CPU | AMD Ryzen 7 8845HS | CachyOS 内核 zen4 优化 + amd-ucode |
| GPU | Radeon 780M（HawkPoint） | `amdgpu` + Mesa |
| 内存 | 16 GiB | zram `min(RAM/2, 8 GiB)`，实际约 7.5 GiB |
| 存储 | YMTC PC300 1T（NixOS，LUKS2 + btrfs，ESP 1 GiB）；Topmore Aquarius 1.9T 当前未使用 | LUKS2 + btrfs |
| 有线网卡 | Motorcomm YT6801 | 内核 `dwmac-motorcomm`（真机 `lspci` 当前未枚举到，可能随配置变体） |
| 无线/蓝牙 | Intel AX200 | `iwlwifi` + 固件 |
| 声卡 | AMD ACP / HD Audio（Conexant SN6140） | SOF 固件 + PipeWire |
| 触摸板 | PixArt 093A:0255（UNIW0001:00，I2C-HID） | 当前 CachyOS BORE zen4 正常 |

当前系统 27.05 unstable / 默认内核 `linuxPackages-cachyos-bore-zen4`（7.4.0-cachyos，
BORE 调度 + znver4）；Limine generation 子菜单可切 `CachyOS-LTS`
（`linuxPackages-cachyos-lts-zen4`，6.18.69-cachyos）。引导为 Limine（Catppuccin
官方 Macchiato 主题），Plymouth 为 Swiss（Macchiato 重着色），静默启动 +
generation 回滚（最多 4 代）。Secure Boot 关闭，TPM 2.0 可用。mihomo、
EasyTier（`easytier0`，10.126.126.4/24）均在运行；Umbriel/Noctalia、PipeWire、摄像头、
传感器正常；zram 约 7.5 GiB。本机 EC 未暴露 `charge_control_end_threshold`，
电池充电上限不会生效。

**历史记录**：早期在统一内核上遇到过触摸板 `093A:0255` 卡顿，当时临时钉过
6.18 LTS；现在用 CachyOS BORE + zen4 内核正常，若未来新内核出现回归可先切 LTS。
两块 NVMe 在 live 与安装后可能互换，配置用 by-id/PARTLABEL。

如果 Rime 没有加载万象拼音（例如旧系统还留着 rime-ice 的 `build/` 部署）：

```bash
rm -rf ~/.local/share/fcitx5/rime/build
systemctl --user restart app-org.fcitx.Fcitx5@autostart.service
```

