-- lualib/admin/auth/session.lua — 会话校验/滑动续期与鉴权上下文装配 (Lua.Admin.Auth.Session)
--
-- 依赖注入: Session({ auth = <Repo.Auth>, rbac = <Repo.RBAC>, config = <Config> })
--   check_session(sid) → user, err   校验会话并滑动续期 (无效返回 nil, 无 err)
--   authenticate(sid)  → user_ctx, err  加载用户角色/权限码/超管标记
-- 用法: local Session = require "admin.auth.session"; local session = Session({ ... })

local Crypto = require "admin.core.crypto"
local Logger = require "admin.core.logger"
local ccjson = require "ccjson"

local class = require "class"

local type, tonumber = type, tonumber
local setmetatable = setmetatable

---@class Lua.Admin.Auth.SessionDeps
---@field auth Lua.Admin.Repo.Auth
---@field rbac Lua.Admin.Repo.RBAC
---@field config Lua.Admin.Config

---@class Lua.Admin.Auth.Session
---@field auth Lua.Admin.Repo.Auth
---@field rbac Lua.Admin.Repo.RBAC
---@field config Lua.Admin.Config
local Session = class.class('Lua.Admin.Auth.Session')

---comment 构造 (ctor 模板)
---@param deps Lua.Admin.Auth.SessionDeps
function Session:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Auth.SessionDeps
function Session:init(deps)
  assert(type(deps) == 'table' and deps.auth and deps.rbac and deps.config,
    'Session(...) requires { auth = ..., rbac = ..., config = ... }')
  self.auth = deps.auth
  self.rbac = deps.rbac
  self.config = deps.config
end

---comment 校验会话并滑动续期
---@param sid string? @Cookie 中的原始 session id
---@return table? user, string? err @user: { id, username, nickname, avatar, email, sid_hash }
function Session:check_session(sid)
  if type(sid) ~= 'string' or sid == '' then
    return nil
  end
  local sid_hash = Crypto.sha256_hex(sid)
  local rows, err = self.auth:find_session_user(sid_hash)
  if not rows then
    return nil, err
  end
  local row = rows[1]
  if not row then
    return nil
  end

  -- 滑动续期
  local ttl = self.config.session_ttl
  local rret, rerr = self.auth:renew_session(sid_hash, ttl)
  if not rret then
    Logger.error('session.renew', rerr)
  end

  return {
    id = row.id,
    username = row.username,
    nickname = row.nickname,
    avatar = row.avatar,
    email = row.email,
    sid_hash = sid_hash,
  }
end

---comment 鉴权并加载用户角色/权限码
---@param sid string? @Cookie 中的原始 session id
---@return table? user_ctx, string? err
--- user_ctx: { id, username, nickname, avatar, email, sid_hash, roles, permissions, permission_set, is_super }
function Session:authenticate(sid)
  local user, err = self:check_session(sid)
  if not user then
    return nil, err
  end

  local rrows, rerr = self.rbac:roles_by_user(user.id)
  if not rrows then
    return nil, rerr
  end

  local roles = setmetatable({ }, ccjson.Array)
  local is_super = false
  for i = 1, #rrows do
    local r = rrows[i]
    roles[i] = { id = r.id, code = r.code, name = r.name }
    if tonumber(r.is_super) == 1 or r.is_super == true then
      is_super = true
    end
  end

  local crows, cerr
  if is_super then
    -- 超管拥有全部启用权限 (含目录/菜单/按钮)
    crows, cerr = self.rbac:all_permissions()
  else
    crows, cerr = self.rbac:permissions_by_user(user.id)
  end
  if not crows then
    return nil, cerr
  end

  local permissions = setmetatable({ }, ccjson.Array)
  local permission_set = { }
  for i = 1, #crows do
    local code = crows[i].code
    if type(code) == 'string' and code ~= '' then
      permissions[#permissions + 1] = code
      permission_set[code] = true
    end
  end

  user.roles = roles
  user.permissions = permissions
  user.permission_set = permission_set
  user.is_super = is_super
  return user
end

return class.module('Lua.Admin.Auth.Session', Session)
