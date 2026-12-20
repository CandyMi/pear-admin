-- lualib/admin/service/dashboard.lua — 仪表盘统计用例 (Lua.Admin.Services.Dashboard)
--
-- 依赖注入: DashboardService({ user = <Repo.User>, rbac = <Repo.RBAC>,
--                              log = <Repo.Log>, setting = <Repo.Setting> })
-- 数据来自现有表统计: 用户数/角色数/今日登录/近 7 日趋势/最近登录/站点公告。
-- 用法: local DashboardService = require "admin.service.dashboard"; local svc = DashboardService({ ... })

local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local ccjson = require "ccjson"
local class = require "class"

local type, tonumber, tostring = type, tonumber, tostring
local setmetatable, os = setmetatable, os

---@class Lua.Admin.Services.DashboardDeps
---@field user Lua.Admin.Repo.User
---@field rbac Lua.Admin.Repo.RBAC
---@field log Lua.Admin.Repo.Log
---@field setting? Lua.Admin.Repo.Setting

---@class Lua.Admin.Services.Dashboard
local DashboardService = class.class('Lua.Admin.Services.Dashboard')

---comment 构造
---@param deps Lua.Admin.Services.DashboardDeps
function DashboardService:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Services.DashboardDeps
function DashboardService:init(deps)
  assert(type(deps) == 'table' and deps.user and deps.rbac and deps.log,
    'DashboardService(...) requires { user = ..., rbac = ..., log = ... }')
  self.user = deps.user
  self.rbac = deps.rbac
  self.log = deps.log
  self.setting = deps.setting
end

---comment 读取单个公共设置项文本 (失败返回默认值)
---@param key string
---@param default string
---@return string
function DashboardService:_setting_value(key, default)
  if not self.setting then
    return default
  end
  local rows, err = self.setting:all()
  if not rows then
    Logger.warn('dashboard.setting', tostring(err))
    return default
  end
  for i = 1, #rows do
    if rows[i].lula_key == key then
      return rows[i].lula_value or default
    end
  end
  return default
end

---comment 仪表盘统计
---@param user_ctx table
---@return table @Result
function DashboardService:stats(user_ctx)
  local user_total, uerr = self.user:count()
  if not user_total then
    Logger.error('dashboard.user_count', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  local user_enabled, eerr = self.user:count_enabled()
  if not user_enabled then
    Logger.error('dashboard.user_enabled', eerr)
    return Result.fail(500, '服务器内部错误')
  end
  local role_total, rerr = self.rbac:count_roles()
  if not role_total then
    Logger.error('dashboard.role_count', rerr)
    return Result.fail(500, '服务器内部错误')
  end
  local today, terr = self.log:login_stats_today()
  if not today then
    Logger.error('dashboard.login_today', terr)
    return Result.fail(500, '服务器内部错误')
  end
  local daily_rows, derr = self.log:login_stats_daily()
  if not daily_rows then
    Logger.error('dashboard.login_daily', derr)
    return Result.fail(500, '服务器内部错误')
  end
  local recent_rows, lerr = self.log:recent_logins(8)
  if not recent_rows then
    Logger.error('dashboard.login_recent', lerr)
    return Result.fail(500, '服务器内部错误')
  end

  local day_map = { }
  for i = 1, #daily_rows do
    local row = daily_rows[i]
    local day = tostring(row.day or ''):sub(1, 10)
    if day ~= '' then
      day_map[day] = row
    end
  end
  local daily = setmetatable({ }, ccjson.Array)
  local now = os.time()
  for i = 6, 0, -1 do
    local day = os.date('!%Y-%m-%d', now - i * 86400)
    local row = day_map[day]
    daily[#daily + 1] = {
      day = day,
      ok_count = tonumber(row and row.ok_count) or 0,
      fail_count = tonumber(row and row.fail_count) or 0,
    }
  end

  local recent = setmetatable({ }, ccjson.Array)
  for i = 1, #recent_rows do
    local r = recent_rows[i]
    recent[i] = {
      id = r.id,
      username = r.username or '',
      ip = r.ip or '',
      result = tonumber(r.result) or 0,
      reason = r.reason or '',
      created_at = r.created_at,
    }
  end

  return Result.ok({
    user_total = user_total,
    user_enabled = user_enabled,
    role_total = role_total,
    today_ok = tonumber(today.ok_count) or 0,
    today_fail = tonumber(today.fail_count) or 0,
    daily = daily,
    recent = recent,
    site_name = self:_setting_value('site_name', 'Lula Admin'),
    announcement = self:_setting_value('site_announcement', ''),
  })
end

return class.module('Lua.Admin.Services.Dashboard', DashboardService)
