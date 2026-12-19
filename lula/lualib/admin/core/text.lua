-- lualib/admin/core/text.lua — lula_admin 文本工具
--
-- UTF-8 截断 / URL 编码 / UTC ISO8601 时间戳 (无状态, 不依赖数据库)。
-- 用法: local Text = require "admin.core.text"; Text.clamp(s, 64)

local url = require "url"
local utf8 = require "utf8"

local tostring = tostring

local Text = { }

---comment URL 编码 (重定向 query 使用)
---@param s string
---@return string
function Text.url_encode(s)
  return url.encode(s)
end

---comment UTC ISO8601 时间戳, 形如 2024-01-02T03:04:05Z
---@param ts? integer @unix 秒, 缺省当前时间
---@return string
function Text.iso8601_utc(ts)
  local s = os.date('!%Y-%m-%dT%H:%M:%SZ', ts or os.time())
  ---@cast s string
  return s
end

---comment 按 UTF-8 字符数截断字符串 (用于 ip/user_agent/username 等落库字段)
--- 非法 UTF-8 输入退化为按字节截断, 保证不超 max 字符对应的字节上限
---@param s any
---@param max integer @最大字符数
---@return string
function Text.clamp(s, max)
  if s == nil then
    return ''
  end
  if type(s) ~= 'string' then
    s = tostring(s)
  end
  local len = utf8.len(s)
  if not len then
    -- 非法 UTF-8: 保守按字节截断
    local limit = max * 4
    if #s > limit then
      return s:sub(1, limit)
    end
    return s
  end
  if len <= max then
    return s
  end
  local pos = utf8.offset(s, max + 1)
  if not pos then
    return s
  end
  return s:sub(1, pos - 1)
end

return Text
