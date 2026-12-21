-- lualib/admin/http/response.lua — 统一 HTTP 响应输出
--
-- 响应体约定: { code, success, msg, data }
-- - ok/fail 附加安全响应头 (禁止缓存 / 禁止 MIME 嗅探 / 禁止被跨站 frame 嵌入)
-- - send_result 把领域服务的 Result 表序列化为 HTTP 响应 (先写 Cookie, 再发 body)
-- 用法: local Response = require "admin.http.response"; Response.ok(res, data)

local ccjson = require "ccjson"
local Cookie = require "admin.http.cookie"

local type = type

local Response = { }

---comment 追加统一安全响应头
---@param res Lua.Httpd.Server.Response
function Response.security_headers(res)
  res:append('Cache-Control', 'no-store')
  res:append('X-Content-Type-Options', 'nosniff')
  res:append('X-Frame-Options', 'SAMEORIGIN')
end

---comment 统一成功响应: HTTP 200 `{code=200,success=true,msg="ok",data=data}`
---@param res Lua.Httpd.Server.Response
---@param data any @响应数据 (nil 编码为 JSON null)
function Response.ok(res, data)
  Response.security_headers(res)
  res:json({
    code = 200,
    success = true,
    msg = 'ok',
    data = data == nil and ccjson.null or data,
  })
end

---comment 统一失败响应: HTTP `code` `{code=code,success=false,msg=msg,data=data|null}`
---@param res Lua.Httpd.Server.Response
---@param code integer @HTTP 状态码 (400/401/403/404/405/409/500/503 等)
---@param msg string @错误信息(面向调用方, 不泄漏 SQL/内部细节)
---@param data? any @错误附加数据 (nil 编码为 JSON null)
function Response.fail(res, code, msg, data)
  Response.security_headers(res)
  res:append('Content-Type', 'application/json; charset=utf-8')
  local body = ccjson.encode({
    code = code,
    success = false,
    msg = msg or '',
    data = data == nil and ccjson.null or data,
  })
  -- Response 没有公开的 setcode: throw 会设置状态码并发送原始 body (headers 已在上面 append)
  res:throw(code, body)
end

---comment 返回 HTML 页面 (带安全头)
---@param res Lua.Httpd.Server.Response
---@param html string
function Response.html(res, html)
  Response.security_headers(res)
  res:html(html)
end

---comment 纯文本错误响应 (入口页面路由使用, 不返回 JSON)
---@param res Lua.Httpd.Server.Response
---@param code integer
---@param text string
function Response.text(res, code, text)
  Response.security_headers(res)
  res:append('Content-Type', 'text/plain; charset=utf-8')
  res:throw(code, text)
end

---comment 302 重定向 (带安全头; Response:redirect 会清空既有 headers, 故手工组合)
---@param res Lua.Httpd.Server.Response
---@param code integer @301/302/303/307/308
---@param location string @跳转目标(站内路径)
function Response.redirect(res, code, location)
  Response.security_headers(res)
  res:append('Location', location)
  res:throw(code, '')
end

---comment 把领域服务结果表写为 HTTP 响应 (Cookie 先写入响应对象, 再发送 body)
---@param res Lua.Httpd.Server.Response
---@param result table @Result: { code, msg?, data?, cookies?, clear_cookies? }
function Response.send_result(res, result)
  if type(result) ~= 'table' then
    return Response.fail(res, 500, '服务器内部错误')
  end
  if result.cookies then
    for i = 1, #result.cookies do
      local c = result.cookies[i]
      Cookie.set(res, c.name, c.value, c.opt)
    end
  end
  if result.clear_cookies then
    for i = 1, #result.clear_cookies do
      local c = result.clear_cookies[i]
      Cookie.clear(res, c.name, c.path)
    end
  end
  if result.code == 200 then
    Response.ok(res, result.data)
  else
    Response.fail(res, result.code, result.msg or '请求失败', result.data)
  end
end

return Response
