/**
 * mmx Web Search provider for OpenCode (V2 plugin API).
 *
 * 把 OpenCode 内置 `websearch` 工具的后端注册为 mmx：
 *   mmx search query --q <query> --output json --quiet --non-interactive
 *
 * 认证沿用 mmx 自己的 ~/.mmx（与 Pi 的 web_search 扩展一致），无需额外 key。
 * 由 nixos-config 管理（home/wzy/ai/opencode.nix 链接到 ~/.config/opencode/plugins/）。
 * 依赖 OpenCode v2 的 ctx.websearch.transform；改完 `opencode service restart`
 * / `/reload` 生效。若 mmx 不在 server PATH 上，设置 MMX_BIN。
 */

import { execFile } from "node:child_process";
import { constants } from "node:fs";
import { access, readdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { Plugin } from "@opencode/plugin";

const execFileAsync = promisify(execFile);

interface MmxCommand {
	command: string;
	prefix: string[];
}

let mmxCached: MmxCommand | undefined;

/** 优先 MMX_BIN/PATH 上的 mmx；找不到时回退到 fnm 的 alias/安装目录（同 pi.nix 的解析）。 */
async function resolveMmx(): Promise<MmxCommand> {
	if (mmxCached) return mmxCached;

	const fromEnv = process.env.MMX_BIN;
	if (fromEnv) {
		return (mmxCached = { command: fromEnv, prefix: [] });
	}

	try {
		const { stdout } = await execFileAsync("mmx", ["--version"], { timeout: 15_000 });
		if (stdout.trim()) return (mmxCached = { command: "mmx", prefix: [] });
	} catch {
		// not on PATH — fall through
	}

	const alias = join(homedir(), ".local/share/fnm/aliases/default/bin/mmx");
	try {
		await access(alias, constants.X_OK);
		return (mmxCached = { command: alias, prefix: [] });
	} catch {
		// no alias
	}

	const base = join(homedir(), ".local/share/fnm/node-versions");
	let versions: string[] = [];
	try {
		versions = await readdir(base);
	} catch {
		// no fnm directory
	}
	for (const v of versions.sort().reverse()) {
		const dir = join(base, v, "installation");
		const node = join(dir, "bin/node");
		const entry = join(dir, "lib/node_modules/mmx-cli/dist/mmx.mjs");
		try {
			await access(node, constants.X_OK);
			await access(entry, constants.R_OK);
			return (mmxCached = { command: node, prefix: [entry] });
		} catch {
			// try next version
		}
	}

	throw new Error("mmx CLI not found. Install with: npm install -g mmx-cli (or set MMX_BIN).");
}

interface OrganicResult {
	title?: string;
	link?: string;
	snippet?: string;
}

interface WebSearchResult {
	url: string;
	title?: string;
	content?: string;
	time: { published?: number };
}

async function searchMmx(query: string, signal?: AbortSignal): Promise<WebSearchResult[]> {
	const cmd = await resolveMmx();
	const args = [
		...cmd.prefix,
		"search",
		"query",
		"--q",
		query,
		"--output",
		"json",
		"--quiet",
		"--non-interactive",
		"--no-color",
		"--timeout",
		"60",
	];

	let stdout: string;
	try {
		const res = await execFileAsync(cmd.command, args, {
			timeout: 75_000,
			maxBuffer: 8 * 1024 * 1024,
			...(signal ? { signal } : {}),
		});
		stdout = res.stdout;
	} catch (err: any) {
		if (signal?.aborted) throw err;
		const stderr = (err?.stderr ?? "").toString().trim().slice(0, 500);
		const code = typeof err?.code === "number" ? ` (exit ${err.code})` : "";
		throw new Error(`mmx search failed${code}${stderr ? `: ${stderr}` : ""}`);
	}

	let parsed: any;
	try {
		parsed = JSON.parse(stdout);
	} catch {
		throw new Error(`mmx search: could not parse JSON output: ${stdout.slice(0, 200)}`);
	}

	const baseResp = parsed?.base_resp;
	if (baseResp && baseResp.status_code !== 0) {
		throw new Error(
			`mmx search API error ${baseResp.status_code}: ${baseResp.status_msg ?? "unknown"}`,
		);
	}

	const organic: OrganicResult[] = Array.isArray(parsed?.organic) ? parsed.organic : [];
	return organic
		.filter((r) => typeof r?.link === "string" && r.link.length > 0)
		.map((r) => ({
			url: r.link as string,
			title: r.title ?? "",
			content: r.snippet ?? undefined,
			// mmx 结果没有结构化时间戳；time 是 OpenCode 结果形状的必填字段
			time: {},
		}));
}

export default Plugin.define({
	id: "local.mmx-websearch",
	async setup(ctx) {
		await ctx.websearch.transform((editor) => {
			editor.add({
				id: "mmx",
				name: "MiniMax (mmx)",
				execute: async ({ query }, { signal }) => searchMmx(query, signal),
			});
			editor.default.set("mmx");
		});
	},
});
