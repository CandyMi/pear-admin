-- lula/lualib/admin/cli/init.lua — 子命令: 初始化 runtime (空骨架 -> 可运行的 admin 服务)
--
-- 要求 runtime 已包含 lula 骨架 (lualib/cccompatible.lua + scripts/); 本命令负责把 admin 业务源码
-- 与前端资源装入 runtime, 不创建/不覆盖 config/admin.json。
-- 默认复制 (跨平台); --link 仅 POSIX 可用。

local Path = require "admin.cli.path"
local Env = require "admin.cli.env"
local Sync = require "admin.cli.sync"
local Link = require "admin.cli.link"
local Web = require "admin.cli.web"

local M = {
  summary = "初始化 runtime: 安装 admin 业务源码与前端资源 (需预先准备 lula 骨架)",
  usage = "init --runtime DIR [--src DIR] [--web DIR] [--link] [--no-web]",
  options = {
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (lula 骨架; 也可用 LULA_ADMIN_RUNTIME)" },
    { name = "src", type = "string", value = "DIR", desc = "admin 源码根 (默认从 CLI 位置或 LULA_ADMIN_SRC 推断)" },
    { name = "web", type = "string", value = "DIR", desc = "前端静态资源根目录 (默认自动探测, 如 <repo>/web)" },
    { name = "link", type = "boolean", desc = "使用符号链接替代复制 (仅 POSIX)" },
    { name = "no-web", type = "boolean", desc = "跳过前端资源同步" },
  },
}

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  local runtime = Env.runtime(ctx, opts.runtime)
  local src = Env.source(ctx, opts.src)
  if opts.link then
    Link.link_admin(ctx, { src = src, runtime = runtime })
  else
    Sync.sync_admin(ctx, { src = src, runtime = runtime })
  end
  if not opts["no-web"] then
    local web_src = Env.web(ctx, opts.web, src)
    if web_src then
      Web.sync_web(ctx, { src = web_src, runtime = runtime })
    else
      print("[lula_admin] init: 未找到前端源目录, 跳过 web 同步 (可用 --web DIR 指定, 或 --no-web 跳过)")
    end
  end
  print(string.format("[lula_admin] init: runtime=%s src=%s ok", runtime, src))
  print("[lula_admin] 下一步: 1) 导入基础表结构 (建库/建表, 不写种子数据): ./cli sql 或在 MySQL 中导入 "
    .. Path.join(runtime, "sql/admin.sql"))
  print("[lula_admin]         2) 按需创建 " .. Path.join(runtime, "config/admin.json")
    .. " (可从 admin.example.json 复制)")
  print("[lula_admin]         3) 在 runtime 目录执行: ./cli run (Windows: cli.cmd run) 或 pm2 start ecosystem.config.js")
  print("[lula_admin]         4) 访问 /init.html 创建首个管理员 (同时写入 sql/seed.sql 内置种子数据)")
  return 0
end

return M
