-- lualib/admin/core/result.lua — lula_admin 业务结果构造 (与 HTTP 层解耦)
--
-- 领域服务统一返回结果表:
--   { code = 200, data = ..., cookies = {...}, clear_cookies = {...} }
--   { code = 4xx/5xx, msg = '...', clear_cookies = {...}, data? = {...} }
-- 由 http/response.lua 统一序列化为 HTTP 响应。
-- 用法: local Result = require "admin.core.result"; return Result.ok(data)

local Result = { }

---comment 成功结果
---@param data any
---@param cookies? table[]
---@param clear_cookies? table[]
---@return table
function Result.ok(data, cookies, clear_cookies)
  return { code = 200, data = data, cookies = cookies, clear_cookies = clear_cookies }
end

---comment 失败结果 (data 可选: 机器可读的失败附加信息, 如 { reason = 'challenge_invalid' })
---@param code integer
---@param msg? string
---@param clear_cookies? table[]
---@param data? any
---@return table
function Result.fail(code, msg, clear_cookies, data)
  return { code = code, msg = msg, clear_cookies = clear_cookies, data = data }
end

return Result
