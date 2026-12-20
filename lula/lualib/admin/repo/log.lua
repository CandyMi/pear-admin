-- lualib/admin/repo/log.lua — 登录日志 / 操作审计日志数据访问 (Lua.Admin.Repo.Log)
--
-- 覆盖 lula_admin_login_log / lula_admin_operation_log 的查询、写入与清理。
-- 用法: local LogRepo = require "admin.repo.log"; local repo = LogRepo(db)

local class = require "class"

local unpack = table.unpack or unpack
local type = type
local tonumber = tonumber
local tostring = tostring

local SQL = {
  login_log_list = [[SELECT id, user_id, username, ip, user_agent, result, reason, created_at
  FROM lula_admin_login_log]],
  login_stats_today = [[SELECT
      COALESCE(SUM(result = 1), 0) AS ok_count,
      COALESCE(SUM(result = 0), 0) AS fail_count
  FROM lula_admin_login_log WHERE created_at >= UTC_DATE()]],
  login_stats_daily = [[SELECT DATE(created_at) AS day,
      COALESCE(SUM(result = 1), 0) AS ok_count,
      COALESCE(SUM(result = 0), 0) AS fail_count
  FROM lula_admin_login_log
 WHERE created_at >= DATE_SUB(UTC_DATE(), INTERVAL 6 DAY)
 GROUP BY DATE(created_at)
 ORDER BY day ASC]],
  login_recent = [[SELECT id, username, ip, result, reason, created_at
  FROM lula_admin_login_log ORDER BY id DESC LIMIT ]],

  operation_log_insert = [[INSERT INTO lula_admin_operation_log
    (user_id, username, action, target, detail, ip, user_agent, result)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)]],
  operation_log_list = [[SELECT id, user_id, username, action, target, detail, ip, user_agent, result, created_at
  FROM lula_admin_operation_log]],
}

---@class Lua.Admin.Repo.Log
---@field db Lua.Admin.Db @数据库封装 (或实现相同接口的 fake db)
local Log = class.class('Lua.Admin.Repo.Log')

---comment 构造
---@param db Lua.Admin.Db
function Log:ctor(db)
  self.db = db
end

---comment 组装动态 WHERE (start/end 为 UTC 时间字符串)
---@param where string[]
---@param params table
---@param filter table
---@param alias string
local function append_time_filter(where, params, filter, alias)
  local prefix = alias ~= '' and (alias .. '.') or ''
  if type(filter.username) == 'string' and filter.username ~= '' then
    where[#where + 1] = prefix .. 'username LIKE ?'
    params[#params + 1] = '%' .. filter.username .. '%'
  end
  if filter.result ~= nil then
    where[#where + 1] = prefix .. 'result = ?'
    params[#params + 1] = filter.result
  end
  if type(filter.ip) == 'string' and filter.ip ~= '' then
    where[#where + 1] = prefix .. 'ip LIKE ?'
    params[#params + 1] = '%' .. filter.ip .. '%'
  end
  if type(filter.start) == 'string' and filter.start ~= '' then
    where[#where + 1] = prefix .. 'created_at >= ?'
    params[#params + 1] = filter.start
  end
  if type(filter['end']) == 'string' and filter['end'] ~= '' then
    where[#where + 1] = prefix .. 'created_at < ?'
    params[#params + 1] = filter['end']
  end
end

---comment 分页查询登录日志
---@param filter table @{ username?, result?, ip?, start?, end?, limit, offset }
---@return table? rows, integer? total, string? err
function Log:login_logs(filter)
  local where = { }
  local params = { }
  append_time_filter(where, params, filter, '')
  local where_sql = #where > 0 and (' WHERE ' .. table.concat(where, ' AND ')) or ''

  local count_rows, cerr = self.db:query('SELECT COUNT(*) AS total FROM lula_admin_login_log' .. where_sql,
    unpack(params))
  if not count_rows then
    return nil, nil, cerr
  end
  local total = tonumber(count_rows[1] and count_rows[1].total) or 0

  local limit = tonumber(filter.limit) or 10
  local offset = tonumber(filter.offset) or 0
  local sql = SQL.login_log_list .. where_sql ..
    ' ORDER BY id DESC LIMIT ' .. tostring(limit) .. ' OFFSET ' .. tostring(offset)
  local rows, lerr = self.db:query(sql, unpack(params))
  if not rows then
    return nil, nil, lerr
  end
  return rows, total
end

---comment 今日登录统计
---@return table? row, string? err @row: { ok_count, fail_count }
function Log:login_stats_today()
  local rows, err = self.db:query(SQL.login_stats_today)
  if not rows then
    return nil, err
  end
  return rows[1] or { ok_count = 0, fail_count = 0 }
end

---comment 近 7 日登录趋势
---@return table? rows, string? err
function Log:login_stats_daily()
  return self.db:query(SQL.login_stats_daily)
end

---comment 最近登录记录
---@param limit integer
---@return table? rows, string? err
function Log:recent_logins(limit)
  local n = tonumber(limit) or 8
  if n < 1 then
    n = 1
  elseif n > 50 then
    n = 50
  end
  return self.db:query(SQL.login_recent .. tostring(n))
end

---comment 清理指定天数之前的登录日志 (单批)
---@param days integer
---@param batch_limit integer
---@return table? result, string? err
function Log:clear_login_logs_before(days, batch_limit)
  local d = tonumber(days) or 90
  local batch = tonumber(batch_limit) or 1000
  if d < 1 then
    d = 1
  end
  if batch < 1 then
    batch = 1
  elseif batch > 5000 then
    batch = 5000
  end
  local sql = 'DELETE FROM lula_admin_login_log WHERE created_at < DATE_SUB(UTC_TIMESTAMP(3), INTERVAL ' ..
    tostring(math.floor(d)) .. ' DAY) LIMIT ' .. tostring(math.floor(batch))
  return self.db:execute(sql)
end

---comment 清理全部登录日志 (单批)
---@param batch_limit integer
---@return table? result, string? err
function Log:clear_login_logs(batch_limit)
  local batch = tonumber(batch_limit) or 1000
  if batch < 1 then
    batch = 1
  elseif batch > 5000 then
    batch = 5000
  end
  local sql = 'DELETE FROM lula_admin_login_log LIMIT ' .. tostring(math.floor(batch))
  return self.db:execute(sql)
end

---comment 写入操作日志 (失败由调用方决定是否忽略)
---@param user_id integer|nil
---@param username string
---@param action string
---@param target string
---@param detail string
---@param ip string
---@param user_agent string
---@param result integer @1=成功 0=失败
---@return table? result, string? err
function Log:write_operation(user_id, username, action, target, detail, ip, user_agent, result)
  return self.db:execute(SQL.operation_log_insert, user_id, username, action, target, detail, ip,
    user_agent, result)
end

---comment 分页查询操作日志
---@param filter table @{ username?, action?, result?, start?, end?, limit, offset }
---@return table? rows, integer? total, string? err
function Log:operation_logs(filter)
  local where = { }
  local params = { }
  append_time_filter(where, params, filter, '')
  if type(filter.action) == 'string' and filter.action ~= '' then
    where[#where + 1] = 'action LIKE ?'
    params[#params + 1] = '%' .. filter.action .. '%'
  end
  local where_sql = #where > 0 and (' WHERE ' .. table.concat(where, ' AND ')) or ''

  local count_rows, cerr = self.db:query('SELECT COUNT(*) AS total FROM lula_admin_operation_log' .. where_sql,
    unpack(params))
  if not count_rows then
    return nil, nil, cerr
  end
  local total = tonumber(count_rows[1] and count_rows[1].total) or 0

  local limit = tonumber(filter.limit) or 10
  local offset = tonumber(filter.offset) or 0
  local sql = SQL.operation_log_list .. where_sql ..
    ' ORDER BY id DESC LIMIT ' .. tostring(limit) .. ' OFFSET ' .. tostring(offset)
  local rows, lerr = self.db:query(sql, unpack(params))
  if not rows then
    return nil, nil, lerr
  end
  return rows, total
end

return class.module('Lua.Admin.Repo.Log', Log)
