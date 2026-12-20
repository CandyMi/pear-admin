-- lualib/admin/http/pages.lua — 入口页面路由注册 (/、/index.html、/login.html、/init.html)
--
-- 路由拦截静态目录中的同名文件 (服务端按 DB 标记与会话判断):
--   未初始化时:
--     GET / , GET /index.html , GET /login.html → 302 /init.html
--     GET /init.html → 返回 init.html
--   已初始化时:
--     GET / , GET /index.html   未登录 302 /login.html?redirect=<path>; 已登录返回 index.html
--     GET /login.html           已登录 302 /; 否则返回 login.html
--     GET /init.html            302 /login.html (禁止再访问初始化页面)
--   另: GET /admin/data/menu.json → 403 (禁止访问旧版静态菜单, 菜单由 /api/admin/menu 按角色返回)
-- 用法: local Pages = require "admin.http.pages"; Pages.register(server, deps)

local ccfs = require "ccfs"
local Logger = require "admin.core.logger"
local Text = require "admin.core.text"
local Cookie = require "admin.http.cookie"
local Request = require "admin.http.request"
local Response = require "admin.http.response"
local Router = require "admin.http.router"

local Pages = { }

---comment 读取 web_root 下的前端文件 (固定文件名, 无外部路径输入)
---@param web_root string
---@param filename string
---@return string? content, string? err
local function read_web_file(web_root, filename)
  local path = ccfs.concate(web_root, filename)
  local f, err = io.open(path, 'rb')
  if not f then
    return nil, err
  end
  local content = f:read('*a')
  f:close()
  if not content then
    return nil, 'read failed: ' .. path
  end
  return content
end

---comment 返回 web_root 下页面 HTML (缺失 404)
---@param res Lua.Httpd.Server.Response
---@param web_root string
---@param filename string
local function serve_page(res, web_root, filename)
  local content, err = read_web_file(web_root, filename)
  if not content then
    Logger.error('page', err)
    return Response.text(res, 404, '页面不存在')
  end
  Response.html(res, content)
end

---@class Lua.Admin.Http.PagesDeps
---@field bootstrap Lua.Admin.Auth.Bootstrap
---@field guard Lua.Admin.Http.Guard
---@field config Lua.Admin.Config
---@field web_root string

---comment 注册入口页面路由
---@param server Lua.Httpd.Server
---@param deps Lua.Admin.Http.PagesDeps
function Pages.register(server, deps)
  local bootstrap = deps.bootstrap
  local guard = deps.guard
  local config = deps.config
  local web_root = deps.web_root or config.web_root

  --MARK: 入口页面 — / 与 /index.html
  local function index_page(req, res)
    -- 未初始化: 入口页统一跳到初始化页
    if guard:redirect_if_uninitialized(res) then
      return
    end
    local user, failed, sid = guard:page_session(req, res)
    if failed then
      return
    end
    if not user then
      Cookie.clear_session(res)
      return Response.redirect(res, 302, '/login.html?redirect=' .. Text.url_encode(Request.path(req)))
    end
    Cookie.set_session(res, sid or '', config.session_ttl)
    serve_page(res, web_root, 'index.html')
  end
  Router.page(server, '/', index_page)
  Router.page(server, '/index.html', index_page)

  --MARK: 入口页面 — /login.html
  Router.page(server, '/login.html', function (req, res)
    -- 未初始化: 入口页统一跳到初始化页
    if guard:redirect_if_uninitialized(res) then
      return
    end
    local user, failed = guard:page_session(req, res)
    if failed then
      return
    end
    if user then
      return Response.redirect(res, 302, '/')
    end
    serve_page(res, web_root, 'login.html')
  end)

  --MARK: 入口页面 — /init.html (已初始化禁止再访问初始化页)
  Router.page(server, '/init.html', function (req, res)
    local status = bootstrap:init_status()
    if status.code ~= 200 then
      return Response.text(res, 500, '服务器内部错误')
    end
    if status.data.initialized then
      return Response.redirect(res, 302, '/login.html')
    end
    serve_page(res, web_root, 'init.html')
  end)

  --MARK: 静态资源 — 禁止访问旧版静态菜单 (在线菜单由 GET /api/admin/menu 按角色权限返回)
  Router.page(server, '/admin/data/menu.json', function (req, res)
    Response.fail(res, 403, '菜单数据请通过 /api/admin/menu 获取')
  end)
end

return Pages
