-- lula/lualib/admin/cli/migrate.lua — 子命令: 应用数据库增量迁移 (sql/migrations/*.sql)
--
-- 文件约定: <runtime>/sql/migrations/<版本>_<描述>.sql (版本 = 文件名去掉 .sql, 按字典序升序执行)
-- 执行记录: lula_admin_migration (version 主键 + 脚本内容 sha256 checksum + applied_at/applied_by)
--   - 已记录版本跳过; 已记录但 checksum 不一致视为 drift, 拒绝继续执行
--   - 脚本按分号拆分为多条语句顺序执行, 任一语句失败即停止且不写迁移记录
--   - 脚本禁止包含 CREATE DATABASE / USE (统一使用 config/admin.json 的 db.database)
-- 约束: 与 sql 一致, 必须在目标 runtime 目录内执行 (依赖 cwd 下的 lualib 与 config/admin.json)
-- 用法: <runtime>/cli migrate [--runtime DIR] [--dir DIR] [--status] [--dry-run] (等价: ./lula lualib/admin/cli.lua migrate ...)

local Path = require "admin.cli.path"
local Fs = require "admin.cli.fs"
local Env = require "admin.cli.env"
local Sql = require "admin.cli.sql"

local M = {
  summary = "应用数据库增量迁移 (sql/migrations/*.sql, 记录到 lula_admin_migration)",
  usage = "migrate [--runtime DIR] [--dir DIR] [--status] [--dry-run]",
  options = {
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (须在 runtime 目录内执行)" },
    { name = "dir", type = "string", value = "DIR", desc = "迁移脚本目录 (默认 <runtime>/sql/migrations)" },
    { name = "status", type = "boolean", desc = "显示迁移状态 (已执行/待执行/脚本变更), 不执行" },
    { name = "dry-run", type = "boolean", desc = "列出待执行的迁移脚本, 不执行" },
  },
}

-- 与 sql/admin.sql 中的 lula_admin_migration 定义保持一致
local MIGRATION_TABLE_SQL = [[CREATE TABLE IF NOT EXISTS `lula_admin_migration` (
  `version` VARCHAR(128) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '迁移版本 (脚本文件名, 不含 .sql)',
  `name` VARCHAR(255) NOT NULL DEFAULT '' COMMENT '迁移说明 (脚本文件名)',
  `checksum` CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '脚本内容 sha256 hex',
  `applied_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  `applied_by` VARCHAR(128) NOT NULL DEFAULT '' COMMENT '执行者 (账号@主机)',
  PRIMARY KEY (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='数据库迁移记录']]

local INSERT_RECORD_SQL = "INSERT INTO `lula_admin_migration` (`version`, `name`, `checksum`, `applied_by`, `applied_at`) VALUES (?, ?, ?, ?, UTC_TIMESTAMP(3))"

---comment 文件名是否为迁移脚本; 是则返回版本 (去掉 .sql), 否则 nil
---@param filename any
---@return string?
function M.version_of(filename)
  if type(filename) ~= "string" or filename == "" then
    return nil
  end
  if filename:sub(1, 1) == "." then
    return nil
  end
  local version = filename:match("^(.+)%.sql$")
  if not version or version == "" then
    return nil
  end
  return version
end

---comment 计算迁移脚本内容 sha256 hex
---@param text string
---@return string
function M.checksum(text)
  local crypto = require "crypto"
  return crypto.digest("sha256", tostring(text or ""), true)
end

---comment 扫描迁移目录, 返回按版本升序的脚本列表 (目录不存在返回空表)
---@param dir string
---@return table[]? files, string? err @{ version, name, path }
function M.scan_dir(dir)
  if not Fs.is_dir(dir) then
    return { }
  end
  local names, derr = Fs.list_dir(dir)
  if not names then
    return nil, derr
  end
  local files = { }
  for i = 1, #names do
    local name = names[i]
    local version = M.version_of(name)
    if version then
      local path = Path.join(dir, name)
      if Fs.is_file(path) then
        files[#files + 1] = { version = version, name = name, path = path }
      end
    end
  end
  table.sort(files, function (a, b)
    return a.version < b.version
  end)
  return files
end

---comment 对比本地迁移脚本与已应用记录, 分类为 applied/pending/drift/missing
---@param files table[]
---@param applied? table<string, string> @version -> checksum
---@return table @{ applied: table[], pending: table[], drift: table[], missing: table[] }
function M.plan(files, applied)
  applied = applied or { }
  local plan = { applied = { }, pending = { }, drift = { }, missing = { } }
  local seen = { }
  for i = 1, #files do
    local file = files[i]
    seen[file.version] = true
    local prev = applied[file.version]
    if prev == nil then
      plan.pending[#plan.pending + 1] = file
    elseif prev == file.checksum then
      plan.applied[#plan.applied + 1] = file
    else
      plan.drift[#plan.drift + 1] = file
    end
  end
  local missing_versions = { }
  for version in pairs(applied) do
    if not seen[version] then
      missing_versions[#missing_versions + 1] = version
    end
  end
  table.sort(missing_versions)
  for i = 1, #missing_versions do
    plan.missing[#plan.missing + 1] = {
      version = missing_versions[i],
      checksum = applied[missing_versions[i]],
    }
  end
  return plan
end

---comment 读取文本文件
---@param path string
---@return string? text, string? err
local function read_file(path)
  local f, err = io.open(path, "rb")
  if not f then
    return nil, "无法读取迁移脚本: " .. tostring(path) .. (err and (": " .. tostring(err)) or "")
  end
  local text = f:read("*a")
  f:close()
  if type(text) ~= "string" then
    return nil, "读取迁移脚本失败: " .. tostring(path)
  end
  return text
end

---comment 截取语句摘要用于错误提示
---@param stmt string
---@return string
local function preview(stmt)
  local one = tostring(stmt):gsub("%s+", " ")
  if #one > 160 then
    one = one:sub(1, 160) .. "..."
  end
  return one
end

---comment 当前执行者标识 (账号@主机, 截断到表字段长度)
---@return string
local function applied_by()
  local env = Env.getenvironments() or { }
  local user = env.USER or env.USERNAME or env.LOGNAME or ""
  if user == "" then
    user = "unknown"
  end
  local host = ""
  local ok, ccsys = pcall(require, "ccsys")
  if ok and type(ccsys) == "table" and type(ccsys.gethostname) == "function" then
    local hok, h = pcall(ccsys.gethostname)
    if hok and type(h) == "string" then
      host = h
    end
  end
  local who = host ~= "" and (user .. "@" .. host) or user
  if #who > 128 then
    who = who:sub(1, 128)
  end
  return who
end

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  local runtime = Env.runtime(ctx, opts.runtime)
  if not Path.equal(Fs.real_or_self(ctx.cwd), Fs.real_or_self(runtime), ctx.platform) then
    error("migrate 需要在 runtime 目录内执行 (当前目录: " .. ctx.cwd .. ", runtime: " .. runtime .. ")", 0)
  end
  if not Fs.is_file(Path.join(runtime, "lualib/admin/init.lua")) then
    error("缺少 admin 业务源码 (lualib/admin), 请先运行 init 或 sync", 0)
  end

  local dir
  if type(opts.dir) == "string" and opts.dir ~= "" then
    dir = Path.abs(opts.dir, ctx.cwd)
    if not Fs.is_dir(dir) then
      error("迁移目录不存在: " .. dir, 0)
    end
  else
    dir = Path.join(runtime, "sql/migrations")
  end

  local files, scan_err = M.scan_dir(dir)
  if not files then
    error("扫描迁移目录失败: " .. tostring(scan_err), 0)
  end
  for i = 1, #files do
    local text, rerr = read_file(files[i].path)
    if not text then
      error(rerr, 0)
    end
    files[i].sql = text
    files[i].checksum = M.checksum(text)
  end

  -- 延迟加载: --help 不依赖 cwd 下的 lualib 与数据库配置
  local Config = require "admin.config"
  local MySQL = require "database.mysql"
  local cfg, cerr = Config():load()
  if not cfg then
    error("配置加载失败: " .. tostring(cerr), 0)
  end
  local dbcfg = cfg.db
  local dbname = dbcfg.database
  if type(dbname) ~= "string" or dbname == "" then
    dbname = "lula_admin"
  end

  local pool = MySQL({
    host = dbcfg.host,
    port = dbcfg.port,
    username = dbcfg.username,
    password = dbcfg.password,
    database = dbname,
    max = 1,
    charset = "utf8mb4",
  })
  pool:noretry()
  local cok, conn_err = pool:connect()
  if not cok then
    error(string.format("连接数据库失败 (%s:%d/%s): %s",
      dbcfg.host, dbcfg.port, dbname, tostring(conn_err)), 0)
  end
  local function stop(msg)
    pool:close()
    error(msg, 0)
  end

  -- 与后端一致的 UTC 会话; 确保迁移记录表存在 (已上线库不会重新导入 admin.sql)
  local tzok, tzerr = pool:query("SET time_zone = '+00:00'")
  if not tzok then
    stop("设置数据库会话时区失败: " .. tostring(tzerr))
  end
  local tok, terr = pool:query(MIGRATION_TABLE_SQL)
  if not tok then
    stop("创建迁移记录表 lula_admin_migration 失败: " .. tostring(terr))
  end
  local rows, qerr = pool:query("SELECT `version`, `checksum` FROM `lula_admin_migration` ORDER BY `version` ASC")
  if not rows then
    stop("查询迁移记录失败: " .. tostring(qerr))
  end
  local applied = { }
  for i = 1, #rows do
    local row = rows[i]
    local version = row and row.version
    if version ~= nil then
      applied[tostring(version)] = tostring(row.checksum or "")
    end
  end

  local plan = M.plan(files, applied)
  print(string.format("[lula_admin] migrate: dir=%s -> %s:%d/%s",
    dir, dbcfg.host, dbcfg.port, dbname))

  if opts.status then
    for i = 1, #plan.applied do
      print("  [applied] " .. plan.applied[i].version)
    end
    for i = 1, #plan.pending do
      print("  [pending] " .. plan.pending[i].version)
    end
    for i = 1, #plan.drift do
      print("  [drift]   " .. plan.drift[i].version .. " (脚本内容与已执行记录不一致)")
    end
    for i = 1, #plan.missing do
      print("  [missing] " .. plan.missing[i].version .. " (已执行记录在当前目录缺少对应脚本)")
    end
    print(string.format("[lula_admin] migrate: applied=%d pending=%d drift=%d missing=%d",
      #plan.applied, #plan.pending, #plan.drift, #plan.missing))
    pool:close()
    return 0
  end

  if #plan.drift > 0 then
    local names = { }
    for i = 1, #plan.drift do
      names[#names + 1] = plan.drift[i].version
    end
    stop("以下迁移脚本已执行过但内容被修改 (请新增迁移脚本而不是修改已执行脚本): "
      .. table.concat(names, ", "))
  end

  for i = 1, #plan.missing do
    print("[lula_admin] migrate: warn: 已执行记录缺少本地脚本 " .. plan.missing[i].version)
  end

  if opts["dry-run"] then
    for i = 1, #plan.pending do
      print("[lula_admin] migrate: would apply " .. plan.pending[i].version)
    end
    print(string.format("[lula_admin] migrate: dry-run pending=%d (未执行)", #plan.pending))
    pool:close()
    return 0
  end

  local applied_count = 0
  for i = 1, #plan.pending do
    local file = plan.pending[i]
    local statements = Sql.split_sql(file.sql)
    if #statements == 0 then
      stop("迁移脚本为空或没有可执行语句: " .. file.name)
    end
    for j = 1, #statements do
      if Sql.is_db_control(statements[j]) then
        stop("迁移脚本不允许包含 CREATE DATABASE / USE 语句: " .. file.name)
      end
    end
    print(string.format("[lula_admin] migrate: apply %s (%d statements)", file.version, #statements))
    for j = 1, #statements do
      local res, serr = pool:query(statements[j])
      if not res then
        stop(string.format("执行迁移 %s 第 %d 条语句失败 (该脚本未写入迁移记录, 修复后请确保脚本可幂等重跑): %s\n%s",
          file.name, j, tostring(serr), preview(statements[j])))
      end
    end
    local ok, ierr = pool:execute(INSERT_RECORD_SQL, file.version, file.name, file.checksum, applied_by())
    if not ok then
      stop(string.format("写入迁移记录失败 (%s): %s", file.name, tostring(ierr)))
    end
    applied_count = applied_count + 1
  end
  pool:close()
  print(string.format("[lula_admin] migrate: applied=%d skipped=%d",
    applied_count, #plan.applied))
  return 0
end

return M
