-- lualib/admin/http/router.lua — 路由注册小工具
--
-- 统一处理: 方法校验与 Allow 头、异常捕获 (500 统一 JSON)、日志、POST JSON 请求体读取。
--   Router.json(server, path, methods, handler)  API 路由 (JSON 405)
--   Router.page(server, path, handler)           入口页面 (纯文本 405, 仅 GET)
-- 用法: local Router = require "admin.http.router"

local Logger = require "admin.core.logger"
local Request = require "admin.http.request"
local Response = require "admin.http.response"
local Security = require "admin.http.security"
local Timing = require "admin.http.timing"

local pcall, tostring, type = pcall, tostring, type

local Router = { }

---comment 捕获 handler 异常 → 500 统一 JSON (已发送响应则不重复发送)
---@param handler fun(req:Lua.Httpd.Server.Request, res:Lua.Httpd.Server.Response)
---@return fun(req:Lua.Httpd.Server.Request, res:Lua.Httpd.Server.Response)
function Router.safe(handler)
  return function (req, res)
    local ok, err = pcall(handler, req, res)
    if not ok then
      Logger.error('httpd', 'handler error: ' .. tostring(err))
      if not res:issend() then
        Response.fail(res, 500, '服务器内部错误')
      end
    end
  end
end

---comment 注册 API 路由 (只允许指定 HTTP 方法, 其余返回 JSON 405)
---@param server Lua.Httpd.Server
---@param path string
---@param methods string[] @允许的方法, 如 { 'GET', 'POST' }
---@param handler fun(req:Lua.Httpd.Server.Request, res:Lua.Httpd.Server.Response, method:string, timing:Lua.Admin.Http.TimingContext|table)
function Router.json(server, path, methods, handler)
  local allow = table.concat(methods, ', ')
  local set = { }
  for i = 1, #methods do
    set[methods[i]] = true
  end
  server:use(path, Router.safe(function (req, res)
    local method = Request.method(req)
    if not set[method] then
      res:append('Allow', allow)
      Response.fail(res, 405, '请求方法不允许')
      return
    end
    local timing = Timing.for_request(res)
    handler(req, res, method, timing)
  end))
end

---comment 注册入口页面路由 (仅允许 GET, 其余返回纯文本 405)
---@param server Lua.Httpd.Server
---@param path string
---@param handler fun(req:Lua.Httpd.Server.Request, res:Lua.Httpd.Server.Response, timing:Lua.Admin.Http.TimingContext|table)
function Router.page(server, path, handler)
  server:use(path, Router.safe(function (req, res)
    if Request.method(req) ~= 'GET' then
      res:append('Allow', 'GET')
      Response.text(res, 405, 'Method Not Allowed')
      return
    end
    local timing = Timing.for_request(res)
    handler(req, res, timing)
  end))
end

---comment 校验 POST 来源; 失败时已发送 JSON 错误响应
---@param req Lua.Httpd.Server.Request
---@param res Lua.Httpd.Server.Response
---@param allowed_origins? table<string, boolean> @可信跨源 Origin 集合
---@return boolean ok
function Router.check_post(req, res, allowed_origins)
  local ok, code, msg = Security.check_post(req, allowed_origins)
  if not ok then
    Response.fail(res, code or 403, msg or '非法请求来源')
    return false
  end
  return true
end

---comment 读取 POST JSON 请求体 (先校验来源); 失败时已发送错误响应
---@param req Lua.Httpd.Server.Request
---@param res Lua.Httpd.Server.Response
---@param allowed_origins? table<string, boolean> @可信跨源 Origin 集合
---@return table? body
function Router.read_post_json(req, res, allowed_origins)
  if not Router.check_post(req, res, allowed_origins) then
    return nil
  end
  local body, berr = Request.json_body(req)
  if not body then
    Logger.error('httpd', 'invalid body: ' .. tostring(berr))
    Response.fail(res, 400, '请求体格式错误')
    return nil
  end
  return body
end

return Router
