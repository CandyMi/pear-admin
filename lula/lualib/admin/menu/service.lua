-- lualib/admin/menu/service.lua — RBAC 过滤后的菜单树服务 (Lua.Admin.Menu.Service)
--
-- 依赖注入: Service({ rbac = <Repo.RBAC>, builder = <可选 Menu.Builder> })
--   menu(user_ctx) → Result: data 为 Pear Admin 菜单树
--   菜单树首项固定为内置首页节点 (id=home, 所有登录用户都有):
--     具备 dashboard:view 权限 (含超管) → view/dashboard/index.html (管理员仪表盘)
--     其他用户 → view/dashboard/home.html (通用首页)
-- 用法: local MenuService = require "admin.menu.service"; local menu = MenuService({ rbac = rbac_repo })

local Constants = require "admin.core.constants"
local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local Builder = require "admin.menu.builder"

local ccjson = require "ccjson"
local class = require "class"

local type = type
local setmetatable = setmetatable

local HOME_VIEW_ADMIN = 'view/dashboard/index.html'
local HOME_VIEW_USER = 'view/dashboard/home.html'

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

---comment 构建固定首页节点 (公共首页, 不依赖权限行; 管理员与普通用户指向不同页面)
---@param user_ctx table
---@return table
local function build_home_node(user_ctx)
  local perm_set = user_ctx.permission_set
  local is_admin = user_ctx.is_super == true
    or (type(perm_set) == 'table' and perm_set[Constants.PERM_DASHBOARD_VIEW] == true)
  return {
    id = 'home',
    title = '首页',
    icon = 'layui-icon layui-icon-home',
    type = 1,
    openType = '_component',
    href = is_admin and HOME_VIEW_ADMIN or HOME_VIEW_USER,
    children = setmetatable({ }, ccjson.Array),
  }
end

---comment 查询权限行并经 RBAC 过滤构建菜单树 (首项固定为首页节点)
---@param user_ctx table @authenticate 返回的用户上下文
---@return table @Result
function Service:menu(user_ctx)
  user_ctx = type(user_ctx) == 'table' and user_ctx or { }
  local rows, err = self.rbac:menu_rows()
  if not rows then
    Logger.error('menu.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local tree = self.builder:build_tree(rows, user_ctx.permission_set, user_ctx.is_super)
  local nodes = setmetatable({ build_home_node(user_ctx) }, ccjson.Array)
  for i = 1, #tree do
    nodes[#nodes + 1] = tree[i]
  end
  return Result.ok(nodes)
end

return class.module('Lua.Admin.Menu.Service', Service)
