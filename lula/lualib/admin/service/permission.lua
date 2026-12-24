-- lualib/admin/service/permission.lua — 权限/菜单管理用例 (Lua.Admin.Services.Permission)
--
-- 依赖注入: PermissionService({ db = <Db>, rbac = <Repo.RBAC>, log = <Repo.Log> })
-- 覆盖: 权限树查询 / 新增 / 编辑 / 删除。
-- 安全要点: 父级不能为自身或自身后代 (防环); 存在子权限时不允许删除;
--           内置首页权限 menu:home 不允许编辑/删除。
-- 用法: local PermissionService = require "admin.service.permission"; local svc = PermissionService({ ... })

local Audit = require "admin.core.audit"
local Constants = require "admin.core.constants"
local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local Validate = require "admin.core.validate"
local ccjson = require "ccjson"
local class = require "class"

local type, tonumber, tostring = type, tonumber, tostring

local CODE_PATTERN = '^[A-Za-z0-9_.:-]+$'
local OPEN_TYPES = { [''] = true, ['_component'] = true, ['_iframe'] = true, ['_layer'] = true, ['_blank'] = true }
local HTTP_METHODS = { [''] = true, ['GET'] = true, ['POST'] = true }

---@class Lua.Admin.Services.PermissionDeps
---@field db Lua.Admin.Db
---@field rbac Lua.Admin.Repo.RBAC
---@field log? Lua.Admin.Repo.Log

---@class Lua.Admin.Services.Permission
local PermissionService = class.class('Lua.Admin.Services.Permission')

---comment 构造
---@param deps Lua.Admin.Services.PermissionDeps
function PermissionService:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Services.PermissionDeps
function PermissionService:init(deps)
  assert(type(deps) == 'table' and deps.db and deps.rbac,
    'PermissionService(...) requires { db = ..., rbac = ... }')
  self.db = deps.db
  self.rbac = deps.rbac
  self.log = deps.log
end

---comment 输出格式化的权限行
---@param row table
---@return table
local function to_public(row)
  return {
    id = row.id,
    parent_id = tonumber(row.parent_id) or 0,
    code = row.code or '',
    name = row.name or '',
    perm_type = tonumber(row.perm_type) or 2,
    icon = row.icon or '',
    href = row.href or '',
    open_type = row.open_type or '',
    http_method = row.http_method or '',
    api_path = row.api_path or '',
    sort = tonumber(row.sort) or 0,
    visible = tonumber(row.visible) or 0,
    status = tonumber(row.status) or 0,
    created_at = row.created_at,
    updated_at = row.updated_at,
  }
end

---comment 权限树 + 平铺列表
---@param user_ctx table
---@return table @Result
function PermissionService:tree(user_ctx)
  local rows, err = self.rbac:list_permissions()
  if not rows then
    Logger.error('permission.list', err)
    return Result.fail(500, '服务器内部错误')
  end

  local list = setmetatable({ }, ccjson.Array)
  local by_id = { }
  for i = 1, #rows do
    local item = to_public(rows[i])
    item.children = setmetatable({ }, ccjson.Array)
    list[i] = item
    by_id[tonumber(item.id)] = item
  end
  -- 按 sort ASC, id ASC 排序 (与 SQL 一致; 传入乱序也稳定)
  table.sort(list, function (a, b)
    if a.sort ~= b.sort then
      return a.sort < b.sort
    end
    return tonumber(a.id) < tonumber(b.id)
  end)

  local roots = setmetatable({ }, ccjson.Array)
  for i = 1, #list do
    local item = list[i]
    local parent = by_id[item.parent_id]
    if parent and parent ~= item then
      local kids = parent.children
      kids[#kids + 1] = item
    else
      roots[#roots + 1] = item
    end
  end

  -- 平铺列表去掉 children 字段的循环引用风险 (list 节点含 children, 前端平铺可直接读取)
  return Result.ok({ tree = roots, list = list })
end

---comment 校验并规范化权限字段
---@param input table
---@return table? fields, string? errmsg
function PermissionService:_parse_fields(input)
  local parent_id = Validate.int(input.parent_id == nil and 0 or input.parent_id, 0, 9007199254740991)
  if parent_id == nil then
    return nil, '父级参数不合法'
  end
  local code = Validate.str(input.code, 128)
  if not code or code == '' or not code:match(CODE_PATTERN) then
    return nil, '权限编码不能为空，仅含字母/数字/_:-.，不超过 128 位'
  end
  local name = Validate.str(input.name, 64)
  if not name or name == '' then
    return nil, '权限名称不能为空且不超过 64 位'
  end
  local perm_type = Validate.int(input.perm_type == nil and 2 or input.perm_type, 1, 3)
  if perm_type == nil then
    return nil, '权限类型不合法'
  end
  local icon = input.icon == nil and '' or Validate.str(input.icon, 64)
  if not icon then
    return nil, '图标不超过 64 位'
  end
  local href = input.href == nil and '' or Validate.str(input.href, 255)
  if not href then
    return nil, '视图路径不超过 255 位'
  end
  local open_type = input.open_type == nil and '' or Validate.str(input.open_type, 32)
  if not open_type or not OPEN_TYPES[open_type] then
    return nil, '打开方式不合法'
  end
  if open_type == '' and perm_type == 2 then
    open_type = '_component'
  end
  local http_method = input.http_method == nil and '' or Validate.str(input.http_method, 16)
  if not http_method then
    return nil, 'HTTP 方法不合法'
  end
  http_method = string.upper(http_method)
  if not HTTP_METHODS[http_method] then
    return nil, 'HTTP 方法仅支持 GET/POST'
  end
  local api_path = input.api_path == nil and '' or Validate.str(input.api_path, 255)
  if not api_path then
    return nil, '接口路径不超过 255 位'
  end
  local sort = Validate.int(input.sort == nil and 0 or input.sort, -999999, 999999)
  if sort == nil then
    return nil, '排序参数不合法'
  end
  local visible = Validate.flag(input.visible, 1)
  if visible == nil then
    return nil, '可见性参数不合法'
  end
  local status = Validate.flag(input.status, 1)
  if status == nil then
    return nil, '状态参数不合法'
  end
  return {
    parent_id = parent_id,
    code = code,
    name = name,
    perm_type = perm_type,
    icon = icon,
    href = href,
    open_type = open_type,
    http_method = http_method,
    api_path = api_path,
    sort = sort,
    visible = visible,
    status = status,
  }
end

---comment 新增权限
---@param user_ctx table
---@param input table
---@param meta table?
---@return table @Result
function PermissionService:create(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local fields, errmsg = self:_parse_fields(input)
  if not fields then
    return Result.fail(400, errmsg)
  end
  if fields.parent_id > 0 then
    local prows, perr = self.rbac:find_permission(fields.parent_id)
    if not prows then
      Logger.error('permission.create.parent', perr)
      return Result.fail(500, '服务器内部错误')
    end
    if not prows[1] then
      return Result.fail(400, '父级权限不存在')
    end
  end

  local ret, err = self.rbac:create_permission(fields.parent_id, fields.code, fields.name,
    fields.perm_type, fields.icon, fields.href, fields.open_type, fields.http_method,
    fields.api_path, fields.sort, fields.visible, fields.status)
  if not ret then
    if self.db:is_duplicate_error(err) then
      return Result.fail(409, '权限编码已存在')
    end
    Logger.error('permission.create', err)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'permission:create', 'permission:' .. tostring(ret.last_insertid),
    'code=' .. fields.code .. ';name=' .. fields.name, meta, 1)
  return Result.ok({ id = ret.last_insertid })
end

---comment 编辑权限
---@param user_ctx table
---@param input table
---@param meta table?
---@return table @Result
function PermissionService:update(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  local rows, err = self.rbac:find_permission(id)
  if not rows then
    Logger.error('permission.update.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local current = rows[1]
  if not current then
    return Result.fail(404, '权限不存在')
  end
  if current.code == Constants.PERM_MENU_HOME then
    return Result.fail(400, '内置首页权限不可编辑')
  end
  local fields, errmsg = self:_parse_fields(input)
  if not fields then
    return Result.fail(400, errmsg)
  end
  if fields.parent_id > 0 then
    if fields.parent_id == id then
      return Result.fail(400, '父级不能是自身')
    end
    local prows, perr = self.rbac:find_permission(fields.parent_id)
    if not prows then
      Logger.error('permission.update.parent', perr)
      return Result.fail(500, '服务器内部错误')
    end
    if not prows[1] then
      return Result.fail(400, '父级权限不存在')
    end
    -- 防环: 新父级的祖先链中不能包含自身
    local all_rows, aerr = self.rbac:list_permissions()
    if not all_rows then
      Logger.error('permission.update.list', aerr)
      return Result.fail(500, '服务器内部错误')
    end
    local parent_of = { }
    for i = 1, #all_rows do
      parent_of[tonumber(all_rows[i].id)] = tonumber(all_rows[i].parent_id) or 0
    end
    local cursor = fields.parent_id
    local steps = 0
    while cursor and cursor > 0 and steps < 64 do
      if cursor == id then
        return Result.fail(400, '父级不能是自身的子权限')
      end
      cursor = parent_of[cursor]
      steps = steps + 1
    end
  end

  local ret, uerr = self.rbac:update_permission(id, fields.parent_id, fields.code, fields.name,
    fields.perm_type, fields.icon, fields.href, fields.open_type, fields.http_method,
    fields.api_path, fields.sort, fields.visible, fields.status)
  if not ret then
    if self.db:is_duplicate_error(uerr) then
      return Result.fail(409, '权限编码已存在')
    end
    Logger.error('permission.update', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'permission:update', 'permission:' .. tostring(id),
    'code=' .. fields.code .. ';name=' .. fields.name, meta, 1)
  return Result.ok(true)
end

---comment 删除权限 (存在子权限时拒绝)
---@param user_ctx table
---@param input table
---@param meta table?
---@return table @Result
function PermissionService:remove(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  local rows, err = self.rbac:find_permission(id)
  if not rows then
    Logger.error('permission.delete.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local current = rows[1]
  if not current then
    return Result.fail(404, '权限不存在')
  end
  if current.code == Constants.PERM_MENU_HOME then
    return Result.fail(400, '内置首页权限不可删除')
  end
  local child_count, cerr = self.rbac:permission_child_count(id)
  if not child_count then
    Logger.error('permission.delete.children', cerr)
    return Result.fail(500, '服务器内部错误')
  end
  if child_count > 0 then
    return Result.fail(400, '存在子权限，请先删除子权限')
  end
  local role_count, rerr = self.rbac:permission_role_count(id)
  if not role_count then
    Logger.error('permission.delete.roles', rerr)
    return Result.fail(500, '服务器内部错误')
  end

  local ret, derr = self.rbac:delete_permission(id)
  if not ret then
    Logger.error('permission.delete', derr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'permission:delete', 'permission:' .. tostring(id),
    'code=' .. tostring(current.code or '') .. ';name=' .. tostring(current.name or '') ..
    ';roles=' .. tostring(role_count), meta, 1)
  return Result.ok(true)
end

return class.module('Lua.Admin.Services.Permission', PermissionService)
