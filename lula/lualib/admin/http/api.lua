-- lualib/admin/http/api.lua — /api/admin/* 路由注册
--
--   GET  /api/admin/init        初始化状态 (无需登录)
--   POST /api/admin/init        初始化管理员 (initToken + username + password)
--   GET  /api/admin/login-init  生成登录 Challenge (nonce + 图形验证码 + state Cookie; 可选 ?nonce=旧nonce 作废旧 challenge)
--   POST /api/admin/login       登录 (username + password + nonce + captcha + state Cookie)
--   POST /api/admin/logout      注销 (幂等, 无需登录)
--   GET  /api/admin/me          当前用户信息 (需登录)
--   GET  /api/admin/menu        RBAC 菜单树 (需登录)
--   GET  /api/admin/bootstrap   首页初始化聚合数据 (用户 + 菜单 + 站点, 一次认证; 保留 /me、/menu、/site 独立接口)
-- 系统管理相关路由（用户/角色/权限/日志/仪表盘/设置/个人资料）见 http/routes.lua。
-- POST 统一校验 X-Requested-With 与 Origin/Host 同源或可信 Origin 白名单 (见 http/security.lua)。
-- 用法: local Api = require "admin.http.api"; Api.register(server, deps)

local Constants = require "admin.core.constants"
local Result = require "admin.core.result"
local Request = require "admin.http.request"
local Response = require "admin.http.response"
local Router = require "admin.http.router"
local Routes = require "admin.http.routes"

local Api = { }

---@class Lua.Admin.Http.ApiDeps
---@field bootstrap Lua.Admin.Auth.Bootstrap
---@field auth Lua.Admin.Auth.Service
---@field menu Lua.Admin.Menu.Service
---@field guard Lua.Admin.Http.Guard
---@field profile? Lua.Admin.Services.Profile
---@field users? Lua.Admin.Services.User
---@field roles? Lua.Admin.Services.Role
---@field permissions? Lua.Admin.Services.Permission
---@field logs? Lua.Admin.Services.Log
---@field dashboard? Lua.Admin.Services.Dashboard
---@field settings? Lua.Admin.Services.Setting
---@field allowed_origins? table<string, boolean> @可信跨源 Origin 集合 (未传则仅允许同源)

---comment 注册全部 API 路由
---@param server Lua.Httpd.Server
---@param deps Lua.Admin.Http.ApiDeps
function Api.register(server, deps)
  local bootstrap = deps.bootstrap
  local auth = deps.auth
  local menu = deps.menu
  local guard = deps.guard
  local allowed_origins = deps.allowed_origins

  --MARK: API — 初始化状态 / 初始化管理员
  Router.json(server, '/api/admin/init', { 'GET', 'POST' }, function (req, res, method)
    if method == 'GET' then
      Response.send_result(res, bootstrap:init_status())
      return
    end
    local body = Router.read_post_json(req, res, allowed_origins)
    if not body then
      return
    end
    Response.send_result(res, bootstrap:init_admin(body))
  end)

  --MARK: API — 登录 Challenge (可选 nonce=旧 nonce, 主动刷新验证码时作废旧 challenge)
  Router.json(server, '/api/admin/login-init', { 'GET' }, function (req, res)
    local query = Request.query(req)
    Response.send_result(res, auth:login_init({
      prev_nonce = query.nonce,
    }))
  end)

  --MARK: API — 登录
  Router.json(server, '/api/admin/login', { 'POST' }, function (req, res)
    local body = Router.read_post_json(req, res, allowed_origins)
    if not body then
      return
    end
    Response.send_result(res, auth:login({
      username = body.username,
      password = body.password,
      nonce = body.nonce,
      captcha = body.captcha,
      state = Request.cookie(req, Constants.COOKIE_STATE),
      ip = Request.ip(req),
      user_agent = Request.user_agent(req),
    }))
  end)

  --MARK: API — 注销 (幂等, 不要求已登录)
  Router.json(server, '/api/admin/logout', { 'POST' }, function (req, res)
    if not Router.check_post(req, res, allowed_origins) then
      return
    end
    Response.send_result(res, auth:logout(Request.cookie(req, Constants.COOKIE_SID)))
  end)

  --MARK: API — 当前用户信息 (需登录)
  Router.json(server, '/api/admin/me', { 'GET' }, function (req, res)
    local user = guard:require_auth(req, res)
    if not user then
      return
    end
    Response.send_result(res, auth:me(user))
  end)

  --MARK: API — 菜单树 (需登录)
  Router.json(server, '/api/admin/menu', { 'GET' }, function (req, res)
    local user = guard:require_auth(req, res)
    if not user then
      return
    end
    Response.send_result(res, menu:menu(user))
  end)

  --MARK: API — 首页初始化聚合数据 (需登录; 同一会话只认证一次, 减少首页并发请求的重复鉴权与查询)
  --  返回 { user, menus, site }; 保留 /me、/menu、/site 独立接口向后兼容
  Router.json(server, '/api/admin/bootstrap', { 'GET' }, function (req, res)
    local user = guard:require_auth(req, res)
    if not user then
      return
    end
    local me_res = auth:me(user)
    if me_res.code ~= 200 then
      Response.send_result(res, me_res)
      return
    end
    local menu_res = menu:menu(user)
    if menu_res.code ~= 200 then
      Response.send_result(res, menu_res)
      return
    end
    local settings = deps.settings
    local site_res
    if settings and type(settings.site_info) == 'function' then
      site_res = settings:site_info(user)
    else
      site_res = Result.ok({
        site_name = Constants.DEFAULT_SITE_NAME,
        announcement = Constants.DEFAULT_SITE_ANNOUNCEMENT,
        page_size = tonumber(Constants.DEFAULT_PAGE_SIZE) or Constants.PAGE_DEFAULT,
      })
    end
    if site_res.code ~= 200 then
      Response.send_result(res, site_res)
      return
    end
    Response.send_result(res, Result.ok({
      user = me_res.data and me_res.data.user or nil,
      menus = menu_res.data,
      site = site_res.data,
    }))
  end)

  -- 系统管理 / 个人资料 / 仪表盘 / 系统设置路由
  Routes.register(server, deps)
end

return Api
