-- lualib/admin/repo/rbac.lua — 角色 / 权限 / 菜单权限数据访问 (Lua.Admin.Repo.RBAC)
--
-- 覆盖 lula_admin_user_role / lula_admin_role / lula_admin_role_permission / lula_admin_permission。
-- 用法: local RbacRepo = require "admin.repo.rbac"; local repo = RbacRepo(db)

local class = require "class"

local SQL = {
  roles_by_user = [[SELECT r.id AS id, r.code AS code, r.name AS name, r.is_super AS is_super
  FROM lula_admin_user_role ur
  JOIN lula_admin_role r ON r.id = ur.role_id
 WHERE ur.user_id = ? AND r.status = 1
 ORDER BY r.sort ASC, r.id ASC]],
  all_permissions = 'SELECT code FROM lula_admin_permission WHERE status = 1 ORDER BY id ASC',
  permissions_by_user = [[SELECT DISTINCT p.code AS code
  FROM lula_admin_user_role ur
  JOIN lula_admin_role r ON r.id = ur.role_id AND r.status = 1
  JOIN lula_admin_role_permission rp ON rp.role_id = r.id
  JOIN lula_admin_permission p ON p.id = rp.permission_id AND p.status = 1
 WHERE ur.user_id = ?
 ORDER BY p.code ASC]],
  menu_permissions = [[SELECT id, parent_id, code, name, perm_type, icon, href, open_type, sort, visible, status
  FROM lula_admin_permission
 WHERE perm_type IN (1, 2) AND status = 1 AND visible = 1
 ORDER BY sort ASC, id ASC]],
}

---@class Lua.Admin.Repo.RBAC
---@field db Lua.Admin.Db @数据库封装 (或实现相同接口的 fake db)
local RBAC = class.class('Lua.Admin.Repo.RBAC')

---comment 构造
---@param db Lua.Admin.Db
function RBAC:ctor(db)
  self.db = db
end

---comment 用户启用的角色列表
---@param user_id integer
---@return table? rows, string? err
function RBAC:roles_by_user(user_id)
  return self.db:query(SQL.roles_by_user, user_id)
end

---comment 全部启用权限码 (超管使用)
---@return table? rows, string? err
function RBAC:all_permissions()
  return self.db:query(SQL.all_permissions)
end

---comment 用户经角色获得的启用权限码
---@param user_id integer
---@return table? rows, string? err
function RBAC:permissions_by_user(user_id)
  return self.db:query(SQL.permissions_by_user, user_id)
end

---comment 菜单可见的目录/页面权限行
---@return table? rows, string? err
function RBAC:menu_rows()
  return self.db:query(SQL.menu_permissions)
end

return class.module('Lua.Admin.Repo.RBAC', RBAC)
