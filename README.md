# Loom

> weave your system —— 把磁盘、配置、密钥……编织成一台可用的系统。

Loom 是 [nixos-config](https://github.com/zhiying-326/nixos-config) 安装器的
**ratatui 前端**，用来替代 gum TUI。用 Rust 写，练手 ratatui，同时给安装过程
更好的体验（安装进度面板：步骤清单 + 进度条 + 滚动日志，不再交还终端干等）。

## 定位（明确边界）

- **只做 nixos-config 的安装前端**，不做"通用安装器"，不接其他配置，不支持 Arch。
- 新功能与 nixos-config 仓库**协同改动**（前端 + 后端协议一起演进）。
- NixOS 配置高度私人化，"适配任意 flake"是伪命题；Loom 的复用性体现在
  前端/协议层，而非吞下任意配置。

## 架构

```text
Loom（本仓库，ratatui 前端）
  ├─ 问卷渲染 / 即时校验 / 密码掩码 / 进度面板
  └─ 通过后端协议调用 ↓

nixos-config/installer/backend.sh（NixOS 后端，bash）
  ├─ list-disks --json        候选磁盘
  ├─ validate --config FILE   权威校验（复用安装期校验函数）
  └─ --config FILE --yes-erase --progress
                              执行安装，stdout 流式 JSONL 进度事件
```

密码只走 `INSTALLER_*_PASSWORD` 环境变量（`Zeroizing<String>`），配置 JSON 不含密码。

## 后端协议

| 命令 | 输出 |
|---|---|
| `backend.sh list-disks --json` | `[{path,size,model,serial}]` |
| `backend.sh validate --config FILE` | `{ok, errors:[{field,msg}]}` |
| `backend.sh --config FILE --yes-erase --progress` | 执行安装，stdout 流式 JSONL：`{type:step,id,label,state}` / `{type:log,line}` / `{type:done,ok,msg}`；step state = start/done/skip/fail |

安装期间 TUI 不退出：工作线程读 JSONL，UI 渲染步骤清单 + 进度条 + 日志。
失败时停留在进度面板供排查（✗ 步骤 + 错误日志），成功后才进 Done（reboot 提示）。

## 运行

```bash
nix develop -c cargo run                 # 默认后端 ~/nixos-config/installer/backend.sh
nix build .#loom-static                  # 全静态 musl 二进制，任意 live ISO 直接跑
```

live ISO 上最简入口（nixos-config 仓库携带本项目的静态二进制，前后端同 commit）：

```bash
curl -fsSL https://zhiying-326.github.io/nix | sudo bash -s -- --loom
```

手动跑：`nix develop .#installer-lean -c loom-static --backend …/backend.sh`
（低内存 live 环境用精简 shell，避免撑爆 /nix/store tmpfs）。

## 路线

- [x] **M1** 问卷流程替代 gum（已 VM 端到端验证：loomvm，LUKS+btrfs）
- [x] **M2** 安装进度面板（JSONL 事件 + 步骤清单 + 进度条 + 日志，与仓库后端协同；
      无头冒烟 + VM 真安装端到端通过：loomvm，LUKS+btrfs，装完可启动）

## 开发 / 验证

```bash
cargo fmt && cargo clippy --all-targets -- -D warnings && cargo test
nix build && nix flake check --no-build
cargo build && python3 scripts/smoke-drive.py          # 无头全流程冒烟（假后端）
python3 scripts/smoke-drive.py --fail                  # 失败路径：面板停留 + 错误日志
```

测试靶：`~/Projects/nixos-minimal`（nixos-config 结构精简版，装得快）+
libvirt VM `loom-test`（UEFI/KVM/OpenGL，见 `~/VMs`）。
