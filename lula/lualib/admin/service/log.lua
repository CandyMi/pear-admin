-- lualib/admin/service/log.lua — 登录日志 / 操作日志查询用例 (Lua.Admin.Services.Log)
--
-- 依赖注入: LogService({ log = <Repo.Log>, setting = <Repo.Setting> (可选, 用于读取默认分页 page_size) })
-- 用法: local LogService = require "admin.service.log"; local svc = LogService({ log = repo })

local Logger = require "admin.core.logger"
local Paging = require "admin.core.paging"
local Result = require "admin.core.result"
local Validate = require "admin.core.validate"
local ccjson = require "ccjson"
local class = require "class"

local type, tonumber = type, tonumber

local TIME_PATTERN = '^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d$'

---comment 可选字符串参数: nil 视为空串, 非字符串/过长返回 nil
---@param v any
---@param max integer
---@return string? text
local function opt_str(v, max)
  if v == nil then
    return ''
  end
  return Validate.str(v, max)
end

---@class Lua.Admin.Services.LogDeps
---@field log Lua.Admin.Repo.Log
---@field setting? Lua.Admin.Repo.Setting

---@class Lua.Admin.Services.Log
local LogService = class.class('Lua.Admin.Services.Log')

---comment 构造
---@param deps Lua.Admin.Services.LogDeps
function LogService:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Services.LogDeps
function LogService:init(deps)
  assert(type(deps) == 'table' and deps.log, 'LogService(...) requires { log = ... }')
  self.log = deps.log
  self.setting = deps.setting
end

---comment 解析公共筛选参数
---@param query table
---@return table? filter, string? errmsg
function LogService:_parse_filter(query)
  local filter = { }
  local username = opt_str(query.username, 64)
  if username == nil then
    return nil, '用户名不超过 64 位'
  end
  filter.username = username
  if query.result ~= nil and query.result ~= '' then
    local result = Validate.flag(query.result)
    if result == nil then
      return nil, '结果参数不合法'
    end
    filter.result = result
  end
  local ip = opt_str(query.ip, 64)
  if ip == nil then
    return nil, 'IP 不超过 64 位'
  end
  filter.ip = ip
  local start = opt_str(query.start, 32)
  if not start then
    return nil, '开始时间格式不正确'
  end
  if start ~= '' and not start:match(TIME_PATTERN) then
    return nil, '开始时间格式应为 YYYY-MM-DD HH:MM:SS'
  end
  filter.start = start
  local end_time = opt_str(query['end'], 32)
  if not end_time then
    return nil, '结束时间格式不正确'
  end
  if end_time ~= '' and not end_time:match(TIME_PATTERN) then
    return nil, '结束时间格式应为 YYYY-MM-DD HH:MM:SS'
  end
  filter['end'] = end_time
  return filter
end

---comment 登录日志分页
---@param user_ctx table
---@param query table
---@return table @Result
function LogService:login_logs(user_ctx, query)
  query = type(query) == 'table' and query or { }
  local page, limit, offset = Paging.parse(query, self.setting)
  local filter, errmsg = self:_parse_filter(query)
  if not filter then
    return Result.fail(400, errmsg)
  end
  filter.limit = limit
  filter.offset = offset

  local rows, total, err = self.log:login_logs(filter)
  if not rows then
    Logger.error('log.login_list', err)
    return Result.fail(500, '服务器内部错误')
  end
  local list = setmetatable({ }, ccjson.Array)
  for i = 1, #rows do
    local r = rows[i]
    list[i] = {
      id = r.id,
      user_id = r.user_id,
      username = r.username or '',
      ip = r.ip or '',
      user_agent = r.user_agent or '',
      result = tonumber(r.result) or 0,
      reason = r.reason or '',
      created_at = r.created_at,
    }
  end
  return Result.ok({ list = list, total = total, page = page, limit = limit })
end

---comment 操作日志分页
---@param user_ctx table
---@param query table
---@return table @Result
function LogService:operation_logs(user_ctx, query)
  query = type(query) == 'table' and query or { }
  local page, limit, offset = Paging.parse(query, self.setting)
  local filter, errmsg = self:_parse_filter(query)
  if not filter then
    return Result.fail(400, errmsg)
  end
  local action = opt_str(query.action, 64)
  if action == nil then
    return Result.fail(400, '操作标识不超过 64 位')
  end
  filter.action = action
  filter.limit = limit
  filter.offset = offset

  local rows, total, err = self.log:operation_logs(filter)
  if not rows then
    Logger.error('log.operation_list', err)
    return Result.fail(500, '服务器内部错误')
  end
  local list = setmetatable({ }, ccjson.Array)
  for i = 1, #rows do
    local r = rows[i]
    list[i] = {
      id = r.id,
      user_id = r.user_id,
      username = r.username or '',
      action = r.action or '',
      target = r.target or '',
      detail = r.detail or '',
      ip = r.ip or '',
      user_agent = r.user_agent or '',
      result = tonumber(r.result) or 0,
      created_at = r.created_at,
    }
  end
  return Result.ok({ list = list, total = total, page = page, limit = limit })
end

return class.module('Lua.Admin.Services.Log', LogService)
