-- lualib/admin/service/user.lua — 后台用户管理用例 (Lua.Admin.Services.User)
--
-- 依赖注入: UserService({ db = <Db>, user = <Repo.User>, rbac = <Repo.RBAC>,
--                         auth = <Repo.Auth>, password = <Auth.Password>, log = <Repo.Log>,
--                         setting = <Repo.Setting> (可选, 用于读取默认分页 page_size) })
-- 覆盖: 用户分页查询 / 新增 / 编辑 / 删除 / 启禁用 / 重置密码 / 分配角色。
-- 安全要点:
--   - 不能删除/禁用当前登录账号
--   - 不能删除/禁用最后一个启用中的超级管理员
--   - 非超管不能分配超级管理员角色
--   - 禁用 / 重置密码后吊销目标用户会话 (重置自己密码保留当前会话)
-- 用法: local UserService = require "admin.service.user"; local svc = UserService({ ... })

local Audit = require "admin.core.audit"
local Logger = require "admin.core.logger"
local Paging = require "admin.core.paging"
local Result = require "admin.core.result"
local Validate = require "admin.core.validate"
local ccjson = require "ccjson"
local class = require "class"

local type, tonumber, tostring = type, tonumber, tostring

---@class Lua.Admin.Services.UserDeps
---@field db Lua.Admin.Db
---@field user Lua.Admin.Repo.User
---@field rbac Lua.Admin.Repo.RBAC
---@field auth Lua.Admin.Repo.Auth
---@field password Lua.Admin.Auth.Password
---@field log? Lua.Admin.Repo.Log
---@field setting? Lua.Admin.Repo.Setting

---@class Lua.Admin.Services.User
local UserService = class.class('Lua.Admin.Services.User')

---comment 构造
---@param deps Lua.Admin.Services.UserDeps
function UserService:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Services.UserDeps
function UserService:init(deps)
  assert(type(deps) == 'table' and deps.db and deps.user and deps.rbac and deps.auth and deps.password,
    'UserService(...) requires { db = ..., user = ..., rbac = ..., auth = ..., password = ... }')
  self.db = deps.db
  self.user = deps.user
  self.rbac = deps.rbac
  self.auth = deps.auth
  self.password = deps.password
  self.log = deps.log
  self.setting = deps.setting
end

---comment 校验角色 id 列表存在, 返回角色映射 (id -> role row)
---@param role_ids integer[]
---@return table? map, string? errmsg
function UserService:_role_map(role_ids)
  if #role_ids == 0 then
    return { }
  end
  local rows, err = self.rbac:list_roles()
  if not rows then
    Logger.error('user.role_map', err)
    return nil, nil
  end
  local map = { }
  for i = 1, #rows do
    map[tonumber(rows[i].id)] = rows[i]
  end
  for i = 1, #role_ids do
    if not map[role_ids[i]] then
      return { }, '包含不存在的角色'
    end
  end
  return map
end

---comment 用户分页列表
---@param user_ctx table
---@param query table
---@return table @Result
function UserService:list(user_ctx, query)
  query = type(query) == 'table' and query or { }
  local page, limit, offset = Paging.parse(query, self.setting)

  local keyword = query.keyword == nil and '' or Validate.str(query.keyword, 64)
  if keyword == nil then
    return Result.fail(400, '关键词不超过 64 位')
  end
  local status = nil
  if query.status ~= nil and query.status ~= '' then
    status = Validate.flag(query.status)
    if status == nil then
      return Result.fail(400, '状态参数不合法')
    end
  end
  local role_id = nil
  if query.role_id ~= nil and query.role_id ~= '' then
    role_id = Validate.id(query.role_id)
    if not role_id then
      return Result.fail(400, '角色参数不合法')
    end
  end

  local rows, total, err = self.user:list({
    keyword = keyword,
    status = status,
    role_id = role_id,
    limit = limit,
    offset = offset,
  })
  if not rows then
    Logger.error('user.list', err)
    return Result.fail(500, '服务器内部错误')
  end

  local user_ids = { }
  for i = 1, #rows do
    user_ids[i] = rows[i].id
  end
  local role_rows, rerr = self.user:roles_by_users(user_ids)
  if not role_rows then
    Logger.error('user.list.roles', rerr)
    return Result.fail(500, '服务器内部错误')
  end
  local role_map = { }
  for i = 1, #role_rows do
    local r = role_rows[i]
    local uid = tonumber(r.user_id)
    local arr = role_map[uid]
    if uid and not arr then
      arr = { }
      role_map[uid] = arr
    end
    arr[#arr + 1] = {
      id = r.id,
      code = r.code,
      name = r.name,
      is_super = tonumber(r.is_super) == 1,
    }
  end

  local list = setmetatable({ }, ccjson.Array)
  for i = 1, #rows do
    local u = rows[i]
    local roles = setmetatable({ }, ccjson.Array)
    local arr = role_map[tonumber(u.id)] or { }
    for j = 1, #arr do
      roles[j] = arr[j]
    end
    list[i] = {
      id = u.id,
      username = u.username,
      nickname = u.nickname or '',
      avatar = u.avatar or '',
      email = u.email or '',
      status = tonumber(u.status) or 0,
      last_login_at = u.last_login_at,
      last_login_ip = u.last_login_ip or '',
      created_at = u.created_at,
      roles = roles,
    }
  end

  return Result.ok({ list = list, total = total, page = page, limit = limit })
end

---comment 新增用户
---@param user_ctx table
---@param input table @{ username, password, nickname?, email?, avatar?, status?, role_ids? }
---@param meta table? @{ ip, user_agent }
---@return table @Result
function UserService:create(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local username = Validate.str(input.username, 64)
  if not username or username == '' then
    return Result.fail(400, '用户名不能为空且不超过 64 位')
  end
  if username:find('%s') then
    return Result.fail(400, '用户名不能包含空白字符')
  end
  local password = type(input.password) == 'string' and input.password or ''
  if #password < 6 or #password > 256 then
    return Result.fail(400, '密码长度需为 6-256 位')
  end
  local nickname = input.nickname == nil and username or Validate.str(input.nickname, 64)
  if not nickname then
    return Result.fail(400, '昵称不超过 64 位')
  end
  if nickname == '' then
    nickname = username
  end
  local email = input.email == nil and '' or Validate.str(input.email, 128)
  if not email or not Validate.email(email) then
    return Result.fail(400, '邮箱格式不正确')
  end
  local avatar = input.avatar == nil and '' or Validate.str(input.avatar, 255)
  if not avatar then
    return Result.fail(400, '头像地址不超过 255 位')
  end
  local status = Validate.flag(input.status, 1)
  if status == nil then
    return Result.fail(400, '状态参数不合法')
  end

  local role_ids
  if input.role_ids ~= nil then
    role_ids = Validate.id_list(input.role_ids, 50)
    if not role_ids then
      return Result.fail(400, '角色参数不合法')
    end
  else
    role_ids = { }
  end
  local role_map, role_err = self:_role_map(role_ids)
  if not role_map then
    return Result.fail(500, '服务器内部错误')
  end
  if role_err then
    return Result.fail(400, role_err)
  end
  if user_ctx.is_super ~= true then
    for i = 1, #role_ids do
      local r = role_map[role_ids[i]]
      if r and tonumber(r.is_super) == 1 then
        return Result.fail(403, '仅超级管理员可分配超级管理员角色')
      end
    end
  end

  local stored, herr = self.password:hash(password)
  if not stored then
    Logger.error('user.create.hash', herr)
    return Result.fail(500, '服务器内部错误')
  end

  local db = self.db
  local new_id = nil
  local duplicate = false
  local ok, err = db:transaction(function (tx)
    local ret, uerr = self.user:create(tx, username, stored, nickname, email, avatar, status)
    if not ret then
      if db:is_duplicate_error(uerr) then
        duplicate = true
        return
      end
      error(uerr or 'insert user failed')
    end
    new_id = ret.last_insertid
    if not new_id then
      error('insert user: missing last_insertid')
    end
    if #role_ids > 0 then
      local rret, rerr = self.user:replace_roles(tx, new_id, role_ids)
      if not rret then
        error(rerr or 'replace roles failed')
      end
    end
    tx:commit()
  end)
  if ok == nil then
    Logger.error('user.create.tx', err)
    return Result.fail(500, '服务器内部错误')
  end
  if duplicate then
    return Result.fail(409, '用户名已存在')
  end
  if ok ~= true then
    Logger.error('user.create.not_committed', err)
    return Result.fail(500, '服务器内部错误')
  end

  Audit.write(self.log, user_ctx, 'user:create', 'user:' .. tostring(new_id),
    'username=' .. username .. ';roles=' .. Validate.join_ids(role_ids), meta, 1)
  return Result.ok({ id = new_id })
end

---comment 编辑用户基本资料
---@param user_ctx table
---@param input table @{ id, nickname?, email?, avatar? }
---@param meta table?
---@return table @Result
function UserService:update(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  local rows, err = self.user:find_by_id(id)
  if not rows then
    Logger.error('user.update.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local cur = rows[1]
  if not cur then
    return Result.fail(404, '用户不存在')
  end

  local nickname = input.nickname == nil and (cur.nickname or '') or Validate.str(input.nickname, 64)
  if not nickname or nickname == '' then
    return Result.fail(400, '昵称不能为空且不超过 64 位')
  end
  local email = input.email == nil and (cur.email or '') or Validate.str(input.email, 128)
  if not email or not Validate.email(email) then
    return Result.fail(400, '邮箱格式不正确')
  end
  local avatar = input.avatar == nil and (cur.avatar or '') or Validate.str(input.avatar, 255)
  if not avatar then
    return Result.fail(400, '头像地址不超过 255 位')
  end

  local ret, uerr = self.user:update_profile(id, nickname, email, avatar)
  if not ret then
    Logger.error('user.update', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'user:update', 'user:' .. tostring(id),
    'username=' .. tostring(cur.username or ''), meta, 1)
  return Result.ok(true)
end

---comment 启用/禁用用户
---@param user_ctx table
---@param input table @{ id, status }
---@param meta table?
---@return table @Result
function UserService:set_status(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  local status = Validate.flag(input.status)
  if not id or status == nil then
    return Result.fail(400, '参数不合法')
  end
  if tonumber(user_ctx.id) == id and status == 0 then
    return Result.fail(400, '不能禁用当前登录账号')
  end
  local rows, err = self.user:find_by_id(id)
  if not rows then
    Logger.error('user.status.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local target = rows[1]
  if not target then
    return Result.fail(404, '用户不存在')
  end

  if status == 0 and tonumber(target.status) == 1 then
    local roles, rerr = self.user:roles_by_user(id)
    if not roles then
      Logger.error('user.status.roles', rerr)
      return Result.fail(500, '服务器内部错误')
    end
    local is_super_target = false
    for i = 1, #roles do
      if tonumber(roles[i].is_super) == 1 then
        is_super_target = true
      end
    end
    if is_super_target then
      local cnt, cerr = self.user:count_super_enabled()
      if not cnt then
        Logger.error('user.status.count_super', cerr)
        return Result.fail(500, '服务器内部错误')
      end
      if cnt <= 1 then
        return Result.fail(400, '不能禁用最后一个启用中的超级管理员')
      end
    end
  end

  local ret, uerr = self.user:update_status(id, status)
  if not ret then
    Logger.error('user.status', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  if status == 0 then
    local _, rerr = self.auth:revoke_user_sessions(id)
    if rerr then
      Logger.error('user.status.revoke', rerr)
    end
  end
  Audit.write(self.log, user_ctx, 'user:status', 'user:' .. tostring(id),
    'username=' .. tostring(target.username or '') .. ';status=' .. tostring(status), meta, 1)
  return Result.ok({ id = id, status = status })
end

---comment 删除用户
---@param user_ctx table
---@param input table @{ id }
---@param meta table?
---@return table @Result
function UserService:remove(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  if tonumber(user_ctx.id) == id then
    return Result.fail(400, '不能删除当前登录账号')
  end
  local rows, err = self.user:find_by_id(id)
  if not rows then
    Logger.error('user.delete.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local target = rows[1]
  if not target then
    return Result.fail(404, '用户不存在')
  end

  local roles, rerr = self.user:roles_by_user(id)
  if not roles then
    Logger.error('user.delete.roles', rerr)
    return Result.fail(500, '服务器内部错误')
  end
  local is_super_target = false
  for i = 1, #roles do
    if tonumber(roles[i].is_super) == 1 then
      is_super_target = true
    end
  end
  if is_super_target then
    local cnt, cerr = self.user:count_super_enabled()
    if not cnt then
      Logger.error('user.delete.count_super', cerr)
      return Result.fail(500, '服务器内部错误')
    end
    if cnt <= 1 then
      return Result.fail(400, '不能删除最后一个启用中的超级管理员')
    end
  end

  local ret, derr = self.user:delete(id)
  if not ret then
    Logger.error('user.delete', derr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'user:delete', 'user:' .. tostring(id),
    'username=' .. tostring(target.username or ''), meta, 1)
  return Result.ok(true)
end

---comment 重置用户密码
---@param user_ctx table
---@param input table @{ id, password }
---@param meta table?
---@return table @Result
function UserService:reset_password(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  local password = type(input.password) == 'string' and input.password or ''
  if #password < 6 or #password > 256 then
    return Result.fail(400, '密码长度需为 6-256 位')
  end
  local rows, err = self.user:find_by_id(id)
  if not rows then
    Logger.error('user.password.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local target = rows[1]
  if not target then
    return Result.fail(404, '用户不存在')
  end

  local stored, herr = self.password:hash(password)
  if not stored then
    Logger.error('user.password.hash', herr)
    return Result.fail(500, '服务器内部错误')
  end
  local ret, uerr = self.user:update_password(id, stored)
  if not ret then
    Logger.error('user.password', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  local keep = tonumber(user_ctx.id) == id and user_ctx.sid_hash or nil
  local _, rerr = self.auth:revoke_user_sessions(id, keep)
  if rerr then
    Logger.error('user.password.revoke', rerr)
  end
  Audit.write(self.log, user_ctx, 'user:password', 'user:' .. tostring(id),
    'username=' .. tostring(target.username or ''), meta, 1)
  return Result.ok(true)
end

---comment 分配用户角色 (禁止修改当前登录账号自身角色, 防止自锁)
---@param user_ctx table
---@param input table @{ id, role_ids }
---@param meta table?
---@return table @Result
function UserService:assign_roles(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local id = Validate.id(input.id)
  if not id then
    return Result.fail(400, '参数不合法')
  end
  if tonumber(user_ctx.id) == id then
    return Result.fail(400, '不能修改当前登录账号的角色')
  end
  local role_ids = Validate.id_list(input.role_ids == nil and { } or input.role_ids, 50)
  if not role_ids then
    return Result.fail(400, '角色参数不合法')
  end
  local rows, err = self.user:find_by_id(id)
  if not rows then
    Logger.error('user.roles.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local target = rows[1]
  if not target then
    return Result.fail(404, '用户不存在')
  end

  local role_map, role_err = self:_role_map(role_ids)
  if not role_map then
    return Result.fail(500, '服务器内部错误')
  end
  if role_err then
    return Result.fail(400, role_err)
  end
  if user_ctx.is_super ~= true then
    for i = 1, #role_ids do
      local r = role_map[role_ids[i]]
      if r and tonumber(r.is_super) == 1 then
        return Result.fail(403, '仅超级管理员可分配超级管理员角色')
      end
    end
  end

  local db = self.db
  local ok, terr = db:transaction(function (tx)
    local rret, rerr = self.user:replace_roles(tx, id, role_ids)
    if not rret then
      error(rerr or 'replace roles failed')
    end
    tx:commit()
  end)
  if ok == nil or ok ~= true then
    Logger.error('user.roles.tx', terr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'user:roles', 'user:' .. tostring(id),
    'username=' .. tostring(target.username or '') .. ';roles=' .. Validate.join_ids(role_ids), meta, 1)
  return Result.ok(true)
end

return class.module('Lua.Admin.Services.User', UserService)
