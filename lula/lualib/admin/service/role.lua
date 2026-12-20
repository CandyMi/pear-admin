-- lualib/admin/service/role.lua — 角色管理用例 (Lua.Admin.Services.Role)
--
-- 依赖注入: RoleService({ db = <Db>, rbac = <Repo.RBAC>, log = <Repo.Log> })
-- 覆盖: 角色列表 / 新增 / 编辑 / 删除 / 分配权限。
-- 安全要点:
--   - super_admin 角色 (is_super=1) 不允许删除/禁用/取消超管标记
--   - 仅超级管理员可设置 is_super
--   - 仍有用户关联的角色不允许删除
--   - 非超管分配权限时只能操作自身已有权限范围内的权限
--   - 内置首页权限 menu:home 自动绑定且不可取消 (创建角色 / 分配权限时强制补齐)
-- 用法: local RoleService = require "admin.service.role"; local svc = RoleService({ ... })

local Audit = require "admin.core.audit"
local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local Validate = require "admin.core.validate"
local ccjson = require "ccjson"
local class = require "class"

local type, tonumber, tostring = type, tonumber, tostring

local CODE_PATTERN = '^[A-Za-z][A-Za-z0-9_:.-]*$'
local HOME_PERM_CODE = 'menu:home'

---@class Lua.Admin.Services.RoleDeps
---@field db Lua.Admin.Db
---@field rbac Lua.Admin.Repo.RBAC
---@field log? Lua.Admin.Repo.Log

---@class Lua.Admin.Services.Role
local RoleService = class.class('Lua.Admin.Services.Role')

---comment 构造
---@param deps Lua.Admin.Services.RoleDeps
function RoleService:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Services.RoleDeps
function RoleService:init(deps)
  assert(type(deps) == 'table' and deps.db and deps.rbac,
    'RoleService(...) requires { db = ..., rbac = ... }')
  self.db = deps.db
  self.rbac = deps.rbac
  self.log = deps.log
end

---comment 角色列表 (含权限 id 数组, 供分配权限回显)
---@param user_ctx table
---@return table @Result
function RoleService:list(user_ctx)
  local rows, err = self.rbac:list_roles()
  if not rows then
    Logger.error('role.list', err)
    return Result.fail(500, '服务器内部错误')
  end
  local perm_rows, perr = self.rbac:all_role_permissions()
  if not perm_rows then
    Logger.error('role.list.permissions', perr)
    return Result.fail(500, '服务器内部错误')
  end
  local perm_map = { }
  for i = 1, #perm_rows do
    local rid = tonumber(perm_rows[i].role_id)
    local arr = perm_map[rid]
    if not arr then
      arr = { }
      perm_map[rid] = arr
    end
    arr[#arr + 1] = perm_rows[i].permission_id
  end

  local list = setmetatable({ }, ccjson.Array)
  for i = 1, #rows do
    local r = rows[i]
    local ids = setmetatable({ }, ccjson.Array)
    local arr = perm_map[tonumber(r.id)] or { }
    for j = 1, #arr do
      ids[j] = arr[j]
    end
    list[i] = {
      id = r.id,
      code = r.code,
      name = r.name,
      is_super = tonumber(r.is_super) == 1,
      status = tonumber(r.status) or 0,
      sort = tonumber(r.sort) or 0,
      remark = r.remark or '',
      created_at = r.created_at,
      permission_ids = ids,
    }
  end
  return Result.ok({ list = list })
end

---comment 校验并规范化角色字段
---@param input table
---@param is_create boolean
---@return table? fields, string? errmsg
function RoleService:_parse_fields(input, is_create)
  local code = nil
  if is_create then
    code = Validate.str(input.code, 64)
    if not code or code == '' or #code < 2 or not code:match(CODE_PATTERN) then
      return nil, '角色编码需以字母开头，仅含字母/数字/_-:.，长度 2-64'
    end
  end
  local name = Validate.str(input.name, 64)
  if not name or name == '' then
    return nil, '角色名称不能为空且不超过 64 位'
  end
  local status = Validate.flag(input.status, 1)
  if status == nil then
    return nil, '状态参数不合法'
  end
  local sort = Validate.int(input.sort == nil and 0 or input.sort, -999999, 999999)
  if sort == nil then
    return nil, '排序参数不合法'
  end
  local remark = input.remark == nil and '' or Validate.str(input.remark, 255)
  if not remark then
    return nil, '备注不超过 255 位'
  end
  local is_super = Validate.flag(input.is_super, 0)
  if is_super == nil then
    return nil, '超管标记参数不合法'
  end
  return { code = code, name = name, status = status, sort = sort, remark = remark, is_super = is_super }
end

---comment 新增角色
---@param user_ctx table
---@param input table
---@param meta table?
---@return table @Result
function RoleService:create(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local fields, errmsg = self:_parse_fields(input, true)
  if not fields then
    return Result.fail(400, errmsg)
  end
  if fields.is_super == 1 and user_ctx.is_super ~= true then
    return Result.fail(403, '仅超级管理员可创建超级管理员角色')
  end

  -- 首页权限为内置必选权限: 先确认权限种子存在, 创建后自动绑定
  local home_rows, herr = self.rbac:find_permission_by_code(HOME_PERM_CODE)
  if not home_rows then
    Logger.error('role.create.home_perm', herr)
    return Result.fail(500, '服务器内部错误')
  end
  local home_perm = home_rows[1]
  local home_id = home_perm and tonumber(home_perm.id)
  if not home_id then
    Logger.error('role.create.home_perm', 'missing builtin permission: ' .. HOME_PERM_CODE)
    return Result.fail(500, '服务器内部错误')
  end

  local ret, err = self.rbac:create_role(fields.code, fields.name, fields.is_super, fields.status,
    fields.sort, fields.remark)
  if not ret then
    if self.db:is_duplicate_error(err) then
      return Result.fail(409, '角色编码已存在')
    end
    Logger.error('role.create', err)
    return Result.fail(500, '服务器内部错误')
  end
  local role_id = ret.last_insertid
  local rret, rerr = self.rbac:replace_role_permissions(self.db, role_id, { home_id })
  if not rret then
    Logger.error('role.create.home_bind', rerr)
    local dret, derr = self.rbac:delete_role(role_id)
    if not dret and derr then
      Logger.error('role.create.rollback', derr)
    end
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'role:create', 'role:' .. tostring(role_id),
    'code=' .. fields.code .. ';name=' .. fields.name, meta, 1)
  return Result.ok({ id = role_id })
end

---comment 编辑角色 (编码不可改)
---@param user_ctx table
---@param input table
---@param meta table?
---@return table @Result
function RoleService:update(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  local rows, err = self.rbac:find_role(id)
  if not rows then
    Logger.error('role.update.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local role = rows[1]
  if not role then
    return Result.fail(404, '角色不存在')
  end

  local fields, errmsg = self:_parse_fields(input, false)
  if not fields then
    return Result.fail(400, errmsg)
  end
  if user_ctx.is_super ~= true then
    -- 非超管不能修改超管标记, 且不能修改超管角色
    if fields.is_super ~= (tonumber(role.is_super) == 1 and 1 or 0) then
      return Result.fail(403, '仅超级管理员可设置超级管理员标记')
    end
    if tonumber(role.is_super) == 1 then
      return Result.fail(403, '不能修改超级管理员角色')
    end
  end
  -- super_admin 角色必须保持超管且启用, 防止自锁
  if role.code == 'super_admin' or tonumber(role.is_super) == 1 then
    fields.is_super = 1
    if role.code == 'super_admin' then
      fields.status = 1
    end
  end

  local ret, uerr = self.rbac:update_role(id, fields.name, fields.is_super, fields.status,
    fields.sort, fields.remark)
  if not ret then
    Logger.error('role.update', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'role:update', 'role:' .. tostring(id),
    'code=' .. tostring(role.code or '') .. ';name=' .. fields.name, meta, 1)
  return Result.ok(true)
end

---comment 删除角色 (有用户关联时拒绝)
---@param user_ctx table
---@param input table
---@param meta table?
---@return table @Result
function RoleService:remove(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  local rows, err = self.rbac:find_role(id)
  if not rows then
    Logger.error('role.delete.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local role = rows[1]
  if not role then
    return Result.fail(404, '角色不存在')
  end
  if role.code == 'super_admin' or tonumber(role.is_super) == 1 then
    return Result.fail(400, '不能删除超级管理员角色')
  end
  local cnt, cerr = self.rbac:user_count_by_role(id)
  if not cnt then
    Logger.error('role.delete.count', cerr)
    return Result.fail(500, '服务器内部错误')
  end
  if cnt > 0 then
    return Result.fail(400, '仍有 ' .. tostring(cnt) .. ' 个用户关联该角色，请先解除绑定')
  end

  local ret, derr = self.rbac:delete_role(id)
  if not ret then
    Logger.error('role.delete', derr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'role:delete', 'role:' .. tostring(id),
    'code=' .. tostring(role.code or ''), meta, 1)
  return Result.ok(true)
end

---comment 分配角色权限 (自动补齐选中节点的祖先权限)
---@param user_ctx table
---@param input table @{ id, permission_ids }
---@param meta table?
---@return table @Result
function RoleService:assign_permissions(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  local permission_ids = Validate.id_list(input.permission_ids == nil and { } or input.permission_ids, 2000)
  if not permission_ids then
    return Result.fail(400, '权限参数不合法')
  end

  local rows, err = self.rbac:find_role(id)
  if not rows then
    Logger.error('role.permissions.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local role = rows[1]
  if not role then
    return Result.fail(404, '角色不存在')
  end
  if tonumber(role.is_super) == 1 then
    return Result.fail(400, '超级管理员角色拥有全部权限，无需分配')
  end

  local all_rows, perr = self.rbac:list_permissions()
  if not all_rows then
    Logger.error('role.permissions.list', perr)
    return Result.fail(500, '服务器内部错误')
  end
  local by_id = { }
  local home_id = nil
  for i = 1, #all_rows do
    local p = all_rows[i]
    by_id[tonumber(p.id)] = p
    if p.code == HOME_PERM_CODE then
      home_id = tonumber(p.id)
    end
  end
  if not home_id then
    Logger.error('role.permissions.home_perm', 'missing builtin permission: ' .. HOME_PERM_CODE)
    return Result.fail(500, '服务器内部错误')
  end
  for i = 1, #permission_ids do
    if not by_id[permission_ids[i]] then
      return Result.fail(400, '包含不存在的权限')
    end
  end

  -- 自动补齐祖先节点 (目录/菜单), 保证菜单树与接口权限完整
  local final_ids = { }
  local seen = { }
  for i = 1, #permission_ids do
    local cur_id = permission_ids[i]
    local guard_count = 0
    while cur_id and cur_id > 0 and not seen[cur_id] and guard_count < 32 do
      local p = by_id[cur_id]
      if not p then
        break
      end
      seen[cur_id] = true
      final_ids[#final_ids + 1] = cur_id
      cur_id = tonumber(p.parent_id) or 0
      guard_count = guard_count + 1
    end
  end
  -- 内置首页权限始终保留, 不可取消
  if not seen[home_id] then
    seen[home_id] = true
    final_ids[#final_ids + 1] = home_id
  end

  -- 非超管: 只能授予自己拥有的权限, 且不能修改含有自身权限范围外权限的角色
  -- (首页权限为所有角色内置必选权限, 不参与范围校验)
  if user_ctx.is_super ~= true then
    local own = user_ctx.permission_set or { }
    for i = 1, #final_ids do
      local p = by_id[final_ids[i]]
      if not p or (p.code ~= HOME_PERM_CODE and own[p.code] ~= true) then
        return Result.fail(403, '不能授予自身未拥有的权限')
      end
    end
    local current, cerr = self.rbac:permissions_by_role(id)
    if not current then
      Logger.error('role.permissions.current', cerr)
      return Result.fail(500, '服务器内部错误')
    end
    for i = 1, #current do
      local p = by_id[tonumber(current[i].permission_id)]
      if p and p.code ~= HOME_PERM_CODE and own[p.code] ~= true then
        return Result.fail(403, '该角色权限超出自身权限范围，无法修改')
      end
    end
  end

  local db = self.db
  local ok, terr = db:transaction(function (tx)
    local rret, rerr = self.rbac:replace_role_permissions(tx, id, final_ids)
    if not rret then
      error(rerr or 'replace permissions failed')
    end
    tx:commit()
  end)
  if ok == nil or ok ~= true then
    Logger.error('role.permissions.tx', terr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'role:permissions', 'role:' .. tostring(id),
    'code=' .. tostring(role.code or '') .. ';permissions=' .. Validate.join_ids(final_ids), meta, 1)
  return Result.ok({ id = id, permission_ids = final_ids })
end

return class.module('Lua.Admin.Services.Role', RoleService)
