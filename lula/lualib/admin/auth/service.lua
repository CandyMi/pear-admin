-- lualib/admin/auth/service.lua — 登录 / 注销 / 当前用户用例 (Lua.Admin.Auth.Service)
--
-- 依赖注入: Service({ meta = <Repo.Meta>, auth = <Repo.Auth>, user = <Repo.User>,
--                     password = <Auth.Password>, config = <Config> })
-- 方法返回统一结果表 (见 core/result.lua), 与 HTTP 层解耦。
--
-- 安全要点:
--   - login challenge: nonce + 浏览器绑定 state Cookie, 原子 UPDATE used_at 占位 (affected_rows=1)
--   - 主动刷新验证码时传旧 nonce 作废旧 challenge (删除失败只记日志, 过期清理兜底)
--   - 图形验证码: 验证码摘要与 state 绑定写入现有 lula_state_hash (sha256(state:验证码), 无需改表),
--     一次性校验; 校验失败同样消费 challenge, 前端重新 login-init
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
local os_time = os.time

-- 过期 challenge 清理节流间隔 (秒): 避免每次 login-init 都执行 DELETE
local CHALLENGE_CLEANUP_INTERVAL = 60

---@class Lua.Admin.Auth.ServiceDeps
---@field meta Lua.Admin.Repo.Meta
---@field auth Lua.Admin.Repo.Auth
---@field user Lua.Admin.Repo.User
---@field password Lua.Admin.Auth.Password
---@field config Lua.Admin.Config
---@field captcha? Lua.Admin.Auth.Captcha @图形验证码 (未传视为不启用, 便于测试注入)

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
  self.captcha = deps.captcha
  self._challenge_cleanup_at = nil
end

---comment 是否启用图形验证码 (未注入 captcha 或 enabled=false 时关闭)
---@return boolean
function Service:_captcha_enabled()
  return self.captcha ~= nil and self.captcha.enabled ~= false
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

---comment 生成一次性登录 Challenge (nonce + 浏览器绑定 state + 图形验证码)
---@param opt? table @{ prev_nonce?: string } 可选: 旧 nonce 用于作废旧 challenge
---@return table @Result
function Service:login_init(opt)
  opt = type(opt) == 'table' and opt or { }

  local initialized, ierr = self:_is_initialized()
  if initialized == nil then
    Logger.error('login_init', ierr)
    return Result.fail(500, '服务器内部错误')
  end
  if not initialized then
    return Result.fail(409, '系统尚未初始化')
  end

  -- 顺带清理已过期的 challenge (节流: 每进程最多每 60 秒一次; 失败不影响主流程)
  local now = os_time()
  if self._challenge_cleanup_at == nil or now - self._challenge_cleanup_at >= CHALLENGE_CLEANUP_INTERVAL then
    self._challenge_cleanup_at = now
    local _, cerr = self.auth:cleanup_challenges()
    if cerr then
      Logger.error('login_init.cleanup', cerr)
    end
  end

  local nonce = Crypto.random_hex(32)
  local state = Crypto.random_hex(32)
  local captcha_enabled = self:_captcha_enabled()
  local captcha_image = nil
  local captcha_length = nil
  local state_hash
  if captcha_enabled then
    local gen, gerr = self.captcha:generate()
    if not gen or type(gen.code) ~= 'string' or gen.code == ''
      or type(gen.image) ~= 'string' or gen.image == '' then
      Logger.error('login_init.captcha', gerr or 'invalid captcha result')
      return Result.fail(500, '服务器内部错误')
    end
    -- 验证码摘要与 state 绑定后存入 challenge.lula_state_hash, 不新增表字段
    state_hash = self.captcha:state_hash(state, gen.code)
    if state_hash == '' then
      Logger.error('login_init.captcha', 'invalid captcha state hash')
      return Result.fail(500, '服务器内部错误')
    end
    captcha_image = gen.image
    captcha_length = self.captcha.length or Constants.CAPTCHA_DEFAULT_LENGTH
  else
    state_hash = Crypto.sha256_hex(state)
  end

  local ret, err = self.auth:create_challenge(nonce, state_hash)
  if not ret then
    Logger.error('login_init.insert', err)
    return Result.fail(500, '服务器内部错误')
  end

  -- 主动刷新验证码时作废旧 challenge (先建新再删旧; 删除失败只记日志, 不影响本次刷新; 过期清理兜底)
  local prev_nonce = type(opt.prev_nonce) == 'string' and opt.prev_nonce or ''
  if #prev_nonce == 64 and prev_nonce:match('^%x+$') ~= nil then
    local _, derr = self.auth:delete_challenge(prev_nonce)
    if derr then
      Logger.error('login_init.delete_challenge', derr)
    end
  end

  local data = { nonce = nonce, captcha_enabled = captcha_enabled }
  if captcha_image then
    data.captcha = captcha_image
    data.captcha_length = captcha_length
  end
  return Result.ok(data, {
    {
      name = Constants.COOKIE_STATE,
      value = state,
      opt = {
        path = Constants.COOKIE_STATE_PATH,
        httponly = true,
        samesite = 'Lax',
        ['max-age'] = Constants.CHALLENGE_TTL,
      },
    },
  })
end

---comment 登录
---@param input table @{ username, password, nonce, captcha?, state, ip, user_agent }
---@return table @Result
function Service:login(input)
  input = type(input) == 'table' and input or { }
  local username = type(input.username) == 'string' and input.username or ''
  local password = type(input.password) == 'string' and input.password or ''
  local nonce = type(input.nonce) == 'string' and input.nonce or ''
  local captcha_answer = type(input.captcha) == 'string' and input.captcha or ''
  local state = type(input.state) == 'string' and input.state or ''
  local ip = Text.clamp(input.ip, 64)
  local user_agent = Text.clamp(input.user_agent, 255)
  local captcha_enabled = self:_captcha_enabled()

  if username == '' or password == '' or nonce == '' then
    return Result.fail(400, '参数不完整')
  end
  if captcha_enabled and (captcha_answer == '' or captcha_answer:match('^%s*$') ~= nil) then
    return Result.fail(400, '请输入验证码')
  end
  if #username > 64 or #password > 256 or #captcha_answer > 64 then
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
  if captcha_enabled then
    -- 先查 challenge 中已绑定的 state+验证码摘要, 再原子消费; 消费后再校验验证码, 防止同一 challenge 反复猜验证码
    local rows, qerr = self.auth:find_challenge_state(nonce)
    if not rows then
      Logger.error('login.challenge_state', qerr)
      return Result.fail(500, '服务器内部错误', clear_state)
    end
    local stored_hash = rows[1] and rows[1].lula_state_hash or ''
    if type(stored_hash) ~= 'string' or stored_hash == '' then
      return Result.fail(401, '登录请求已失效，请刷新后重试', clear_state, invalid_challenge)
    end
    local upd, uerr = self.auth:consume_challenge(nonce, stored_hash)
    if not upd then
      Logger.error('login.challenge', uerr)
      return Result.fail(500, '服务器内部错误', clear_state)
    end
    if (tonumber(upd.affected_rows) or 0) ~= 1 then
      return Result.fail(401, '登录请求已失效，请刷新后重试', clear_state, invalid_challenge)
    end
    -- 图形验证码: 在查账号/校验密码之前校验 (失败同样已消费 challenge)
    if not self.captcha:verify_state(state, captcha_answer, stored_hash) then
      self:_login_log(nil, username, ip, user_agent, 0, 'captcha_invalid')
      return Result.fail(401, '验证码错误', clear_state, { reason = 'captcha_invalid' })
    end
  else
    local state_hash = Crypto.sha256_hex(state)
    local upd, uerr = self.auth:consume_challenge(nonce, state_hash)
    if not upd then
      Logger.error('login.challenge', uerr)
      return Result.fail(500, '服务器内部错误', clear_state)
    end
    if (tonumber(upd.affected_rows) or 0) ~= 1 then
      return Result.fail(401, '登录请求已失效，请刷新后重试', clear_state, invalid_challenge)
    end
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
