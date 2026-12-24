-- lualib/admin/service/dashboard.lua — 仪表盘统计用例 (Lua.Admin.Services.Dashboard)
--
-- 依赖注入: DashboardService({ user = <Repo.User>, rbac = <Repo.RBAC>,
--                              log = <Repo.Log>, setting = <Repo.Setting> })
-- 数据来自现有表统计: 用户数/角色数/今日登录/近 7 日趋势/最近登录/站点公告。
-- 用法: local DashboardService = require "admin.service.dashboard"; local svc = DashboardService({ ... })

local Constants = require "admin.core.constants"
local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local ccjson = require "ccjson"
local class = require "class"
local lula = require "lula"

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

---comment 读取仪表盘需要的公共设置项 (一次查询; 失败返回默认值)
---@return table @{ [Constants.SETTING_SITE_NAME] = ..., [Constants.SETTING_SITE_ANNOUNCEMENT] = ... }
function DashboardService:_read_settings()
  local values = {
    [Constants.SETTING_SITE_NAME] = Constants.DEFAULT_SITE_NAME,
    [Constants.SETTING_SITE_ANNOUNCEMENT] = Constants.DEFAULT_SITE_ANNOUNCEMENT,
  }
  if not self.setting then
    return values
  end
  local rows, err = self.setting:all()
  if not rows then
    Logger.warn('dashboard.setting', tostring(err))
    return values
  end
  for i = 1, #rows do
    local row = rows[i]
    local key = row.lula_key
    if values[key] ~= nil then
      values[key] = row.lula_value or values[key]
    end
  end
  return values
end

---comment 使用 lula 并发执行一组无参任务, 收集每个任务的返回值与错误
--- 任务抛出的异常转为 { err = ... }, 不让 lula.join 的 pcall 只打印而丢失错误信息。
---@param jobs table[] @每项 { name = string, fn = fun():any, string? }
---@return table<string, { value: any, err: string? }>
local function run_parallel(jobs)
  local results = { }
  local tasks = { }
  for i = 1, #jobs do
    local job = jobs[i]
    tasks[i] = function ()
      local ok, value, err = pcall(job.fn)
      if not ok then
        results[job.name] = { value = nil, err = tostring(value) }
        return
      end
      results[job.name] = { value = value, err = err }
    end
  end
  lula.join(tasks)
  return results
end

---comment 仪表盘统计
---@param user_ctx table
---@return table @Result
function DashboardService:stats(user_ctx)
  -- 并发执行仪表盘查询 (lula.join): 每个任务独立协程, 数据库连接池按需分配/复用连接
  local results = run_parallel({
    { name = 'user_total', fn = function () return self.user:count() end },
    { name = 'user_enabled', fn = function () return self.user:count_enabled() end },
    { name = 'role_total', fn = function () return self.rbac:count_roles() end },
    { name = 'today', fn = function () return self.log:login_stats_today() end },
    { name = 'daily_rows', fn = function () return self.log:login_stats_daily() end },
    { name = 'recent_rows', fn = function () return self.log:recent_logins(8) end },
    { name = 'settings', fn = function () return self:_read_settings() end },
  })

  local user_total, uerr = results.user_total.value, results.user_total.err
  if user_total == nil then
    Logger.error('dashboard.user_count', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  local user_enabled, eerr = results.user_enabled.value, results.user_enabled.err
  if user_enabled == nil then
    Logger.error('dashboard.user_enabled', eerr)
    return Result.fail(500, '服务器内部错误')
  end
  local role_total, rerr = results.role_total.value, results.role_total.err
  if role_total == nil then
    Logger.error('dashboard.role_count', rerr)
    return Result.fail(500, '服务器内部错误')
  end
  local today, terr = results.today.value, results.today.err
  if today == nil then
    Logger.error('dashboard.login_today', terr)
    return Result.fail(500, '服务器内部错误')
  end
  local daily_rows, derr = results.daily_rows.value, results.daily_rows.err
  if daily_rows == nil then
    Logger.error('dashboard.login_daily', derr)
    return Result.fail(500, '服务器内部错误')
  end
  local recent_rows, lerr = results.recent_rows.value, results.recent_rows.err
  if recent_rows == nil then
    Logger.error('dashboard.login_recent', lerr)
    return Result.fail(500, '服务器内部错误')
  end
  local settings = results.settings.value or {
    [Constants.SETTING_SITE_NAME] = Constants.DEFAULT_SITE_NAME,
    [Constants.SETTING_SITE_ANNOUNCEMENT] = Constants.DEFAULT_SITE_ANNOUNCEMENT,
  }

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
    site_name = settings[Constants.SETTING_SITE_NAME] or Constants.DEFAULT_SITE_NAME,
    announcement = settings[Constants.SETTING_SITE_ANNOUNCEMENT] or Constants.DEFAULT_SITE_ANNOUNCEMENT,
  })
end

return class.module('Lua.Admin.Services.Dashboard', DashboardService)
