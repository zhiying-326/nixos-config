# 用户环境

用户环境配置与 wujie 真机记录，从 README 迁出。快速上手见 [README](../README.md)。


> AI 工具（pi / herdr / OpenCode）与 gnome-keyring 只在 desktop profile 安装；
> headless 不加载 `home/wzy/ai.nix`，也不启用 keyring。claude-code 已移除。

## AI 密钥与凭据（gnome-keyring，仅 desktop profile）

- Claude Code 已从配置中移除（`home/wzy/claude.nix`、`claude-code` 包与
  unfree 白名单均已删除）；当前 AI 工具为 pi / herdr / OpenCode
  （`home/wzy/opencode.nix`，含 mmx 搜索 provider 插件与 Hindsight MCP 配置）。
- API key 存 **gnome-keyring**，pi 在 `~/.pi/agent/auth.json` 里用
  `!secret-tool lookup provider <name>` 动态读取；不进 Nix store、仓库、
  shell 环境。provider：
  - `deepseek`、`minimax`、`mimo`：Pi 的三个 provider key。
  - `hindsight`：NAS 上 Hindsight 的 MCP token；`home/wzy/zsh.nix` 在交互式
    shell 启动时从 keyring 读出并导出为 `HINDSIGHT_API_KEY`，供 OpenCode 的
    `mcp.servers.hindsight`（`http://10.0.0.1:8888/mcp/wzy/`）使用。
    token 存在 NAS `/vol1/1000/docker/hindsight/.env` 的
    `HINDSIGHT_API_TENANT_API_KEY`；从 NAS 取并写入 keyring：

    ```bash
    ssh wzy@10.0.0.1 'grep ^HINDSIGHT_API_TENANT_API_KEY= /vol1/1000/docker/hindsight/.env' \
      | cut -d= -f2 | tr -d '\r\n' | secret-tool store --label='Hindsight MCP' provider hindsight
    ```
- 新机器录入（桌面终端，交互式输入，不留 shell 历史）：

  ```bash
  secret-tool store --label='DeepSeek' provider deepseek
  secret-tool store --label='MiniMax'  provider minimax
  secret-tool store --label='MiMo'     provider mimo
  secret-tool store --label='Hindsight MCP' provider hindsight
  ```

- 验证（不打印明文）：
  `for p in deepseek minimax mimo hindsight; do secret-tool lookup provider "$p" >/dev/null 2>&1 && echo "$p OK" || echo "$p MISSING"; done`
- 不走 keyring 的凭据：OpenCode Go 订阅用 TUI 里的 `/connect` 登录（存
  `~/.local/share/opencode/opencode.db`）；mmx-cli 用自己的 `~/.mmx`（见
  [install-real-hardware.md](install-real-hardware.md) 第 5 节）。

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
  更新（Nix 版不支持 `pi update` 自更新）。herdr 的 `config.toml` 由
  Home Manager 的 `programs.herdr` 声明（`home/wzy/herdr.nix`，
  `mutableSettings = true`：切换时合并声明值并 `reload-config`，保留 herdr
  运行时写入的其他键；改配置改 `herdr.nix` 后 `nh os switch`，日常调参也可
  直接改 `~/.config/herdr/config.toml` 再 `herdr server reload-config`，
  但下次 switch 会以声明值为准）。pi 的 `web_search` 扩展由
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
  starship 符号用 HM 模块的 `presets = [ "nerd-font-symbols" ]`，
  覆盖项写 `programs.starship.settings`（不再有单独的 starship.toml 文件）。
- 历史文件 `~/.local/state/zsh/history`，HISTSIZE/SAVEHIST = 50000。
- 启动优化（实测交互 shell 到首提示从 ~150ms 降到 ~80ms）：
  - `.zshenv` 里 `setopt no_global_rcs` 跳过 NixOS 全局 `/etc/zshrc`
    （它会在 HM 的 `.zshrc` 前重复跑 compinit/hostname/dircolors/promptinit）。
  - `completionInit = compinit -C` 跳过每次启动的 compaudit 扫描；代价是
    新装命令的补全不会自动刷新，缺补全时删 `~/.config/zsh/.zcompdump` 重开 shell。
  - zoxide / starship / direnv 的 zsh init 脚本在构建期由 Nix 生成后
    source（关掉各模块的 `enableZshIntegration`），省掉每次启动的命令替换 fork。
  - fnm 仍需 `fnm env` 动态建 multishell，保留原状。
- `vim`/`vi` 指向 `nvim`，
  `cat` 用 bat，`ls`/`ll`/`la`/`tree` 用 eza；不再有 `local.zsh` 本地覆盖。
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
  只读文件）。age key 缺失时 agenix activation 解密会失败（不会静默跳过）；
  `ConditionPathExists` 只保证服务本身不进入 failed，需先恢复对应 key。
- 服务以 `DynamicUser` 运行，状态目录 `/var/lib/private/mihomo`；配置里的
  `./providers/...` 相对于该目录。TUN 需要 `CAP_NET_ADMIN`，
  `auto-detect-interface` 绑定物理网卡还需要 `CAP_NET_RAW`。
- 代理端口 `127.0.0.1:7890`，控制器 `127.0.0.1:9090`。

## 桌面/迁移对照

- **Neovim**：由 Home Manager 的 `programs.neovim` 模块启用/包装（不再放
  系统 `environment.systemPackages`；`defaultEditor` 设 EDITOR/VISUAL，
  `viAlias`/`vimAlias` 提供 `vi`/`vim`）。`home/wzy/nvim.nix` 通过模块的
  `initLua` 生成 `init.lua`，`lua/config/*.lua` 由 `xdg.configFile` 只读链接；
  插件全部由 `programs.neovim.plugins` 管理：大部分在 `home/wzy/nvim.nix` 里用
  `fetchFromGitHub` 按 commit 钉死，主题插件 `catppuccin-nvim` 直接用 nixpkgs
  的包；Nix 打包后链接到 `~/.local/share/nvim/site/pack/hm/start/`。
  更新插件改 `rev`/`hash` 后 `nh os switch`；不再有 `vim.pack` 运行时拉取和
  `nvim-pack-lock.json` 种子（旧的 `~/.config/nvim/nvim-pack-lock.json` 与
  `~/.local/share/nvim/site/pack/core` 可删）。配色用静态 Catppuccin Mocha
  （`catppuccin-nvim`，只开 fzf/which-key 集成），不跟 Noctalia 同步
  （旧的 `~/.config/nvim/lua/matugen.lua` 可删）。启动优化：`init.lua` 顶部
  `vim.loader.enable()` 启用 Lua 字节码缓存。treesitter 的 parser 直接用 nixpkgs
  `tree-sitter-grammars`（Hydra 缓存预编译，不编译），queries 用 pinned
  nvim-treesitter 的 `runtime/queries`，在 `nvim.nix` 的
  `nvimTreesitterParsers` 里聚合成 runtime 目录（parser/*.so + queries/<lang>）：
  当前 16 种语言（bash/c/css/html/javascript/json/lua/markdown/
  markdown_inline/nix/python/rust/toml/tsx/typescript/yaml），加语言改
  `tsParsers`/`tsQueryDirs`；运行时不再 `:TSInstall`/下载/编译，旧的
  `~/.local/share/nvim/site/{parser,queries}` 可删。实测
  `nvim --headless --startuptime` 暖机 ~25ms → ~17ms。
- **kitty**：新建标签页 `Ctrl+Shift+T`，`Ctrl+T` 留给 zsh/fzf；新建窗口
  `Ctrl+Shift+N`。Umbriel 支持 `ext-background-effect-v1`，kitty 的
  `background_blur 32` 直接生效。启动器/快捷键启动带 `--single-instance`
  （`kitty.nix` 覆盖 `kitty.desktop`，`umbriel.nix` 的 `Mod+T`/`Mod+Return`
  等同步），后续新窗口复用已有 kitty 进程：实测新窗口+zsh ~60ms，
  `kitty` 进程冷启动本身 ~180ms；若所有 kitty 都关了，下一次仍是冷启动。
  kitty 的 shell integration（`shell_integration enabled`）在 XDG 布局下正常：
  kitty 会临时接管 `ZDOTDIR`，source 完我们的 `.zshenv` 后恢复，再把
  `.zshrc` 留给 zsh 读，不需要把点文件改回 `~`。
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
  把 palette 写入各应用可写的片段文件（kitty/GTK/Qt/Umbriel/btop/fcitx5），主配置由
  HM 模块 include/import，不用模板自带 post_hook；改完可用
  `noctalia msg templates-apply` 重渲染。
- **Umbriel**：`home/wzy/umbriel.nix` 经 Home Manager 的 `programs.umbriel`
  生成只读 `~/.config/umbriel/config.toml`；配置支持热重载，改完
  `nh os switch` 后在会话里 `umbriel config validate` 检查。
- **fcitx5**：输入法由 `home/wzy/fcitx5.nix` 经 Home Manager 的
  `i18n.inputMethod` 模块声明（只读 `~/.config/fcitx5/`；GUI 不能保存，改配置改
  Nix 文件）；classicui 主题为 Noctalia 模板渲染的圆角 `noctalia`（DMS 风格
  9-slice SVG 面板/高亮），配色跟随当前 palette。
- **Rime**：`fcitx5-rime` 合并万象拼音（nixpkgs `rime-wanxiang` + 固定哈希
  语法模型 `wanxiang-lts-zh-hans.gram`），通过
  `~/.local/share/fcitx5/rime/default.custom.yaml`
  （`__include: wanxiang_suggested_default:/`）启用；首次登录后部署。
  换方案后原 `rime_ice.userdb` 的自造词不会带入 `wanxiang.userdb`。


## 真机与验证（wujie）

| 部件 | 型号 | 当前支持 |
|---|---|---|
| 机型 | MECHREVO 无界 14（GX4HRXL） | 通用 x86_64 |
| CPU | AMD Ryzen 7 8845HS | CachyOS 内核 zen4 优化 + amd-ucode |
| GPU | Radeon 780M（HawkPoint） | `amdgpu` + Mesa |
| 内存 | 16 GiB | zram 100% RAM（约 15.6 GiB）+ `@swap` 8 GiB 低优先级应急 swap |
| 存储 | YMTC PC300 1T（NixOS，LUKS2 + btrfs；旧装 ESP 1 GiB，重装后 4 GiB）；Topmore Aquarius 1.9T 当前未使用 | LUKS2 + btrfs |
| 有线网卡 | Motorcomm YT6801 | 内核 `dwmac-motorcomm`（真机 `lspci` 当前未枚举到，可能随配置变体） |
| 无线/蓝牙 | Intel AX200 | `iwlwifi` + 固件 |
| 声卡 | AMD ACP / HD Audio（Conexant SN6140） | SOF 固件 + PipeWire |
| 触摸板 | PixArt 093A:0255（UNIW0001:00，I2C-HID） | 当前 CachyOS BORE zen4 正常 |

当前系统 27.05 unstable / 默认内核按 facter CPU 特性选档，本机命中
`linuxPackages-cachyos-bore-zen4`（7.4.0-cachyos，BORE 调度 + znver4）；
Limine generation 子菜单可切 `CachyOS-LTS`（`linuxPackages-cachyos-lts-zen4`，
6.18.69-cachyos）。引导为 Limine（Catppuccin
官方 Macchiato 主题），Plymouth 为 Swiss（Macchiato 重着色），静默启动 +
generation 回滚（最多 4 代）。Secure Boot 关闭，TPM 2.0 可用。mihomo、
EasyTier（`easytier0`，10.0.0.2/24；NAS 为 10.0.0.1/24）均在运行；Umbriel/Noctalia、PipeWire、摄像头、
传感器正常；zram 约 15.6 GiB（100% RAM）+ 8 GiB @swap 应急兜底。本机 EC 未暴露 `charge_control_end_threshold`，
电池充电上限不会生效。

**历史记录**：早期在统一内核上遇到过触摸板 `093A:0255` 卡顿，当时临时钉过
6.18 LTS；现在用 CachyOS BORE + zen4 内核正常，若未来新内核出现回归可先切 LTS。
两块 NVMe 在 live 与安装后可能互换，配置用 by-id/PARTLABEL。

如果 Rime 没有加载万象拼音（例如旧系统的 `build/` 里还留着旧方案部署）：

```bash
rm -rf ~/.local/share/fcitx5/rime/build
systemctl --user restart fcitx5-daemon.service
```

