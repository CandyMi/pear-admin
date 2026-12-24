-- lualib/admin/auth/captcha.lua — 登录图形验证码生成与校验 (Lua.Admin.Auth.Captcha)
--
-- 默认 legacy 点阵风格 (legacy = true); 传 legacy = false 可开启 png.lua 的抗 OCR 强化特性。
-- 生成结果只向调用方返回验证码文本 (供服务端计算 challenge 摘要) 与图像 DataURL, 不回显给前端;
-- 验证码摘要复用 challenge 的 lula_state_hash 字段: sha256(state .. ':' .. 规范化验证码), 无需改表结构。
-- 依赖: admin.zlib.png (惰性加载, 需运行时 libz) 与 admin.core.crypto。
-- 用法: local Captcha = require "admin.auth.captcha"; local cap = Captcha({ enabled = true })

local Constants = require "admin.core.constants"
local Crypto = require "admin.core.crypto"
local class = require "class"

local type, tostring = type, tostring
local str_match, str_upper = string.match, string.upper

---@class Lua.Admin.Auth.CaptchaOptions
---@field enabled? boolean @是否启用 (默认 true)
---@field length? integer @验证码长度 (默认 4)
---@field width? integer @图片宽度 (默认 120)
---@field height? integer @图片高度 (默认 40)
---@field legacy? boolean @是否使用 png.lua 旧版风格 (默认 true; false 开启抗 OCR 强化)

---@class Lua.Admin.Auth.CaptchaGenerateResult
---@field code string @验证码文本 (仅服务端内部使用, 不返回前端)
---@field image string @PNG DataURL (data:image/png;base64,...)

---@class Lua.Admin.Auth.Captcha
local Captcha = class.class('Lua.Admin.Auth.Captcha')

---comment 规范化验证码输入: 去除首尾空白并转大写 (内置字符集均为大写字母与数字)
---@param text any
---@return string
local function normalize(text)
  if type(text) ~= 'string' then
    return ''
  end
  local s = str_match(text, '^%s*(.-)%s*$') or ''
  return str_upper(s)
end

---comment 构造 (ctor 模板)
---@param opt? Lua.Admin.Auth.CaptchaOptions
function Captcha:ctor(opt)
  self:init(opt)
end

---comment 初始化配置
---@param opt? Lua.Admin.Auth.CaptchaOptions
function Captcha:init(opt)
  opt = opt or { }
  self.enabled = opt.enabled == nil and Constants.CAPTCHA_DEFAULT_ENABLED or opt.enabled ~= false
  self.length = opt.length or Constants.CAPTCHA_DEFAULT_LENGTH
  self.width = opt.width or Constants.CAPTCHA_DEFAULT_WIDTH
  self.height = opt.height or Constants.CAPTCHA_DEFAULT_HEIGHT
  self.legacy = opt.legacy == nil and Constants.CAPTCHA_DEFAULT_LEGACY or opt.legacy ~= false
  self._png = nil
end

---comment 计算 state 与验证码绑定的挑战摘要: sha256(state .. ':' .. 规范化验证码)
--- 复用 challenge 现有 lula_state_hash 字段, 不新增列/迁移; 验证码明文不落库.
---@param state string @浏览器绑定 state (Cookie 值)
---@param answer any @验证码文本 (生成时的 code 或用户输入)
---@return string
function Captcha:state_hash(state, answer)
  if type(state) ~= 'string' or state == '' then
    return ''
  end
  local normalized = normalize(answer)
  if normalized == '' then
    return ''
  end
  return Crypto.sha256_hex(state .. ':' .. normalized)
end

---comment 校验 state + 用户输入验证码是否与 challenge 存储的 state_hash 匹配
---@param state string @Cookie 中的 state
---@param answer any @用户输入验证码
---@param stored_hash any @challenge 表中的 lula_state_hash
---@return boolean
function Captcha:verify_state(state, answer, stored_hash)
  if type(stored_hash) ~= 'string' or stored_hash == '' then
    return false
  end
  local expected = self:state_hash(state, answer)
  return expected ~= '' and expected == stored_hash
end

---comment 惰性加载 PNG 模块 (缺 libz 等依赖时返回 nil, err)
---@return table? png, string? err
function Captcha:_load_png()
  if self._png then
    return self._png
  end
  local ok, png = pcall(require, 'admin.zlib.png')
  if not ok then
    return nil, tostring(png)
  end
  if type(png) ~= 'table' or type(png.render) ~= 'function' or type(png.random_text) ~= 'function' then
    return nil, 'invalid png module'
  end
  self._png = png
  return png
end

---comment 生成一个验证码: 返回验证码文本 (供服务端计算摘要) 与 PNG DataURL
---@return Lua.Admin.Auth.CaptchaGenerateResult? result, string? err
function Captcha:generate()
  local png, perr = self:_load_png()
  if not png then
    return nil, perr
  end
  local code = png.random_text(self.length)
  if type(code) ~= 'string' or code == '' then
    return nil, 'generate captcha text failed'
  end
  local ok, png_data = pcall(png.render, code, {
    width = self.width,
    height = self.height,
    legacy = self.legacy,
  })
  if not ok then
    return nil, tostring(png_data)
  end
  if type(png_data) ~= 'string' or png_data == '' then
    return nil, 'render captcha image failed'
  end
  local encoded = Crypto.b64encode(png_data)
  if type(encoded) ~= 'string' or encoded == '' then
    return nil, 'encode captcha image failed'
  end
  return {
    code = code,
    image = 'data:image/png;base64,' .. encoded,
  }
end

return class.module('Lua.Admin.Auth.Captcha', Captcha)
