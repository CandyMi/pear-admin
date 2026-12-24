-- lualib/admin/http/routes.lua — 系统管理相关 API 路由注册
--
-- 统一约定:
--   - 查询接口 GET, 写操作统一 POST (与 http/security.lua 的 POST 来源校验一致)
--   - 除站点公开信息 /api/admin/site/public 外均需登录; 敏感查询/写操作额外校验权限码 (见 http/guard.lua)
--   - 危险操作额外要求超级管理员 (guard:require_super), 服务层再次校验 + 密码确认
-- 用法: local Routes = require "admin.http.routes"; Routes.register(server, deps)

local Constants = require "admin.core.constants"
local Request = require "admin.http.request"
local Response = require "admin.http.response"
local Router = require "admin.http.router"

local Routes = { }

---comment 注册系统管理 API 路由
---@param server Lua.Httpd.Server
---@param deps table @见 http/api.lua ApiDeps
function Routes.register(server, deps)
  local guard = deps.guard
  local allowed_origins = deps.allowed_origins

  ---comment GET + 登录 + (可选)权限码
  local function get(path, perm, handler)
    Router.json(server, path, { 'GET' }, function (req, res)
      local user = guard:require_auth(req, res)
      if not user then
        return
      end
      if perm and not guard:require_perm(req, res, user, perm) then
        return
      end
      handler(req, res, user, Request.query(req))
    end)
  end

  ---comment GET + 登录 + 任一权限码
  local function get_any(path, perms, handler)
    Router.json(server, path, { 'GET' }, function (req, res)
      local user = guard:require_auth(req, res)
      if not user then
        return
      end
      if perms and not guard:require_any_perm(req, res, user, perms) then
        return
      end
      handler(req, res, user, Request.query(req))
    end)
  end

  ---comment POST + 登录 + (可选)权限码 + JSON 请求体
  local function post(path, perm, handler)
    Router.json(server, path, { 'POST' }, function (req, res)
      local user = guard:require_auth(req, res)
      if not user then
        return
      end
      if perm and not guard:require_perm(req, res, user, perm) then
        return
      end
      local body = Router.read_post_json(req, res, allowed_origins)
      if not body then
        return
      end
      local meta = { ip = Request.ip(req), user_agent = Request.user_agent(req) }
      handler(req, res, user, body, meta)
    end)
  end

  ---comment 危险操作: POST + 登录 + 权限码 + 超级管理员 + JSON 请求体
  local function danger_post(path, perm, handler)
    Router.json(server, path, { 'POST' }, function (req, res)
      local user = guard:require_auth(req, res)
      if not user then
        return
      end
      if perm and not guard:require_perm(req, res, user, perm) then
        return
      end
      if not guard:require_super(req, res, user) then
        return
      end
      local body = Router.read_post_json(req, res, allowed_origins)
      if not body then
        return
      end
      local meta = { ip = Request.ip(req), user_agent = Request.user_agent(req) }
      handler(req, res, user, body, meta)
    end)
  end

  -- ── 个人资料 ──────────────────────────────────────────────────────────
  post('/api/admin/me/update', 'profile:update', function (req, res, user, body, meta)
    Response.send_result(res, deps.profile:update(user, body, meta))
  end)
  post('/api/admin/me/password', 'profile:password', function (req, res, user, body, meta)
    Response.send_result(res, deps.profile:change_password(user, body, meta))
  end)

  -- ── 用户管理 ──────────────────────────────────────────────────────────
  get('/api/admin/users', 'system:user:list', function (req, res, user, query)
    Response.send_result(res, deps.users:list(user, query))
  end)
  post('/api/admin/users/create', 'system:user:create', function (req, res, user, body, meta)
    Response.send_result(res, deps.users:create(user, body, meta))
  end)
  post('/api/admin/users/update', 'system:user:update', function (req, res, user, body, meta)
    Response.send_result(res, deps.users:update(user, body, meta))
  end)
  post('/api/admin/users/delete', 'system:user:delete', function (req, res, user, body, meta)
    Response.send_result(res, deps.users:remove(user, body, meta))
  end)
  post('/api/admin/users/status', 'system:user:status', function (req, res, user, body, meta)
    Response.send_result(res, deps.users:set_status(user, body, meta))
  end)
  post('/api/admin/users/password', 'system:user:password', function (req, res, user, body, meta)
    Response.send_result(res, deps.users:reset_password(user, body, meta))
  end)
  post('/api/admin/users/roles', 'system:user:roles', function (req, res, user, body, meta)
    Response.send_result(res, deps.users:assign_roles(user, body, meta))
  end)

  -- ── 角色管理 ──────────────────────────────────────────────────────────
  -- 用户管理/分配角色也需要读取角色列表作为下拉选项
  get_any('/api/admin/roles', { 'system:role:list', 'system:user:list', 'system:user:roles' },
    function (req, res, user)
      Response.send_result(res, deps.roles:list(user))
    end)
  post('/api/admin/roles/create', 'system:role:create', function (req, res, user, body, meta)
    Response.send_result(res, deps.roles:create(user, body, meta))
  end)
  post('/api/admin/roles/update', 'system:role:update', function (req, res, user, body, meta)
    Response.send_result(res, deps.roles:update(user, body, meta))
  end)
  post('/api/admin/roles/delete', 'system:role:delete', function (req, res, user, body, meta)
    Response.send_result(res, deps.roles:remove(user, body, meta))
  end)
  post('/api/admin/roles/permissions', 'system:role:permissions', function (req, res, user, body, meta)
    Response.send_result(res, deps.roles:assign_permissions(user, body, meta))
  end)

  -- ── 权限管理 ──────────────────────────────────────────────────────────
  -- 角色分配权限也需要读取权限树
  get_any('/api/admin/permissions', { 'system:permission:list', 'system:role:permissions' },
    function (req, res, user)
      Response.send_result(res, deps.permissions:tree(user))
    end)
  post('/api/admin/permissions/create', 'system:permission:create', function (req, res, user, body, meta)
    Response.send_result(res, deps.permissions:create(user, body, meta))
  end)
  post('/api/admin/permissions/update', 'system:permission:update', function (req, res, user, body, meta)
    Response.send_result(res, deps.permissions:update(user, body, meta))
  end)
  post('/api/admin/permissions/delete', 'system:permission:delete', function (req, res, user, body, meta)
    Response.send_result(res, deps.permissions:remove(user, body, meta))
  end)

  -- ── 日志管理 ──────────────────────────────────────────────────────────
  get('/api/admin/login-logs', 'system:log:list', function (req, res, user, query)
    Response.send_result(res, deps.logs:login_logs(user, query))
  end)
  get('/api/admin/operation-logs', 'system:log:operation', function (req, res, user, query)
    Response.send_result(res, deps.logs:operation_logs(user, query))
  end)

  -- ── 站点信息 ──────────────────────────────────────────────────────────
  -- 公开接口: 仅站点名称, 供登录/初始化页显示 (无需登录)
  Router.json(server, '/api/admin/site/public', { 'GET' }, function (req, res)
    Response.send_result(res, deps.settings:public_info())
  end)
  -- 已登录用户均可读取站点名称与公告 (不要求额外权限码)
  get('/api/admin/site', nil, function (req, res, user)
    Response.send_result(res, deps.settings:site_info(user))
  end)

  -- ── 仪表盘 ────────────────────────────────────────────────────────────
  get('/api/admin/dashboard/stats', Constants.PERM_DASHBOARD_VIEW, function (req, res, user)
    Response.send_result(res, deps.dashboard:stats(user))
  end)

  -- ── 系统设置 ──────────────────────────────────────────────────────────
  get('/api/admin/settings', 'system:setting:view', function (req, res, user)
    Response.send_result(res, deps.settings:get_all(user))
  end)
  post('/api/admin/settings/update', 'system:setting:update', function (req, res, user, body, meta)
    Response.send_result(res, deps.settings:update(user, body, meta))
  end)
  danger_post('/api/admin/settings/danger/revoke-sessions', 'system:setting:danger:logout',
    function (req, res, user, body, meta)
      Response.send_result(res, deps.settings:danger_revoke_sessions(user, body, meta))
    end)
  danger_post('/api/admin/settings/danger/cleanup', 'system:setting:danger:cleanup',
    function (req, res, user, body, meta)
      Response.send_result(res, deps.settings:danger_cleanup(user, body, meta))
    end)
  danger_post('/api/admin/settings/danger/clear-logs', 'system:setting:danger:log',
    function (req, res, user, body, meta)
      Response.send_result(res, deps.settings:danger_clear_logs(user, body, meta))
    end)
end

return Routes
