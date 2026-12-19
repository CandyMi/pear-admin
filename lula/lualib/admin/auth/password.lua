-- lualib/admin/auth/password.lua — 管理员密码哈希 (Lua.Admin.Auth.Password, scrypt)
--
-- 存储格式: scrypt$N=32768,r=8,p=1$<salt_hex>$<hash_hex>
--   salt = crypto.randomkey_ex(16, true)     -- 32 位 hex 字符串
--   hash = crypto.scrypt(password, salt, 32, 32768, 8, 1)  -- 返回 hex 字符串
-- 注意: salt 以 hex 字符串本身参与 scrypt (与 sql/admin.sql / init.html 约定一致), 不额外 unhex。
-- verify 解析参数后重算并做普通字符串比较; 非法格式返回 false;
-- dummy_verify 供用户不存在时执行以防时序枚举。
-- 用法: local Password = require "admin.auth.password"; local pwd = Password(); pwd:hash(pw)

local crypto = require "crypto"

local class = require "class"

local type, tonumber = type, tonumber
local str_format = string.format
local lower = string.lower

local N, R, P = 32768, 8, 1
local KEY_LEN = 32
local SALT_BYTES = 16

---@class Lua.Admin.Auth.PasswordSpec
---@field n integer
---@field r integer
---@field p integer
---@field salt string @salt hex
---@field hash string @hash hex
---@field keylen integer @期望派生长度(字节)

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
  local derived = crypto.scrypt(password, salt, KEY_LEN, N, R, P)
  if type(derived) ~= 'string' or derived == '' then
    return nil, 'scrypt failed'
  end
  return str_format('scrypt$N=%d,r=%d,p=%d$%s$%s', N, R, P, salt, derived)
end

---comment 判断正整数是否为 2 的幂
---@param n integer
---@return boolean
local function is_pow2(n)
  if n < 2 then
    return false
  end
  while n > 1 do
    if n % 2 ~= 0 then
      return false
    end
    n = n / 2
  end
  return true
end

---comment 解析存储格式, 非法返回 nil
---@param stored any
---@return Lua.Admin.Auth.PasswordSpec?
local function parse(stored)
  if type(stored) ~= 'string' then
    return nil
  end
  local sn, sr, sp, salt, hash =
    stored:match('^scrypt%$N=(%d+),r=(%d+),p=(%d+)%$([0-9a-fA-F]+)%$([0-9a-fA-F]+)$')
  if not sn then
    return nil
  end
  local n, r, p = tonumber(sn), tonumber(sr), tonumber(sp)
  if not n or not r or not p then
    return nil
  end
  -- 参数范围护栏: 防止被篡改的 hash 触发超大内存/CPU 派生
  if n < 2 or n > 1048576 or not is_pow2(n) then
    return nil
  end
  if r < 1 or r > 64 or p < 1 or p > 16 then
    return nil
  end
  if #salt < 2 or #salt > 256 or #salt % 2 ~= 0 then
    return nil
  end
  if #hash < 2 or #hash % 2 ~= 0 or #hash > 1024 then
    return nil
  end
  return {
    n = n, r = r, p = p,
    salt = salt,
    hash = hash,
    keylen = #hash / 2,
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
  local derived = crypto.scrypt(password, spec.salt, spec.keylen, spec.n, spec.r, spec.p)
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
      -- 极端回退: 仍需一次合法格式的 scrypt 计算
      h = 'scrypt$N=32768,r=8,p=1$' .. string.rep('00', 16) .. '$' .. string.rep('00', 32)
    end
    self.dummy_hash = h
  end
  self:verify(password, self.dummy_hash)
  return false
end

return class.module('Lua.Admin.Auth.Password', Password)
