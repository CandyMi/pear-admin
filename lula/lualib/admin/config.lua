-- lualib/admin/config.lua — lula_admin 配置 (Lua.Admin.Config)
--
-- 优先级: 环境变量 > 配置文件 > 默认值
-- 配置文件路径: opts.file > 环境变量 LULA_ADMIN_CONFIG > 'config/admin.json'
--   - 文件不存在不报错 (使用默认值 + env)
--   - 文件存在但 JSON 非法 / 字段类型非法 → 返回 nil, err
-- JSON 解析走 ccjson; 环境变量读取走 ccsys.getenvironments() (可注入 opts.env 便于测试)
-- 用法: local Config = require "admin.config"; local cfg, err = Config():load()

local Constants = require "admin.core.constants"
local ccjson = require "ccjson"
local ccsys = require "ccsys"
local Logger = require "admin.core.logger"

local class = require "class"

local type, tonumber, tostring = type, tonumber, tostring

---@class Lua.Admin.HttpConfig
---@field host string @监听地址
---@field port integer @监听端口
---@field timing boolean @是否开启 Server-Timing 接口分段计时 (默认 false)
---@field timing_origins string[] @Timing-Allow-Origin 白名单 (空数组表示仅同源可读)

---@class Lua.Admin.DbConfig
---@field host string @MySQL 地址
---@field port integer @MySQL 端口
---@field database string @数据库名
---@field username string @账号
---@field password string @密码
---@field max integer @连接池上限(默认 4)
---@field read_timeout integer? @可选: 查询读超时(毫秒), 默认 5000

---@class Lua.Admin.Config.LoadOptions
---@field file string? @显式指定配置文件路径
---@field env table<string,string>? @注入环境变量表(测试用; 缺省读取进程环境)

---comment 是否为整数 (Lua number 且无小数)
---@param v any
---@return boolean
local function is_int(v)
  return type(v) == 'number' and v % 1 == 0
end

---comment 是否为 JSON 数组表 (ccjson.Array 元表; 配置文件顶层/子对象不接受数组)
---@param v any
---@return boolean
local function is_array(v)
  return type(v) == 'table' and getmetatable(v) == ccjson.Array
end

---comment 是否为合法 Origin (scheme://host[:port], 不含路径/空白/末尾斜杠)
---@param v any
---@return boolean
local function is_origin(v)
  return type(v) == 'string' and v:match('^%a[%w+.-]*://[^/%s]+$') ~= nil
end

---comment 归一化 Origin 列表 (校验并去重)
---@param list string[] @Origin 数组
---@param field string @错误信息字段名
---@return string[]? origins, string? err
local function normalize_origins(list, field)
  local origins = { }
  local seen = { }
  for i = 1, #list do
    local o = list[i]
    if not is_origin(o) then
      return nil, field .. ' 含非法 Origin (应形如 http://127.0.0.1:8000)'
    end
    if not seen[o] then
      seen[o] = true
      origins[#origins + 1] = o
    end
  end
  return origins
end

---comment 读取环境变量
---@param env table<string,string>|fun(key:string):string?
---@param key string
---@return string?
local function env_get(env, key)
  if type(env) == 'function' then
    return env(key)
  end
  if type(env) == 'table' then
    return env[key]
  end
  return nil
end

---comment 校验整数字段范围
---@param v any
---@param min integer
---@param max integer
---@return boolean
local function in_range(v, min, max)
  return is_int(v) and v >= min and v <= max
end

---@class Lua.Admin.CorsConfig
---@field origins string[] @允许跨源携带凭据访问的 Origin 白名单 (scheme://host[:port])

---@class Lua.Admin.CaptchaConfig
---@field enabled boolean @登录是否要求图形验证码 (默认 true)
---@field length integer @验证码长度 (1..8, 默认 4)
---@field width integer @验证码图片宽度 (40..512, 默认 120)
---@field height integer @验证码图片高度 (20..256, 默认 40)
---@field legacy boolean @是否使用 png.lua 旧版风格 (默认 true; false 开启抗 OCR 强化)

---@class Lua.Admin.Config
---@field http Lua.Admin.HttpConfig @HTTP 服务配置
---@field web_root string @静态前端根目录(白名单同步目标)
---@field db Lua.Admin.DbConfig @数据库配置
---@field session_ttl integer @会话有效期(秒), 默认 7200
---@field init_token string @初始化令牌, 空串视为未配置
---@field cors Lua.Admin.CorsConfig @跨源 CORS 可信 Origin 白名单 (空数组表示不开启)
---@field captcha Lua.Admin.CaptchaConfig @登录图形验证码配置
local Config = class.class('Lua.Admin.Config')

---comment 构造 (ctor 模板: 公共状态初始化后调 init)
function Config:ctor()
  self:init()
end

---comment 初始化默认配置
function Config:init()
  self.http = { host = '127.0.0.1', port = 8080, timing = false, timing_origins = { } }
  self.web_root = './web'
  self.db = {
    host = '127.0.0.1',
    port = 3306,
    database = 'lula_admin',
    username = 'root',
    password = '',
    max = 4,
  }
  self.session_ttl = 7200
  self.init_token = ''
  self.cors = { origins = { } }
  self.captcha = {
    enabled = Constants.CAPTCHA_DEFAULT_ENABLED,
    length = Constants.CAPTCHA_DEFAULT_LENGTH,
    width = Constants.CAPTCHA_DEFAULT_WIDTH,
    height = Constants.CAPTCHA_DEFAULT_HEIGHT,
    legacy = Constants.CAPTCHA_DEFAULT_LEGACY,
  }
end

---comment 将配置文件内容合并进当前配置(严格类型校验, 未知字段忽略)
---@param tab table
---@return boolean ok, string? err
function Config:merge(tab)
  if type(tab) ~= 'table' or is_array(tab) then
    return false, '顶层必须是 JSON 对象'
  end
  if tab.http ~= nil then
    local http = tab.http
    if type(http) ~= 'table' or is_array(http) then
      return false, 'http 必须是对象'
    end
    if http.host ~= nil then
      if type(http.host) ~= 'string' or http.host == '' then
        return false, 'http.host 必须是非空字符串'
      end
      self.http.host = http.host
    end
    if http.port ~= nil then
      if not in_range(http.port, 1, 65535) then
        return false, 'http.port 必须是 1..65535 的整数'
      end
      self.http.port = http.port
    end
    if http.timing ~= nil then
      if type(http.timing) ~= 'boolean' then
        return false, 'http.timing 必须是布尔值'
      end
      self.http.timing = http.timing
    end
    if http.timing_origins ~= nil then
      if type(http.timing_origins) ~= 'table' or not is_array(http.timing_origins) then
        return false, 'http.timing_origins 必须是数组'
      end
      local t_origins, toerr = normalize_origins(http.timing_origins, 'http.timing_origins')
      if not t_origins then
        return false, toerr
      end
      self.http.timing_origins = t_origins
    end
  end
  if tab.web_root ~= nil then
    if type(tab.web_root) ~= 'string' or tab.web_root == '' then
      return false, 'web_root 必须是非空字符串'
    end
    self.web_root = tab.web_root
  end
  if tab.db ~= nil then
    local db = tab.db
    if type(db) ~= 'table' or is_array(db) then
      return false, 'db 必须是对象'
    end
    if db.host ~= nil then
      if type(db.host) ~= 'string' or db.host == '' then
        return false, 'db.host 必须是非空字符串'
      end
      self.db.host = db.host
    end
    if db.port ~= nil then
      if not in_range(db.port, 1, 65535) then
        return false, 'db.port 必须是 1..65535 的整数'
      end
      self.db.port = db.port
    end
    if db.database ~= nil then
      if type(db.database) ~= 'string' or db.database == '' then
        return false, 'db.database 必须是非空字符串'
      end
      self.db.database = db.database
    end
    if db.username ~= nil then
      if type(db.username) ~= 'string' or db.username == '' then
        return false, 'db.username 必须是非空字符串'
      end
      self.db.username = db.username
    end
    if db.password ~= nil then
      if type(db.password) ~= 'string' then
        return false, 'db.password 必须是字符串'
      end
      self.db.password = db.password
    end
    if db.max ~= nil then
      if not in_range(db.max, 1, 1024) then
        return false, 'db.max 必须是 1..1024 的整数'
      end
      self.db.max = db.max
    end
  end
  if tab.session_ttl ~= nil then
    if not in_range(tab.session_ttl, 60, 31536000) then
      return false, 'session_ttl 必须是 60..31536000 的整数(秒)'
    end
    self.session_ttl = tab.session_ttl
  end
  if tab.init_token ~= nil then
    if type(tab.init_token) ~= 'string' then
      return false, 'init_token 必须是字符串'
    end
    self.init_token = tab.init_token
  end
  if tab.cors ~= nil then
    local cors = tab.cors
    if type(cors) ~= 'table' or is_array(cors) then
      return false, 'cors 必须是对象'
    end
    if cors.origins ~= nil then
      if type(cors.origins) ~= 'table' or not is_array(cors.origins) then
        return false, 'cors.origins 必须是数组'
      end
      local origins, oerr = normalize_origins(cors.origins, 'cors.origins')
      if not origins then
        return false, oerr
      end
      self.cors.origins = origins
    end
  end
  if tab.captcha ~= nil then
    local captcha = tab.captcha
    if type(captcha) ~= 'table' or is_array(captcha) then
      return false, 'captcha 必须是对象'
    end
    if captcha.enabled ~= nil then
      if type(captcha.enabled) ~= 'boolean' then
        return false, 'captcha.enabled 必须是布尔值'
      end
      self.captcha.enabled = captcha.enabled
    end
    if captcha.length ~= nil then
      if not in_range(captcha.length, 1, 8) then
        return false, 'captcha.length 必须是 1..8 的整数'
      end
      self.captcha.length = captcha.length
    end
    if captcha.width ~= nil then
      if not in_range(captcha.width, 40, 512) then
        return false, 'captcha.width 必须是 40..512 的整数'
      end
      self.captcha.width = captcha.width
    end
    if captcha.height ~= nil then
      if not in_range(captcha.height, 20, 256) then
        return false, 'captcha.height 必须是 20..256 的整数'
      end
      self.captcha.height = captcha.height
    end
    if captcha.legacy ~= nil then
      if type(captcha.legacy) ~= 'boolean' then
        return false, 'captcha.legacy 必须是布尔值'
      end
      self.captcha.legacy = captcha.legacy
    end
  end
  return true
end

---comment 应用环境变量覆盖(优先级最高)
---@param env table<string,string>|fun(key:string):string?
---@return boolean ok, string? err
function Config:apply_env(env)
  local v

  v = env_get(env, 'LULA_ADMIN_HTTP_HOST')
  if v ~= nil then
    if v == '' then return false, 'LULA_ADMIN_HTTP_HOST 不能为空' end
    self.http.host = v
  end

  v = env_get(env, 'LULA_ADMIN_HTTP_PORT')
  if v ~= nil then
    local n = tonumber(v)
    if not in_range(n, 1, 65535) then
      return false, 'LULA_ADMIN_HTTP_PORT 必须是 1..65535 的整数'
    end
    ---@cast n number
    self.http.port = n
  end

  v = env_get(env, 'LULA_ADMIN_HTTP_TIMING')
  if v ~= nil then
    local lv = tostring(v):lower()
    if lv == '1' or lv == 'true' then
      self.http.timing = true
    elseif lv == '0' or lv == 'false' then
      self.http.timing = false
    else
      return false, 'LULA_ADMIN_HTTP_TIMING 必须是 true/false/1/0'
    end
  end

  v = env_get(env, 'LULA_ADMIN_TIMING_ORIGINS')
  if v ~= nil then
    local list = { }
    if v ~= '' then
      for part in v:gmatch('[^,]+') do
        local o = part:match('^%s*(.-)%s*$')
        if o ~= '' then
          list[#list + 1] = o
        end
      end
    end
    local origins, oerr = normalize_origins(list, 'LULA_ADMIN_TIMING_ORIGINS')
    if not origins then
      return false, oerr
    end
    self.http.timing_origins = origins
  end

  v = env_get(env, 'LULA_ADMIN_WEB_ROOT')
  if v ~= nil then
    if v == '' then return false, 'LULA_ADMIN_WEB_ROOT 不能为空' end
    self.web_root = v
  end

  v = env_get(env, 'LULA_ADMIN_DB_HOST')
  if v ~= nil then
    if v == '' then return false, 'LULA_ADMIN_DB_HOST 不能为空' end
    self.db.host = v
  end

  v = env_get(env, 'LULA_ADMIN_DB_PORT')
  if v ~= nil then
    local n = tonumber(v)
    if not in_range(n, 1, 65535) then
      return false, 'LULA_ADMIN_DB_PORT 必须是 1..65535 的整数'
    end
    ---@cast n number
    self.db.port = n
  end

  v = env_get(env, 'LULA_ADMIN_DB_DATABASE')
  if v ~= nil then
    if v == '' then return false, 'LULA_ADMIN_DB_DATABASE 不能为空' end
    self.db.database = v
  end

  v = env_get(env, 'LULA_ADMIN_DB_USERNAME')
  if v ~= nil then
    if v == '' then return false, 'LULA_ADMIN_DB_USERNAME 不能为空' end
    self.db.username = v
  end

  v = env_get(env, 'LULA_ADMIN_DB_PASSWORD')
  if v ~= nil then
    -- 允许空串: 显式用 env 覆盖为无密码
    self.db.password = v
  end

  v = env_get(env, 'LULA_ADMIN_DB_MAX')
  if v ~= nil then
    local n = tonumber(v)
    if not in_range(n, 1, 1024) then
      return false, 'LULA_ADMIN_DB_MAX 必须是 1..1024 的整数'
    end
    ---@cast n number
    self.db.max = n
  end

  v = env_get(env, 'LULA_ADMIN_SESSION_TTL')
  if v ~= nil then
    local n = tonumber(v)
    if not in_range(n, 60, 31536000) then
      return false, 'LULA_ADMIN_SESSION_TTL 必须是 60..31536000 的整数(秒)'
    end
    ---@cast n number
    self.session_ttl = n
  end

  v = env_get(env, 'LULA_ADMIN_INIT_TOKEN')
  if v ~= nil then
    self.init_token = v
  end

  v = env_get(env, 'LULA_ADMIN_CORS_ORIGINS')
  if v ~= nil then
    local list = { }
    if v ~= '' then
      for part in v:gmatch('[^,]+') do
        local o = part:match('^%s*(.-)%s*$')
        if o ~= '' then
          list[#list + 1] = o
        end
      end
    end
    local origins, oerr = normalize_origins(list, 'LULA_ADMIN_CORS_ORIGINS')
    if not origins then
      return false, oerr
    end
    self.cors.origins = origins
  end

  v = env_get(env, 'LULA_ADMIN_CAPTCHA')
  if v ~= nil then
    local lv = tostring(v):lower()
    if lv == '1' or lv == 'true' then
      self.captcha.enabled = true
    elseif lv == '0' or lv == 'false' then
      self.captcha.enabled = false
    else
      return false, 'LULA_ADMIN_CAPTCHA 必须是 true/false/1/0'
    end
  end

  return true
end

---comment 最终校验(汇总文件/env/默认值)
---@return boolean ok, string? err
function Config:validate()
  if type(self.http) ~= 'table' or type(self.http.host) ~= 'string' or self.http.host == '' then
    return false, 'http.host 非法'
  end
  if not in_range(self.http.port, 1, 65535) then
    return false, 'http.port 非法'
  end
  if type(self.http.timing) ~= 'boolean' then
    return false, 'http.timing 非法'
  end
  if type(self.http.timing_origins) ~= 'table' then
    return false, 'http.timing_origins 非法'
  end
  for i = 1, #self.http.timing_origins do
    if not is_origin(self.http.timing_origins[i]) then
      return false, 'http.timing_origins 非法'
    end
  end
  if type(self.web_root) ~= 'string' or self.web_root == '' then
    return false, 'web_root 非法'
  end
  if type(self.db) ~= 'table' then
    return false, 'db 非法'
  end
  if type(self.db.host) ~= 'string' or self.db.host == '' then
    return false, 'db.host 非法'
  end
  if not in_range(self.db.port, 1, 65535) then
    return false, 'db.port 非法'
  end
  if type(self.db.database) ~= 'string' or self.db.database == '' then
    return false, 'db.database 非法'
  end
  if type(self.db.username) ~= 'string' or self.db.username == '' then
    return false, 'db.username 非法'
  end
  if type(self.db.password) ~= 'string' then
    return false, 'db.password 非法'
  end
  if not in_range(self.db.max, 1, 1024) then
    return false, 'db.max 非法'
  end
  if not in_range(self.session_ttl, 60, 31536000) then
    return false, 'session_ttl 非法'
  end
  if type(self.init_token) ~= 'string' then
    return false, 'init_token 非法'
  end
  if type(self.cors) ~= 'table' or type(self.cors.origins) ~= 'table' then
    return false, 'cors.origins 非法'
  end
  for i = 1, #self.cors.origins do
    if not is_origin(self.cors.origins[i]) then
      return false, 'cors.origins 非法'
    end
  end
  if type(self.captcha) ~= 'table' then
    return false, 'captcha 非法'
  end
  if type(self.captcha.enabled) ~= 'boolean' then
    return false, 'captcha.enabled 非法'
  end
  if not in_range(self.captcha.length, 1, 8) then
    return false, 'captcha.length 非法'
  end
  if not in_range(self.captcha.width, 40, 512) then
    return false, 'captcha.width 非法'
  end
  if not in_range(self.captcha.height, 20, 256) then
    return false, 'captcha.height 非法'
  end
  if type(self.captcha.legacy) ~= 'boolean' then
    return false, 'captcha.legacy 非法'
  end
  return true
end

---comment 加载配置: 合并配置文件与 env, 校验后返回当前实例
---@param opts? Lua.Admin.Config.LoadOptions
---@return Lua.Admin.Config? cfg, string? err
function Config:load(opts)
  opts = opts or { }
  -- 从默认值开始 (与原 config.load 每次新建默认配置的语义一致)
  self:init()
  local env = opts.env
  if env == nil then
    local e, eerr = ccsys.getenvironments()
    if type(e) == 'table' then
      env = e
    else
      -- 读不到环境变量时退化为空表, 不阻断启动
      if eerr then
        Logger.warn('config', 'getenvironments failed: ' .. tostring(eerr))
      end
      env = { }
    end
  end

  local path = opts.file
  if path == nil then
    local p = env_get(env, 'LULA_ADMIN_CONFIG')
    if type(p) == 'string' and p ~= '' then
      path = p
    else
      path = 'config/admin.json'
    end
  end

  if type(path) == 'string' and path ~= '' then
    local f = io.open(path, 'rb')
    if f then
      local content = f:read('*a') or ''
      f:close()
      local tab, derr = ccjson.decode(content)
      if type(tab) ~= 'table' then
        return nil, string.format('配置文件 %s 解析失败: %s', path, tostring(derr or '非法 JSON'))
      end
      local ok, merr = self:merge(tab)
      if not ok then
        return nil, string.format('配置文件 %s 格式非法: %s', path, tostring(merr))
      end
    end
  end

  local ok, eerr = self:apply_env(env)
  if not ok then
    return nil, '环境变量配置非法: ' .. tostring(eerr)
  end

  local vok, verr = self:validate()
  if not vok then
    return nil, '配置格式非法: ' .. tostring(verr)
  end

  return self
end

return class.module('Lua.Admin.Config', Config)
