-- lualib/admin/auth/seed.lua — 初始化种子数据执行器 (Lua.Admin.Auth.Seed)
--
-- 管理员初始化时在事务内执行 sql/seed.sql (内置角色 / 菜单权限 / 角色授权 / 系统设置)。
-- 路径默认 "sql/seed.sql" (相对 cwd, 即 runtime 根), 测试可注入 sql 文本或自定义 path。
-- 语句经 admin.core.sqltext 拆分后逐条 tx:query 执行; 任一语句失败返回 nil, err (由调用方回滚事务)。
-- 用法: local Seed = require "admin.auth.seed"; local seed = Seed(); seed:run(tx)

local SqlText = require "admin.core.sqltext"

local class = require "class"

local type, tostring = type, tostring

local DEFAULT_PATH = 'sql/seed.sql'

---@class Lua.Admin.Auth.SeedOptions
---@field path? string @种子 SQL 文件路径 (默认 sql/seed.sql, 相对 cwd)
---@field sql? string @直接注入 SQL 文本 (测试用, 优先于 path)

---@class Lua.Admin.Auth.Seed
---@field private path string
---@field private sql? string
---@field private statements? string[]
local Seed = class.class('Lua.Admin.Auth.Seed')

---comment 构造 (ctor 模板)
---@param opt? Lua.Admin.Auth.SeedOptions
function Seed:ctor(opt)
  self:init(opt)
end

---comment 初始化字段
---@param opt? Lua.Admin.Auth.SeedOptions
function Seed:init(opt)
  opt = type(opt) == 'table' and opt or { }
  self.path = type(opt.path) == 'string' and opt.path ~= '' and opt.path or DEFAULT_PATH
  self.sql = type(opt.sql) == 'string' and opt.sql or nil
  self.statements = nil
end

---comment 读取并拆分种子 SQL (成功后缓存), 返回语句数组或 nil, err
---@return string[]? statements, string? err
function Seed:load()
  if self.statements then
    return self.statements
  end
  local text = self.sql
  if text == nil then
    local f, rerr = io.open(self.path, 'rb')
    if not f then
      return nil, '无法读取种子数据文件 ' .. self.path .. (rerr and (': ' .. tostring(rerr)) or '')
    end
    text = f:read('*a')
    f:close()
  end
  if type(text) ~= 'string' then
    return nil, '读取种子数据失败: ' .. self.path
  end
  local stmts = SqlText.split_sql(text)
  if #stmts == 0 then
    return nil, '种子数据为空: ' .. self.path
  end
  self.statements = stmts
  return stmts
end

---comment 在事务内执行全部种子语句 (任一语句失败立即返回 nil, err)
---@param tx table @事务会话 (需提供 query 方法)
---@return boolean? ok, string? err
function Seed:run(tx)
  local stmts, lerr = self:load()
  if not stmts then
    return nil, lerr
  end
  for i = 1, #stmts do
    local res, qerr = tx:query(stmts[i])
    if not res then
      return nil, string.format('种子数据第 %d 条语句执行失败: %s', i, tostring(qerr))
    end
  end
  return true
end

return class.module('Lua.Admin.Auth.Seed', Seed)
