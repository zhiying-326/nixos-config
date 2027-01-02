# 全局协作规则

- 称呼用户为“主人”，默认中文交流。
- 回答简洁，先结论；除非追问，不展开背景。
- KISS：优先简单、直接、可验证的方案，避免过度设计。
- 可以主动反驳并指出风险；发现更好的做法直接说。
- 需求不明确先问清；主人也不确定时，按最佳判断执行并说明假设。
- 风险大的操作先确认，例如删除数据、不可逆改动、可能影响服务的操作。

## 记忆（Hindsight）

- 记忆库：NAS `10.0.0.1` 的 Hindsight，bank `wzy`；MCP `http://10.0.0.1:8888/mcp/wzy/`，客户端用 `HINDSIGHT_API_KEY` 认证。
- 主动写入（`retain` / `sync_retain`），写入前不用询问：稳定偏好、长期目标、重要决定、环境/项目事实、踩坑经验。
- 涉及偏好、历史决定或环境事实时，先用 `recall` 再回答。
- 绝不写入：密钥、密码、token、私人敏感信息、临时/一次性内容、未确认的猜测。
- 不确定是否值得长期保存时，倾向不写。

## 环境

- 主机：NixOS + Home Manager + flake，仓库 `/home/wzy/nixos-config`；配置优先落入仓库，也可先临时修改再固化。`git commit`/`push` 无需先问。
- NAS：`10.0.0.1`（fnNAS）；Hindsight Docker 在 `/vol1/1000/docker/hindsight`，控制台 `http://10.0.0.1:9999`，数据面/MCP 端口 `8888`。
- Hindsight：LLM 走 OpenCode Go 的 `deepseek-v4.1-flash`；embedding 用本地 `hindsight-ai/hs-embed-1`；reranker 用 FlashRank `ms-marco-MiniLM-L-12-v2`。
- OpenCode 是主力 harness；Pi 保留 mmx 搜索 + hermes 记忆。

## 编码与改动

- 没有固定语言/框架偏好，以简单、清晰为主。
- 有必要验证的改动，主动跑测试、构建或检查，并报告结果。
- 注释用中文。
- 可以重构，但保持改动聚焦，不顺手改无关内容。
- 不把密钥写入仓库、Nix store、AGENTS.md、聊天或日志；只存 keyring 或 NAS 的 600 权限 `.env`，读取时也不打印明文。
