-- lualib/admin/repo/user.lua — 后台账号数据访问 (Lua.Admin.Repo.User)
--
-- 覆盖 lula_admin_user / lula_admin_user_role 的查询与写入。
-- 用法: local UserRepo = require "admin.repo.user"; local repo = UserRepo(db)

local class = require "class"

local unpack = table.unpack or unpack
local type = type
local tonumber = tonumber
local tostring = tostring

local SQL = {
  insert = "INSERT INTO lula_admin_user (username, password_hash, nickname, email, avatar, status) VALUES (?, ?, ?, ?, ?, ?)",
  bind_super = [[INSERT INTO lula_admin_user_role (user_id, role_id)
  SELECT ?, id FROM lula_admin_role WHERE code = 'admin']],
  by_username = 'SELECT id, username, password_hash, status FROM lula_admin_user WHERE username = ? LIMIT 1',
  by_id = [[SELECT id, username, nickname, avatar, email, status, last_login_at, last_login_ip, created_at
  FROM lula_admin_user WHERE id = ? LIMIT 1]],
  auth_by_id = 'SELECT id, username, password_hash, nickname, avatar, email, status FROM lula_admin_user WHERE id = ? LIMIT 1',
  touch_login = 'UPDATE lula_admin_user SET last_login_at = UTC_TIMESTAMP(3), last_login_ip = ? WHERE id = ?',
  update_profile = 'UPDATE lula_admin_user SET nickname = ?, email = ?, avatar = ? WHERE id = ?',
  update_password = 'UPDATE lula_admin_user SET password_hash = ?, password_changed_at = UTC_TIMESTAMP(3) WHERE id = ?',
  update_status = 'UPDATE lula_admin_user SET status = ? WHERE id = ?',
  delete_by_id = 'DELETE FROM lula_admin_user WHERE id = ?',
  roles_by_user = [[SELECT r.id, r.code, r.name, r.is_super
  FROM lula_admin_user_role ur
  JOIN lula_admin_role r ON r.id = ur.role_id
 WHERE ur.user_id = ?
 ORDER BY r.sort ASC, r.id ASC]],
  delete_user_roles = 'DELETE FROM lula_admin_user_role WHERE user_id = ?',
  insert_user_role = 'INSERT INTO lula_admin_user_role (user_id, role_id) VALUES (?, ?)',
  count_all = 'SELECT COUNT(*) AS total FROM lula_admin_user',
  count_enabled = 'SELECT COUNT(*) AS total FROM lula_admin_user WHERE status = 1',
  count_super_enabled = [[SELECT COUNT(DISTINCT u.id) AS total
  FROM lula_admin_user u
  JOIN lula_admin_user_role ur ON ur.user_id = u.id
  JOIN lula_admin_role r ON r.id = ur.role_id
 WHERE r.is_super = 1 AND u.status = 1]],
}

---@class Lua.Admin.Repo.User
---@field db Lua.Admin.Db @数据库封装 (或实现相同接口的 fake db)
local User = class.class('Lua.Admin.Repo.User')

---comment 构造
---@param db Lua.Admin.Db
function User:ctor(db)
  self.db = db
end

---comment 事务内创建账号 (email/avatar/status 可选)
---@param tx table @事务会话
---@param username string
---@param password_hash string
---@param nickname string
---@param email? string
---@param avatar? string
---@param status? integer
---@return table? result, string? err @result 含 last_insertid
function User:create(tx, username, password_hash, nickname, email, avatar, status)
  return tx:execute(SQL.insert, username, password_hash, nickname, email or '', avatar or '',
    status == nil and 1 or status)
end

---comment 事务内将账号绑定到系统管理员角色 (按角色标识 admin 查找)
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

---comment 按 id 查询账号 (不含密码哈希)
---@param user_id integer
---@return table? rows, string? err
function User:find_by_id(user_id)
  return self.db:query(SQL.by_id, user_id)
end

---comment 按 id 查询账号 (含密码哈希, 仅用于密码校验)
---@param user_id integer
---@return table? rows, string? err
function User:find_auth_by_id(user_id)
  return self.db:query(SQL.auth_by_id, user_id)
end

---comment 更新最近登录时间与 IP
---@param user_id integer
---@param ip string
---@return table? result, string? err
function User:touch_login(user_id, ip)
  return self.db:execute(SQL.touch_login, ip, user_id)
end

---comment 更新账号基本资料
---@param user_id integer
---@param nickname string
---@param email string
---@param avatar string
---@return table? result, string? err
function User:update_profile(user_id, nickname, email, avatar)
  return self.db:execute(SQL.update_profile, nickname, email, avatar, user_id)
end

---comment 更新账号密码哈希
---@param user_id integer
---@param password_hash string
---@return table? result, string? err
function User:update_password(user_id, password_hash)
  return self.db:execute(SQL.update_password, password_hash, user_id)
end

---comment 更新账号启用状态
---@param user_id integer
---@param status integer @1=启用 0=禁用
---@return table? result, string? err
function User:update_status(user_id, status)
  return self.db:execute(SQL.update_status, status, user_id)
end

---comment 删除账号 (外键级联清理 user_role / session, login_log 置空)
---@param user_id integer
---@return table? result, string? err
function User:delete(user_id)
  return self.db:execute(SQL.delete_by_id, user_id)
end

---comment 分页查询用户列表
---@param filter table @{ keyword?, status?, role_id?, limit: integer, offset: integer }
---@return table? rows, integer? total, string? err
function User:list(filter)
  local where = { }
  local params = { }
  if type(filter.keyword) == 'string' and filter.keyword ~= '' then
    where[#where + 1] = '(u.username LIKE ? OR u.nickname LIKE ? OR u.email LIKE ?)'
    local kw = '%' .. filter.keyword .. '%'
    params[#params + 1] = kw
    params[#params + 1] = kw
    params[#params + 1] = kw
  end
  if filter.status ~= nil then
    where[#where + 1] = 'u.status = ?'
    params[#params + 1] = filter.status
  end
  if filter.role_id ~= nil then
    where[#where + 1] = 'EXISTS (SELECT 1 FROM lula_admin_user_role ur WHERE ur.user_id = u.id AND ur.role_id = ?)'
    params[#params + 1] = filter.role_id
  end
  local where_sql = #where > 0 and (' WHERE ' .. table.concat(where, ' AND ')) or ''

  local count_rows, cerr = self.db:query('SELECT COUNT(*) AS total FROM lula_admin_user u' .. where_sql,
    unpack(params))
  if not count_rows then
    return nil, nil, cerr
  end
  local total = tonumber(count_rows[1] and count_rows[1].total) or 0

  local limit = tonumber(filter.limit) or 10
  local offset = tonumber(filter.offset) or 0
  local sql = [[SELECT u.id, u.username, u.nickname, u.avatar, u.email, u.status,
       u.last_login_at, u.last_login_ip, u.created_at
  FROM lula_admin_user u]] .. where_sql ..
    ' ORDER BY u.id DESC LIMIT ' .. tostring(limit) .. ' OFFSET ' .. tostring(offset)
  local rows, lerr = self.db:query(sql, unpack(params))
  if not rows then
    return nil, nil, lerr
  end
  return rows, total
end

---comment 查询用户角色 (含超管标记)
---@param user_id integer
---@return table? rows, string? err
function User:roles_by_user(user_id)
  return self.db:query(SQL.roles_by_user, user_id)
end

---comment 批量查询用户角色 (按 user_id 分组前返回平铺行)
---@param user_ids integer[]
---@return table? rows, string? err
function User:roles_by_users(user_ids)
  if type(user_ids) ~= 'table' or #user_ids == 0 then
    return { }
  end
  local marks = { }
  for i = 1, #user_ids do
    marks[i] = '?'
  end
  local sql = [[SELECT ur.user_id, r.id, r.code, r.name, r.is_super
  FROM lula_admin_user_role ur
  JOIN lula_admin_role r ON r.id = ur.role_id
 WHERE ur.user_id IN (]] .. table.concat(marks, ', ') .. [[)
 ORDER BY r.sort ASC, r.id ASC]]
  return self.db:query(sql, unpack(user_ids))
end

---comment 事务内替换用户角色
---@param tx table @事务会话
---@param user_id integer
---@param role_ids integer[]
---@return boolean? ok, string? err
function User:replace_roles(tx, user_id, role_ids)
  local dret, derr = tx:execute(SQL.delete_user_roles, user_id)
  if not dret then
    return nil, derr
  end
  for i = 1, #role_ids do
    local iret, ierr = tx:execute(SQL.insert_user_role, user_id, role_ids[i])
    if not iret then
      return nil, ierr
    end
  end
  return true
end

---comment 用户总数
---@return integer? total, string? err
function User:count()
  local rows, err = self.db:query(SQL.count_all)
  if not rows then
    return nil, err
  end
  return tonumber(rows[1] and rows[1].total) or 0
end

---comment 启用中用户数
---@return integer? total, string? err
function User:count_enabled()
  local rows, err = self.db:query(SQL.count_enabled)
  if not rows then
    return nil, err
  end
  return tonumber(rows[1] and rows[1].total) or 0
end

---comment 启用中的超管账号数 (用于最后一个超管保护)
---@return integer? total, string? err
function User:count_super_enabled()
  local rows, err = self.db:query(SQL.count_super_enabled)
  if not rows then
    return nil, err
  end
  return tonumber(rows[1] and rows[1].total) or 0
end

return class.module('Lua.Admin.Repo.User', User)
