#!/usr/bin/env node
// tools/minify-web.mjs — 发布目录 <runtime>/web 的 JS 压缩/混淆工具 (Terser)
//
// 目标: 仅处理发布目录 <runtime>/web 下的 JS (runtime 目录不提交), 源码目录保持明文。
// 默认 runtime: 环境变量 LULA_ADMIN_RUNTIME > 从当前目录向上探测 runtime 骨架 > <repo>/app。
// 默认范围: component/pear 下自有 JS (pear.js 与 module/*.js), 排除:
//   - component/layui/**               官方已压缩库
//   - component/pear/module/extends/** 第三方/封装库
//   - component/pear/font/**           字体图标数据
// --all 时处理 <runtime>/web 下全部 .js (含 layui/echarts 等第三方), 用于可行性验证。
//
// 注意:
//   - 只压缩/混淆局部标识符, 不开启属性名混淆; 不处理 HTML 内联 <script>。
//   - 必须先执行 scripts/admin/cli.lua web 生成 <runtime>/web 明文副本; 本脚本会原地覆盖目标文件,
//     需要恢复明文时重新运行 scripts/admin/cli.lua web 即可。
//
// 用法 (在 tools 目录):
//   npm install
//   node minify-web.mjs             # 默认范围压缩 <runtime>/web
//   node minify-web.mjs --dry-run   # 只统计, 不写文件
//   node minify-web.mjs --all       # 处理 <runtime>/web 全部 JS (可行性验证)
//   node minify-web.mjs --src ../<runtime>/web
//   node minify-web.mjs --help

import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { minify } from 'terser';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');

const { values: opts } = parseArgs({
	options: {
		all: { type: 'boolean', default: false },
		'dry-run': { type: 'boolean', default: false },
		src: { type: 'string' },
		help: { type: 'boolean', short: 'h', default: false },
	},
});

function printHelp() {
	console.log(`用法: node minify-web.mjs [选项]

选项:
  --all         处理 <runtime>/web 下全部 .js (含 layui/extends 等第三方, 可行性验证)
  --dry-run     只计算压缩结果与体积, 不写入文件
  --src <dir>   指定发布目录 (默认 <runtime>/web: $LULA_ADMIN_RUNTIME > 从当前目录向上探测 runtime > <repo>/app)
  -h, --help    显示帮助

说明: 需要先运行 scripts/admin/cli.lua web 生成最新明文发布文件; 压缩结果会原地覆盖 <runtime>/web。
      重新运行 scripts/admin/cli.lua web 可恢复明文; 源码目录 (component/ 等) 不受影响。`);
}

async function walkJs(dir, out = []) {
	const entries = await fs.readdir(dir, { withFileTypes: true });
	for (const entry of entries) {
		if (entry.name.startsWith('.')) {
			continue;
		}
		const full = path.join(dir, entry.name);
		if (entry.isDirectory()) {
			await walkJs(full, out);
		} else if (entry.isFile() && entry.name.endsWith('.js')) {
			out.push(full);
		}
	}
	return out;
}

function isDefaultTarget(rel) {
	// 默认只处理自有业务 JS: component/pear/pear.js 与 component/pear/module/*.js
	if (rel === 'component/pear/pear.js') {
		return true;
	}
	if (!rel.startsWith('component/pear/module/')) {
		return false;
	}
	const rest = rel.slice('component/pear/module/'.length);
	return !rest.includes('/');
}

async function collectTargets(srcDir) {
	const all = (await walkJs(srcDir)).sort();
	if (opts.all) {
		return all;
	}
	return all.filter((file) => isDefaultTarget(path.relative(srcDir, file).split(path.sep).join('/')));
}

async function isRuntimeDir(dir) {
	const compat = await fs.stat(path.join(dir, 'lualib', 'cccompatible.lua')).catch(() => null);
	if (!compat || !compat.isFile()) {
		return false;
	}
	const scripts = await fs.stat(path.join(dir, 'scripts')).catch(() => null);
	return !!(scripts && scripts.isDirectory());
}

// 从 start 向上探测最近的 runtime 骨架 (最多 32 层)
async function findRuntimeUp(start) {
	let cur = path.resolve(start);
	for (let i = 0; i < 32; i++) {
		if (await isRuntimeDir(cur)) {
			return cur;
		}
		const parent = path.dirname(cur);
		if (parent === cur) {
			break;
		}
		cur = parent;
	}
	return null;
}

async function resolveRuntimeDir() {
	if (process.env.LULA_ADMIN_RUNTIME) {
		return path.resolve(process.cwd(), process.env.LULA_ADMIN_RUNTIME);
	}
	return (await findRuntimeUp(process.cwd())) || path.join(ROOT, 'app');
}

async function main() {
	if (opts.help) {
		printHelp();
		return 0;
	}
	const runtimeDir = await resolveRuntimeDir();
	const srcDir = opts.src ? path.resolve(process.cwd(), opts.src) : path.join(runtimeDir, 'web');
	const stat = await fs.stat(srcDir).catch(() => null);
	if (!stat || !stat.isDirectory()) {
		console.error(`[minify-web] 发布目录不存在: ${srcDir} (先运行 scripts/admin/cli.lua web 生成 <runtime>/web)`);
		return 1;
	}

	const targets = await collectTargets(srcDir);
	if (targets.length === 0) {
		console.error(`[minify-web] 没有找到目标 JS 文件: ${srcDir}`);
		return 1;
	}

	const started = Date.now();
	const outputs = [];
	const failures = [];
	let totalBefore = 0;
	let totalAfter = 0;

	for (const file of targets) {
		const rel = path.relative(srcDir, file).split(path.sep).join('/');
		const code = await fs.readFile(file, 'utf8');
		const before = Buffer.byteLength(code, 'utf8');
		totalBefore += before;
		try {
			const result = await minify(code, {
				compress: true,
				mangle: true,
				format: { comments: false },
				sourceMap: false,
			});
			if (!result || typeof result.code !== 'string') {
				throw new Error('terser returned empty output');
			}
			const after = Buffer.byteLength(result.code, 'utf8');
			totalAfter += after;
			outputs.push({ file, code: result.code, rel, before, after });
			console.log(`[minify-web] ${rel}: ${before} -> ${after} bytes`);
		} catch (err) {
			failures.push({ rel, err });
			console.error(`[minify-web] FAIL ${rel}: ${err && err.message ? err.message : err}`);
		}
	}

	if (failures.length > 0) {
		console.error(`[minify-web] ${failures.length} 个文件失败, 未写入任何文件`);
		return 1;
	}
	if (!opts['dry-run']) {
		for (const out of outputs) {
			await fs.writeFile(out.file, out.code, 'utf8');
		}
	}
	const sec = ((Date.now() - started) / 1000).toFixed(2);
	console.log(
		`[minify-web] ${opts['dry-run'] ? '(dry-run) ' : ''}done: ${targets.length} files, ` +
			`${totalBefore} -> ${totalAfter} bytes (${(100 - (totalAfter / totalBefore) * 100).toFixed(1)}% smaller), ${sec}s`
	);
	return 0;
}

main()
	.then((code) => process.exit(code))
	.catch((err) => {
		console.error('[minify-web] error:', err);
		process.exit(1);
	});
