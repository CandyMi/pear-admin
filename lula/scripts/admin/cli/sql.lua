-- lula/scripts/admin/cli/sql.lua — 子命令: 导入 admin.sql (建库、建表与种子数据)
--
-- 使用 lula 自带的 MySQL 客户端 (database.mysql), 无需系统安装 mysql 客户端:
--   读取 runtime/config/admin.json 的 db 配置 -> 创建配置指定的数据库 ->
--   连接目标库逐条执行 SQL 文件 (默认 <runtime>/sql/admin.sql, 可 --file 指定)。
-- 说明:
--   - 过滤整行 `--` 注释, 按引号/反引号外的分号拆分语句 (字符串中的分号不拆分)
--   - 跳过 CREATE DATABASE / USE 语句, 数据库名统一使用配置的 db.database
--   - SQL 文件需具备建表/写入权限; 重复执行为幂等 (admin.sql 使用 IF NOT EXISTS / ON DUPLICATE KEY)
-- 约束: 与 run 一致, 必须在目标 runtime 目录内执行 (依赖 cwd 下的 lualib 与 config/admin.json)。
-- 用法: <runtime>/lula scripts/admin/cli.lua sql [--file FILE] [--runtime DIR]

local Path = require "cli.path"
local Fs = require "cli.fs"
local Env = require "cli.env"

local M = {
  summary = "导入 admin.sql (建库、建表与种子数据; 使用 config/admin.json 的数据库配置)",
  usage = "sql [--runtime DIR] [--file FILE]",
  options = {
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (须在 runtime 目录内执行)" },
    { name = "file", type = "string", value = "FILE", desc = "SQL 文件路径 (默认 <runtime>/sql/admin.sql)" },
  },
}

---comment 用反引号包裹数据库标识符 (内部反引号双写转义)
---@param name string
---@return string
local function quote_identifier(name)
  return "`" .. tostring(name):gsub("`", "``") .. "`"
end

---comment 按整行 -- 注释与引号外分号拆分 SQL 语句 (供导入与单测使用)
---@param text string
---@return string[]
function M.split_sql(text)
  if type(text) ~= "string" or text == "" then
    return { }
  end
  text = text:gsub("^\239\187\191", "")

  -- 1) 去掉空行与整行 -- 注释 (admin.sql 注释均为整行; 行内内容与字符串保持原样)
  local lines = { }
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" and trimmed:sub(1, 2) ~= "--" then
      lines[#lines + 1] = line
    end
  end
  local sql = table.concat(lines, "\n")

  -- 2) 按不在单/双引号与反引号内的分号拆分语句
  local stmts = { }
  local buf = { }
  local quote = nil
  local i, n = 1, #sql
  while i <= n do
    local ch = sql:sub(i, i)
    if quote then
      buf[#buf + 1] = ch
      if ch == "\\" and quote ~= "`" then
        local nx = sql:sub(i + 1, i + 1)
        if nx ~= "" then
          buf[#buf + 1] = nx
          i = i + 1
        end
      elseif ch == quote then
        quote = nil
      end
    else
      if ch == "'" or ch == '"' or ch == "`" then
        quote = ch
        buf[#buf + 1] = ch
      elseif ch == ";" then
        local stmt = table.concat(buf):match("^%s*(.-)%s*$")
        if stmt ~= "" then
          stmts[#stmts + 1] = stmt
        end
        buf = { }
      else
        buf[#buf + 1] = ch
      end
    end
    i = i + 1
  end
  local tail = table.concat(buf):match("^%s*(.-)%s*$")
  if tail ~= "" then
    stmts[#stmts + 1] = tail
  end
  return stmts
end

---comment 是否为建库/切换库控制语句 (统一由配置的 db.database 决定目标库, 执行时跳过)
---@param stmt string
---@return boolean
local function is_db_control(stmt)
  local head = stmt:match("^%s*(%a+)")
  if not head then
    return false
  end
  head = string.upper(head)
  if head == "USE" then
    return true
  end
  if head == "CREATE" then
    local target = stmt:match("^%s*%a+%s+(%a+)")
    if target then
      target = string.upper(target)
      return target == "DATABASE" or target == "SCHEMA"
    end
  end
  return false
end

---comment 截取语句摘要用于错误提示
---@param stmt string
---@return string
local function preview(stmt)
  local one = stmt:gsub("%s+", " ")
  if #one > 160 then
    one = one:sub(1, 160) .. "..."
  end
  return one
end

---comment 解析 SQL 文件路径 (默认 <runtime>/sql/admin.sql, --file 相对 cwd 解析)
---@param ctx table
---@param runtime string
---@param raw? string
---@return string
local function resolve_sql_file(ctx, runtime, raw)
  local file
  if type(raw) == "string" and raw ~= "" then
    file = Path.abs(raw, ctx.cwd)
  else
    file = Path.join(runtime, "sql/admin.sql")
  end
  if not Fs.is_file(file) then
    error("SQL 文件不存在: " .. tostring(file), 0)
  end
  return file
end

M.quote_identifier = quote_identifier
M.resolve_sql_file = resolve_sql_file

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  local runtime = Env.runtime(ctx, opts.runtime)
  if not Path.equal(Fs.real_or_self(ctx.cwd), Fs.real_or_self(runtime), ctx.platform) then
    error("sql 需要在 runtime 目录内执行 (当前目录: " .. ctx.cwd .. ", runtime: " .. runtime .. ")", 0)
  end
  if not Fs.is_file(Path.join(runtime, "lualib/admin/init.lua")) then
    error("缺少 admin 业务源码 (lualib/admin), 请先运行 init 或 sync", 0)
  end

  local sql_path = resolve_sql_file(ctx, runtime, opts.file)
  local f, ferr = io.open(sql_path, "rb")
  if not f then
    error("读取 SQL 文件失败: " .. tostring(ferr), 0)
  end
  local text = f:read("*a")
  f:close()
  if type(text) ~= "string" then
    error("读取 SQL 文件失败: " .. sql_path, 0)
  end
  local statements = M.split_sql(text)
  if #statements == 0 then
    error("SQL 文件为空或没有可执行语句: " .. sql_path, 0)
  end

  -- 延迟加载: 仅在真正导入时 require 框架与 admin 模块 (--help 不依赖)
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

  local function open(database)
    local pool = MySQL({
      host = dbcfg.host,
      port = dbcfg.port,
      username = dbcfg.username,
      password = dbcfg.password,
      database = database,
      max = 1,
      charset = "utf8mb4",
    })
    pool:noretry()
    local ok, err = pool:connect()
    if not ok then
      return nil, err
    end
    return pool
  end

  print(string.format("[lula_admin] sql: %s -> %s:%d/%s",
    sql_path, dbcfg.host, dbcfg.port, dbname))

  -- 1. 创建配置指定的数据库 (连接默认的 mysql 系统库执行; 需要账号具备建库权限)
  local admin_pool, aerr = open("mysql")
  if not admin_pool then
    error(string.format("连接 MySQL 失败 (%s:%d): %s",
      dbcfg.host, dbcfg.port, tostring(aerr)), 0)
  end
  local create_sql = string.format(
    "CREATE DATABASE IF NOT EXISTS %s DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci",
    quote_identifier(dbname))
  local crows, cc_err = admin_pool:query(create_sql)
  admin_pool:close()
  if not crows then
    error(string.format("创建数据库失败 (%s): %s", dbname, tostring(cc_err)), 0)
  end

  -- 2. 连接目标库执行其余语句 (跳过 CREATE DATABASE / USE, 统一使用配置的数据库)
  local pool, perr = open(dbname)
  if not pool then
    error(string.format("连接数据库失败 (%s:%d/%s): %s",
      dbcfg.host, dbcfg.port, dbname, tostring(perr)), 0)
  end
  local executed = 0
  for i = 1, #statements do
    local stmt = statements[i]
    if not is_db_control(stmt) then
      local res, qerr = pool:query(stmt)
      if not res then
        pool:close()
        error(string.format("执行 SQL 第 %d 条语句失败: %s\n%s",
          i, tostring(qerr), preview(stmt)), 0)
      end
      executed = executed + 1
    end
  end
  pool:close()
  print(string.format("[lula_admin] sql: executed=%d statements", executed))
  return 0
end

return M
