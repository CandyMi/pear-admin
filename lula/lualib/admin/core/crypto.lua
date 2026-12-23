-- lualib/admin/core/crypto.lua — lula_admin 安全原语封装
--
-- 仅提供摘要/随机串等基础能力; 密码校验直接使用普通字符串比较 (无需常量时间比较)。
-- 用法: local Crypto = require "admin.core.crypto"; Crypto.sha256_hex(s)

local crypto = require "crypto"

local Crypto = { }

---comment sha256 摘要 (hex 小写)
---@param s string
---@return string
function Crypto.sha256_hex(s)
  return crypto.digest('sha256', s, true)
end

---comment 生成 n 字节随机数的 hex 串 (长度 2n, CSPRNG)
---@param n integer
---@return string
function Crypto.random_hex(n)
  return crypto.randomkey_ex(n, true)
end

---comment base64 编码 (用于内嵌图片 DataURL 等场景)
---@param s string
---@return string
function Crypto.b64encode(s)
  return crypto.b64encode(s)
end

return Crypto
