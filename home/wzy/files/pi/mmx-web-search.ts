/**
 * mmx Web Search — pi 的默认网页搜索工具。
 *
 * 注册全局 `web_search` 工具，底层调用 mmx-cli：
 *   mmx search query --q <query> --output json --quiet --non-interactive
 *
 * 由 nixos-config 管理（home/wzy/ai/pi.nix 链接到 ~/.pi/agent/extensions/），
 * 自动发现、所有项目生效；改动后 nh os switch，再在 pi 里 /reload。
 * 认证沿用 mmx 自己的配置（~/.mmx/config.json 或 OAuth），无需在此配置 key。
 */

import { constants } from "node:fs";
import { access, mkdtemp, readdir, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import {
	DEFAULT_MAX_BYTES,
	DEFAULT_MAX_LINES,
	formatSize,
	type TruncationResult,
	truncateHead,
	withFileMutationQueue,
} from "@earendil-works/pi-coding-agent";
import { Text } from "@earendil-works/pi-tui";
import { Type } from "typebox";

const webSearchSchema = Type.Object({
	query: Type.String({
		description:
			"Search query. The API returns at most 10 results and has no pagination; refine the query to get different results.",
	}),
});

interface SearchResult {
	title: string;
	link: string;
	snippet?: string;
	date?: string;
}

interface WebSearchDetails {
	query: string;
	resultCount: number;
	results: SearchResult[];
	error?: string;
	truncation?: TruncationResult;
	fullOutputPath?: string;
}

// mmx 退出码 → 给模型的提示（见 mmx-cli skill 的 Exit Codes）
const EXIT_HINTS: Record<number, string> = {
	2: "Usage error (bad flags/arguments).",
	3: "Authentication error. Run: mmx auth login --api-key <key> (or: mmx auth status).",
	4: "Quota exceeded. Check: mmx quota show.",
	5: "Request timed out. Retry or simplify the query.",
	6: "Network error. Check connectivity / --region.",
	10: "Content filter triggered. Rephrase the query.",
};

type MmxCommand = { command: string; prefix: string[] };
let mmxCached: MmxCommand | undefined;

/** 优先用 PATH 上的 mmx；找不到时回退到 fnm 安装目录（用配套 node 直接跑入口脚本）。 */
async function resolveMmx(pi: ExtensionAPI): Promise<MmxCommand> {
	if (mmxCached) return mmxCached;
	try {
		const probe = await pi.exec("mmx", ["--version"], { timeout: 15_000 });
		if (probe.code === 0) return (mmxCached = { command: "mmx", prefix: [] });
	} catch {
		// not on PATH — fall through to fnm lookup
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
	throw new Error("mmx CLI not found. Install it with: npm install -g mmx-cli");
}

function formatResults(query: string, results: SearchResult[]): string {
	const lines = [`Web results for "${query}" (${results.length}):`, ""];
	results.forEach((r, i) => {
		lines.push(`${i + 1}. ${r.title || "(untitled)"}`);
		lines.push(`   Link: ${r.link}`);
		if (r.date) lines.push(`   Date: ${r.date}`);
		if (r.snippet) lines.push(`   ${r.snippet.trim().replace(/\s*\n\s*/g, " ")}`);
		lines.push("");
	});
	return lines.join("\n");
}

export default function (pi: ExtensionAPI) {
	pi.registerTool({
		name: "web_search",
		label: "Web Search (mmx)",
		description:
			"Search the web via MiniMax (mmx CLI). Returns up to 10 results with title, link, snippet and date. " +
			"No pagination — refine the query to see different results. " +
			`Output is truncated to ${DEFAULT_MAX_LINES} lines or ${formatSize(DEFAULT_MAX_BYTES)} (whichever is hit first); ` +
			"if truncated, the full output is saved to a temp file.",
		promptSnippet: "Search the web via MiniMax (mmx CLI)",
		promptGuidelines: [
			"Use web_search as the default tool for web searches and current-information lookups.",
		],
		parameters: webSearchSchema,
		annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: false, openWorldHint: true },

		async execute(_toolCallId, params, signal, _onUpdate, _ctx) {
			const query = params.query.trim();
			const details: WebSearchDetails = { query, resultCount: 0, results: [] };
			const fail = (text: string) => {
				details.error = text;
				return { content: [{ type: "text" as const, text }], details, isError: true };
			};

			if (!query) return fail("web_search: query must not be empty.");

			let cmd: MmxCommand;
			try {
				cmd = await resolveMmx(pi);
			} catch (err: any) {
				return fail(err.message);
			}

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
			const proc = await pi.exec(cmd.command, args, { signal, timeout: 75_000 });

			if (signal?.aborted) {
				return { content: [{ type: "text", text: "Search cancelled." }], details };
			}

			if (proc.code !== 0) {
				const hint = EXIT_HINTS[proc.code ?? 1];
				const output = (proc.stderr || proc.stdout || "").trim().slice(0, 2000);
				return fail(
					`web_search failed (mmx exit ${proc.code}${proc.killed ? ", killed" : ""}).` +
						(hint ? ` ${hint}` : "") +
						(output ? `\n${output}` : ""),
				);
			}

			let parsed: any;
			try {
				parsed = JSON.parse(proc.stdout);
			} catch {
				return fail(`web_search: could not parse mmx output as JSON:\n${proc.stdout.slice(0, 2000)}`);
			}

			const baseResp = parsed?.base_resp;
			if (baseResp && baseResp.status_code !== 0) {
				return fail(`web_search: API error ${baseResp.status_code}: ${baseResp.status_msg ?? "unknown"}`);
			}

			const results: SearchResult[] = Array.isArray(parsed?.organic) ? parsed.organic : [];
			details.results = results;
			details.resultCount = results.length;

			if (results.length === 0) {
				return {
					content: [
						{
							type: "text",
							text: `No web results for "${query}". The API returns at most 10 results and has no pagination; try rephrasing the query.`,
						},
					],
					details,
				};
			}

			const fullText = formatResults(query, results);
			const truncation = truncateHead(fullText, { maxLines: DEFAULT_MAX_LINES, maxBytes: DEFAULT_MAX_BYTES });
			let text = truncation.content;

			if (truncation.truncated) {
				const tempDir = await mkdtemp(join(tmpdir(), "pi-web-search-"));
				const tempFile = join(tempDir, "results.txt");
				await withFileMutationQueue(tempFile, async () => {
					await writeFile(tempFile, fullText, "utf8");
				});
				details.truncation = truncation;
				details.fullOutputPath = tempFile;
				text +=
					`\n\n[Output truncated: ${truncation.outputLines} of ${truncation.totalLines} lines` +
					` (${formatSize(truncation.outputBytes)} of ${formatSize(truncation.totalBytes)}).` +
					` Full output saved to: ${tempFile}]`;
			}

			return { content: [{ type: "text", text }], details };
		},

		renderCall(args, theme, context) {
			const text = (context.lastComponent as Text | undefined) ?? new Text("", 0, 0);
			const query = typeof args.query === "string" ? args.query : "";
			text.setText(theme.fg("toolTitle", theme.bold("web_search ")) + theme.fg("muted", query));
			return text;
		},

		renderResult(result, { expanded, isPartial }, theme, context) {
			if (isPartial) return new Text(theme.fg("warning", "Searching the web..."), 0, 0);

			const d = result.details as WebSearchDetails | undefined;
			if (!d) {
				const raw = (result.content ?? [])
					.filter((c): c is { type: "text"; text: string } => c.type === "text")
					.map((c) => c.text)
					.join("\n");
				return new Text(theme.fg(result.isError ? "error" : "dim", raw || "(no output)"), 0, 0);
			}
			if (d.error) return new Text(theme.fg("error", `Error: ${d.error}`), 0, 0);
			if (d.resultCount === 0) return new Text(theme.fg("muted", "No results"), 0, 0);

			let out = theme.fg("success", `✓ ${d.resultCount} results`);
			if (expanded) {
				for (const r of d.results) {
					out += "\n  " + theme.fg("accent", r.title || "(untitled)");
					out += "\n  " + theme.fg("dim", r.link);
				}
			} else {
				out += theme.fg("dim", ` (${context.keyHint("app.tools.expand", "to expand")})`);
			}
			return new Text(out, 0, 0);
		},
	});
}
