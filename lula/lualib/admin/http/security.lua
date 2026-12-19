-- lualib/admin/http/security.lua — POST 请求来源校验 (CSRF 防护)
--
-- 1. X-Requested-With 必须为 XMLHttpRequest (挡跨站简单表单提交)
-- 2. 存在 Origin 时: 必须与 Host 同源, 或命中可信 Origin 白名单 (跨源 CORS 场景)
-- 用法: local Security = require "admin.http.security"; local ok, code, msg = Security.check_post(req, allowed_origins)

local Request = require "admin.http.request"

local type = type
local lower = string.lower

local Security = { }

---comment 从 Origin 提取 authority (host[:port])
---@param origin any
---@return string?
function Security.origin_authority(origin)
  if type(origin) ~= 'string' then
    return nil
  end
  local authority = origin:match('^%a[%w+.-]*://([^/]+)')
  if not authority or authority == '' then
    return nil
  end
  authority = authority:gsub('^.*@', '') -- 去掉可能的 userinfo@
  return authority
end

---comment 校验 POST 请求来源
---@param req Lua.Httpd.Server.Request
---@param allowed_origins? table<string, boolean> @可信跨源 Origin 集合 (精确匹配 Origin)
---@return boolean ok, integer? code, string? msg
function Security.check_post(req, allowed_origins)
  local method = Request.method(req)
  if method ~= 'POST' then
    return false, 405, '请求方法不允许'
  end
  local xrw = Request.header(req, 'X-Requested-With')
  if type(xrw) ~= 'string' or lower(xrw) ~= 'xmlhttprequest' then
    return false, 403, '非法请求来源'
  end
  local origin = Request.header(req, 'Origin')
  if origin ~= nil then
    if not (allowed_origins and allowed_origins[origin] == true) then
      local authority = Security.origin_authority(origin)
      local host = Request.header(req, 'Host')
      if type(host) ~= 'string' or authority == nil or lower(authority) ~= lower(host) then
        return false, 403, '非法请求来源'
      end
    end
  end
  return true
end

return Security
