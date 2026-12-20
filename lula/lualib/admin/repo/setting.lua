-- lualib/admin/repo/setting.lua — 系统设置键值对数据访问 (Lua.Admin.Repo.Setting)
--
-- 覆盖 lula_admin_setting 的读取与写入。
-- 用法: local SettingRepo = require "admin.repo.setting"; local repo = SettingRepo(db)

local class = require "class"

local SQL = {
  all = [[SELECT lula_key, lula_value, value_type, group_key, remark, updated_by, updated_at
  FROM lula_admin_setting ORDER BY group_key ASC, lula_key ASC]],
  by_key = [[SELECT lula_key, lula_value, value_type, group_key, remark, updated_by, updated_at
  FROM lula_admin_setting WHERE lula_key = ? LIMIT 1]],
  upsert = [[INSERT INTO lula_admin_setting
    (lula_key, lula_value, value_type, group_key, remark, updated_by)
    VALUES (?, ?, ?, ?, ?, ?)
    ON DUPLICATE KEY UPDATE
      lula_value = VALUES(lula_value),
      value_type = VALUES(value_type),
      group_key = VALUES(group_key),
      remark = VALUES(remark),
      updated_by = VALUES(updated_by)]],
}

---@class Lua.Admin.Repo.Setting
---@field db Lua.Admin.Db @数据库封装 (或实现相同接口的 fake db)
local Setting = class.class('Lua.Admin.Repo.Setting')

---comment 构造
---@param db Lua.Admin.Db
function Setting:ctor(db)
  self.db = db
end

---comment 全部设置项
---@return table? rows, string? err
function Setting:all()
  return self.db:query(SQL.all)
end

---comment 单项设置
---@param key string
---@return table? rows, string? err
function Setting:get(key)
  return self.db:query(SQL.by_key, key)
end

---comment 事务内写入设置项 (存在则更新)
---@param tx table @事务会话
---@param key string
---@param value string
---@param value_type string
---@param group_key string
---@param remark string
---@param updated_by integer|nil
---@return table? result, string? err
function Setting:upsert(tx, key, value, value_type, group_key, remark, updated_by)
  return tx:execute(SQL.upsert, key, value, value_type, group_key, remark, updated_by)
end

return class.module('Lua.Admin.Repo.Setting', Setting)
