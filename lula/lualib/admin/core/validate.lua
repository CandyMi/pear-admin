-- lualib/admin/core/validate.lua — 请求参数校验工具 (无状态)
--
-- 用法: local Validate = require "admin.core.validate"; Validate.id(input.id)
-- 所有校验函数失败返回 nil; 成功返回规范化后的值 (整数/字符串/0-1/数组)。

local utf8 = require "utf8"

local type, tonumber, tostring, floor = type, tonumber, tostring, math.floor

local Validate = { }

---comment UTF-8 字符数 (非法 UTF-8 退化为字节数)
---@param s string
---@return integer
local function char_len(s)
  local n = utf8.len(s)
  if n then
    return n
  end
  return #s
end

---comment 去首尾空白并校验长度
---@param v any
---@param max integer @最大 UTF-8 字符数
---@return string? text
function Validate.str(v, max)
  if type(v) ~= 'string' then
    return nil
  end
  local s = v:gsub('^%s+', ''):gsub('%s+$', '')
  if char_len(s) > max then
    return nil
  end
  return s
end

---comment 整数校验 (数字或纯数字字符串)
---@param v any
---@param min? integer
---@param max? integer
---@return integer?
function Validate.int(v, min, max)
  local n
  if type(v) == 'number' then
    n = v
  elseif type(v) == 'string' and v:match('^%-?%d+$') then
    n = tonumber(v)
  else
    return nil
  end
  if not n or n % 1 ~= 0 then
    return nil
  end
  if min ~= nil and n < min then
    return nil
  end
  if max ~= nil and n > max then
    return nil
  end
  return floor(n)
end

---comment 正整数 id 校验 (限制在 JS 安全整数内)
---@param v any
---@return integer?
function Validate.id(v)
  return Validate.int(v, 1, 9007199254740991)
end

---comment 0/1 开关校验 (兼容 true/false 与 '1'/'0'/'true'/'false')
---@param v any
---@param default? integer @v 为 nil 时返回默认值 (默认 nil)
---@return integer?
function Validate.flag(v, default)
  if v == nil then
    return default
  end
  if v == true or v == 1 or v == '1' or v == 'true' then
    return 1
  end
  if v == false or v == 0 or v == '0' or v == 'false' then
    return 0
  end
  return nil
end

---comment 正整数 id 数组校验 (去重, 限制数量)
---@param v any
---@param max_count? integer
---@return integer[]?
function Validate.id_list(v, max_count)
  if type(v) ~= 'table' then
    return nil
  end
  local ids = { }
  local seen = { }
  local max = max_count or 100
  for i = 1, #v do
    local id = Validate.id(v[i])
    if not id then
      return nil
    end
    if not seen[id] then
      seen[id] = true
      ids[#ids + 1] = id
      if #ids > max then
        return nil
      end
    end
  end
  return ids
end

---comment 分页参数解析
---@param query table? @{ page?, limit? }
---@param default_limit? integer
---@param max_limit? integer
---@return integer page, integer limit, integer offset
function Validate.page(query, default_limit, max_limit)
  query = type(query) == 'table' and query or { }
  local page = Validate.int(query.page, 1, 100000) or 1
  local limit = Validate.int(query.limit, 1, max_limit or 100) or (default_limit or 10)
  return page, limit, (page - 1) * limit
end

---comment 基础邮箱格式校验 (允许空串由调用方决定)
---@param email string
---@return boolean
function Validate.email(email)
  if type(email) ~= 'string' then
    return false
  end
  if email == '' then
    return true
  end
  return email:match('^[^%s@]+@[^%s@]+$') ~= nil
end

---comment 字符串列表拼接为日志摘要
---@param list integer[]
---@return string
function Validate.join_ids(list)
  local parts = { }
  for i = 1, #list do
    parts[i] = tostring(list[i])
  end
  return table.concat(parts, ',')
end

return Validate
