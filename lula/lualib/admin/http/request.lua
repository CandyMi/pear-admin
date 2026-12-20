-- lualib/admin/http/request.lua — HTTP 请求信息提取
--
-- 封装对 httpd Request 的读取: 方法 / 大小写不敏感 header / Cookie / JSON 请求体 / ip / UA。
-- 用法: local Request = require "admin.http.request"; Request.header(req, 'Origin')

local ccjson = require "ccjson"

local type, pairs, pcall = type, pairs, pcall
local lower = string.lower

local Request = { }

---comment 请求方法
---@param req Lua.Httpd.Server.Request
---@return string?
function Request.method(req)
  if not req or type(req.get_method) ~= 'function' then
    return nil
  end
  return req:get_method()
end

---comment 请求路径
---@param req Lua.Httpd.Server.Request
---@return string
function Request.path(req)
  if not req or type(req.get_path) ~= 'function' then
    return ''
  end
  return req:get_path() or ''
end

---comment 客户端 IP
---@param req Lua.Httpd.Server.Request
---@return string?
function Request.ip(req)
  if not req or type(req.get_ip) ~= 'function' then
    return nil
  end
  return req:get_ip()
end

---comment 大小写不敏感读取请求头
---@param req Lua.Httpd.Server.Request
---@param name string
---@return string?
function Request.header(req, name)
  if not req or type(req.get_header) ~= 'function' then
    return nil
  end
  local headers = req:get_header()
  if type(headers) ~= 'table' then
    return nil
  end
  local lname = lower(name)
  local found
  for k, v in pairs(headers) do
    if type(k) == 'string' and lower(k) == lname then
      found = v
    end
  end
  return found
end

---comment 读取 User-Agent 请求头
---@param req Lua.Httpd.Server.Request
---@return string?
function Request.user_agent(req)
  return Request.header(req, 'User-Agent')
end

---comment 解析 Cookie 并取指定键 (大小写不敏感读取 Cookie 头, 不依赖 Request:get_cookie)
---@param req Lua.Httpd.Server.Request
---@param name string
---@return string?
function Request.cookie(req, name)
  local raw = Request.header(req, 'cookie')
  if type(raw) == 'string' and raw ~= '' then
    for part in raw:gmatch('[^;]+') do
      local k, v = part:match('^%s*([^=]-)%s*=%s*(.-)%s*$')
      if k == name then
        v = v:gsub('^"(.*)"$', '%1')
        return v
      end
    end
    return nil
  end
  -- 回退: 请求对象自带 get_cookie (例如测试构造的 fake req)
  local fn = req and req.get_cookie
  if type(fn) == 'function' then
    local ok, v = pcall(fn, req, name)
    if ok then
      return v
    end
  end
  return nil
end

---comment 解码 URL 组件 (a+b%20c -> a b c)
---@param s any
---@return string
function Request.url_decode(s)
  if type(s) ~= 'string' or s == '' then
    return ''
  end
  local text = s:gsub('+', ' ')
  text = text:gsub('%%(%x%x)', function (hex)
    return string.char(tonumber(hex, 16))
  end)
  return text
end

---comment 解析查询参数 (a=1&b=2)
--- 优先 req:get_args() (httpd 已解析), 无结果时解析 get_path() 中的 query string (便于测试与兜底)
---@param req Lua.Httpd.Server.Request
---@return table<string, string>
function Request.query(req)
  local args = req and req.get_args and req:get_args() or nil
  if type(args) == 'table' and next(args) ~= nil then
    return args
  end
  local result = { }
  local path = Request.path(req)
  local qs = path:match('%?(.*)$')
  if not qs or qs == '' then
    return result
  end
  for pair in qs:gmatch('[^&]+') do
    local k, v = pair:match('^([^=]*)=(.*)$')
    if not k then
      k, v = pair, ''
    end
    k = Request.url_decode(k)
    v = Request.url_decode(v)
    if k ~= '' and result[k] == nil then
      result[k] = v
    end
  end
  return result
end

---comment 读取并解析 JSON 请求体
--- 优先 req:get_body() + ccjson.decode; 无 body 时回退 req:get_args() (httpd 已解析的 JSON/form 参数)
---@param req Lua.Httpd.Server.Request
---@return table? tab, string? err
function Request.json_body(req)
  local body = req and req.get_body and req:get_body() or nil
  if type(body) == 'string' and body ~= '' then
    local tab, derr = ccjson.decode(body)
    if type(tab) ~= 'table' then
      return nil, derr or 'invalid json'
    end
    return tab
  end
  local args = req and req.get_args and req:get_args() or nil
  if type(args) == 'table' then
    return args
  end
  return { }
end

return Request
