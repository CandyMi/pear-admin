-- lualib/admin/http/cookie.lua — Cookie 写入/清除
--
-- Cookie 名与路径常量来自 core/constants.lua; 这里负责对响应对象写入/清除 Cookie。
-- 用法: local Cookie = require "admin.http.cookie"; Cookie.set_session(res, sid, ttl)

local Constants = require "admin.core.constants"

local Cookie = { }

---comment 设置 Cookie (opt: max-age/expires/domain/path/secure/httponly/samesite)
---@param res Lua.Httpd.Server.Response
---@param name string
---@param value string
---@param opt table
function Cookie.set(res, name, value, opt)
  ---@diagnostic disable-next-line: param-type-mismatch
  res:set_cookie(name, value, opt)
end

---comment 清除 Cookie (空值 + Max-Age=0)
---@param res Lua.Httpd.Server.Response
---@param name string
---@param path? string @默认 '/'
function Cookie.clear(res, name, path)
  local opt = {
    ['max-age'] = 0,
    path = path or '/',
    httponly = true,
    -- 注: HttpResponse.CookieOptions.samesite 注解把 'Lax' 误写为 'Lex', 实际值仍为 Lax
    ---@diagnostic disable-next-line: assign-type-mismatch
    samesite = 'Lax',
  }
  ---@diagnostic disable-next-line: param-type-mismatch
  res:set_cookie(name, '', opt)
end

---comment 下发/续期会话 Cookie
---@param res Lua.Httpd.Server.Response
---@param sid string?
---@param ttl integer @有效期(秒)
function Cookie.set_session(res, sid, ttl)
  Cookie.set(res, Constants.COOKIE_SID, sid or '', {
    path = '/',
    httponly = true,
    samesite = 'Lax',
    ['max-age'] = ttl,
  })
end

---comment 清除会话 Cookie
---@param res Lua.Httpd.Server.Response
function Cookie.clear_session(res)
  Cookie.clear(res, Constants.COOKIE_SID, '/')
end

return Cookie
