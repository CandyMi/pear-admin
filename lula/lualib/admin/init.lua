-- lualib/admin/init.lua — lula_admin 组合根 (Lua.Admin.App)
--
-- 组装 repo → 领域服务 → HTTP 路由; 启动脚本在加载配置/连接数据库后:
--   local Admin = require "admin"
--   local app = Admin({ config = cfg, db = db })
--   app:register(server)
-- 依赖可注入 (password / menu_builder / web_root / seed), 便于测试。
-- 路由入口: http/api.lua (/api/admin/*) 与 http/pages.lua (入口页面)。
-- 依赖可注入 (password / menu_builder / web_root / seed / captcha), 便于测试。

local class = require "class"

local RepoMeta = require "admin.repo.meta"
local RepoUser = require "admin.repo.user"
local RepoAuth = require "admin.repo.auth"
local RepoRbac = require "admin.repo.rbac"
local RepoLog = require "admin.repo.log"
local RepoSetting = require "admin.repo.setting"
local Password = require "admin.auth.password"
local Seed = require "admin.auth.seed"
local Session = require "admin.auth.session"
local Bootstrap = require "admin.auth.bootstrap"
local AuthService = require "admin.auth.service"
local Captcha = require "admin.auth.captcha"
local ProfileService = require "admin.service.profile"
local UserService = require "admin.service.user"
local RoleService = require "admin.service.role"
local PermissionService = require "admin.service.permission"
local LogService = require "admin.service.log"
local DashboardService = require "admin.service.dashboard"
local SettingService = require "admin.service.setting"
local MenuBuilder = require "admin.menu.builder"
local MenuService = require "admin.menu.service"
local Guard = require "admin.http.guard"
local Timing = require "admin.http.timing"
local Api = require "admin.http.api"
local Pages = require "admin.http.pages"

local type = type

---@class Lua.Admin.AppOptions
---@field config Lua.Admin.Config
---@field db Lua.Admin.Db
---@field password? Lua.Admin.Auth.Password
---@field menu_builder? Lua.Admin.Menu.Builder
---@field web_root? string @默认取 config.web_root
---@field seed? Lua.Admin.Auth.Seed
---@field captcha? Lua.Admin.Auth.Captcha

---@class Lua.Admin.App
---@field config Lua.Admin.Config
---@field db Lua.Admin.Db
---@field web_root string
---@field allowed_origins table<string, boolean> @可信跨源 Origin 集合
---@field password Lua.Admin.Auth.Password
---@field seed Lua.Admin.Auth.Seed
---@field session Lua.Admin.Auth.Session
---@field bootstrap Lua.Admin.Auth.Bootstrap
---@field captcha Lua.Admin.Auth.Captcha
---@field auth Lua.Admin.Auth.Service
---@field menu Lua.Admin.Menu.Service
---@field guard Lua.Admin.Http.Guard
---@field profile Lua.Admin.Services.Profile
---@field users Lua.Admin.Services.User
---@field roles Lua.Admin.Services.Role
---@field permissions Lua.Admin.Services.Permission
---@field logs Lua.Admin.Services.Log
---@field dashboard Lua.Admin.Services.Dashboard
---@field settings Lua.Admin.Services.Setting
local App = class.class('Lua.Admin.App')

---comment 构造 (ctor 模板)
---@param opt Lua.Admin.AppOptions
function App:ctor(opt)
  self:init(opt)
end

---comment 初始化依赖与业务对象
---@param opt Lua.Admin.AppOptions
function App:init(opt)
  assert(type(opt) == 'table' and opt.config and opt.db,
    'Admin(...) requires { config = ..., db = ... }')
  self.config = opt.config
  self.db = opt.db
  self.web_root = opt.web_root or opt.config.web_root

  -- 可信跨源 Origin 集合 (供 POST 来源校验使用; CORS 响应头由 register 时按配置开启)
  local allowed_origins = { }
  local cors = opt.config.cors
  if type(cors) == 'table' and type(cors.origins) == 'table' then
    for i = 1, #cors.origins do
      allowed_origins[cors.origins[i]] = true
    end
  end
  self.allowed_origins = allowed_origins

  local repos = {
    meta = RepoMeta(opt.db),
    user = RepoUser(opt.db),
    auth = RepoAuth(opt.db),
    rbac = RepoRbac(opt.db),
    log = RepoLog(opt.db),
    setting = RepoSetting(opt.db),
  }

  local password = opt.password or Password()
  local seed = opt.seed or Seed()
  local captcha = opt.captcha or Captcha(opt.config.captcha or { })
  self.password = password
  self.seed = seed
  self.captcha = captcha
  self.session = Session({
    auth = repos.auth,
    rbac = repos.rbac,
    config = opt.config,
  })
  self.bootstrap = Bootstrap({
    db = opt.db,
    meta = repos.meta,
    user = repos.user,
    password = password,
    seed = seed,
    config = opt.config,
  })
  self.auth = AuthService({
    meta = repos.meta,
    auth = repos.auth,
    user = repos.user,
    password = password,
    config = opt.config,
    captcha = captcha,
  })
  self.menu = MenuService({
    rbac = repos.rbac,
    builder = opt.menu_builder or MenuBuilder(),
  })
  self.profile = ProfileService({
    user = repos.user,
    auth = repos.auth,
    password = password,
    log = repos.log,
  })
  self.users = UserService({
    db = opt.db,
    user = repos.user,
    rbac = repos.rbac,
    auth = repos.auth,
    password = password,
    log = repos.log,
    setting = repos.setting,
  })
  self.roles = RoleService({
    db = opt.db,
    rbac = repos.rbac,
    log = repos.log,
  })
  self.permissions = PermissionService({
    db = opt.db,
    rbac = repos.rbac,
    log = repos.log,
  })
  self.logs = LogService({
    log = repos.log,
    setting = repos.setting,
  })
  self.dashboard = DashboardService({
    user = repos.user,
    rbac = repos.rbac,
    log = repos.log,
    setting = repos.setting,
  })
  self.settings = SettingService({
    db = opt.db,
    setting = repos.setting,
    auth = repos.auth,
    user = repos.user,
    password = password,
    log = repos.log,
  })
  self.guard = Guard({
    session = self.session,
    bootstrap = self.bootstrap,
    config = opt.config,
  })
end

---comment 注册 API 与入口页面路由
---@param server Lua.Httpd.Server
function App:register(server)
  -- Server-Timing 接口分段计时: 仅 http.timing=true 且宿主支持 enable_timing 时开启
  local http_cfg = self.config.http or { }
  local timing_enabled = http_cfg.timing == true and type(server.enable_timing) == 'function'
  if timing_enabled then
    local t_origins = http_cfg.timing_origins
    if type(t_origins) == 'table' and #t_origins > 0 then
      server:enable_timing(t_origins)
    else
      server:enable_timing()
    end
  end
  Timing.set_enabled(timing_enabled)

  -- 跨源访问: 仅当配置了 cors.origins 时开启 CORS (精确白名单 + 凭据)
  local origins = self.config.cors and self.config.cors.origins or { }
  if #origins > 0 and type(server.enable_cors) == 'function' then
    server:enable_cors({
      origin = origins,
      credentials = true,
      methods = { 'GET', 'POST', 'OPTIONS' },
      headers = { 'X-Requested-With', 'Content-Type' },
      max_age = 600,
    })
  end
  Api.register(server, {
    bootstrap = self.bootstrap,
    auth = self.auth,
    menu = self.menu,
    guard = self.guard,
    profile = self.profile,
    users = self.users,
    roles = self.roles,
    permissions = self.permissions,
    logs = self.logs,
    dashboard = self.dashboard,
    settings = self.settings,
    allowed_origins = self.allowed_origins,
  })
  Pages.register(server, {
    bootstrap = self.bootstrap,
    guard = self.guard,
    config = self.config,
    web_root = self.web_root,
  })
end

return class.module('Lua.Admin.App', App)
