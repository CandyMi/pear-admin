-- lualib/admin/menu/service.lua — RBAC 过滤后的菜单树服务 (Lua.Admin.Menu.Service)
--
-- 依赖注入: Service({ rbac = <Repo.RBAC>, builder = <可选 Menu.Builder> })
--   menu(user_ctx) → Result: data 为 Pear Admin 菜单树
-- 用法: local MenuService = require "admin.menu.service"; local menu = MenuService({ rbac = rbac_repo })

local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local Builder = require "admin.menu.builder"

local class = require "class"

local type = type

---@class Lua.Admin.Menu.ServiceDeps
---@field rbac Lua.Admin.Repo.RBAC
---@field builder? Lua.Admin.Menu.Builder

---@class Lua.Admin.Menu.Service
local Service = class.class('Lua.Admin.Menu.Service')

---comment 构造 (ctor 模板)
---@param deps Lua.Admin.Menu.ServiceDeps
function Service:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Menu.ServiceDeps
function Service:init(deps)
  assert(type(deps) == 'table' and deps.rbac, 'MenuService(...) requires { rbac = ... }')
  self.rbac = deps.rbac
  self.builder = deps.builder or Builder()
end

---comment 查询权限行并经 RBAC 过滤构建菜单树
---@param user_ctx table @authenticate 返回的用户上下文
---@return table @Result
function Service:menu(user_ctx)
  local rows, err = self.rbac:menu_rows()
  if not rows then
    Logger.error('menu.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local tree = self.builder:build_tree(rows, user_ctx.permission_set, user_ctx.is_super)
  return Result.ok(tree)
end

return class.module('Lua.Admin.Menu.Service', Service)
