-- lualib/admin/auth/password.lua — 管理员密码哈希 (Lua.Admin.Auth.Password, PBKDF2-HMAC-SHA256)
--
-- 存储格式: pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>
--   salt = crypto.randomkey_ex(16, true)     -- 32 位 hex 字符串
--   hash = crypto.pbkdf2('sha256', password, salt, 120000, true)  -- 返回 64 位 hex 字符串
-- 注意: salt 以 hex 字符串本身参与 PBKDF2 (与 sql/admin.sql 约定一致), 不额外 unhex。
-- verify 解析参数后重算并做普通字符串比较; 非法格式返回 false;
-- dummy_verify 供用户不存在时执行以防时序枚举。
-- 用法: local Password = require "admin.auth.password"; local pwd = Password(); pwd:hash(pw)

local crypto = require "crypto"

local class = require "class"

local type, tonumber = type, tonumber
local str_format = string.format
local lower = string.lower

local MD = 'sha256'
local ITER = 120000
local SALT_BYTES = 16
local SALT_HEX_MAX = 256
local HASH_HEX_LEN = 64
local ITER_MIN, ITER_MAX = 10000, 1000000

---@class Lua.Admin.Auth.PasswordSpec
---@field iter integer @PBKDF2 迭代次数
---@field salt string @salt hex
---@field hash string @hash hex

---@class Lua.Admin.Auth.Password
---@field private dummy_hash string? @固定 dummy 哈希缓存 (首次 dummy_verify 生成)
local Password = class.class('Lua.Admin.Auth.Password')

---comment 构造 (ctor 模板)
function Password:ctor()
  self:init()
end

---comment 初始化实例字段
function Password:init()
  self.dummy_hash = nil
end

---comment 生成密码哈希
---@param password string
---@return string? stored, string? err
function Password:hash(password)
  if type(password) ~= 'string' then
    return nil, 'password must be a string'
  end
  local salt = crypto.randomkey_ex(SALT_BYTES, true)
  local derived = crypto.pbkdf2(MD, password, salt, ITER, true)
  if type(derived) ~= 'string' or derived == '' then
    return nil, 'pbkdf2 failed'
  end
  return str_format('pbkdf2$%s$iter=%d$%s$%s', MD, ITER, salt, derived)
end

---comment 解析存储格式, 非法返回 nil
---@param stored any
---@return Lua.Admin.Auth.PasswordSpec?
local function parse(stored)
  if type(stored) ~= 'string' then
    return nil
  end
  local md, iter_s, salt, hash =
    stored:match('^pbkdf2%$([%w%-]+)%$iter=(%d+)%$([0-9a-fA-F]+)%$([0-9a-fA-F]+)$')
  if not md or md ~= MD or #iter_s > 9 then
    return nil
  end
  local iter = tonumber(iter_s)
  -- 迭代次数范围护栏: 防止被篡改的 hash 触发超大 CPU 派生
  if not iter or iter < ITER_MIN or iter > ITER_MAX then
    return nil
  end
  if #salt < 2 or #salt > SALT_HEX_MAX or #salt % 2 ~= 0 then
    return nil
  end
  if #hash ~= HASH_HEX_LEN then
    return nil
  end
  return {
    iter = iter,
    salt = salt,
    hash = hash,
  }
end

---comment 校验密码与存储哈希
---@param password any
---@param stored any @存储格式的哈希
---@return boolean
function Password:verify(password, stored)
  if type(password) ~= 'string' then
    return false
  end
  local spec = parse(stored)
  if not spec then
    return false
  end
  local derived = crypto.pbkdf2(MD, password, spec.salt, spec.iter, true)
  if type(derived) ~= 'string' then
    return false
  end
  return lower(spec.hash) == lower(derived)
end

---comment 用户不存在时执行的等价耗时校验, 恒定返回 false
---@param password any
---@return boolean
function Password:dummy_verify(password)
  if not self.dummy_hash then
    local h = self:hash('lula_admin_dummy_password_for_timing')
    if not h then
      -- 极端回退: 仍需一次合法格式的 PBKDF2 计算
      h = str_format('pbkdf2$%s$iter=%d$%s$%s', MD, ITER,
        string.rep('00', SALT_BYTES), string.rep('00', HASH_HEX_LEN / 2))
    end
    self.dummy_hash = h
  end
  self:verify(password, self.dummy_hash)
  return false
end

return class.module('Lua.Admin.Auth.Password', Password)
