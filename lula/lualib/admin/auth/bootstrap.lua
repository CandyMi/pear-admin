-- lualib/admin/auth/bootstrap.lua — 系统初始化状态与初始化管理员 (Lua.Admin.Auth.Bootstrap)
--
-- 依赖注入: Bootstrap({ db = <Db>, meta = <Repo.Meta>, user = <Repo.User>,
--                        password = <Auth.Password>, seed = <Auth.Seed>, config = <Config> })
--   init_status() → Result    初始化状态 (initialized / init_token_configured)
--   init_admin(input) → Result  初始化管理员账号 + 内置种子数据 (原子事务 + 唯一键互斥)
-- 安全要点:
--   - 同一事务内先 INSERT lula_admin_meta('initialized_at') 依赖主键唯一性 (冲突 1062 → 409),
--     再执行种子数据 (sql/seed.sql: 角色/权限/角色授权/系统设置), 然后建用户 + 绑定 super_admin(role_id=1),
--     显式 commit; 任一步骤失败回滚, 不泄漏 SQL 细节
-- 用法: local Bootstrap = require "admin.auth.bootstrap"; local bootstrap = Bootstrap({ ... })

local Logger = require "admin.core.logger"
local Result = require "admin.core.result"

local class = require "class"

local type = type

---@class Lua.Admin.Auth.BootstrapDeps
---@field db Lua.Admin.Db
---@field meta Lua.Admin.Repo.Meta
---@field user Lua.Admin.Repo.User
---@field password Lua.Admin.Auth.Password
---@field seed Lua.Admin.Auth.Seed
---@field config Lua.Admin.Config

---@class Lua.Admin.Auth.Bootstrap
local Bootstrap = class.class('Lua.Admin.Auth.Bootstrap')

---comment 构造 (ctor 模板)
---@param deps Lua.Admin.Auth.BootstrapDeps
function Bootstrap:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Auth.BootstrapDeps
function Bootstrap:init(deps)
  assert(type(deps) == 'table' and deps.db and deps.meta and deps.user and deps.password and deps.seed and deps.config,
    'Bootstrap(...) requires { db = ..., meta = ..., user = ..., password = ..., seed = ..., config = ... }')
  self.db = deps.db
  self.meta = deps.meta
  self.user = deps.user
  self.password = deps.password
  self.seed = deps.seed
  self.config = deps.config
end

---comment 初始化状态
---@return table @Result: { initialized, init_token_configured }
function Bootstrap:init_status()
  local initialized, err = self.meta:is_initialized()
  if initialized == nil then
    Logger.error('init_status', err)
    return Result.fail(500, '服务器内部错误')
  end
  local token = self.config.init_token
  return Result.ok({
    initialized = initialized,
    init_token_configured = type(token) == 'string' and token ~= '',
  })
end

---comment 初始化管理员账号 (原子事务 + 唯一键互斥)
---@param input table @{ initToken, username, password }
---@return table @Result
function Bootstrap:init_admin(input)
  input = type(input) == 'table' and input or { }
  local token = self.config.init_token
  if type(token) ~= 'string' or token == '' then
    return Result.fail(503, '系统未配置初始化令牌，初始化功能不可用')
  end
  local given = input.initToken
  if type(given) ~= 'string' or given ~= token then
    return Result.fail(403, '初始化令牌错误')
  end

  local username = type(input.username) == 'string' and input.username:match('^%s*(.-)%s*$') or nil
  local password = type(input.password) == 'string' and input.password or nil
  if not username or username == '' or #username > 64 then
    return Result.fail(400, '用户名不能为空且长度不超过 64')
  end
  if not password or password == '' or #password > 256 then
    return Result.fail(400, '密码不能为空且长度不超过 256')
  end

  local stored, herr = self.password:hash(password)
  if not stored then
    Logger.error('init.hash', herr)
    return Result.fail(500, '服务器内部错误')
  end

  local conflict = false
  local db = self.db
  local ok, err = db:transaction(function (tx)
    local mret, merr = self.meta:claim_initialized(tx)
    if not mret then
      if db:is_duplicate_error(merr) then
        -- 唯一键冲突: 已初始化/并发初始化, 不提交 (返回后自动回滚)
        conflict = true
        return
      end
      error(merr or 'insert meta failed')
    end

    -- 内置种子数据 (角色 / 菜单权限 / 角色授权 / 系统设置): 与管理员创建同一事务,
    -- 须先于 bind_super_admin 执行 (super_admin 角色 id=1 由种子写入)
    local sret, serr = self.seed:run(tx)
    if not sret then
      Logger.error('init.seed', serr)
      error(serr or 'seed failed')
    end

    local uret, uerr = self.user:create(tx, username, stored, username)
    if not uret then
      error(uerr or 'insert user failed')
    end
    local user_id = uret.last_insertid
    if not user_id then
      error('insert user: missing last_insertid')
    end

    local rret, rerr = self.user:bind_super_admin(tx, user_id)
    if not rret then
      error(rerr or 'insert user_role failed')
    end

    tx:commit()
  end)

  if ok == nil then
    Logger.error('init.tx', err)
    return Result.fail(500, '初始化失败，请稍后重试')
  end
  if conflict then
    return Result.fail(409, '系统已初始化')
  end
  if ok ~= true then
    Logger.error('init.not_committed', err)
    return Result.fail(500, '初始化失败，请稍后重试')
  end

  return Result.ok({ username = username })
end

return class.module('Lua.Admin.Auth.Bootstrap', Bootstrap)
