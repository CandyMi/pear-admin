-- lualib/admin/menu/builder.lua — RBAC 菜单树构建 (Lua.Admin.Menu.Builder)
--
-- 输入: lula_admin_permission 中 perm_type IN (1,2) 的行 (SQL 已按 status=1 / visible=1 过滤,
--       并按 sort ASC, id ASC 排序), 以及当前用户的权限码集合 allowed / 是否超管 is_super。
-- 输出 (前端 Pear Admin 菜单兼容结构):
--   { id, title=name, icon, type=(perm_type==1 and 0 or 1), openType=open_type, href, children={...} }
-- 规则:
--   - 超管返回全部启用且可见的目录/菜单; 普通用户按权限码过滤 (allowed[code] 为真才保留)
--   - 目录 (perm_type=1) 仅在其有可见子节点时保留, 空目录 (含递归剔除后变空) 剔除
--   - 页面节点 (perm_type=2) 无子节点也保留
--   - 父节点被过滤掉时, 子节点提升为根节点 (不丢用户有权限的页面)
--   - 空 children 使用 ccjson.Array 元表, JSON 编码为 [] 而非 {}
-- 用法: local Builder = require "admin.menu.builder"; local tree = Builder():build_tree(rows, allowed, is_super)

local ccjson = require "ccjson"

local class = require "class"

local type, tonumber = type, tonumber
local setmetatable = setmetatable

---@class Lua.Admin.MenuRow
---@field id integer|string
---@field parent_id integer|string
---@field code string
---@field name string
---@field perm_type integer|string
---@field icon string?
---@field href string?
---@field open_type string?
---@field sort integer|string?
---@field visible integer|boolean?
---@field status integer|boolean?

---@class Lua.Admin.MenuNode
---@field id integer|string
---@field title string
---@field icon string
---@field type integer @0=目录 1=页面
---@field openType string
---@field href string
---@field children Lua.Admin.MenuNode[]

---@class Lua.Admin.Menu.Builder
local Builder = class.class('Lua.Admin.Menu.Builder')

---comment 构造 (ctor 模板)
function Builder:ctor()
  self:init()
end

---comment 初始化 (无状态构建器, 无需额外字段)
function Builder:init()
end

---comment 布尔化 TINYINT 字段 (nil 视为 true, 由 SQL 兜底过滤)
---@param v any
---@return boolean
local function is_on(v)
  if v == nil then
    return true
  end
  return v == 1 or v == true or v == '1'
end

---comment 数字化 id/parent_id
---@param v any
---@return integer
local function to_id(v)
  local n = tonumber(v)
  if n then
    return n
  end
  return 0
end

---@class Lua.Admin.MenuBuildItem
---@field row Lua.Admin.MenuRow
---@field id integer
---@field parent_id integer
---@field ptype integer
---@field sort integer
---@field children Lua.Admin.MenuBuildItem[]

---comment 构建菜单树
---@param rows Lua.Admin.MenuRow[] @权限/菜单行
---@param allowed table<string,boolean>? @普通用户权限码集合 (is_super=true 时忽略)
---@param is_super boolean? @是否超级管理员
---@return Lua.Admin.MenuNode[]
function Builder:build_tree(rows, allowed, is_super)
  local items = { }
  if type(rows) == 'table' then
    for i = 1, #rows do
      local row = rows[i]
      if type(row) == 'table' and is_on(row.status) and is_on(row.visible) then
        local ptype = tonumber(row.perm_type)
        local keep = ptype == 1 or ptype == 2
        if keep and not is_super then
          keep = allowed ~= nil and allowed[row.code] == true
        end
        if keep then
          items[#items + 1] = {
            row = row,
            id = to_id(row.id),
            parent_id = to_id(row.parent_id),
            ptype = ptype,
            sort = tonumber(row.sort) or 0,
            children = { },
          }
        end
      end
    end
  end

  -- 统一按 sort ASC, id ASC 排序 (与 SQL ORDER BY 一致; 传入乱序也能得到稳定结果)
  table.sort(items, function (a, b)
    if a.sort ~= b.sort then
      return a.sort < b.sort
    end
    return a.id < b.id
  end)

  local by_id = { }
  for i = 1, #items do
    by_id[items[i].id] = items[i]
  end

  local roots = { }
  for i = 1, #items do
    local item = items[i]
    local parent = by_id[item.parent_id]
    if parent and parent ~= item then
      local kids = parent.children
      kids[#kids + 1] = item
    else
      roots[#roots + 1] = item
    end
  end

  ---comment 剔除空目录 (递归后序); 返回该节点是否保留
  ---@param item Lua.Admin.MenuBuildItem
  ---@return boolean
  local function prune(item)
    local kids = item.children
    if #kids > 0 then
      local kept = { }
      for i = 1, #kids do
        local child = kids[i]
        if prune(child) then
          kept[#kept + 1] = child
        end
      end
      item.children = kept
    end
    if item.ptype == 1 and #item.children == 0 then
      return false
    end
    return true
  end

  local kept_roots = { }
  for i = 1, #roots do
    if prune(roots[i]) then
      kept_roots[#kept_roots + 1] = roots[i]
    end
  end

  ---comment 转换为对外输出结构
  ---@param item Lua.Admin.MenuBuildItem
  ---@return Lua.Admin.MenuNode
  local function to_public(item)
    local row = item.row
    local children = setmetatable({ }, ccjson.Array)
    for i = 1, #item.children do
      children[i] = to_public(item.children[i])
    end
    return {
      id = item.id > 0 and item.id or row.id,
      title = row.name or '',
      icon = row.icon or '',
      type = item.ptype == 1 and 0 or 1,
      openType = row.open_type or '',
      href = row.href or '',
      children = children,
    }
  end

  local result = setmetatable({ }, ccjson.Array)
  for i = 1, #kept_roots do
    result[i] = to_public(kept_roots[i])
  end
  return result
end

return class.module('Lua.Admin.Menu.Builder', Builder)
