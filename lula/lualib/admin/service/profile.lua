-- lualib/admin/service/profile.lua — 个人资料与修改密码用例 (Lua.Admin.Services.Profile)
--
-- 依赖注入: ProfileService({ user = <Repo.User>, auth = <Repo.Auth>,
--                           password = <Auth.Password>, log = <Repo.Log> })
-- 覆盖: 修改自己的昵称/邮箱/头像, 修改自己的密码 (保留当前会话, 吊销其他会话)。
-- 用法: local ProfileService = require "admin.service.profile"; local svc = ProfileService({ ... })

local Audit = require "admin.core.audit"
local Logger = require "admin.core.logger"
local Result = require "admin.core.result"
local Validate = require "admin.core.validate"
local class = require "class"

local type, tonumber, tostring = type, tonumber, tostring

---@class Lua.Admin.Services.ProfileDeps
---@field user Lua.Admin.Repo.User
---@field auth Lua.Admin.Repo.Auth
---@field password Lua.Admin.Auth.Password
---@field log? Lua.Admin.Repo.Log

---@class Lua.Admin.Services.Profile
local ProfileService = class.class('Lua.Admin.Services.Profile')

---comment 构造
---@param deps Lua.Admin.Services.ProfileDeps
function ProfileService:ctor(deps)
  self:init(deps)
end

---comment 初始化依赖
---@param deps Lua.Admin.Services.ProfileDeps
function ProfileService:init(deps)
  assert(type(deps) == 'table' and deps.user and deps.auth and deps.password,
    'ProfileService(...) requires { user = ..., auth = ..., password = ... }')
  self.user = deps.user
  self.auth = deps.auth
  self.password = deps.password
  self.log = deps.log
end

---comment 修改个人资料
---@param user_ctx table
---@param input table @{ nickname, email?, avatar? }
---@param meta table?
---@return table @Result
function ProfileService:update(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local rows, err = self.user:find_by_id(user_ctx.id)
  if not rows then
    Logger.error('profile.update.query', err)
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

  local ret, uerr = self.user:update_profile(user_ctx.id, nickname, email, avatar)
  if not ret then
    Logger.error('profile.update', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  Audit.write(self.log, user_ctx, 'profile:update', 'user:' .. tostring(user_ctx.id), '', meta, 1)
  return Result.ok({
    id = user_ctx.id,
    username = user_ctx.username,
    nickname = nickname,
    email = email,
    avatar = avatar,
  })
end

---comment 修改个人密码
---@param user_ctx table
---@param input table @{ oldPassword, newPassword }
---@param meta table?
---@return table @Result
function ProfileService:change_password(user_ctx, input, meta)
  input = type(input) == 'table' and input or { }
  local old_password = type(input.oldPassword) == 'string' and input.oldPassword or ''
  local new_password = type(input.newPassword) == 'string' and input.newPassword or ''
  if old_password == '' then
    return Result.fail(400, '请输入原密码')
  end
  if #new_password < 6 or #new_password > 256 then
    return Result.fail(400, '新密码长度需为 6-256 位')
  end
  if old_password == new_password then
    return Result.fail(400, '新密码不能与原密码相同')
  end

  local rows, err = self.user:find_auth_by_id(user_ctx.id)
  if not rows then
    Logger.error('profile.password.query', err)
    return Result.fail(500, '服务器内部错误')
  end
  local row = rows[1]
  if not row then
    return Result.fail(404, '用户不存在')
  end
  if not self.password:verify(old_password, row.password_hash) then
    return Result.fail(400, '原密码不正确')
  end

  local stored, herr = self.password:hash(new_password)
  if not stored then
    Logger.error('profile.password.hash', herr)
    return Result.fail(500, '服务器内部错误')
  end
  local ret, uerr = self.user:update_password(user_ctx.id, stored)
  if not ret then
    Logger.error('profile.password.update', uerr)
    return Result.fail(500, '服务器内部错误')
  end
  -- 吊销该用户其他会话, 保留当前会话
  local _, rerr = self.auth:revoke_user_sessions(user_ctx.id, user_ctx.sid_hash)
  if rerr then
    Logger.error('profile.password.revoke', rerr)
  end
  Audit.write(self.log, user_ctx, 'profile:password', 'user:' .. tostring(user_ctx.id), '', meta, 1)
  return Result.ok(true)
end

return class.module('Lua.Admin.Services.Profile', ProfileService)
