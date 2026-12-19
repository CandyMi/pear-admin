-- lualib/admin/repo/user.lua — 后台账号数据访问 (Lua.Admin.Repo.User)
--
-- 覆盖 lula_admin_user / lula_admin_user_role 的查询与写入。
-- 用法: local UserRepo = require "admin.repo.user"; local repo = UserRepo(db)

local class = require "class"

local SQL = {
  insert = "INSERT INTO lula_admin_user (username, password_hash, nickname, status) VALUES (?, ?, ?, 1)",
  bind_super = "INSERT INTO lula_admin_user_role (user_id, role_id) VALUES (?, 1)",
  by_username = 'SELECT id, username, password_hash, status FROM lula_admin_user WHERE username = ? LIMIT 1',
  touch_login = 'UPDATE lula_admin_user SET last_login_at = UTC_TIMESTAMP(3), last_login_ip = ? WHERE id = ?',
}

---@class Lua.Admin.Repo.User
---@field db Lua.Admin.Db @数据库封装 (或实现相同接口的 fake db)
local User = class.class('Lua.Admin.Repo.User')

---comment 构造
---@param db Lua.Admin.Db
function User:ctor(db)
  self.db = db
end

---comment 事务内创建账号
---@param tx table @事务会话
---@param username string
---@param password_hash string
---@param nickname string
---@return table? result, string? err @result 含 last_insertid
function User:create(tx, username, password_hash, nickname)
  return tx:execute(SQL.insert, username, password_hash, nickname)
end

---comment 事务内将账号绑定到 super_admin 角色 (role_id=1)
---@param tx table @事务会话
---@param user_id integer
---@return table? result, string? err
function User:bind_super_admin(tx, user_id)
  return tx:execute(SQL.bind_super, user_id)
end

---comment 按用户名查询账号 (含密码哈希与状态)
---@param username string
---@return table? rows, string? err
function User:find_by_username(username)
  return self.db:query(SQL.by_username, username)
end

---comment 更新最近登录时间与 IP
---@param user_id integer
---@param ip string
---@return table? result, string? err
function User:touch_login(user_id, ip)
  return self.db:execute(SQL.touch_login, ip, user_id)
end

return class.module('Lua.Admin.Repo.User', User)
