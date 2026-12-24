-- lualib/admin/core/paging.lua — 列表分页默认值解析 (结合系统设置 page_size)
--
-- 查询未显式传 limit 时读取系统设置 page_size (5-100), 未配置/读取失败回退 Constants.PAGE_DEFAULT。
-- 用法: local Paging = require "admin.core.paging"; local page, limit, offset = Paging.parse(query, setting_repo)

local Constants = require "admin.core.constants"
local Logger = require "admin.core.logger"
local Validate = require "admin.core.validate"

local type, tostring = type, tostring

local Paging = { }

---comment 读取系统设置 page_size 作为默认分页大小 (失败/未配置回退 PAGE_DEFAULT)
---@param setting_repo? Lua.Admin.Repo.Setting
---@return integer
function Paging.default_limit(setting_repo)
  if not setting_repo or type(setting_repo.get) ~= 'function' then
    return Constants.PAGE_DEFAULT
  end
  local rows, err = setting_repo:get(Constants.SETTING_PAGE_SIZE)
  if not rows then
    Logger.warn('paging.page_size', tostring(err))
    return Constants.PAGE_DEFAULT
  end
  local row = rows[1]
  local n = row and Validate.int(row.lula_value, Constants.PAGE_SIZE_MIN, Constants.PAGE_SIZE_MAX)
  return n or Constants.PAGE_DEFAULT
end

---comment 解析分页参数: 未显式传 limit 时使用系统设置 page_size, 上限 PAGE_MAX
---@param query table? @{ page?, limit? }
---@param setting_repo? Lua.Admin.Repo.Setting
---@return integer page, integer limit, integer offset
function Paging.parse(query, setting_repo)
  query = type(query) == 'table' and query or { }
  local default_limit = Constants.PAGE_DEFAULT
  if query.limit == nil or query.limit == '' then
    default_limit = Paging.default_limit(setting_repo)
  end
  return Validate.page(query, default_limit, Constants.PAGE_MAX)
end

return Paging
