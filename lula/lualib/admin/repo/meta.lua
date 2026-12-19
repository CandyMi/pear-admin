-- lualib/admin/repo/meta.lua — lula_admin_meta 数据访问 (Lua.Admin.Repo.Meta)
--
-- 初始化标记: 读取 lula_admin_meta('initialized_at') 判断系统是否已初始化;
-- 事务内 INSERT 该键占位, 依赖主键唯一性实现多进程互斥 (1062 冲突由调用方处理)。
-- 用法: local Meta = require "admin.repo.meta"; local repo = Meta(db)

local class = require "class"

local SQL = {
  get = "SELECT lula_value FROM lula_admin_meta WHERE lula_key = 'initialized_at' LIMIT 1",
  claim = "INSERT INTO lula_admin_meta (lula_key, lula_value) VALUES ('initialized_at', UTC_TIMESTAMP(3))",
}

---@class Lua.Admin.Repo.Meta
---@field db Lua.Admin.Db @数据库封装 (或实现相同接口的 fake db)
local Meta = class.class('Lua.Admin.Repo.Meta')

---comment 构造
---@param db Lua.Admin.Db
function Meta:ctor(db)
  self.db = db
end

---comment 查询是否已初始化 (lula_admin_meta.initialized_at 是否存在)
---@return boolean? initialized, string? err
function Meta:is_initialized()
  local rows, err = self.db:query(SQL.get)
  if not rows then
    return nil, err
  end
  return rows[1] ~= nil
end

---comment 事务内占位初始化标记 (唯一键冲突由调用方识别为已初始化)
---@param tx table @事务会话
---@return table? result, string? err
function Meta:claim_initialized(tx)
  return tx:execute(SQL.claim)
end

return class.module('Lua.Admin.Repo.Meta', Meta)
