-- lualib/admin/auth/service.lua — 登录 / 注销 / 当前用户用例 (Lua.Admin.Auth.Service)
--
-- 依赖注入: Service({ meta = <Repo.Meta>, auth = <Repo.Auth>, user = <Repo.User>,
--                     password = <Auth.Password>, config = <Config> })
-- 方法返回统一结果表 (见 core/result.lua), 与 HTTP 层解耦。
--
-- 安全要点:
--   - login challenge: nonce + 浏览器绑定 state Cookie, 原子 UPDATE used_at 占位 (affected_rows=1)
--   - 用户不存在也执行 dummy PBKDF2, 降低账号枚举的时序差异
--   - session 只存 sha256(sid); Cookie 中为原始 sid; 鉴权 JOIN user 要求相关条件全满足
-- 时间一律 UTC: SQL 统一使用 UTC_TIMESTAMP(3), 连接会话由 db.lua 设置 time_zone='+00:00'。
-- 用法: local Service = require "admin.auth.service"; local svc = Service({ ... })

local Constants = require "admin.core.constants"
local Crypto = require "admin.core.crypto"
local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local Text = require "admin.core.text"
local ccjson = require "ccjson"

local class = require "class"

local type, tonumber = type, tonumber
local setmetatable = setmetatable

---@class Lua.Admin.Auth.ServiceDeps
---@field meta Lua.Admin.Repo.Meta
---@field auth Lua.Admin.Repo.Auth
---@field user Lua.Admin.Repo.User
---@field password Lua.Admin.Auth.Password
---@field config Lua.Admin.Config

---@class Lua.Admin.Auth.Service
local Service = class.class('Lua.Admin.Auth.Service')

---comment 构造 (ctor 模板)
---@param deps Lua.Admin.Auth.ServiceDeps
function Service:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Auth.ServiceDeps
function Service:init(deps)
  assert(type(deps) == 'table' and deps.meta and deps.auth and deps.user and deps.password and deps.config,
    'Service(...) requires { meta = ..., auth = ..., user = ..., password = ..., config = ... }')
  self.meta = deps.meta
  self.auth = deps.auth
  self.user = deps.user
  self.password = deps.password
  self.config = deps.config
end

---comment 查询是否已初始化 (lula_admin_meta.initialized_at 是否存在)
---@return boolean? initialized, string? err
function Service:_is_initialized()
  local initialized, err = self.meta:is_initialized()
  if initialized == nil then
    return nil, err
  end
  return initialized
end

---comment 写登录审计日志 (失败只打印, 不影响主流程)
---@param user_id integer|nil
---@param username string
---@param ip string
---@param user_agent string
---@param result integer @1=成功 0=失败
---@param reason string @原因码
function Service:_login_log(user_id, username, ip, user_agent, result, reason)
  local ok, err = self.auth:log_login(user_id, Text.clamp(username, 64), ip, user_agent, result, reason)
  if not ok then
    Logger.error('login_log', err)
  end
end

---comment 生成一次性登录 Challenge (nonce + 浏览器绑定 state)
---@return table @Result
function Service:login_init()
  local initialized, ierr = self:_is_initialized()
  if initialized == nil then
    Logger.error('login_init', ierr)
    return Result.fail(500, '服务器内部错误')
  end
  if not initialized then
    return Result.fail(409, '系统尚未初始化')
  end

  -- 顺带清理已过期的 challenge (失败不影响主流程)
  local _, cerr = self.auth:cleanup_challenges()
  if cerr then
    Logger.error('login_init.cleanup', cerr)
  end

  local nonce = Crypto.random_hex(32)
  local state = Crypto.random_hex(32)
  local state_hash = Crypto.sha256_hex(state)

  local ret, err = self.auth:create_challenge(nonce, state_hash)
  if not ret then
    Logger.error('login_init.insert', err)
    return Result.fail(500, '服务器内部错误')
  end

  return Result.ok({ nonce = nonce }, {
    {
      name = Constants.COOKIE_STATE,
      value = state,
      opt = {
        path = Constants.COOKIE_STATE_PATH,
        httponly = true,
        samesite = 'Lax',
        ['max-age'] = 300,
      },
    },
  })
end

---comment 登录
---@param input table @{ username, password, nonce, state, ip, user_agent }
---@return table @Result
function Service:login(input)
  input = type(input) == 'table' and input or { }
  local username = type(input.username) == 'string' and input.username or ''
  local password = type(input.password) == 'string' and input.password or ''
  local nonce = type(input.nonce) == 'string' and input.nonce or ''
  local state = type(input.state) == 'string' and input.state or ''
  local ip = Text.clamp(input.ip, 64)
  local user_agent = Text.clamp(input.user_agent, 255)

  if username == '' or password == '' or nonce == '' then
    return Result.fail(400, '参数不完整')
  end
  if #username > 64 or #password > 256 then
    return Result.fail(400, '参数不合法')
  end

  local clear_state = { { name = Constants.COOKIE_STATE, path = Constants.COOKIE_STATE_PATH } }

  local initialized, ierr = self:_is_initialized()
  if initialized == nil then
    Logger.error('login.init_status', ierr)
    return Result.fail(500, '服务器内部错误', clear_state)
  end
  if not initialized then
    return Result.fail(409, '系统尚未初始化', clear_state)
  end

  local invalid_challenge = { reason = 'challenge_invalid' }

  if state == '' then
    return Result.fail(401, '登录请求已失效，请刷新后重试', clear_state, invalid_challenge)
  end

  -- 原子消费 challenge: 必须 affected_rows == 1 才继续 (防重放/防跨站登录)
  local state_hash = Crypto.sha256_hex(state)
  local upd, uerr = self.auth:consume_challenge(nonce, state_hash)
  if not upd then
    Logger.error('login.challenge', uerr)
    return Result.fail(500, '服务器内部错误', clear_state)
  end
  if (tonumber(upd.affected_rows) or 0) ~= 1 then
    return Result.fail(401, '登录请求已失效，请刷新后重试', clear_state, invalid_challenge)
  end

  local rows, qerr = self.user:find_by_username(username)
  if not rows then
    Logger.error('login.user_query', qerr)
    return Result.fail(500, '服务器内部错误', clear_state)
  end
  local user = rows[1]
  if not user then
    -- 用户不存在: 执行等价耗时校验, 防止通过响应时间枚举账号
    self.password:dummy_verify(password)
    self:_login_log(nil, username, ip, user_agent, 0, 'bad_credentials')
    return Result.fail(401, '账号或密码错误', clear_state)
  end

  if tonumber(user.status) ~= 1 then
    self:_login_log(user.id, username, ip, user_agent, 0, 'disabled')
    return Result.fail(403, '账号已禁用', clear_state)
  end

  if not self.password:verify(password, user.password_hash) then
    self:_login_log(user.id, username, ip, user_agent, 0, 'bad_credentials')
    return Result.fail(401, '账号或密码错误', clear_state)
  end

  local sid = Crypto.random_hex(32)
  local sid_hash = Crypto.sha256_hex(sid)
  local ttl = self.config.session_ttl

  local sret, serr = self.auth:create_session(sid_hash, user.id, ip, user_agent, ttl)
  if not sret then
    Logger.error('login.session_insert', serr)
    self:_login_log(user.id, username, ip, user_agent, 0, 'internal_error')
    return Result.fail(500, '服务器内部错误', clear_state)
  end

  local iret, ierr2 = self.user:touch_login(user.id, ip)
  if not iret then
    Logger.error('login.user_update', ierr2)
  end

  self:_login_log(user.id, username, ip, user_agent, 1, 'ok')

  return Result.ok({ }, {
    {
      name = Constants.COOKIE_SID,
      value = sid,
      opt = {
        path = '/',
        httponly = true,
        samesite = 'Lax',
        ['max-age'] = ttl,
      },
    },
  }, clear_state)
end

---comment GET /api/admin/me: 当前登录用户信息
---@param user_ctx table
---@return table @Result
function Service:me(user_ctx)
  local roles = setmetatable({ }, ccjson.Array)
  for i = 1, #user_ctx.roles do
    local r = user_ctx.roles[i]
    roles[i] = { id = r.id, code = r.code, name = r.name }
  end
  local permissions = setmetatable({ }, ccjson.Array)
  for i = 1, #user_ctx.permissions do
    permissions[i] = user_ctx.permissions[i]
  end
  return Result.ok({
    user = {
      id = user_ctx.id,
      username = user_ctx.username,
      nickname = user_ctx.nickname or '',
      avatar = user_ctx.avatar or '',
      email = user_ctx.email or '',
      roles = roles,
      permissions = permissions,
      is_super = user_ctx.is_super == true,
    },
  })
end

---comment POST /api/admin/logout: 注销会话 (幂等)
---@param sid string? @Cookie 中的原始 session id
---@return table @Result
function Service:logout(sid)
  local clear = { { name = Constants.COOKIE_SID, path = '/' } }
  if type(sid) == 'string' and sid ~= '' then
    local sid_hash = Crypto.sha256_hex(sid)
    local ret, err = self.auth:revoke_session(sid_hash)
    if not ret then
      Logger.error('logout.revoke', err)
    end
  end
  return Result.ok(true, nil, clear)
end

return class.module('Lua.Admin.Auth.Service', Service)
