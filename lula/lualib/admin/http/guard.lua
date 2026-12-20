-- lualib/admin/http/guard.lua — 鉴权与入口页面守卫 (Lua.Admin.Http.Guard)
--
-- 依赖注入: Guard({ session = <Auth.Session>, bootstrap = <Auth.Bootstrap>, config = <Config> })
--   require_auth(req, res)            API 鉴权: 校验会话 → 续期 Cookie; 失败已发 401/500 并清 Cookie
--   redirect_if_uninitialized(res)    入口页初始化守卫: 未初始化 302 /init.html
--   page_session(req, res)            入口页会话检查 (返回 user, failed, sid)
-- 用法: local Guard = require "admin.http.guard"; local guard = Guard({ ... })

local Constants = require "admin.core.constants"
local Logger = require "admin.core.logger"
local Cookie = require "admin.http.cookie"
local Request = require "admin.http.request"
local Response = require "admin.http.response"

local class = require "class"

local type, tostring = type, tostring

---@class Lua.Admin.Http.GuardDeps
---@field session Lua.Admin.Auth.Session
---@field bootstrap Lua.Admin.Auth.Bootstrap
---@field config Lua.Admin.Config

---@class Lua.Admin.Http.Guard
local Guard = class.class('Lua.Admin.Http.Guard')

---comment 构造 (ctor 模板)
---@param deps Lua.Admin.Http.GuardDeps
function Guard:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Http.GuardDeps
function Guard:init(deps)
  assert(type(deps) == 'table' and deps.session and deps.bootstrap and deps.config,
    'Guard(...) requires { session = ..., bootstrap = ..., config = ... }')
  self.session = deps.session
  self.bootstrap = deps.bootstrap
  self.config = deps.config
end

---comment API 鉴权: 读取 sid Cookie → 校验会话 → 加载角色权限 → 滑动续期 Cookie
--- 失败时直接发送 401/500 JSON (并清除 Cookie), 返回 nil
---@param req Lua.Httpd.Server.Request
---@param res Lua.Httpd.Server.Response
---@return table? user_ctx
function Guard:require_auth(req, res)
  local sid = Request.cookie(req, Constants.COOKIE_SID)
  local user, err = self.session:authenticate(sid)
  if err then
    Logger.error('auth', 'authenticate failed: ' .. tostring(err))
    Response.fail(res, 500, '服务器内部错误')
    return nil
  end
  if not user then
    Cookie.clear_session(res)
    Response.fail(res, 401, '未登录或登录已过期')
    return nil
  end
  -- 服务端已滑动续期 (last_seen_at/expires_at), 同步续期浏览器 Cookie
  Cookie.set_session(res, sid or '', self.config.session_ttl)
  return user
end

---comment 权限校验: 超级管理员直接放行, 否则要求具备指定权限码
--- 失败时已发送 403 JSON, 返回 false
---@param req Lua.Httpd.Server.Request
---@param res Lua.Httpd.Server.Response
---@param user_ctx table
---@param code string
---@return boolean ok
function Guard:require_perm(req, res, user_ctx, code)
  if type(user_ctx) ~= 'table' then
    Response.fail(res, 401, '未登录或登录已过期')
    return false
  end
  if user_ctx.is_super == true then
    return true
  end
  local set = user_ctx.permission_set
  if type(set) == 'table' and set[code] == true then
    return true
  end
  Response.fail(res, 403, '无权限执行该操作')
  return false
end

---comment 权限校验: 具备任一权限码即可
---@param req Lua.Httpd.Server.Request
---@param res Lua.Httpd.Server.Response
---@param user_ctx table
---@param codes string[]
---@return boolean ok
function Guard:require_any_perm(req, res, user_ctx, codes)
  if type(user_ctx) ~= 'table' then
    Response.fail(res, 401, '未登录或登录已过期')
    return false
  end
  if user_ctx.is_super == true then
    return true
  end
  local set = user_ctx.permission_set
  if type(set) == 'table' and type(codes) == 'table' then
    for i = 1, #codes do
      if set[codes[i]] == true then
        return true
      end
    end
  end
  Response.fail(res, 403, '无权限执行该操作')
  return false
end

---comment 仅超级管理员可执行 (危险操作强制校验)
---@param req Lua.Httpd.Server.Request
---@param res Lua.Httpd.Server.Response
---@param user_ctx table
---@return boolean ok
function Guard:require_super(req, res, user_ctx)
  if type(user_ctx) ~= 'table' then
    Response.fail(res, 401, '未登录或登录已过期')
    return false
  end
  if user_ctx.is_super == true then
    return true
  end
  Response.fail(res, 403, '仅超级管理员可执行该操作')
  return false
end

---comment 入口页初始化守卫: 未初始化时 302 /init.html (服务端按 DB 标记判断)
--- 已发送响应 (302 / 500) 时返回 true, 调用方直接结束即可。
---@param res Lua.Httpd.Server.Response
---@return boolean redirected
function Guard:redirect_if_uninitialized(res)
  local status = self.bootstrap:init_status()
  if status.code ~= 200 then
    Response.text(res, 500, '服务器内部错误')
    return true
  end
  if not status.data.initialized then
    Response.redirect(res, 302, '/init.html')
    return true
  end
  return false
end

---comment 入口页会话检查 (只读不续期 Cookie, 由调用方按页面规则处理)
---@param req Lua.Httpd.Server.Request
---@param res Lua.Httpd.Server.Response
---@return table? user, boolean failed, string? sid
function Guard:page_session(req, res)
  local sid = Request.cookie(req, Constants.COOKIE_SID)
  local user, err = self.session:check_session(sid)
  if err then
    Logger.error('page', 'session check failed: ' .. tostring(err))
    Response.text(res, 500, '服务器内部错误')
    return nil, true
  end
  return user, false, sid
end

return class.module('Lua.Admin.Http.Guard', Guard)
