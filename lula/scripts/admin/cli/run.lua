-- lula/scripts/admin/cli/run.lua — 子命令: 启动 lula_admin HTTP 服务
--
-- 等价于原 scripts/admin/httpd.lua 的启动流程:
--   加载配置 -> 连接 DB (建连即 SET time_zone='+00:00') -> 创建 httpd -> 注册路由 (优先于静态)
--   -> enable_static(web_root [, static-ttl]) -> 开启访问日志 -> listen -> run。
-- 可选参数 --timing / --timing-origin 覆盖配置中的 http.timing / http.timing_origins
-- (由 App:register 调用 server:enable_timing, 路由层向 handler 传入 Timing 上下文)。
-- 约束: 必须在目标 runtime 目录内执行 (宿主 package.path 相对 cwd; config 默认路径与 web_root 也相对 cwd)。

local Path = require "cli.path"
local Fs = require "cli.fs"
local Env = require "cli.env"

local M = {
  summary = "启动 lula_admin HTTP 服务 (等价于原 scripts/admin/httpd.lua)",
  usage = "run [--runtime DIR] [--static-ttl SECONDS] [--timing] [--timing-origin ORIGIN]",
  options = {
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (须与当前 lula 骨架一致; 须在 runtime 目录内执行)" },
    { name = "static-ttl", type = "string", value = "SECONDS", desc = "静态文件缓存 TTL (秒; 设置后静态响应带 Expires, 默认不设置)" },
    { name = "timing", type = "boolean", desc = "开启 Server-Timing 接口分段计时 (覆盖 http.timing)" },
    { name = "timing-origin", type = "string", value = "ORIGIN", desc = "Timing-Allow-Origin 白名单 (逗号分隔; 需启用 --timing 或 http.timing)" },
  },
}

---comment 解析并校验静态文件缓存 TTL (秒; 未设置返回 nil)
---@param raw? string
---@return integer?
local function parse_static_ttl(raw)
  if raw == nil or raw == "" then
    return nil
  end
  local n = tonumber(raw)
  if type(n) ~= "number" or n % 1 ~= 0 or n < 0 or n > 31536000 then
    error("--static-ttl 必须是 0..31536000 的整数(秒)", 0)
  end
  return n
end

M.parse_static_ttl = parse_static_ttl

---comment 解析并校验逗号分隔的 Origin 白名单 (去重)
---@param raw? string
---@return string[]
local function parse_origins(raw)
  local list, seen = { }, { }
  if type(raw) ~= "string" or raw == "" then
    return list
  end
  for part in raw:gmatch("[^,]+") do
    local o = part:match("^%s*(.-)%s*$")
    if o ~= "" then
      if not o:match("^%a[%w+.-]*://[^/%s]+$") then
        error("--timing-origin 含非法 Origin (应形如 http://127.0.0.1:8000): " .. o, 0)
      end
      if not seen[o] then
        seen[o] = true
        list[#list + 1] = o
      end
    end
  end
  return list
end

M.parse_origins = parse_origins

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  local static_ttl = parse_static_ttl(opts["static-ttl"])
  local runtime = Env.runtime(ctx, opts.runtime)
  if not Path.equal(Fs.real_or_self(ctx.cwd), Fs.real_or_self(runtime), ctx.platform) then
    error("run 需要在 runtime 目录内执行 (当前目录: " .. ctx.cwd .. ", runtime: " .. runtime .. ")", 0)
  end
  if not Fs.is_file(Path.join(runtime, "lualib/admin/init.lua")) then
    error("缺少 admin 业务源码 (lualib/admin), 请先运行 init 或 sync", 0)
  end

  -- 延迟加载: 仅在真正启动服务时 require 框架与 admin 模块 (--help 不依赖)
  local httpd = require "http.httpd"
  local Config = require "admin.config"
  local Db = require "admin.db"
  local Admin = require "admin"

  local cfg, cerr = Config():load()
  if not cfg then
    error("配置加载失败: " .. tostring(cerr), 0)
  end

  -- CLI 覆盖: --timing 开启接口分段计时; --timing-origin 设置 Timing-Allow-Origin 白名单
  if opts.timing then
    cfg.http.timing = true
  end
  if opts["timing-origin"] ~= nil and opts["timing-origin"] ~= "" then
    cfg.http.timing_origins = parse_origins(opts["timing-origin"])
    if not cfg.http.timing then
      error("设置 --timing-origin 需要同时启用 --timing 或配置 http.timing=true", 0)
    end
  end

  local db = Db(cfg.db)
  local ok, derr = db:connect()
  if not ok then
    error(string.format("数据库连接失败 (%s:%d/%s): %s",
      cfg.db.host, cfg.db.port, cfg.db.database, tostring(derr)), 0)
  end

  local app = Admin({ config = cfg, db = db })
  local server = httpd()

  local hok, herr = pcall(app.register, app, server)
  if not hok then
    db:close()
    error(string.format("路由注册失败: %s", tostring(herr)), 0)
  end

  local sok, serr = pcall(server.enable_static, server, cfg.web_root, static_ttl)
  if not sok then
    db:close()
    error(string.format("静态目录不可用 (%s): %s (可先运行 web 或 init 同步前端文件)",
      tostring(cfg.web_root), tostring(serr)), 0)
  end

  server:enable_logging(true)

  local lok, lerr = pcall(server.listen, server, cfg.http.host, cfg.http.port, false, function (fd, addr, port)
    server:accept(fd, addr, port)
  end)
  if not lok then
    db:close()
    error(string.format("监听失败 (%s:%d): %s", cfg.http.host, cfg.http.port, tostring(lerr)), 0)
  end

  print(string.format("[lula_admin] listening on http://%s:%d web_root=%s init_token=%s%s",
    cfg.http.host, cfg.http.port, cfg.web_root,
    cfg.init_token ~= "" and "configured" or "not-configured",
    cfg.http.timing and " timing=on" or ""))

  server:run()
  db:close()
  return 0
end

return M
