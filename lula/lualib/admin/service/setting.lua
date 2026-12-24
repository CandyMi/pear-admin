-- lualib/admin/service/setting.lua — 系统设置与危险操作用例 (Lua.Admin.Services.Setting)
--
-- 依赖注入: SettingService({ db = <Db>, setting = <Repo.Setting>, auth = <Repo.Auth>,
--                            user = <Repo.User>, password = <Auth.Password>, log = <Repo.Log> })
-- 覆盖:
--   - 白名单运行时业务参数读取/保存 (lula_admin_setting)
--   - 危险操作: 强制全部下线 / 清理过期会话与登录 Challenge / 清理 N 天前登录日志
-- 安全要点:
--   - 危险操作仅超级管理员可执行 (代码硬校验 + 路由权限码), 前端执行前弹出再次确认
--   - 清理登录日志仅支持按保留天数清理 (最少保留 7 天), 不提供无条件全清
--   - 全部操作写操作审计日志
-- 用法: local SettingService = require "admin.service.setting"; local svc = SettingService({ ... })

local Audit = require "admin.core.audit"
local Constants = require "admin.core.constants"
local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local Validate = require "admin.core.validate"
local ccjson = require "ccjson"
local class = require "class"

local type, tonumber, tostring, pairs = type, tonumber, tostring, pairs
local setmetatable = setmetatable

---@class Lua.Admin.SettingDef
---@field key string
---@field value_type string
---@field group_key string
---@field remark string
---@field max_len? integer
---@field min? integer
---@field max? integer
---@field default string

---@type Lua.Admin.SettingDef[]
local DEFS = {
  { key = Constants.SETTING_SITE_NAME, value_type = 'string', group_key = 'basic', remark = '站点名称',
    max_len = 64, default = Constants.DEFAULT_SITE_NAME },
  { key = Constants.SETTING_SITE_ANNOUNCEMENT, value_type = 'string', group_key = 'basic', remark = '站点公告',
    max_len = 500, default = Constants.DEFAULT_SITE_ANNOUNCEMENT },
  { key = Constants.SETTING_PAGE_SIZE, value_type = 'int', group_key = 'basic', remark = '默认分页大小 (5-100)',
    min = Constants.PAGE_SIZE_MIN, max = Constants.PAGE_SIZE_MAX, default = Constants.DEFAULT_PAGE_SIZE },
}

local DEF_INDEX = { }
for i = 1, #DEFS do
  DEF_INDEX[DEFS[i].key] = DEFS[i]
end

---@class Lua.Admin.Services.SettingDeps
---@field db Lua.Admin.Db
---@field setting Lua.Admin.Repo.Setting
---@field auth Lua.Admin.Repo.Auth
---@field user Lua.Admin.Repo.User
---@field password Lua.Admin.Auth.Password
---@field log? Lua.Admin.Repo.Log

---@class Lua.Admin.Services.Setting
local SettingService = class.class('Lua.Admin.Services.Setting')

---comment 构造
---@param deps Lua.Admin.Services.SettingDeps
function SettingService:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Services.SettingDeps
function SettingService:init(deps)
  assert(type(deps) == 'table' and deps.db and deps.setting and deps.auth and deps.user and deps.password,
    'SettingService(...) requires { db = ..., setting = ..., auth = ..., user = ..., password = ... }')
  self.db = deps.db
  self.setting = deps.setting
  self.auth = deps.auth
  self.user = deps.user
  self.password = deps.password
  self.log = deps.log
end

---comment 把 DB 行与白名单定义合并为对外 items
---@param rows table[]?
---@return table @ccjson.Array
function SettingService:_build_items(rows)
  local map = { }
  if type(rows) == 'table' then
    for i = 1, #rows do
      map[rows[i].lula_key] = rows[i]
    end
  end
  local items = setmetatable({ }, ccjson.Array)
  for i = 1, #DEFS do
    local def = DEFS[i]
    local row = map[def.key]
    items[i] = {
      key = def.key,
      value = row and (row.lula_value or '') or def.default,
      value_type = def.value_type,
      group_key = def.group_key,
      remark = def.remark,
    }
  end
  return items
end

---comment 读取设置值映射 (失败返回空表, 供公共站点信息读取使用)
---@return table<string,string>
function SettingService:_read_values()
  local values = { }
  local rows, err = self.setting:all()
  if not rows then
    Logger.warn('setting.read', tostring(err))
    return values
  end
  for i = 1, #rows do
    local row = rows[i]
    if type(row.lula_key) == 'string' then
      values[row.lula_key] = row.lula_value or ''
    end
  end
  return values
end

---comment 站点公开信息 (无需登录: 仅站点名称, 供登录/初始化页显示)
---@return table @Result
function SettingService:public_info()
  local values = self:_read_values()
  local site_name = values[Constants.SETTING_SITE_NAME]
  if site_name == nil or site_name == '' then
    site_name = DEF_INDEX[Constants.SETTING_SITE_NAME].default
  end
  return Result.ok({ site_name = site_name })
end

---comment 站点信息 (所有已登录用户可读: 站点名称与公告, 不要求系统设置权限)
---@param user_ctx table @已登录用户上下文 (路由层已校验登录)
---@return table @Result
function SettingService:site_info(user_ctx)
  local values = self:_read_values()
  local site_name = values[Constants.SETTING_SITE_NAME]
  if site_name == nil or site_name == '' then
    site_name = DEF_INDEX[Constants.SETTING_SITE_NAME].default
  end
  local page_size = Validate.int(values[Constants.SETTING_PAGE_SIZE],
    Constants.PAGE_SIZE_MIN, Constants.PAGE_SIZE_MAX)
  if page_size == nil then
    page_size = tonumber(Constants.DEFAULT_PAGE_SIZE) or Constants.PAGE_DEFAULT
  end
  return Result.ok({
    site_name = site_name,
    announcement = values[Constants.SETTING_SITE_ANNOUNCEMENT]
      or DEF_INDEX[Constants.SETTING_SITE_ANNOUNCEMENT].default,
    page_size = page_size,
  })
end

---comment 读取全部系统设置
---@param user_ctx table
---@return table @Result
function SettingService:get_all(user_ctx)
  local rows, err = self.setting:all()
  if not rows then
    Logger.error('setting.all', err)
    return Result.fail(500, '服务器内部错误')
  end
  return Result.ok({ items = self:_build_items(rows) })
end

---comment 保存系统设置 (仅白名单键)
---@param user_ctx table
---@param input table @{ values = { key = value, ... } }
---@param meta table?
---@return table @Result
function SettingService:update(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local values = input.values
  if type(values) ~= 'table' then
    return Result.fail(400, '参数格式错误')
  end

  local updates = { }
  local keys = { }
  for key, raw in pairs(values) do
    local def = DEF_INDEX[key]
    if not def then
      return Result.fail(400, '未知设置项: ' .. tostring(key))
    end
    local normalized
    if def.value_type == 'int' then
      local n = Validate.int(raw, def.min, def.max)
      if n == nil then
        return Result.fail(400, def.remark .. ' 需为 ' .. tostring(def.min) .. '-' .. tostring(def.max) .. ' 的整数')
      end
      normalized = tostring(n)
    else
      if type(raw) ~= 'string' then
        return Result.fail(400, def.remark .. ' 必须是字符串')
      end
      local s = Validate.str(raw, def.max_len or 255)
      if s == nil then
        return Result.fail(400, def.remark .. ' 不超过 ' .. tostring(def.max_len or 255) .. ' 位')
      end
      normalized = s
    end
    updates[#updates + 1] = { key = key, value = normalized }
    keys[#keys + 1] = key
  end
  if #updates == 0 then
    return Result.fail(400, '没有需要保存的设置项')
  end
  table.sort(keys)

  local db = self.db
  local ok, err = db:transaction(function (tx)
    for i = 1, #updates do
      local u = updates[i]
      local def = DEF_INDEX[u.key]
      local ret, uerr = self.setting:upsert(tx, u.key, u.value, def.value_type, def.group_key,
        def.remark, user_ctx.id)
      if not ret then
        error(uerr or 'upsert setting failed')
      end
    end
    tx:commit()
  end)
  if ok == nil or ok ~= true then
    Logger.error('setting.update.tx', err)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'setting:update', 'settings', 'keys=' .. table.concat(keys, ','), meta, 1)
  return self:get_all(user_ctx)
end

---comment 危险操作公共校验: 仅超级管理员可执行
--- 通过返回 nil; 失败返回 Result (已写失败审计)
---@param user_ctx table
---@param meta table?
---@param action string
---@param target string
---@return table? @失败 Result
function SettingService:_check_danger(user_ctx, meta, action, target)
  if user_ctx.is_super ~= true then
    Audit.write(self.log, user_ctx, action, target, 'not super admin', meta, 0)
    return Result.fail(403, '仅超级管理员可执行该操作')
  end
  return nil
end

---comment 危险操作: 强制全部用户下线 (可选择保留当前会话)
---@param user_ctx table
---@param input table @{ keep_current? }
---@param meta table?
---@return table @Result
function SettingService:danger_revoke_sessions(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local denied = self:_check_danger(user_ctx, meta, 'setting:danger:logout', 'sessions')
  if denied then
    return denied
  end
  local keep_current = Validate.flag(input.keep_current, 1)
  if keep_current == nil then
    return Result.fail(400, '参数不合法')
  end
  local keep_hash = keep_current == 1 and user_ctx.sid_hash or nil
  local ret, err = self.auth:revoke_all_sessions(keep_hash)
  if not ret then
    Logger.error('setting.danger.logout', err)
    Audit.write(self.log, user_ctx, 'setting:danger:logout', 'sessions', 'revoke failed', meta, 0)
    return Result.fail(500, '服务器内部错误')
  end
  local revoked = tonumber(ret.affected_rows) or 0
  Audit.write(self.log, user_ctx, 'setting:danger:logout', 'sessions',
    'revoked=' .. tostring(revoked) .. ';keep_current=' .. tostring(keep_current == 1), meta, 1)
  return Result.ok({ revoked = revoked, keep_current = keep_current == 1 })
end

---comment 危险操作: 清理过期/已撤销会话与过期登录 Challenge
---@param user_ctx table
---@param input table
---@param meta table?
---@return table @Result
function SettingService:danger_cleanup(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local denied = self:_check_danger(user_ctx, meta, 'setting:danger:cleanup', 'expired')
  if denied then
    return denied
  end
  local sret, serr = self.auth:cleanup_sessions()
  if not sret then
    Logger.error('setting.danger.cleanup.sessions', serr)
    Audit.write(self.log, user_ctx, 'setting:danger:cleanup', 'expired', 'cleanup sessions failed', meta, 0)
    return Result.fail(500, '服务器内部错误')
  end
  local cret, cerr = self.auth:cleanup_challenges()
  if not cret then
    Logger.error('setting.danger.cleanup.challenges', cerr)
    Audit.write(self.log, user_ctx, 'setting:danger:cleanup', 'expired', 'cleanup challenges failed', meta, 0)
    return Result.fail(500, '服务器内部错误')
  end
  local sessions = tonumber(sret.affected_rows) or 0
  local challenges = tonumber(cret.affected_rows) or 0
  Audit.write(self.log, user_ctx, 'setting:danger:cleanup', 'expired',
    'sessions=' .. tostring(sessions) .. ';challenges=' .. tostring(challenges), meta, 1)
  return Result.ok({ sessions = sessions, challenges = challenges })
end

---comment 危险操作: 清理 N 天前的登录日志或全部登录日志 (分批删除)
---@param user_ctx table
---@param input table @{ days?, all? } @all 为真时删除全部登录日志, 忽略 days
---@param meta table?
---@return table @Result
function SettingService:danger_clear_logs(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local denied = self:_check_danger(user_ctx, meta, 'setting:danger:clear-logs', 'login_log')
  if denied then
    return denied
  end
  local all = Validate.flag(input.all, 0)
  if all == nil then
    return Result.fail(400, '参数不合法')
  end
  local days = 90
  if all == 0 and input.days ~= nil then
    days = Validate.int(input.days, 7, 3650)
    if not days then
      return Result.fail(400, '保留天数需为 7-3650 的整数')
    end
  end
  local detail_prefix = all == 1 and 'all=true' or ('days=' .. tostring(days))

  local total = 0
  local batch = 1000
  for _ = 1, 20 do
    local ret, err
    if all == 1 then
      ret, err = self.log:clear_login_logs(batch)
    else
      ret, err = self.log:clear_login_logs_before(days, batch)
    end
    if not ret then
      Logger.error('setting.danger.clear_logs', err)
      Audit.write(self.log, user_ctx, 'setting:danger:clear-logs', 'login_log',
        detail_prefix .. ';deleted=' .. tostring(total) .. ';error=' .. tostring(err), meta, 0)
      return Result.fail(500, '服务器内部错误')
    end
    local n = tonumber(ret.affected_rows) or 0
    total = total + n
    if n < batch then
      break
    end
  end
  Audit.write(self.log, user_ctx, 'setting:danger:clear-logs', 'login_log',
    detail_prefix .. ';deleted=' .. tostring(total), meta, 1)
  if all == 1 then
    return Result.ok({ deleted = total, all = true })
  end
  return Result.ok({ deleted = total, days = days, all = false })
end

return class.module('Lua.Admin.Services.Setting', SettingService)
