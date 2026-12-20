-- lualib/admin/repo/rbac.lua — 角色 / 权限 / 菜单权限数据访问 (Lua.Admin.Repo.RBAC)
--
-- 覆盖 lula_admin_user_role / lula_admin_role / lula_admin_role_permission / lula_admin_permission。
-- 用法: local RbacRepo = require "admin.repo.rbac"; local repo = RbacRepo(db)

local class = require "class"

local unpack = table.unpack or unpack
local type = type
local tonumber = tonumber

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

  -- 角色管理
  role_list = [[SELECT id, code, name, is_super, status, sort, remark, created_at, updated_at
  FROM lula_admin_role ORDER BY sort ASC, id ASC]],
  role_by_id = [[SELECT id, code, name, is_super, status, sort, remark, created_at, updated_at
  FROM lula_admin_role WHERE id = ? LIMIT 1]],
  role_by_code = [[SELECT id, code, name, is_super, status, sort, remark
  FROM lula_admin_role WHERE code = ? LIMIT 1]],
  role_insert = 'INSERT INTO lula_admin_role (code, name, is_super, status, sort, remark) VALUES (?, ?, ?, ?, ?, ?)',
  role_update = 'UPDATE lula_admin_role SET name = ?, is_super = ?, status = ?, sort = ?, remark = ? WHERE id = ?',
  role_delete = 'DELETE FROM lula_admin_role WHERE id = ?',
  role_count = 'SELECT COUNT(*) AS total FROM lula_admin_role',
  role_user_count = 'SELECT COUNT(*) AS total FROM lula_admin_user_role WHERE role_id = ?',
  role_permission_all = 'SELECT role_id, permission_id FROM lula_admin_role_permission ORDER BY role_id ASC, permission_id ASC',
  role_permission_by_role = 'SELECT permission_id FROM lula_admin_role_permission WHERE role_id = ? ORDER BY permission_id ASC',
  role_permission_delete = 'DELETE FROM lula_admin_role_permission WHERE role_id = ?',
  role_permission_insert = 'INSERT INTO lula_admin_role_permission (role_id, permission_id) VALUES (?, ?)',

  -- 权限管理
  permission_list = [[SELECT id, parent_id, code, name, perm_type, icon, href, open_type,
       http_method, api_path, sort, visible, status, created_at, updated_at
  FROM lula_admin_permission ORDER BY sort ASC, id ASC]],
  permission_by_id = [[SELECT id, parent_id, code, name, perm_type, icon, href, open_type,
       http_method, api_path, sort, visible, status
  FROM lula_admin_permission WHERE id = ? LIMIT 1]],
  permission_by_code = [[SELECT id, parent_id, code, name, perm_type, icon, href, open_type,
       http_method, api_path, sort, visible, status
  FROM lula_admin_permission WHERE code = ? LIMIT 1]],
  permission_insert = [[INSERT INTO lula_admin_permission
    (parent_id, code, name, perm_type, icon, href, open_type, http_method, api_path, sort, visible, status)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]],
  permission_update = [[UPDATE lula_admin_permission
    SET parent_id = ?, code = ?, name = ?, perm_type = ?, icon = ?, href = ?, open_type = ?,
        http_method = ?, api_path = ?, sort = ?, visible = ?, status = ?
    WHERE id = ?]],
  permission_delete = 'DELETE FROM lula_admin_permission WHERE id = ?',
  permission_child_count = 'SELECT COUNT(*) AS total FROM lula_admin_permission WHERE parent_id = ?',
  permission_role_count = 'SELECT COUNT(*) AS total FROM lula_admin_role_permission WHERE permission_id = ?',
}

---@class Lua.Admin.Repo.RBAC
---@field private db Lua.Admin.Db @数据库封装 (或实现相同接口的 fake db)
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

-- ── 角色 ────────────────────────────────────────────────────────────────

---comment 角色列表
---@return table? rows, string? err
function RBAC:list_roles()
  return self.db:query(SQL.role_list)
end

---comment 按 id 查询角色
---@param role_id integer
---@return table? rows, string? err
function RBAC:find_role(role_id)
  return self.db:query(SQL.role_by_id, role_id)
end

---comment 按编码查询角色
---@param code string
---@return table? rows, string? err
function RBAC:find_role_by_code(code)
  return self.db:query(SQL.role_by_code, code)
end

---comment 新增角色
---@return table? result, string? err
function RBAC:create_role(code, name, is_super, status, sort, remark)
  return self.db:execute(SQL.role_insert, code, name, is_super, status, sort, remark)
end

---comment 更新角色 (code 不允许修改)
---@return table? result, string? err
function RBAC:update_role(role_id, name, is_super, status, sort, remark)
  return self.db:execute(SQL.role_update, name, is_super, status, sort, remark, role_id)
end

---comment 删除角色 (外键级联清理关联)
---@param role_id integer
---@return table? result, string? err
function RBAC:delete_role(role_id)
  return self.db:execute(SQL.role_delete, role_id)
end

---comment 角色总数
---@return integer? total, string? err
function RBAC:count_roles()
  local rows, err = self.db:query(SQL.role_count)
  if not rows then
    return nil, err
  end
  return tonumber(rows[1] and rows[1].total) or 0
end

---comment 角色关联用户数
---@param role_id integer
---@return integer? total, string? err
function RBAC:user_count_by_role(role_id)
  local rows, err = self.db:query(SQL.role_user_count, role_id)
  if not rows then
    return nil, err
  end
  return tonumber(rows[1] and rows[1].total) or 0
end

---comment 全部角色-权限关联 (用于列表回显)
---@return table? rows, string? err
function RBAC:all_role_permissions()
  return self.db:query(SQL.role_permission_all)
end

---comment 角色已有权限 id 列表
---@param role_id integer
---@return table? rows, string? err
function RBAC:permissions_by_role(role_id)
  return self.db:query(SQL.role_permission_by_role, role_id)
end

---comment 事务内替换角色权限
---@param tx table @事务会话
---@param role_id integer
---@param permission_ids integer[]
---@return boolean? ok, string? err
function RBAC:replace_role_permissions(tx, role_id, permission_ids)
  local dret, derr = tx:execute(SQL.role_permission_delete, role_id)
  if not dret then
    return nil, derr
  end
  for i = 1, #permission_ids do
    local iret, ierr = tx:execute(SQL.role_permission_insert, role_id, permission_ids[i])
    if not iret then
      return nil, ierr
    end
  end
  return true
end

-- ── 权限 ────────────────────────────────────────────────────────────────

---comment 全部权限 (含按钮/接口权限)
---@return table? rows, string? err
function RBAC:list_permissions()
  return self.db:query(SQL.permission_list)
end

---comment 按 id 查询权限
---@param permission_id integer
---@return table? rows, string? err
function RBAC:find_permission(permission_id)
  return self.db:query(SQL.permission_by_id, permission_id)
end

---comment 按编码查询权限
---@param code string
---@return table? rows, string? err
function RBAC:find_permission_by_code(code)
  return self.db:query(SQL.permission_by_code, code)
end

---comment 新增权限
---@return table? result, string? err
function RBAC:create_permission(parent_id, code, name, perm_type, icon, href, open_type,
  http_method, api_path, sort, visible, status)
  return self.db:execute(SQL.permission_insert, parent_id, code, name, perm_type, icon, href,
    open_type, http_method, api_path, sort, visible, status)
end

---comment 更新权限
---@return table? result, string? err
function RBAC:update_permission(permission_id, parent_id, code, name, perm_type, icon, href,
  open_type, http_method, api_path, sort, visible, status)
  return self.db:execute(SQL.permission_update, parent_id, code, name, perm_type, icon, href,
    open_type, http_method, api_path, sort, visible, status, permission_id)
end

---comment 删除权限 (外键级联清理 role_permission)
---@param permission_id integer
---@return table? result, string? err
function RBAC:delete_permission(permission_id)
  return self.db:execute(SQL.permission_delete, permission_id)
end

---comment 子权限数量
---@param parent_id integer
---@return integer? total, string? err
function RBAC:permission_child_count(parent_id)
  local rows, err = self.db:query(SQL.permission_child_count, parent_id)
  if not rows then
    return nil, err
  end
  return tonumber(rows[1] and rows[1].total) or 0
end

---comment 权限被角色引用数量
---@param permission_id integer
---@return integer? total, string? err
function RBAC:permission_role_count(permission_id)
  local rows, err = self.db:query(SQL.permission_role_count, permission_id)
  if not rows then
    return nil, err
  end
  return tonumber(rows[1] and rows[1].total) or 0
end

return class.module('Lua.Admin.Repo.RBAC', RBAC)
