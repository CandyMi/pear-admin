const fs = require('fs')
const path = require('path')

// PM2 管理 Pear Admin 后台服务（lula_admin_httpd）
//
// 源码: ./lula/lualib/admin（含 CLI 入口 cli.lua 与 cli/）、./lula/ecosystem.config.js（唯一源码位置, 不直接改 runtime 下的副本/链接）
// 部署: 本文件由 sync/init/link 同步到 <runtime>/ecosystem.config.js, 在 runtime 目录执行 `pm2 start ecosystem.config.js`
// 运行目录: 显式 LULA_ADMIN_RUNTIME > 本文件所在目录 (已同步到 runtime 时) > <repo>/app (源码目录直接启动)
// 运行配置: <runtime>/config/admin.json（不提交，包含 DB 凭据/初始化令牌；可用 LULA_ADMIN_* 环境变量覆盖）
// 首次安装(仓库根执行, <repo> 为仓库根目录, 纯新骨架尚无 runtime/cli): ./bootstrap --runtime <runtime> (Windows: bootstrap.cmd)
// 准备运行文件（在 runtime 目录执行；POSIX 用 ./cli，Windows 用 cli.cmd 或 lula.exe lualib\admin\cli.lua）:
//   初始化(安装 admin 源码 + 配置示例 + 测试 + PM2 配置 + 前端): ./cli init --runtime . --src <repo>/lula --web <repo>/web
//   开发期链接(仅 POSIX): ./cli link --src <repo>/lula
//   同步(白名单复制): ./cli sync --src <repo>/lula
//   同步前端: ./cli web --src <repo>/web
// 服务入口: lualib/admin/cli.lua run（等价 ./cli run）
// 常用命令（在 runtime 目录执行）:
//   pm2 start ecosystem.config.js
//   pm2 restart pear-admin
//   pm2 stop pear-admin
//   pm2 delete pear-admin
//   pm2 logs pear-admin

const root = __dirname

// 是否为 runtime 目录（lula 骨架标志: lualib/cccompatible.lua + scripts/）
function isRuntime(dir) {
	return fs.existsSync(path.join(dir, 'lualib', 'cccompatible.lua'))
		&& fs.existsSync(path.join(dir, 'scripts'))
}

const appDir = process.env.LULA_ADMIN_RUNTIME
	? path.resolve(process.cwd(), process.env.LULA_ADMIN_RUNTIME)
	: isRuntime(root)
		? root
		: path.join(root, '..', 'app')
const exeName = process.platform === 'win32' ? 'lula.exe' : 'lula'
const env = {
	LULA_ADMIN_CONFIG: process.env.LULA_ADMIN_CONFIG || path.join(appDir, 'config', 'admin.json')
}

for (const key of Object.keys(process.env)) {
	if (key.startsWith('LULA_ADMIN_')) {
		env[key] = process.env[key]
	}
}

module.exports = {
	apps: [{
		name: process.env.LULA_ADMIN_APP_NAME || 'pear-admin',
		cwd: appDir,
		script: path.join(appDir, exeName),
		args: 'lualib/admin/cli.lua run',
		exec_mode: 'fork',
		instances: Math.max(1, parseInt(process.env.LULA_ADMIN_INSTANCES || '1', 10) || 1),
		autorestart: true,
		watch: false,
		max_restarts: 10,
		restart_delay: 2000,
		kill_timeout: 5000,
		time: true,
		out_file: path.join(appDir, 'logs', 'lula-admin-out.log'),
		error_file: path.join(appDir, 'logs', 'lula-admin-error.log'),
		merge_logs: true,
		env: env
	}]
}
