-- lula/tests/admin_test.lua — lualib/admin 分层重构回归测试 (源码: lula/lualib/admin)
-- 运行 (cwd 必须是 app 运行目录; lula 宿主启动即加载 cwd 下的 lualib/ccompatible.lua):
--   cd app && ./lula ../lula/tests/admin_test.lua
-- 说明: 开发期 app/lualib/admin 链接到 lula/lualib/admin; 发布同步后为真实目录
-- 覆盖: 模块加载 / 配置加载 / core 工具 / 密码哈希 / 菜单构建 /
--       repo 驱动的计划编排 (Bootstrap/AuthService/Session/MenuService) /
--       HTTP 路由 (Api/Pages/Guard) / 组合根 App 全链路 (fake db)
package.path = './lualib/?.lua;./lualib/?/init.lua;' .. package.path

local ccjson = require "ccjson"
local Config = require "admin.config"
local Admin = require "admin"
local Result = require "admin.core.result"
local Crypto = require "admin.core.crypto"
local Text = require "admin.core.text"
local Constants = require "admin.core.constants"
local Password = require "admin.auth.password"
local Session = require "admin.auth.session"
local Bootstrap = require "admin.auth.bootstrap"
local AuthService = require "admin.auth.service"
local MenuBuilder = require "admin.menu.builder"
local MenuService = require "admin.menu.service"
local Timing = require "admin.http.timing"
local Guard = require "admin.http.guard"
local Api = require "admin.http.api"
local Pages = require "admin.http.pages"
local Router = require "admin.http.router"
local Response = require "admin.http.response"
local Security = require "admin.http.security"

local passed, failed = 0, 0
local function check(cond, msg)
  if cond then
    passed = passed + 1
  else
    failed = failed + 1
    io.stderr:write('FAIL: ' .. tostring(msg) .. '\n')
  end
end

local function eq(actual, expected, msg)
  check(actual == expected, string.format('%s: got %s, want %s', tostring(msg), tostring(actual), tostring(expected)))
end

-- ── 1. 模块加载 ─────────────────────────────────────────────────────────
do
  local modules = {
    'admin', 'admin.config', 'admin.db',
    'admin.core.logger', 'admin.core.result', 'admin.core.crypto', 'admin.core.text', 'admin.core.constants',
    'admin.core.validate', 'admin.core.audit', 'admin.core.sqltext', 'admin.core.paging',
    'admin.repo.meta', 'admin.repo.user', 'admin.repo.auth', 'admin.repo.rbac', 'admin.repo.log', 'admin.repo.setting',
    'admin.auth.password', 'admin.auth.seed', 'admin.auth.session', 'admin.auth.bootstrap', 'admin.auth.service',
    'admin.auth.captcha',
    'admin.service.profile', 'admin.service.user', 'admin.service.role', 'admin.service.permission',
    'admin.service.log', 'admin.service.dashboard', 'admin.service.setting',
    'admin.menu.builder', 'admin.menu.service',
    'admin.http.request', 'admin.http.response', 'admin.http.cookie', 'admin.http.security',
    'admin.http.timing', 'admin.http.router', 'admin.http.guard', 'admin.http.api', 'admin.http.pages',
    'admin.http.routes',
  }
  for i = 1, #modules do
    local name = modules[i]
    local ok, mod = pcall(require, name)
    check(ok and mod ~= nil, 'require ' .. name .. ': ' .. tostring(mod))
  end
  for _, old in ipairs({ 'admin.util', 'admin.handlers', 'admin.service', 'admin.password', 'admin.menu' }) do
    check(not pcall(require, old), 'old module removed: ' .. old)
  end
end

-- ── 2. 配置加载 ─────────────────────────────────────────────────────────
do
  local cfg, err = Config():load({ file = '/nonexistent/lula_admin_missing.json', env = { } })
  check(cfg ~= nil, 'config defaults: ' .. tostring(err))
  eq(cfg.http.host, '127.0.0.1', 'config default http.host')
  eq(cfg.http.port, 8080, 'config default http.port')
  eq(cfg.http.timing, false, 'config default http.timing')
  check(type(cfg.http.timing_origins) == 'table' and #cfg.http.timing_origins == 0, 'config default timing_origins empty')
  eq(cfg.session_ttl, 7200, 'config default session_ttl')
  eq(cfg.init_token, '', 'config default init_token')
  check(type(cfg.cors) == 'table' and #cfg.cors.origins == 0, 'config default cors empty')
  check(type(cfg.captcha) == 'table', 'config default captcha table')
  eq(cfg.captcha.enabled, true, 'config default captcha.enabled')
  eq(cfg.captcha.length, 4, 'config default captcha.length')
  eq(cfg.captcha.width, 120, 'config default captcha.width')
  eq(cfg.captcha.height, 40, 'config default captcha.height')
  eq(cfg.captcha.legacy, true, 'config default captcha.legacy')

  local path = os.tmpname()
  local f = assert(io.open(path, 'wb'))
  f:write(ccjson.encode({
    http = { port = 9001 },
    session_ttl = 600,
    init_token = 'filetok',
    cors = { origins = { 'http://127.0.0.1:8000' } },
    captcha = { enabled = false, length = 5, width = 140, height = 50, legacy = false },
  }))
  f:close()
  local cfg2, err2 = Config():load({
    file = path,
    env = {
      LULA_ADMIN_HTTP_PORT = '9002',
      LULA_ADMIN_INIT_TOKEN = 'envtok',
      LULA_ADMIN_CORS_ORIGINS = 'http://localhost:8000, http://localhost:8000',
      LULA_ADMIN_CAPTCHA = '1',
    },
  })
  check(cfg2 ~= nil, 'config merge: ' .. tostring(err2))
  eq(cfg2.http.port, 9002, 'env overrides file')
  eq(cfg2.session_ttl, 600, 'file overrides default')
  eq(cfg2.init_token, 'envtok', 'env init_token overrides file')
  eq(#cfg2.cors.origins, 1, 'env cors overrides/dedup count')
  eq(cfg2.cors.origins[1], 'http://localhost:8000', 'env cors origin')
  eq(cfg2.captcha.enabled, true, 'env captcha overrides file')
  eq(cfg2.captcha.length, 5, 'file captcha.length')
  eq(cfg2.captcha.width, 140, 'file captcha.width')
  eq(cfg2.captcha.height, 50, 'file captcha.height')
  eq(cfg2.captcha.legacy, false, 'file captcha.legacy')
  os.remove(path)

  local bad_captcha, bad_captcha_err = Config():load({
    file = '/nonexistent/lula_admin_missing.json',
    env = { LULA_ADMIN_CAPTCHA = 'yes' },
  })
  check(bad_captcha == nil and type(bad_captcha_err) == 'string', 'invalid captcha env rejected')

  local bad_captcha_path = os.tmpname()
  local bcf = assert(io.open(bad_captcha_path, 'wb'))
  bcf:write(ccjson.encode({ captcha = { length = 99 } }))
  bcf:close()
  local bad_captcha_cfg, bad_captcha_cfg_err = Config():load({ file = bad_captcha_path, env = { } })
  check(bad_captcha_cfg == nil and type(bad_captcha_cfg_err) == 'string', 'invalid captcha length rejected')
  os.remove(bad_captcha_path)

  local cors_path = os.tmpname()
  local cf = assert(io.open(cors_path, 'wb'))
  cf:write(ccjson.encode({
    cors = { origins = { 'http://127.0.0.1:8000', 'http://127.0.0.1:8000' } },
  }))
  cf:close()
  local cors_cfg, cors_err = Config():load({ file = cors_path, env = { } })
  check(cors_cfg ~= nil, 'config cors merge: ' .. tostring(cors_err))
  eq(#cors_cfg.cors.origins, 1, 'config cors dedup')
  eq(cors_cfg.cors.origins[1], 'http://127.0.0.1:8000', 'config cors origin')
  os.remove(cors_path)

  local bad_cors, bad_cors_err = Config():load({
    file = '/nonexistent/lula_admin_missing.json',
    env = { LULA_ADMIN_CORS_ORIGINS = 'http://localhost:8000/' },
  })
  check(bad_cors == nil and type(bad_cors_err) == 'string', 'invalid cors origin env rejected')

  local bad_path = os.tmpname()
  local bf = assert(io.open(bad_path, 'wb'))
  bf:write('{not json')
  bf:close()
  local bad_cfg, bad_err = Config():load({ file = bad_path, env = { } })
  check(bad_cfg == nil and type(bad_err) == 'string', 'invalid json rejected')
  os.remove(bad_path)

  local bad_cfg2, bad_err2 = Config():load({
    file = '/nonexistent/lula_admin_missing.json',
    env = { LULA_ADMIN_HTTP_PORT = 'abc' },
  })
  check(bad_cfg2 == nil and type(bad_err2) == 'string', 'invalid env rejected')

  local timing_path = os.tmpname()
  local tf = assert(io.open(timing_path, 'wb'))
  tf:write(ccjson.encode({
    http = {
      timing = true,
      timing_origins = { 'http://127.0.0.1:8000', 'http://127.0.0.1:8000' },
    },
  }))
  tf:close()
  local timing_cfg, timing_err = Config():load({ file = timing_path, env = { } })
  check(timing_cfg ~= nil, 'config timing merge: ' .. tostring(timing_err))
  eq(timing_cfg.http.timing, true, 'config timing from file')
  eq(#timing_cfg.http.timing_origins, 1, 'config timing_origins dedup')
  eq(timing_cfg.http.timing_origins[1], 'http://127.0.0.1:8000', 'config timing_origins value')

  local timing_env, timing_env_err = Config():load({
    file = timing_path,
    env = {
      LULA_ADMIN_HTTP_TIMING = '0',
      LULA_ADMIN_TIMING_ORIGINS = 'http://localhost:8000, http://localhost:8000',
    },
  })
  check(timing_env ~= nil, 'config timing env: ' .. tostring(timing_env_err))
  eq(timing_env.http.timing, false, 'config timing env overrides file')
  eq(#timing_env.http.timing_origins, 1, 'config timing env origins dedup')
  eq(timing_env.http.timing_origins[1], 'http://localhost:8000', 'config timing env origins value')

  local bad_timing, bad_timing_err = Config():load({
    file = '/nonexistent/lula_admin_missing.json',
    env = { LULA_ADMIN_HTTP_TIMING = 'yes' },
  })
  check(bad_timing == nil and type(bad_timing_err) == 'string', 'invalid timing env rejected')

  local bad_timing_origin, bad_timing_origin_err = Config():load({
    file = '/nonexistent/lula_admin_missing.json',
    env = { LULA_ADMIN_TIMING_ORIGINS = 'http://localhost:8000/' },
  })
  check(bad_timing_origin == nil and type(bad_timing_origin_err) == 'string',
    'invalid timing origin env rejected')
  os.remove(timing_path)
end

-- ── 3. core 工具与密码哈希 ──────────────────────────────────────────────
do
  eq(#Crypto.sha256_hex('x'), 64, 'sha256 hex length')
  eq(#Crypto.random_hex(16), 32, 'random hex length')
  eq(Crypto.b64encode('abc'), 'YWJj', 'crypto b64encode')
  eq(Text.clamp('abcdef', 3), 'abc', 'clamp ascii')
  eq(Text.clamp('中文ab', 2), '中文', 'clamp utf8')
  eq(Text.clamp(nil, 3), '', 'clamp nil')
  eq(Text.url_encode('/'), '%2F', 'url_encode')

  local Captcha = require 'admin.auth.captcha'
  local cap = Captcha({ })
  eq(cap.enabled, true, 'captcha default enabled')
  eq(cap.length, 4, 'captcha default length')
  eq(cap.legacy, true, 'captcha default legacy')
  eq(cap:state_hash('st1', ' abcd '), Crypto.sha256_hex('st1:ABCD'), 'captcha state_hash normalizes')
  check(cap:verify_state('st1', 'abcd', cap:state_hash('st1', 'ABCD')), 'captcha verify case-insensitive')
  check(not cap:verify_state('st1', '', cap:state_hash('st1', 'ABCD')), 'captcha verify empty answer')
  check(not cap:verify_state('', 'ABCD', cap:state_hash('st1', 'ABCD')), 'captcha verify empty state')
  check(not cap:verify_state('st1', 'ABCD', ''), 'captcha verify empty stored')
  check(not cap:verify_state('st2', 'ABCD', cap:state_hash('st1', 'ABCD')), 'captcha verify state mismatch')
  eq(Captcha({ enabled = false }).enabled, false, 'captcha disabled option')
  local seen_captcha_opt
  local cap_fake = Captcha({ width = 100, height = 36 })
  cap_fake._png = {
    random_text = function (n)
      return n == 4 and 'ABCD' or 'X'
    end,
    render = function (code, opt)
      seen_captcha_opt = opt
      return 'PNGDATA:' .. code
    end,
  }
  local gen_fake, gerr_fake = cap_fake:generate()
  check(gen_fake ~= nil and gerr_fake == nil, 'captcha generate fake success')
  eq(seen_captcha_opt and seen_captcha_opt.legacy, true, 'captcha generate default legacy')
  eq(seen_captcha_opt and seen_captcha_opt.width, 100, 'captcha generate width option')
  eq(seen_captcha_opt and seen_captcha_opt.height, 36, 'captcha generate height option')
  eq(gen_fake and gen_fake.code, 'ABCD', 'captcha generate fake code')
  eq(gen_fake and gen_fake.image, 'data:image/png;base64,' .. Crypto.b64encode('PNGDATA:ABCD'),
    'captcha generate fake image data url')
  local png_ok = pcall(require, 'admin.zlib.png')
  if png_ok then
    local gen, gerr = cap:generate()
    check(gen ~= nil and type(gen.code) == 'string' and #gen.code == 4,
      'captcha generate code: ' .. tostring(gerr))
    check(gen ~= nil and type(gen.image) == 'string'
      and gen.image:find('^data:image/png;base64,') ~= nil, 'captcha generate image data url')
  end

  local pwd = Password()
  local stored, herr = pwd:hash('secret')
  check(type(stored) == 'string' and stored:find('^pbkdf2%$sha256%$iter=120000%$') ~= nil,
    'password hash format: ' .. tostring(herr))
  check(pwd:verify('secret', stored) == true, 'password verify ok')
  check(pwd:verify('wrong', stored) == false, 'password verify wrong')
  check(pwd:verify('secret', 'not-a-hash') == false, 'password verify malformed')
  check(pwd:verify(nil, stored) == false, 'password verify nil')
  check(pwd:dummy_verify('secret') == false, 'dummy_verify false')
  local z = string.rep('00', 16) .. '$' .. string.rep('00', 32)
  check(pwd:verify('secret', 'pbkdf2$sha256$iter=9999$' .. z) == false, 'password verify iter too small')
  check(pwd:verify('secret', 'pbkdf2$sha256$iter=1000001$' .. z) == false, 'password verify iter too large')
  check(pwd:verify('secret', 'scrypt$N=32768,r=8,p=1$' .. z) == false, 'password verify rejects scrypt')

  -- Auth repo: challenge 清理按"已过期"立即删除, 不保留额外窗口
  local AuthRepo = require 'admin.repo.auth'
  local captured
  local repo = AuthRepo({ execute = function (_, sql)
    captured = sql
    return { affected_rows = 0 }
  end })
  repo:cleanup_challenges()
  check(type(captured) == 'string'
    and captured:find('DELETE FROM lula_admin_login_challenge', 1, true) ~= nil,
    'auth repo: challenge cleanup sql')
  check(captured:find('expires_at < UTC_TIMESTAMP(3)', 1, true) ~= nil
    and captured:find('INTERVAL 1 DAY', 1, true) == nil,
    'auth repo: challenge cleanup removes all expired rows')

  -- Auth repo: challenge 使用现有 lula_state_hash 字段, 并支持读取摘要后再原子消费
  local sqls = { }
  local repo2 = AuthRepo({
    execute = function (_, sql, ...)
      sqls[#sqls + 1] = { kind = 'execute', sql = sql, args = { ... } }
      return { affected_rows = 1 }
    end,
    query = function (_, sql, ...)
      sqls[#sqls + 1] = { kind = 'query', sql = sql, args = { ... } }
      return { { lula_state_hash = 'state-hash' } }
    end,
  })
  repo2:create_challenge('n1', 's1')
  check(sqls[1].sql:find('lula_state_hash', 1, true) ~= nil, 'auth repo: challenge insert includes state hash')
  check(sqls[1].sql:find('lula_captcha_hash', 1, true) == nil, 'auth repo: no extra captcha column')
  check(sqls[1].sql:find('INTERVAL ? SECOND', 1, true) ~= nil, 'auth repo: challenge ttl placeholder')
  eq(sqls[1].args[2], 's1', 'auth repo: challenge insert state hash arg')
  eq(sqls[1].args[3], Constants.CHALLENGE_TTL, 'auth repo: challenge ttl arg')
  local state_rows = repo2:find_challenge_state('n1')
  eq(state_rows[1].lula_state_hash, 'state-hash', 'auth repo: find challenge state hash')
  check(sqls[2].sql:find('SELECT lula_state_hash', 1, true) ~= nil
    and sqls[2].sql:find('used_at IS NULL', 1, true) ~= nil,
    'auth repo: challenge state select sql')
  local consumed = repo2:consume_challenge('n1', 's1')
  eq(consumed.affected_rows, 1, 'auth repo: consume affected rows')
  repo2:delete_challenge('n-old')
  local last_sql = sqls[#sqls]
  check(last_sql.sql:find('DELETE FROM lula_admin_login_challenge', 1, true) ~= nil
    and last_sql.sql:find('lula_nonce = ?', 1, true) ~= nil,
    'auth repo: delete challenge sql')
  eq(last_sql.args[1], 'n-old', 'auth repo: delete challenge nonce arg')
end

-- ── 4. 菜单构建 ─────────────────────────────────────────────────────────
do
  local builder = MenuBuilder()
  local rows = {
    { id = 1, parent_id = 0, code = 'sys', name = '系统', perm_type = 1, icon = 'i', sort = 1, status = 1, visible = 1 },
    { id = 2, parent_id = 1, code = 'sys:user', name = '用户', perm_type = 2, href = 'view/user', open_type = '_component', sort = 2, status = 1, visible = 1 },
    { id = 3, parent_id = 0, code = 'empty', name = '空目录', perm_type = 1, sort = 3, status = 1, visible = 1 },
    { id = 4, parent_id = 0, code = 'hidden', name = '隐藏', perm_type = 1, sort = 4, status = 1, visible = 0 },
    { id = 5, parent_id = 0, code = 'btn', name = '按钮', perm_type = 3, sort = 5, status = 1, visible = 1 },
  }

  local tree = builder:build_tree(rows, nil, true)
  eq(#tree, 1, 'super tree roots')
  eq(tree[1].id, 1, 'super tree root id')
  eq(tree[1].title, '系统', 'super tree root title')
  eq(tree[1].type, 0, 'dir type 0')
  eq(#tree[1].children, 1, 'super tree children')
  eq(tree[1].children[1].id, 2, 'page child id')
  eq(tree[1].children[1].type, 1, 'page type 1')
  eq(getmetatable(tree[1].children), ccjson.Array, 'children array meta')

  local filtered = builder:build_tree(rows, { sys = true, ['sys:user'] = true }, false)
  eq(#filtered, 1, 'filtered roots')
  eq(#filtered[1].children, 1, 'filtered children')

  local empty = builder:build_tree(rows, { sys = true }, false)
  eq(#empty, 0, 'empty dir pruned')

  local promoted = builder:build_tree(rows, { ['sys:user'] = true }, false)
  eq(#promoted, 1, 'promoted page root')
  eq(promoted[1].id, 2, 'promoted page id')
  eq(#promoted[1].children, 0, 'page no children')
  eq(getmetatable(promoted[1].children), ccjson.Array, 'empty children array meta')
end

-- ── 5. Bootstrap ────────────────────────────────────────────────────────
local function make_bootstrap_env(opt)
  opt = opt or { }
  local state = {
    initialized = opt.initialized == true,
    created = nil,
    bound = nil,
    committed = false,
    tx_error = nil,
    events = { },
    seed_called = 0,
  }
  local meta = {
    is_initialized = function ()
      if opt.meta_error then
        return nil, opt.meta_error
      end
      return state.initialized
    end,
    claim_initialized = function (_, tx)
      if state.initialized then
        return nil, 'dup'
      end
      state.initialized = true
      return { affected_rows = 1 }
    end,
  }
  local user = {
    create = function (_, tx, username, hash, nickname)
      if opt.create_error then
        error(opt.create_error)
      end
      state.created = { username = username, hash = hash, nickname = nickname }
      state.events[#state.events + 1] = 'create'
      return { affected_rows = 1, last_insertid = 42 }
    end,
    bind_super_admin = function (_, tx, user_id)
      state.bound = user_id
      state.events[#state.events + 1] = 'bind'
      return { affected_rows = 1 }
    end,
  }
  local seed = {
    run = function (_, tx)
      state.seed_called = state.seed_called + 1
      state.events[#state.events + 1] = 'seed'
      if opt.seed_error then
        return nil, opt.seed_error
      end
      return true
    end,
  }
  local db = {
    transaction = function (_, fn)
      local tx = {
        execute = function () return { affected_rows = 1 } end,
        commit = function () state.committed = true end,
      }
      local ok, err = pcall(fn, tx)
      if not ok then
        return nil, tostring(err)
      end
      if not state.committed then
        return false, 'transaction rolled back: fn returned without commit'
      end
      return true
    end,
    is_duplicate_error = function (_, err)
      return err == 'dup'
    end,
  }
  local password = {
    hash = function (_, pw)
      if opt.hash_error then
        return nil, opt.hash_error
      end
      return 'hashed:' .. pw
    end,
  }
  local config = {
    init_token = opt.init_token == nil and 'tok' or opt.init_token,
  }
  local bootstrap = Bootstrap({
    db = db, meta = meta, user = user, password = password, seed = seed, config = config,
  })
  return bootstrap, state
end

do
  local b = make_bootstrap_env({ })
  local r = b:init_status()
  eq(r.code, 200, 'init_status code')
  eq(r.data.initialized, false, 'init_status uninitialized')
  eq(r.data.init_token_configured, true, 'init_status token configured')

  local b2 = make_bootstrap_env({ initialized = true, init_token = '' })
  local r2 = b2:init_status()
  eq(r2.data.initialized, true, 'init_status initialized')
  eq(r2.data.init_token_configured, false, 'init_status token not configured')

  local b3 = make_bootstrap_env({ meta_error = 'db down' })
  eq(b3:init_status().code, 500, 'init_status db error -> 500')

  local b4 = make_bootstrap_env({ init_token = '' })
  eq(b4:init_admin({ initToken = '', username = 'a', password = 'p' }).code, 503, 'init_admin no token -> 503')

  local b5 = make_bootstrap_env({ })
  eq(b5:init_admin({ initToken = 'bad', username = 'a', password = 'p' }).code, 403, 'init_admin bad token -> 403')
  eq(b5:init_admin({ initToken = 'tok', username = '  ', password = 'p' }).code, 400, 'init_admin blank username -> 400')
  eq(b5:init_admin({ initToken = 'tok', username = 'admin', password = '' }).code, 400, 'init_admin blank password -> 400')

  local b6, s6 = make_bootstrap_env({ })
  local r6 = b6:init_admin({ initToken = 'tok', username = ' admin ', password = 'pw' })
  eq(r6.code, 200, 'init_admin success code')
  eq(r6.data.username, 'admin', 'init_admin trimmed username')
  check(s6.created ~= nil and s6.created.username == 'admin' and s6.created.hash == 'hashed:pw', 'init_admin creates user')
  eq(s6.bound, 42, 'init_admin binds super admin')
  eq(s6.committed, true, 'init_admin committed')
  eq(s6.seed_called, 1, 'init_admin runs seed once')
  eq(#s6.events, 3, 'init_admin event count')
  eq(s6.events[1], 'seed', 'init_admin runs seed before create')
  eq(s6.events[2], 'create', 'init_admin creates user after seed')
  eq(s6.events[3], 'bind', 'init_admin binds super admin after create')

  local b7, s7 = make_bootstrap_env({ initialized = true })
  eq(b7:init_admin({ initToken = 'tok', username = 'admin', password = 'pw' }).code, 409, 'init_admin conflict -> 409')
  eq(s7.committed, false, 'init_admin conflict not committed')

  local b8 = make_bootstrap_env({ create_error = 'sql fail' })
  eq(b8:init_admin({ initToken = 'tok', username = 'admin', password = 'pw' }).code, 500, 'init_admin tx error -> 500')

  local b9 = make_bootstrap_env({ hash_error = 'pbkdf2 fail' })
  eq(b9:init_admin({ initToken = 'tok', username = 'admin', password = 'pw' }).code, 500, 'init_admin hash error -> 500')

  local b10, s10 = make_bootstrap_env({ seed_error = 'seed sql fail' })
  eq(b10:init_admin({ initToken = 'tok', username = 'admin', password = 'pw' }).code, 500, 'init_admin seed error -> 500')
  eq(s10.committed, false, 'init_admin seed error not committed')
  check(s10.created == nil, 'init_admin seed error creates no user')
end

-- ── 5.1 Seed 种子数据执行器 ─────────────────────────────────────────────
do
  local Seed = require 'admin.auth.seed'
  local ran = { }
  local tx = {
    query = function (_, sql)
      ran[#ran + 1] = sql
      return { affected_rows = 1 }
    end,
  }
  local seed = Seed({ sql = '-- comment\nINSERT INTO a VALUES (1);\nDELETE FROM b;\n' })
  local ok, err = seed:run(tx)
  check(ok == true, 'seed run ok: ' .. tostring(err))
  eq(#ran, 2, 'seed statements count')
  check(ran[1]:find('INSERT INTO a', 1, true) ~= nil, 'seed first statement')
  check(ran[2]:find('DELETE FROM b', 1, true) ~= nil, 'seed second statement')
  eq(#seed:load(), 2, 'seed statements cached')

  local ok2, err2 = Seed({ sql = '-- only comment\n' }):run(tx)
  check(ok2 == nil and type(err2) == 'string', 'seed empty sql rejected')

  local bad_tx = { query = function () return nil, 'boom' end }
  local ok3, err3 = Seed({ sql = 'SELECT 1;' }):run(bad_tx)
  check(ok3 == nil and type(err3) == 'string' and err3:find('boom', 1, true) ~= nil, 'seed query error returned')

  local ok4, err4 = Seed({ path = 'no_such_seed_file_for_test.sql' }):run(tx)
  check(ok4 == nil and type(err4) == 'string', 'seed missing file error')

  local loaded, lerr = Seed():load()
  check(type(loaded) == 'table' and #loaded > 5, 'seed.sql default file loaded: ' .. tostring(lerr))
end

-- ── 6. AuthService ──────────────────────────────────────────────────────
local function make_auth_env(opt)
  opt = opt or { }
  local state = {
    cleanup_called = 0,
    challenge_created = nil,
    challenge_consumed = 0,
    challenge_state_queries = 0,
    challenge_deleted = 0,
    deleted_nonce = nil,
    consumed = nil,
    sessions_created = nil,
    touch_login = nil,
    login_logs = { },
    revoked = nil,
    dummy_called = 0,
    user_queries = 0,
  }
  local meta = {
    is_initialized = function ()
      if opt.meta_error then
        return nil, opt.meta_error
      end
      if opt.initialized == false then
        return false
      end
      return true
    end,
  }
  local auth_repo = {
    cleanup_challenges = function ()
      state.cleanup_called = state.cleanup_called + 1
      return { affected_rows = 0 }
    end,
    create_challenge = function (_, nonce, state_hash)
      state.challenge_created = { nonce = nonce, state_hash = state_hash }
      if opt.create_challenge_fail then
        return nil, 'db fail'
      end
      return { affected_rows = 1 }
    end,
    find_challenge_state = function (_, nonce)
      state.challenge_state_queries = (state.challenge_state_queries or 0) + 1
      state.challenge_state_nonce = nonce
      if opt.challenge_state_fail then
        return nil, 'db fail'
      end
      if opt.challenge_state_hash then
        return { { lula_state_hash = opt.challenge_state_hash } }
      end
      return { }
    end,
    consume_challenge = function (_, nonce, state_hash)
      state.challenge_consumed = state.challenge_consumed + 1
      state.consumed = { nonce = nonce, state_hash = state_hash }
      if opt.consume_fail then
        return nil, 'db fail'
      end
      return { affected_rows = opt.challenge_affected == nil and 1 or opt.challenge_affected }
    end,
    delete_challenge = function (_, nonce)
      state.challenge_deleted = state.challenge_deleted + 1
      state.deleted_nonce = nonce
      if opt.delete_challenge_fail then
        return nil, 'db fail'
      end
      return { affected_rows = 1 }
    end,
    create_session = function (_, sid_hash, user_id, ip, user_agent, ttl)
      state.sessions_created = {
        sid_hash = sid_hash, user_id = user_id, ip = ip, user_agent = user_agent, ttl = ttl,
      }
      if opt.session_fail then
        return nil, 'db fail'
      end
      return { affected_rows = 1 }
    end,
    log_login = function (_, user_id, username, ip, user_agent, result, reason)
      state.login_logs[#state.login_logs + 1] = {
        user_id = user_id, username = username, ip = ip, user_agent = user_agent,
        result = result, reason = reason,
      }
      return { affected_rows = 1 }
    end,
    revoke_session = function (_, sid_hash)
      state.revoked = sid_hash
      return { affected_rows = 1 }
    end,
  }
  local user_repo = {
    find_by_username = function (_, username)
      state.user_queries = state.user_queries + 1
      if opt.user_query_fail then
        return nil, 'db fail'
      end
      if opt.user then
        return { opt.user }
      end
      return { }
    end,
    touch_login = function (_, user_id, ip)
      state.touch_login = { user_id = user_id, ip = ip }
      return { affected_rows = 1 }
    end,
  }
  local password = {
    dummy_verify = function ()
      state.dummy_called = state.dummy_called + 1
      return false
    end,
    verify = function (_, pw, hash)
      return hash == 'good:' .. pw
    end,
  }
  local config = { session_ttl = opt.ttl or 7200 }
  local svc = AuthService({
    meta = meta, auth = auth_repo, user = user_repo, password = password, config = config,
    captcha = opt.captcha,
  })
  return svc, state
end

do
  -- login_init
  local svc, st = make_auth_env({ })
  local r = svc:login_init()
  eq(r.code, 200, 'login_init code')
  eq(#r.data.nonce, 64, 'login_init nonce length')
  eq(st.cleanup_called, 1, 'login_init cleanup')
  check(st.challenge_created ~= nil and st.challenge_created.nonce == r.data.nonce, 'login_init challenge created')
  eq(#r.cookies, 1, 'login_init cookies')
  eq(r.cookies[1].name, Constants.COOKIE_STATE, 'login_init cookie name')
  eq(r.cookies[1].opt.path, Constants.COOKIE_STATE_PATH, 'login_init cookie path')
  eq(r.cookies[1].opt['max-age'], Constants.CHALLENGE_TTL, 'login_init cookie max-age')
  eq(st.challenge_created.state_hash, Crypto.sha256_hex(r.cookies[1].value), 'login_init state hash')

  eq(make_auth_env({ initialized = false }):login_init().code, 409, 'login_init uninitialized -> 409')
  eq(make_auth_env({ meta_error = 'db down' }):login_init().code, 500, 'login_init db error -> 500')
  eq(make_auth_env({ create_challenge_fail = true }):login_init().code, 500, 'login_init insert error -> 500')

  -- login_init 过期 challenge 清理节流 (60s 内不重复 DELETE)
  local svc_cleanup, st_cleanup = make_auth_env({ })
  eq(svc_cleanup:login_init().code, 200, 'login_init cleanup throttle first call')
  eq(svc_cleanup:login_init().code, 200, 'login_init cleanup throttle second call')
  eq(st_cleanup.cleanup_called, 1, 'login_init cleanup throttled within interval')
  svc_cleanup._challenge_cleanup_at = os.time() - 61
  eq(svc_cleanup:login_init().code, 200, 'login_init cleanup throttle expired call')
  eq(st_cleanup.cleanup_called, 2, 'login_init cleanup after interval')

  -- login_init 刷新验证码: 传旧 nonce 时作废旧 challenge (先建新再删旧; 非法 nonce 不删除; 删除失败不影响刷新)
  local old_nonce = string.rep('a', 64)
  local svc_del, st_del = make_auth_env({ })
  eq(svc_del:login_init({ prev_nonce = old_nonce }).code, 200, 'login_init refresh code')
  eq(st_del.challenge_deleted, 1, 'login_init refresh deletes old challenge')
  eq(st_del.deleted_nonce, old_nonce, 'login_init refresh deleted nonce')
  local svc_del_bad, st_del_bad = make_auth_env({ })
  eq(svc_del_bad:login_init({ prev_nonce = 'not-a-valid-nonce' }).code, 200, 'login_init invalid prev_nonce ok')
  eq(st_del_bad.challenge_deleted, 0, 'login_init invalid prev_nonce skipped')
  local svc_del_fail, st_del_fail = make_auth_env({ create_challenge_fail = true })
  eq(svc_del_fail:login_init({ prev_nonce = old_nonce }).code, 500, 'login_init refresh create fail -> 500')
  eq(st_del_fail.challenge_deleted, 0, 'login_init refresh create fail keeps old challenge')
  local svc_del_err, st_del_err = make_auth_env({ delete_challenge_fail = true })
  eq(svc_del_err:login_init({ prev_nonce = old_nonce }).code, 200, 'login_init delete fail still ok')
  eq(st_del_err.challenge_deleted, 1, 'login_init delete fail attempted')

  -- login success
  local user = { id = 7, username = 'alice', password_hash = 'good:pw', status = 1 }
  local svc2, st2 = make_auth_env({ user = user })
  local lr = svc2:login({
    username = 'alice', password = 'pw', nonce = 'n1', state = 'st1', ip = '1.2.3.4', user_agent = 'UA',
  })
  eq(lr.code, 200, 'login success code')
  eq(st2.consumed.state_hash, Crypto.sha256_hex('st1'), 'login consumed state hash')
  eq(st2.sessions_created.user_id, 7, 'login session user_id')
  eq(st2.sessions_created.ttl, 7200, 'login session ttl')
  eq(st2.sessions_created.ip, '1.2.3.4', 'login session ip')
  eq(st2.sessions_created.user_agent, 'UA', 'login session ua')
  eq(#lr.cookies, 1, 'login sid cookie')
  eq(lr.cookies[1].name, Constants.COOKIE_SID, 'login cookie name')
  eq(lr.cookies[1].opt['max-age'], 7200, 'login cookie ttl')
  eq(#lr.clear_cookies, 1, 'login clears state cookie')
  eq(lr.clear_cookies[1].name, Constants.COOKIE_STATE, 'login clear cookie name')
  eq(st2.dummy_called, 0, 'login existing user no dummy')
  eq(#st2.login_logs, 1, 'login audit log')
  eq(st2.login_logs[1].result, 1, 'login audit success')
  eq(st2.login_logs[1].reason, 'ok', 'login audit reason')
  eq(st2.touch_login.user_id, 7, 'login touch_login user')
  eq(st2.touch_login.ip, '1.2.3.4', 'login touch_login ip')

  -- login failures
  local svc3, st3 = make_auth_env({ user = { id = 7, username = 'alice', password_hash = 'good:right', status = 1 } })
  local r3 = svc3:login({ username = 'alice', password = 'wrong', nonce = 'n', state = 's' })
  eq(r3.code, 401, 'login bad password -> 401')
  eq(r3.msg, '账号或密码错误', 'login bad password msg')
  eq(st3.login_logs[1].reason, 'bad_credentials', 'login bad password audit')
  eq(st3.login_logs[1].user_id, 7, 'login bad password user_id')
  eq(#r3.clear_cookies, 1, 'login bad password clears state')

  local svc4, st4 = make_auth_env({ })
  local r4 = svc4:login({ username = 'nobody', password = 'pw', nonce = 'n', state = 's' })
  eq(r4.code, 401, 'login unknown user -> 401')
  eq(st4.dummy_called, 1, 'login unknown user dummy verify')
  check(st4.login_logs[1].user_id == nil and st4.login_logs[1].reason == 'bad_credentials', 'login unknown user audit')

  local svc5, st5 = make_auth_env({ user = { id = 8, username = 'locked', password_hash = 'good:pw', status = 0 } })
  local r5 = svc5:login({ username = 'locked', password = 'pw', nonce = 'n', state = 's' })
  eq(r5.code, 403, 'login disabled -> 403')
  eq(st5.login_logs[1].reason, 'disabled', 'login disabled audit')
  eq(st5.user_queries, 1, 'login disabled queried once')

  local svc6, st6 = make_auth_env({ challenge_affected = 0 })
  local r6 = svc6:login({ username = 'a', password = 'p', nonce = 'n', state = 's' })
  eq(r6.code, 401, 'login replay -> 401')
  check(r6.data ~= nil and r6.data.reason == 'challenge_invalid', 'login replay reason')
  eq(st6.user_queries, 0, 'login replay no user query')

  local svc7, st7 = make_auth_env({ })
  local r7 = svc7:login({ username = 'a', password = 'p', nonce = 'n' })
  eq(r7.code, 401, 'login missing state -> 401')
  check(r7.data ~= nil and r7.data.reason == 'challenge_invalid', 'login missing state reason')
  eq(st7.challenge_consumed, 0, 'login missing state no consume')
  check(svc7:login({ username = '', password = 'p', nonce = 'n' }).code == 400, 'login missing username -> 400')
  check(svc7:login({ username = 'a', password = 'p' }).code == 400, 'login missing nonce -> 400')
  eq(st7.challenge_consumed, 0, 'login invalid params no consume')

  eq(make_auth_env({ initialized = false }):login({ username = 'a', password = 'p', nonce = 'n', state = 's' }).code, 409,
    'login uninitialized -> 409')
  eq(make_auth_env({ consume_fail = true }):login({ username = 'a', password = 'p', nonce = 'n', state = 's' }).code, 500,
    'login consume db error -> 500')
  eq(make_auth_env({ user_query_fail = true }):login({ username = 'a', password = 'p', nonce = 'n', state = 's' }).code, 500,
    'login query db error -> 500')
  eq(make_auth_env({ user = user, session_fail = true }):login({ username = 'alice', password = 'pw', nonce = 'n', state = 's' }).code, 500,
    'login session insert error -> 500')

  -- captcha enabled: 验证码摘要绑定在 challenge.state_hash, login_init 返回图片; login 一次性校验
  local Captcha = require 'admin.auth.captcha'
  local fake_captcha = Captcha({ enabled = true, length = 4 })
  fake_captcha._png = {
    random_text = function ()
      return 'ABCD'
    end,
    render = function (code)
      return 'PNG:' .. code
    end,
  }
  local cap_hash = fake_captcha:state_hash('st1', 'ABCD')
  local svc_c1, st_c1 = make_auth_env({ captcha = fake_captcha })
  local r_c1 = svc_c1:login_init()
  eq(r_c1.code, 200, 'login_init captcha code')
  eq(r_c1.data.captcha_enabled, true, 'login_init captcha enabled flag')
  eq(r_c1.data.captcha, 'data:image/png;base64,' .. Crypto.b64encode('PNG:ABCD'), 'login_init captcha image')
  eq(r_c1.data.captcha_length, 4, 'login_init captcha length')
  eq(st_c1.challenge_created.state_hash, Crypto.sha256_hex(r_c1.cookies[1].value .. ':ABCD'),
    'login_init challenge binds captcha in state hash')

  local svc_c2, st_c2 = make_auth_env({ captcha = fake_captcha, challenge_state_hash = cap_hash, user = user })
  local r_c2 = svc_c2:login({
    username = 'alice', password = 'pw', nonce = 'n1', state = 'st1', captcha = ' abcd ',
  })
  eq(r_c2.code, 200, 'login captcha success code')
  eq(st_c2.consumed.state_hash, cap_hash, 'login captcha consumes stored state hash')
  eq(#st_c2.login_logs, 1, 'login captcha success audit')

  local svc_c3, st_c3 = make_auth_env({ captcha = fake_captcha, challenge_state_hash = cap_hash, user = user })
  local r_c3 = svc_c3:login({
    username = 'alice', password = 'pw', nonce = 'n1', state = 'st1', captcha = 'WXYZ',
  })
  eq(r_c3.code, 401, 'login wrong captcha -> 401')
  eq(r_c3.msg, '验证码错误', 'login wrong captcha msg')
  check(r_c3.data ~= nil and r_c3.data.reason == 'captcha_invalid', 'login wrong captcha reason')
  eq(st_c3.user_queries, 0, 'login wrong captcha no user query')
  eq(st_c3.challenge_consumed, 1, 'login wrong captcha consumes challenge')
  eq(#st_c3.login_logs, 1, 'login wrong captcha audit')
  eq(st_c3.login_logs[1].reason, 'captcha_invalid', 'login wrong captcha audit reason')
  eq(#r_c3.clear_cookies, 1, 'login wrong captcha clears state')

  local svc_c4, st_c4 = make_auth_env({ captcha = fake_captcha })
  local r_c4 = svc_c4:login({ username = 'alice', password = 'pw', nonce = 'n1', state = 'st1' })
  eq(r_c4.code, 400, 'login missing captcha -> 400')
  eq(r_c4.msg, '请输入验证码', 'login missing captcha msg')
  eq(st_c4.challenge_consumed, 0, 'login missing captcha no consume')
  eq(st_c4.challenge_state_queries, 0, 'login missing captcha no challenge state query')

  local svc_c4b, st_c4b = make_auth_env({ captcha = fake_captcha, user = user })
  local r_c4b = svc_c4b:login({
    username = 'alice', password = 'pw', nonce = 'n1', state = 'st1', captcha = 'ABCD',
  })
  eq(r_c4b.code, 401, 'login captcha missing challenge -> 401')
  check(r_c4b.data ~= nil and r_c4b.data.reason == 'challenge_invalid', 'login captcha missing challenge reason')
  eq(st_c4b.challenge_consumed, 0, 'login captcha missing challenge no consume')

  eq(make_auth_env({ captcha = fake_captcha, challenge_state_fail = true })
    :login({ username = 'alice', password = 'pw', nonce = 'n1', state = 'st1', captcha = 'ABCD' }).code,
    500, 'login captcha state query error -> 500')

  local bad_captcha = {
    enabled = true,
    length = 4,
    generate = function ()
      return nil, 'libz missing'
    end,
  }
  eq(make_auth_env({ captcha = bad_captcha }):login_init().code, 500, 'login_init captcha generate fail -> 500')

  local off_captcha = {
    enabled = false,
    length = 4,
    generate = function ()
      error('should not generate captcha')
    end,
    verify_state = function ()
      error('should not verify captcha')
    end,
  }
  local svc_c5, st_c5 = make_auth_env({ captcha = off_captcha, user = user })
  local r_c5 = svc_c5:login_init()
  eq(r_c5.code, 200, 'login_init captcha disabled code')
  eq(r_c5.data.captcha_enabled, false, 'login_init captcha disabled flag')
  check(r_c5.data.captcha == nil, 'login_init captcha disabled omits image')
  eq(st_c5.challenge_created.state_hash, Crypto.sha256_hex(r_c5.cookies[1].value),
    'login_init captcha disabled plain state hash')
  local r_c6 = svc_c5:login({ username = 'alice', password = 'pw', nonce = 'n1', state = 'st1' })
  eq(r_c6.code, 200, 'login captcha disabled skips verify')

  -- logout
  local svc8, st8 = make_auth_env({ })
  local or1 = svc8:logout('sid-raw')
  eq(or1.code, 200, 'logout code')
  eq(or1.data, true, 'logout data')
  eq(st8.revoked, Crypto.sha256_hex('sid-raw'), 'logout revokes sid hash')
  eq(or1.clear_cookies[1].name, Constants.COOKIE_SID, 'logout clears sid')
  eq(or1.clear_cookies[1].path, '/', 'logout clear sid path')
  local svc9, st9 = make_auth_env({ })
  eq(svc9:logout(nil).code, 200, 'logout idempotent without sid')
  check(st9.revoked == nil, 'logout no sid no revoke')

  -- me
  local me = svc8:me({
    id = 1, username = 'admin', nickname = '管理员', avatar = '/a.png', email = 'a@b.c',
    roles = { { id = 1, code = 'admin', name = '超级管理员' } },
    permissions = { 'p1', 'p2' },
    is_super = true,
  })
  eq(me.code, 200, 'me code')
  eq(me.data.user.id, 1, 'me user id')
  eq(me.data.user.roles[1].code, 'admin', 'me role code')
  eq(#me.data.user.permissions, 2, 'me permissions')
  eq(me.data.user.permissions[2], 'p2', 'me permission value')
  eq(me.data.user.is_super, true, 'me is_super')
  eq(getmetatable(me.data.user.roles), ccjson.Array, 'me roles array meta')
  eq(getmetatable(me.data.user.permissions), ccjson.Array, 'me permissions array meta')
end

-- ── 7. Session ──────────────────────────────────────────────────────────
do
  local state = { renewed = nil, calls = { } }
  local auth_repo = {
    find_session_user = function (_, sid_hash)
      state.calls[#state.calls + 1] = 'find_session_user'
      if state.find_error then
        return nil, state.find_error
      end
      if sid_hash == Crypto.sha256_hex('good') then
        return { { id = 7, username = 'alice', nickname = 'A', avatar = '/a', email = 'a@b.c' } }
      end
      return { }
    end,
    renew_session = function (_, sid_hash, ttl)
      state.renewed = { sid_hash = sid_hash, ttl = ttl }
      if state.renew_error then
        return nil, state.renew_error
      end
      return { affected_rows = 1 }
    end,
  }
  local rbac = {
    roles_by_user = function (_, user_id)
      state.calls[#state.calls + 1] = 'roles_by_user'
      if state.roles_error then
        return nil, state.roles_error
      end
      if state.roles then
        return state.roles
      end
      return { { id = 2, code = 'operator', name = '操作员', is_super = 0 } }
    end,
    all_permissions = function ()
      state.calls[#state.calls + 1] = 'all_permissions'
      return { { code = 'p:all1' }, { code = 'p:all2' }, { code = '' } }
    end,
    permissions_by_user = function (_, user_id)
      state.calls[#state.calls + 1] = 'permissions_by_user'
      return { { code = 'p:user1' } }
    end,
  }
  local config = { session_ttl = 1800 }
  local session = Session({ auth = auth_repo, rbac = rbac, config = config })

  check(session:check_session(nil) == nil, 'check_session nil')
  check(session:check_session('') == nil, 'check_session empty')
  local user = session:check_session('good')
  check(user ~= nil and user.id == 7, 'check_session valid user')
  eq(user.sid_hash, Crypto.sha256_hex('good'), 'check_session sid hash')
  eq(state.renewed.ttl, 1800, 'check_session renew ttl')
  eq(state.renewed.sid_hash, Crypto.sha256_hex('good'), 'check_session renew sid hash')
  check(session:check_session('bad') == nil, 'check_session invalid')

  state.find_error = 'db down'
  local uerr, err = session:check_session('good')
  check(uerr == nil and err == 'db down', 'check_session db error')
  state.find_error = nil

  state.renew_error = 'renew fail'
  check(session:check_session('good') ~= nil, 'check_session renew failure tolerated')
  state.renew_error = nil

  -- authenticate super
  state.roles = { { id = 1, code = 'admin', name = '超管', is_super = 1 } }
  local super = session:authenticate('good')
  check(super ~= nil and super.is_super == true, 'authenticate super flag')
  eq(super.permission_set['p:all1'], true, 'authenticate super permission set')
  eq(#super.permissions, 2, 'authenticate super permissions')
  eq(super.roles[1].code, 'admin', 'authenticate role')

  -- authenticate normal
  state.roles = nil
  local normal = session:authenticate('good')
  check(normal ~= nil and normal.is_super == false, 'authenticate normal flag')
  eq(normal.permission_set['p:user1'], true, 'authenticate normal permission set')
  eq(normal.permission_set['p:all1'], nil, 'authenticate normal no all permissions')

  -- role query error
  state.roles_error = 'rbac down'
  local ruser, rerr = session:authenticate('good')
  check(ruser == nil and rerr == 'rbac down', 'authenticate role query error')
  state.roles_error = nil
end

-- ── 8. MenuService ──────────────────────────────────────────────────────
do
  local rows = {
    { id = 1, parent_id = 0, code = 'sys', name = '系统', perm_type = 1, sort = 1, status = 1, visible = 1 },
    { id = 2, parent_id = 1, code = 'sys:user', name = '用户', perm_type = 2, href = '/view/user', sort = 2, status = 1, visible = 1 },
  }
  local svc = MenuService({
    rbac = {
      menu_rows = function ()
        return rows
      end,
    },
  })
  local r = svc:menu({ permission_set = { }, is_super = true })
  eq(r.code, 200, 'menu service code')
  eq(#r.data, 2, 'menu service roots (home + tree)')
  eq(r.data[1].id, 'home', 'menu service fixed home id')
  eq(r.data[1].title, '首页', 'menu service fixed home title')
  eq(r.data[1].href, 'view/dashboard/index.html', 'super home view')
  eq(getmetatable(r.data), ccjson.Array, 'menu service roots array meta')
  eq(getmetatable(r.data[1].children), ccjson.Array, 'home children array meta')
  eq(r.data[2].children[1].id, 2, 'menu service child')

  -- 普通用户: 首页固定指向通用首页, 业务菜单仍按权限码过滤
  local user_res = svc:menu({
    permission_set = { sys = true, ['sys:user'] = true }, is_super = false,
  })
  eq(user_res.data[1].id, 'home', 'user menu fixed home id')
  eq(user_res.data[1].href, 'view/dashboard/home.html', 'user home view')
  eq(#user_res.data, 2, 'user menu includes filtered tree')
  eq(user_res.data[2].id, 1, 'user menu tree root')

  -- 非超管拥有 dashboard:view 权限时首页指向管理员仪表盘
  local admin_perm_res = svc:menu({
    permission_set = { ['dashboard:view'] = true }, is_super = false,
  })
  eq(admin_perm_res.data[1].href, 'view/dashboard/index.html', 'dashboard:view home view')
  eq(#admin_perm_res.data, 1, 'no visible tree for dashboard:view only')

  local svc2 = MenuService({
    rbac = {
      menu_rows = function ()
        return nil, 'db down'
      end,
    },
  })
  eq(svc2:menu({ permission_set = { }, is_super = true }).code, 500, 'menu service query error -> 500')
end

-- ── HTTP 测试替身 ───────────────────────────────────────────────────────
local function new_server()
  local s = { routes = { }, map = { } }
  function s:use(path, handler)
    self.routes[#self.routes + 1] = { path = path, handler = handler }
    self.map[path] = handler
  end
  function s:enable_cors(opt)
    self.cors = opt
    return self
  end
  function s:enable_timing(origin)
    self.timing = true
    self.timing_origins = origin
    return self
  end
  return s
end

local function new_res()
  local r = { status = 200, headers = { }, cookies = { }, sent = false, body = nil }
  function r:append(k, v)
    self.headers[k] = v
  end
  function r:set_cookie(name, value, opt)
    self.cookies[#self.cookies + 1] = { name = name, value = value, opt = opt }
  end
  function r:json(tab)
    self.body = tab
    self.headers['Content-Type'] = 'application/json; charset=utf-8'
    self.sent = true
  end
  function r:throw(code, body)
    self.status = code
    self.body = body
    self.sent = true
  end
  function r:html(html)
    self.body = html
    self.headers['Content-Type'] = 'text/html; charset=utf-8'
    self.sent = true
  end
  function r:issend()
    return self.sent
  end
  return r
end

local function new_req(opt)
  opt = opt or { }
  local headers = { }
  for k, v in pairs(opt.headers or { }) do
    headers[k] = v
  end
  local r = {
    _method = opt.method or 'GET',
    _path = opt.path or '/',
    _headers = headers,
    _body = opt.body,
    _args = opt.args,
    _ip = opt.ip or '127.0.0.1',
  }
  function r:get_method()
    return self._method
  end
  function r:get_path()
    return self._path
  end
  function r:get_header(key)
    if key then
      return self._headers[key]
    end
    return self._headers
  end
  function r:get_body()
    return self._body
  end
  function r:get_args()
    return self._args
  end
  function r:get_ip()
    return self._ip
  end
  return r
end

local json_headers = {
  ['X-Requested-With'] = 'XMLHttpRequest',
  Host = '127.0.0.1:8080',
  Origin = 'http://127.0.0.1:8080',
}

local function decode_body(res)
  if type(res.body) == 'string' then
    local ok, tab = pcall(ccjson.decode, res.body)
    if ok and type(tab) == 'table' then
      return tab
    end
  end
  return nil
end

-- ── 9. Router ───────────────────────────────────────────────────────────
do
  local server = new_server()
  local called = false
  Router.json(server, '/t', { 'GET', 'POST' }, function (req, res, method)
    called = true
    Response.ok(res, { method = method })
  end)

  local res = new_res()
  server.map['/t'](new_req({ method = 'DELETE', path = '/t' }), res)
  eq(res.status, 405, 'router json 405')
  eq(res.headers.Allow, 'GET, POST', 'router json Allow')
  eq(decode_body(res).code, 405, 'router json 405 code')
  check(called == false, 'router json 405 not called')

  local res2 = new_res()
  server.map['/t'](new_req({ method = 'GET', path = '/t' }), res2)
  check(called == true, 'router json allowed method called')
  eq(res2.body.data.method, 'GET', 'router json passes method')

  local pserver = new_server()
  Router.page(pserver, '/p', function (req, res)
    Response.text(res, 200, 'ok')
  end)
  local pres = new_res()
  pserver.map['/p'](new_req({ method = 'POST', path = '/p' }), pres)
  eq(pres.status, 405, 'router page 405')
  eq(pres.headers.Allow, 'GET', 'router page Allow')
  eq(pres.body, 'Method Not Allowed', 'router page 405 text')

  -- handler 异常 -> 500 JSON
  local eserver = new_server()
  Router.json(eserver, '/e', { 'GET' }, function ()
    error('boom')
  end)
  local eres = new_res()
  eserver.map['/e'](new_req({ method = 'GET', path = '/e' }), eres)
  eq(eres.status, 500, 'router handler error -> 500')
  eq(decode_body(eres).code, 500, 'router handler error json')

  -- Security.check_post: 同源 / 可信跨源白名单 / 非白名单
  local same_post = new_req({
    method = 'POST', path = '/x',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://127.0.0.1:8080',
    },
  })
  check(Security.check_post(same_post) == true, 'security same origin POST ok')

  local cross_post = new_req({
    method = 'POST', path = '/x',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://127.0.0.1:8000',
    },
  })
  local cross_ok, cross_code = Security.check_post(cross_post)
  check(cross_ok == false and cross_code == 403, 'security cross origin denied without whitelist')
  check(Security.check_post(cross_post, { ['http://127.0.0.1:8000'] = true }) == true,
    'security cross origin allowed by whitelist')

  local cross_no_xrw = new_req({
    method = 'POST', path = '/x',
    headers = { Host = '127.0.0.1:8080', Origin = 'http://127.0.0.1:8000' },
  })
  check(Security.check_post(cross_no_xrw, { ['http://127.0.0.1:8000'] = true }) == false,
    'security whitelist still requires X-Requested-With')

  local other_cross = new_req({
    method = 'POST', path = '/x',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://evil.example',
    },
  })
  check(Security.check_post(other_cross, { ['http://127.0.0.1:8000'] = true }) == false,
    'security non-whitelisted origin denied')
end

-- ── 10. Api 路由 ────────────────────────────────────────────────────────
local function make_api_deps()
  local calls = { }
  local results = { }
  local deps = {
    bootstrap = {
      init_status = function ()
        calls.init_status = (calls.init_status or 0) + 1
        return results.init_status or Result.ok({ initialized = false })
      end,
      init_admin = function (_, body)
        calls.init_admin = body
        return results.init_admin or Result.ok({ username = body.username })
      end,
    },
    auth = {
      login_init = function ()
        calls.login_init = (calls.login_init or 0) + 1
        return results.login_init or Result.ok({ nonce = 'n' })
      end,
      login = function (_, input)
        calls.login = input
        return results.login or Result.ok({ })
      end,
      me = function (_, user)
        calls.me = user
        return Result.ok({ user = { id = user.id } })
      end,
      logout = function (_, sid)
        calls.logout = { sid = sid }
        return Result.ok(true)
      end,
    },
    menu = {
      menu = function (_, user)
        calls.menu = user
        return Result.ok({ { id = 'home', title = '首页' } })
      end,
    },
    settings = {
      site_info = function (_, user)
        calls.site_info = user
        return Result.ok({ site_name = 'Demo', announcement = 'hello' })
      end,
    },
    guard = {
      require_auth = function (_, req, res)
        calls.require_auth = (calls.require_auth or 0) + 1
        if results.auth_error then
          Response.fail(res, results.auth_error, '未登录或登录已过期')
          return nil
        end
        if results.auth_user == nil then
          Response.fail(res, 401, '未登录或登录已过期')
          return nil
        end
        return results.auth_user
      end,
    },
  }
  return deps, calls, results
end

do
  local deps, calls, results = make_api_deps()
  local server = new_server()
  Api.register(server, deps)

  -- 路由完整
  local expect_paths = {
    '/api/admin/init', '/api/admin/login-init', '/api/admin/login',
    '/api/admin/logout', '/api/admin/me', '/api/admin/menu', '/api/admin/bootstrap',
  }
  for i = 1, #expect_paths do
    check(server.map[expect_paths[i]] ~= nil, 'api route registered: ' .. expect_paths[i])
  end

  -- GET /init
  local res = new_res()
  server.map['/api/admin/init'](new_req({ method = 'GET', path = '/api/admin/init' }), res)
  eq(calls.init_status, 1, 'api init GET calls bootstrap')
  eq(res.status, 200, 'api init GET status')
  eq(res.body.code, 200, 'api init GET body code')
  eq(res.body.success, true, 'api init GET success')
  eq(res.body.data.initialized, false, 'api init GET data')
  eq(res.headers['Cache-Control'], 'no-store', 'api response security header')

  -- POST /init 校验来源
  local bad_res = new_res()
  server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = { Host = '127.0.0.1:8080' },
  }), bad_res)
  eq(bad_res.status, 403, 'api init POST missing XRW -> 403')
  check(calls.init_admin == nil, 'api init POST rejected before service')

  local evil_res = new_res()
  server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://evil.example',
    },
  }), evil_res)
  eq(evil_res.status, 403, 'api init POST cross origin -> 403')

  local bad_json_res = new_res()
  server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{not json',
    headers = json_headers,
  }), bad_json_res)
  eq(bad_json_res.status, 400, 'api init POST bad json -> 400')

  local post_res = new_res()
  server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = json_headers,
  }), post_res)
  eq(post_res.status, 200, 'api init POST status')
  check(calls.init_admin ~= nil and calls.init_admin.username == 'admin', 'api init POST passes body')
  eq(post_res.body.data.username, 'admin', 'api init POST response')

  local put_res = new_res()
  server.map['/api/admin/init'](new_req({ method = 'PUT', path = '/api/admin/init' }), put_res)
  eq(put_res.status, 405, 'api init PUT -> 405')
  eq(put_res.headers.Allow, 'GET, POST', 'api init PUT Allow')

  -- login-init
  local li_res = new_res()
  server.map['/api/admin/login-init'](new_req({ method = 'GET', path = '/api/admin/login-init' }), li_res)
  eq(calls.login_init, 1, 'api login-init calls service')
  eq(li_res.status, 200, 'api login-init status')
  eq(li_res.body.data.nonce, 'n', 'api login-init data')

  -- login
  results.login = Result.ok({ }, {
    { name = Constants.COOKIE_SID, value = 'sid123', opt = { path = '/', ['max-age'] = 7200 } },
  }, {
    { name = Constants.COOKIE_STATE, path = Constants.COOKIE_STATE_PATH },
  })
  local login_res = new_res()
  server.map['/api/admin/login'](new_req({
    method = 'POST', path = '/api/admin/login',
    body = '{"username":"u","password":"p","nonce":"n","captcha":"C1"}',
    ip = '9.9.9.9',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://127.0.0.1:8080',
      ['User-Agent'] = 'TestUA',
      Cookie = 'lula_admin_login_state=st123',
    },
  }), login_res)
  eq(login_res.status, 200, 'api login status')
  check(calls.login ~= nil, 'api login calls service')
  eq(calls.login.username, 'u', 'api login username')
  eq(calls.login.password, 'p', 'api login password')
  eq(calls.login.nonce, 'n', 'api login nonce')
  eq(calls.login.captcha, 'C1', 'api login captcha')
  eq(calls.login.state, 'st123', 'api login reads state cookie')
  eq(calls.login.ip, '9.9.9.9', 'api login ip')
  eq(calls.login.user_agent, 'TestUA', 'api login user agent')
  eq(#login_res.cookies, 2, 'api login writes set/clear cookies')
  eq(login_res.cookies[1].name, Constants.COOKIE_SID, 'api login set sid cookie')
  eq(login_res.cookies[1].value, 'sid123', 'api login sid cookie value')
  eq(login_res.cookies[2].name, Constants.COOKIE_STATE, 'api login clear state cookie')
  eq(login_res.cookies[2].opt['max-age'], 0, 'api login clear state max-age')

  -- login 未校验来源
  local login_bad = new_res()
  server.map['/api/admin/login'](new_req({
    method = 'POST', path = '/api/admin/login',
    body = '{"username":"u","password":"p","nonce":"n"}',
    headers = { Host = '127.0.0.1:8080' },
  }), login_bad)
  eq(login_bad.status, 403, 'api login without XRW -> 403')

  -- logout
  local logout_res = new_res()
  server.map['/api/admin/logout'](new_req({
    method = 'POST', path = '/api/admin/logout',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://127.0.0.1:8080',
      Cookie = 'lula_admin_sid=sid-abc',
    },
  }), logout_res)
  eq(logout_res.status, 200, 'api logout status')
  eq(calls.logout.sid, 'sid-abc', 'api logout passes sid')

  local logout_bad = new_res()
  server.map['/api/admin/logout'](new_req({
    method = 'POST', path = '/api/admin/logout',
    headers = { Host = '127.0.0.1:8080' },
  }), logout_bad)
  eq(logout_bad.status, 403, 'api logout without XRW -> 403')

  -- me
  local me_res = new_res()
  server.map['/api/admin/me'](new_req({ method = 'GET', path = '/api/admin/me' }), me_res)
  eq(me_res.status, 401, 'api me unauthorized -> 401')
  check(calls.me == nil, 'api me unauthorized skips service')

  results.auth_user = { id = 5, username = 'alice' }
  local me_res2 = new_res()
  server.map['/api/admin/me'](new_req({ method = 'GET', path = '/api/admin/me' }), me_res2)
  eq(me_res2.status, 200, 'api me authorized status')
  eq(calls.me.id, 5, 'api me passes user_ctx')
  eq(me_res2.body.data.user.id, 5, 'api me response')

  -- menu
  results.auth_error = 401
  local menu_res = new_res()
  server.map['/api/admin/menu'](new_req({ method = 'GET', path = '/api/admin/menu' }), menu_res)
  eq(menu_res.status, 401, 'api menu unauthorized -> 401')
  check(calls.menu == nil, 'api menu unauthorized skips service')

  results.auth_error = nil
  results.auth_user = { id = 5, username = 'alice' }
  local menu_res2 = new_res()
  server.map['/api/admin/menu'](new_req({ method = 'GET', path = '/api/admin/menu' }), menu_res2)
  eq(menu_res2.status, 200, 'api menu authorized status')
  eq(calls.menu.id, 5, 'api menu passes user_ctx')

  -- bootstrap: 一次认证聚合 user / menus / site; 与独立接口返回结构保持一致
  results.auth_user = nil
  local boot_unauth = new_res()
  server.map['/api/admin/bootstrap'](new_req({ method = 'GET', path = '/api/admin/bootstrap' }), boot_unauth)
  eq(boot_unauth.status, 401, 'api bootstrap unauthorized -> 401')

  results.auth_user = { id = 5, username = 'alice' }
  local auth_calls_before = calls.require_auth or 0
  local boot_res = new_res()
  server.map['/api/admin/bootstrap'](new_req({ method = 'GET', path = '/api/admin/bootstrap' }), boot_res)
  eq(boot_res.status, 200, 'api bootstrap authorized status')
  eq(calls.require_auth, auth_calls_before + 1, 'api bootstrap authenticates once')
  eq(boot_res.body.data.user.id, 5, 'api bootstrap user')
  eq(boot_res.body.data.menus[1].id, 'home', 'api bootstrap menus')
  eq(boot_res.body.data.site.site_name, 'Demo', 'api bootstrap site')
  eq(calls.site_info.id, 5, 'api bootstrap passes user to site')

  -- 可信跨源白名单 (Api deps.allowed_origins)
  local cors_deps, cors_calls = make_api_deps()
  cors_deps.allowed_origins = { ['http://127.0.0.1:8000'] = true }
  local cors_server = new_server()
  Api.register(cors_server, cors_deps)
  local cors_res = new_res()
  cors_server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://127.0.0.1:8000',
    },
  }), cors_res)
  eq(cors_res.status, 200, 'api whitelisted origin POST status')
  check(cors_calls.init_admin ~= nil and cors_calls.init_admin.username == 'admin',
    'api whitelisted origin POST reaches service')
  local cors_bad = new_res()
  cors_server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://evil.example',
    },
  }), cors_bad)
  eq(cors_bad.status, 403, 'api non-whitelisted origin POST denied')
end

-- ── 11. Pages 页面路由 + 真实 Guard ────────────────────────────────────
local function make_pages_server(opt)
  opt = opt or { }
  local state = { check_calls = 0 }
  local bootstrap = {
    init_status = function ()
      if opt.bootstrap_error then
        return Result.fail(500, '服务器内部错误')
      end
      return Result.ok({
        initialized = opt.initialized ~= false,
        init_token_configured = true,
      })
    end,
  }
  local session = {
    check_session = function (_, sid)
      state.check_calls = state.check_calls + 1
      if opt.session_error then
        return nil, opt.session_error
      end
      if sid == 'good' then
        return { id = 1, username = 'alice' }
      end
      return nil
    end,
    authenticate = function ()
      return nil
    end,
  }
  local config = { session_ttl = 7200, web_root = './web' }
  local guard = Guard({ session = session, bootstrap = bootstrap, config = config })
  local server = new_server()
  Pages.register(server, {
    bootstrap = bootstrap,
    guard = guard,
    config = config,
    web_root = opt.web_root or './web',
  })
  return server, state
end

do
  -- 未初始化: 入口统一跳 /init.html
  local server = make_pages_server({ initialized = false })
  for _, path in ipairs({ '/', '/index.html', '/login.html' }) do
    local res = new_res()
    server.map[path](new_req({ method = 'GET', path = path }), res)
    eq(res.status, 302, 'uninitialized ' .. path .. ' redirect status')
    eq(res.headers.Location, '/init.html', 'uninitialized ' .. path .. ' redirect location')
  end
  local init_res = new_res()
  server.map['/init.html'](new_req({ method = 'GET', path = '/init.html' }), init_res)
  eq(init_res.status, 200, 'uninitialized init.html status')
  check(type(init_res.body) == 'string' and #init_res.body > 0, 'uninitialized init.html body')
  eq(init_res.headers['Content-Type'], 'text/html; charset=utf-8', 'init.html content type')

  -- 已初始化: 未登录
  local server2, state2 = make_pages_server({ initialized = true })
  local idx_res = new_res()
  server2.map['/'](new_req({ method = 'GET', path = '/' }), idx_res)
  eq(idx_res.status, 302, 'initialized anonymous / redirect')
  eq(idx_res.headers.Location, '/login.html?redirect=%2F', 'initialized anonymous / redirect location')
  check(state2.check_calls == 1, 'index page checks session')
  check(#idx_res.cookies == 1 and idx_res.cookies[1].name == Constants.COOKIE_SID
    and idx_res.cookies[1].opt['max-age'] == 0, 'anonymous index clears sid cookie')

  local login_res = new_res()
  server2.map['/login.html'](new_req({ method = 'GET', path = '/login.html' }), login_res)
  eq(login_res.status, 200, 'login page anonymous status')
  check(type(login_res.body) == 'string' and #login_res.body > 0, 'login page body')

  -- 已初始化: 已登录
  local idx_auth = new_res()
  server2.map['/'](new_req({
    method = 'GET', path = '/', headers = { Cookie = 'lula_admin_sid=good' },
  }), idx_auth)
  eq(idx_auth.status, 200, 'authenticated index status')
  check(type(idx_auth.body) == 'string' and #idx_auth.body > 0, 'authenticated index body')
  eq(idx_auth.cookies[1].name, Constants.COOKIE_SID, 'authenticated index renews cookie')
  eq(idx_auth.cookies[1].value, 'good', 'authenticated index cookie value')
  eq(idx_auth.cookies[1].opt['max-age'], 7200, 'authenticated index cookie ttl')

  local login_auth = new_res()
  server2.map['/login.html'](new_req({
    method = 'GET', path = '/login.html', headers = { Cookie = 'lula_admin_sid=good' },
  }), login_auth)
  eq(login_auth.status, 302, 'authenticated login.html redirects')
  eq(login_auth.headers.Location, '/', 'authenticated login.html location')

  local init_auth = new_res()
  server2.map['/init.html'](new_req({ method = 'GET', path = '/init.html' }), init_auth)
  eq(init_auth.status, 302, 'initialized init.html redirects')
  eq(init_auth.headers.Location, '/login.html', 'initialized init.html location')

  -- 页面 405
  local p405 = new_res()
  server2.map['/login.html'](new_req({ method = 'POST', path = '/login.html' }), p405)
  eq(p405.status, 405, 'login page POST -> 405')
  eq(p405.headers.Allow, 'GET', 'login page POST Allow')
  eq(p405.body, 'Method Not Allowed', 'login page POST body')

  -- 旧版静态菜单禁止访问 (在线菜单由 /api/admin/menu 按角色权限返回)
  local menu_res = new_res()
  server2.map['/admin/data/menu.json'](new_req({
    method = 'GET', path = '/admin/data/menu.json',
  }), menu_res)
  eq(menu_res.status, 403, 'static menu.json -> 403')
  check(type(menu_res.body) == 'string' and menu_res.body:find('/api/admin/menu', 1, true) ~= nil,
    'static menu.json response points to api menu')
  local menu_post = new_res()
  server2.map['/admin/data/menu.json'](new_req({
    method = 'POST', path = '/admin/data/menu.json',
  }), menu_post)
  eq(menu_post.status, 405, 'static menu.json POST -> 405')

  -- 会话查询失败 -> 500
  local err_server = make_pages_server({ initialized = true, session_error = 'db down' })
  local err_res = new_res()
  err_server.map['/'](new_req({ method = 'GET', path = '/' }), err_res)
  eq(err_res.status, 500, 'page session db error -> 500')
  eq(err_res.body, '服务器内部错误', 'page session db error text')

  -- 初始化状态失败 -> 500
  local bs_server = make_pages_server({ bootstrap_error = true })
  local bs_res = new_res()
  bs_server.map['/'](new_req({ method = 'GET', path = '/' }), bs_res)
  eq(bs_res.status, 500, 'page init status error -> 500')

  -- 页面缺失 -> 404
  local miss_server = make_pages_server({ initialized = false, web_root = './web_missing_dir' })
  local miss_res = new_res()
  miss_server.map['/init.html'](new_req({ method = 'GET', path = '/init.html' }), miss_res)
  eq(miss_res.status, 404, 'missing page -> 404')
  eq(miss_res.body, '页面不存在', 'missing page text')
end

-- ── 12. 组合根 App + fake db 全链路 ─────────────────────────────────────
local noop_seed = {
  run = function ()
    return true
  end,
}

local function new_fake_db()
  local db = {
    initialized = false,
    committed = false,
    user_id = 42,
    executes = { },
  }
  function db:query(sql, ...)
    self.queries = self.queries or { }
    self.queries[#self.queries + 1] = sql
    if sql:find('FROM lula_admin_meta', 1, true) then
      if self.initialized then
        return { { lula_value = '2024-01-01T00:00:00Z' } }
      end
      return { }
    end
    if sql:find('FROM lula_admin_user WHERE username', 1, true) then
      if self.user then
        return { self.user }
      end
      return { }
    end
    if sql:find('FROM lula_admin_session s', 1, true) then
      if self.session_user then
        return { self.session_user }
      end
      return { }
    end
    if sql:find('lula_admin_user_role', 1, true) and sql:find('is_super', 1, true) then
      return { { id = 1, code = 'admin', name = '超管', is_super = 1 } }
    end
    if sql:find('lula_admin_role_permission', 1, true) then
      return { { code = 'perm:user' } }
    end
    if sql:find('SELECT code FROM lula_admin_permission WHERE status = 1', 1, true) then
      return { { code = 'perm:all' } }
    end
    if sql:find('perm_type IN (1, 2)', 1, true) then
      return { }
    end
    if sql:find('SELECT lula_state_hash FROM lula_admin_login_challenge', 1, true) then
      return { { lula_state_hash = self.challenge_state_hash or '' } }
    end
    return { }
  end
  function db:execute(sql, ...)
    local args = { ... }
    self.executes[#self.executes + 1] = sql
    if sql:find('INSERT INTO lula_admin_meta', 1, true) then
      if self.initialized then
        return nil, '{"errcode":"1062","sqlstate":"23000","severity":"ERROR","info":"Duplicate entry"}'
      end
      self.initialized = true
      return { affected_rows = 1 }
    end
    if sql:find('INSERT INTO lula_admin_login_challenge', 1, true) then
      self.challenge_state_hash = args[2] or ''
      return { affected_rows = 1 }
    end
    if sql:find('INSERT INTO lula_admin_user ', 1, true) then
      return { affected_rows = 1, last_insertid = self.user_id }
    end
    return { affected_rows = 1 }
  end
  function db:transaction(fn)
    local self_db = self
    local committed = false
    local prev_initialized = self_db.initialized
    local tx = {
      execute = function (_, sql, ...)
        return self_db:execute(sql, ...)
      end,
      commit = function ()
        committed = true
        self_db.committed = true
      end,
    }
    local ok, err = pcall(fn, tx)
    if not ok then
      if not committed then
        self_db.initialized = prev_initialized
      end
      return nil, tostring(err)
    end
    if not committed then
      self_db.initialized = prev_initialized
      return false, 'transaction rolled back: fn returned without commit'
    end
    return true
  end
  function db:is_duplicate_error(err)
    return type(err) == 'string' and err:find('1062', 1, true) ~= nil
  end
  return db
end

do
  local cfg = Config()
  cfg.init_token = 'tok'
  cfg.web_root = './web'
  local fake_password = {
    hash = function (_, pw)
      return 'hashed:' .. pw
    end,
    verify = function (_, pw, stored)
      return stored == 'hashed:' .. pw
    end,
    dummy_verify = function ()
      return false
    end,
  }
  local db = new_fake_db()
  local fake_captcha = {
    enabled = true,
    length = 4,
    generate = function ()
      return { code = 'ABCD', image = 'data:image/png;base64,AAAA' }
    end,
    state_hash = function (_, state, answer)
      return Crypto.sha256_hex(state .. ':' .. answer)
    end,
    verify_state = function (_, state, answer, stored)
      return stored == Crypto.sha256_hex(state .. ':' .. answer)
    end,
  }
  local app = Admin({
    config = cfg, db = db, password = fake_password, seed = noop_seed, captcha = fake_captcha,
  })
  local server = new_server()
  app:register(server)
  check(server.cors == nil, 'app cors disabled when origins empty')

  for _, path in ipairs({
    '/api/admin/init', '/api/admin/login-init', '/api/admin/login',
    '/api/admin/logout', '/api/admin/me', '/api/admin/menu', '/api/admin/bootstrap',
    '/', '/index.html', '/login.html', '/init.html',
  }) do
    check(server.map[path] ~= nil, 'app route registered: ' .. path)
  end

  -- 初始化状态: uninitialized
  local res = new_res()
  server.map['/api/admin/init'](new_req({ method = 'GET', path = '/api/admin/init' }), res)
  eq(res.status, 200, 'app init GET status')
  eq(res.body.data.initialized, false, 'app init GET uninitialized')

  -- 初始化: 成功
  local post_res = new_res()
  server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = json_headers,
  }), post_res)
  eq(post_res.status, 200, 'app init POST status')
  eq(post_res.body.data.username, 'admin', 'app init POST username')
  eq(db.initialized, true, 'app init POST marks initialized')
  eq(db.committed, true, 'app init POST commits transaction')

  -- 初始化: 重复 -> 409
  local dup_res = new_res()
  server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = json_headers,
  }), dup_res)
  eq(dup_res.status, 409, 'app init duplicate -> 409')
  eq(decode_body(dup_res).msg, '系统已初始化', 'app init duplicate msg')

  -- 登录 challenge + 登录 + me + menu 全链路
  local li_res = new_res()
  server.map['/api/admin/login-init'](new_req({ method = 'GET', path = '/api/admin/login-init' }), li_res)
  eq(li_res.status, 200, 'app login-init status')
  local nonce = li_res.body.data.nonce
  check(type(nonce) == 'string' and #nonce == 64, 'app login-init nonce')
  eq(li_res.body.data.captcha_enabled, true, 'app login-init captcha enabled')
  eq(li_res.body.data.captcha, 'data:image/png;base64,AAAA', 'app login-init captcha')
  check(#li_res.cookies == 1 and li_res.cookies[1].name == Constants.COOKIE_STATE, 'app login-init state cookie')
  local state_cookie = li_res.cookies[1].value

  db.user = { id = 42, username = 'admin', password_hash = 'hashed:pw', status = 1 }
  local login_res = new_res()
  server.map['/api/admin/login'](new_req({
    method = 'POST', path = '/api/admin/login',
    body = ccjson.encode({ username = 'admin', password = 'pw', nonce = nonce, captcha = 'ABCD' }),
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://127.0.0.1:8080',
      ['User-Agent'] = 'TestUA',
      Cookie = 'lula_admin_login_state=' .. state_cookie,
    },
  }), login_res)
  eq(login_res.status, 200, 'app login status')
  eq(#login_res.cookies, 2, 'app login sets sid and clears state')
  local sid_cookie = login_res.cookies[1].value
  check(type(sid_cookie) == 'string' and #sid_cookie == 64, 'app login sid cookie')
  eq(login_res.cookies[2].opt['max-age'], 0, 'app login clears state cookie')

  db.session_user = { user_id = 42, id = 42, username = 'admin', nickname = '管理员', avatar = '', email = 'a@b.c' }
  local me_res = new_res()
  server.map['/api/admin/me'](new_req({
    method = 'GET', path = '/api/admin/me',
    headers = { Cookie = 'lula_admin_sid=' .. sid_cookie },
  }), me_res)
  eq(me_res.status, 200, 'app me status')
  eq(me_res.body.data.user.username, 'admin', 'app me username')
  eq(me_res.body.data.user.is_super, true, 'app me is_super')
  eq(me_res.body.data.user.permissions[1], 'perm:all', 'app me permissions')
  check(#me_res.cookies >= 1 and me_res.cookies[#me_res.cookies].name == Constants.COOKIE_SID,
    'app me renews sid cookie')

  local menu_res = new_res()
  server.map['/api/admin/menu'](new_req({
    method = 'GET', path = '/api/admin/menu',
    headers = { Cookie = 'lula_admin_sid=' .. sid_cookie },
  }), menu_res)
  eq(menu_res.status, 200, 'app menu status')
  check(type(menu_res.body.data) == 'table', 'app menu data is table')

  local boot_res = new_res()
  server.map['/api/admin/bootstrap'](new_req({
    method = 'GET', path = '/api/admin/bootstrap',
    headers = { Cookie = 'lula_admin_sid=' .. sid_cookie },
  }), boot_res)
  eq(boot_res.status, 200, 'app bootstrap status')
  eq(boot_res.body.data.user.username, 'admin', 'app bootstrap username')
  check(type(boot_res.body.data.menus) == 'table', 'app bootstrap menus')
  eq(boot_res.body.data.site.site_name, 'Lula Admin', 'app bootstrap site_name')
  eq(boot_res.body.data.site.page_size, Constants.PAGE_DEFAULT, 'app bootstrap page_size')
  check(#boot_res.cookies >= 1 and boot_res.cookies[#boot_res.cookies].name == Constants.COOKIE_SID,
    'app bootstrap renews sid cookie')

  local logout_res = new_res()
  server.map['/api/admin/logout'](new_req({
    method = 'POST', path = '/api/admin/logout',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://127.0.0.1:8080',
      Cookie = 'lula_admin_sid=' .. sid_cookie,
    },
  }), logout_res)
  eq(logout_res.status, 200, 'app logout status')
  eq(logout_res.cookies[1].name, Constants.COOKIE_SID, 'app logout clears sid')
  eq(logout_res.cookies[1].opt['max-age'], 0, 'app logout cookie max-age 0')

  -- CORS 配置: 仅白名单 Origin 放行, CORS 与 POST 来源校验共用同一白名单
  local cors_cfg = Config()
  cors_cfg.init_token = 'tok'
  cors_cfg.cors.origins = { 'http://127.0.0.1:8000' }
  local cors_db = new_fake_db()
  local cors_app = Admin({ config = cors_cfg, db = cors_db, password = fake_password, seed = noop_seed })
  local cors_server = new_server()
  cors_app:register(cors_server)
  check(cors_server.cors ~= nil, 'app enables cors when origins configured')
  if cors_server.cors then
    eq(#cors_server.cors.origin, 1, 'app cors origin count')
    eq(cors_server.cors.origin[1], 'http://127.0.0.1:8000', 'app cors origin')
    eq(cors_server.cors.credentials, true, 'app cors credentials')
    local cors_methods = table.concat(cors_server.cors.methods, ', ')
    check(cors_methods:find('OPTIONS', 1, true) ~= nil, 'app cors allows OPTIONS preflight')
    local cors_headers = table.concat(cors_server.cors.headers, ', ')
    check(cors_headers:find('X-Requested-With', 1, true) ~= nil, 'app cors allows X-Requested-With')
  end
  local cors_ok_res = new_res()
  cors_server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://127.0.0.1:8000',
    },
  }), cors_ok_res)
  eq(cors_ok_res.status, 200, 'app whitelisted origin init POST status')
  local cors_bad_res = new_res()
  cors_server.map['/api/admin/init'](new_req({
    method = 'POST', path = '/api/admin/init',
    body = '{"initToken":"tok","username":"admin","password":"pw"}',
    headers = {
      ['X-Requested-With'] = 'XMLHttpRequest',
      Host = '127.0.0.1:8080',
      Origin = 'http://evil.example',
    },
  }), cors_bad_res)
  eq(cors_bad_res.status, 403, 'app non-whitelisted origin init POST denied')
end

-- ── 13. 请求级 Server-Timing (Timing 上下文) ──────────────────────────────
do
  Timing.set_enabled(false)
  check(Timing.is_enabled() == false, 'timing: disabled initially')

  local rec = { }
  local fake_timing_res = {
    set_timing_callback = function (_, name, cb)
      return function ()
        cb()
        rec[#rec + 1] = name
      end
    end,
  }

  local disabled_calls = 0
  local disabled_res = {
    set_timing_callback = function ()
      disabled_calls = disabled_calls + 1
      error('timing callback should not be called when disabled')
    end,
  }
  local t_off = Timing.for_request(disabled_res)
  eq(t_off:run('nosql_find', function (v) return v * 2 end, 21), 42, 'timing: disabled run result')
  eq(disabled_calls, 0, 'timing: disabled skips framework callback')

  Timing.set_enabled(true)
  check(Timing.is_enabled() == true, 'timing: enabled flag')
  local t_on = Timing.for_request(fake_timing_res)
  local a, b = t_on:run('nosql_find', function (m, n) return m + n, m * n end, 2, 5)
  eq(a, 7, 'timing: run returns first value')
  eq(b, 10, 'timing: run returns second value')
  eq(#rec, 1, 'timing: one entry recorded')
  eq(rec[1], 'nosql_find', 'timing: recorded name')

  local t_fallback = Timing.for_request({ })
  eq(t_fallback:run('x', function () return 'ok' end), 'ok', 'timing: unsupported res falls back to noop')

  -- Router.json 向 handler 传入 timing 上下文
  local routes = { }
  local fake_router_server = {
    use = function (_, path, fn)
      routes[path] = fn
    end,
  }
  local seen_timing = nil
  Router.json(fake_router_server, '/api/t', { 'GET' }, function (req, res, method, timing)
    seen_timing = timing
    local v = timing:run('service', function () return 123 end)
    Response.ok(res, { v = v })
  end)
  local rres = new_res()
  rres.set_timing_callback = fake_timing_res.set_timing_callback
  routes['/api/t'](new_req({ method = 'GET', path = '/api/t' }), rres)
  check(seen_timing ~= nil and type(seen_timing.run) == 'function', 'timing: Router.json passes context')
  eq(rres.status, 200, 'timing: router timing handler status')
  eq(#rec, 2, 'timing: router timing entry recorded')
  eq(rec[2], 'service', 'timing: router timing entry name')

  -- Router.page 同样传入 timing 上下文
  local page_routes = { }
  local fake_page_server = {
    use = function (_, path, fn)
      page_routes[path] = fn
    end,
  }
  local page_timing = nil
  Router.page(fake_page_server, '/p', function (req, res, timing)
    page_timing = timing
    Response.text(res, 200, 'ok')
  end)
  local pres = new_res()
  page_routes['/p'](new_req({ method = 'GET', path = '/p' }), pres)
  check(page_timing ~= nil and type(page_timing.run) == 'function', 'timing: Router.page passes context')

  -- App:register 按配置开启 enable_timing / Timing 全局开关
  local timing_server = new_server()
  local timing_cfg = Config()
  timing_cfg.init_token = 'tok'
  timing_cfg.web_root = './web'
  timing_cfg.http.timing = true
  timing_cfg.http.timing_origins = { 'http://127.0.0.1:8000' }
  local timing_app = Admin({ config = timing_cfg, db = new_fake_db(), password = fake_password, seed = noop_seed })
  timing_app:register(timing_server)
  eq(timing_server.timing, true, 'timing: App.register enables httpd timing')
  eq(timing_server.timing_origins[1], 'http://127.0.0.1:8000', 'timing: App.register passes origins')
  eq(Timing.is_enabled(), true, 'timing: App.register enables Timing')

  local off_server = new_server()
  local off_cfg = Config()
  off_cfg.init_token = 'tok'
  off_cfg.web_root = './web'
  local off_app = Admin({ config = off_cfg, db = new_fake_db(), password = fake_password, seed = noop_seed })
  off_app:register(off_server)
  eq(off_server.timing, nil, 'timing: App.register leaves httpd timing off by default')
  eq(Timing.is_enabled(), false, 'timing: App.register disables Timing by default')

  Timing.set_enabled(false)
end

-- ── 14. 系统管理: 参数校验 / 权限校验 / 服务层关键规则 ────────────────
do
  local Request = require "admin.http.request"
  local Validate = require "admin.core.validate"
  local UserService = require "admin.service.user"
  local RoleService = require "admin.service.role"
  local PermissionService = require "admin.service.permission"
  local SettingService = require "admin.service.setting"
  local LogService = require "admin.service.log"
  local DashboardService = require "admin.service.dashboard"

  -- Request.query / url_decode
  local q = Request.query(new_req({
    method = 'GET',
    path = '/api/admin/users?page=2&keyword=%E5%BC%A0%E4%B8%89&status=1',
  }))
  eq(q.page, '2', 'request.query page')
  eq(q.keyword, '张三', 'request.query url decode')
  eq(Request.query(new_req({ method = 'GET', path = '/x', args = { a = 'b' } })).a, 'b',
    'request.query prefers get_args')
  eq(Request.url_decode('a+b%20c'), 'a b c', 'request.url_decode')

  -- Validate 工具
  eq(Validate.int('12', 1, 100), 12, 'validate int string')
  eq(Validate.int('12.5'), nil, 'validate int reject float')
  eq(Validate.int('x'), nil, 'validate int reject text')
  eq(Validate.flag('0'), 0, 'validate flag 0')
  eq(Validate.flag(true), 1, 'validate flag true')
  eq(Validate.flag('bad'), nil, 'validate flag reject')
  eq(Validate.email('a@b.c'), true, 'validate email ok')
  eq(Validate.email('abc'), false, 'validate email bad')
  eq(Validate.email(''), true, 'validate email empty ok')
  local ids = Validate.id_list({ '2', 2, '5' })
  eq(#ids, 2, 'validate id_list dedupe')
  eq(ids[2], 5, 'validate id_list value')
  eq(Validate.id_list({ 'x' }), nil, 'validate id_list reject bad')

  -- Guard 权限校验
  local g_guard = Guard({
    session = {
      check_session = function () return nil end,
      authenticate = function () return nil end,
    },
    bootstrap = {
      init_status = function () return Result.ok({ initialized = true }) end,
    },
    config = { session_ttl = 7200 },
  })
  local perm_user = {
    id = 1, username = 'u', is_super = false,
    permission_set = { ['system:user:list'] = true },
  }
  local g1 = new_res()
  eq(g_guard:require_perm(new_req(), g1, perm_user, 'system:user:list'), true, 'guard require_perm allowed')
  local g2 = new_res()
  eq(g_guard:require_perm(new_req(), g2, perm_user, 'system:user:delete'), false, 'guard require_perm denied')
  eq(g2.status, 403, 'guard require_perm denied status')
  local g3 = new_res()
  eq(g_guard:require_perm(new_req(), g3, { is_super = true }, 'any'), true, 'guard require_perm super allowed')
  local g4 = new_res()
  eq(g_guard:require_any_perm(new_req(), g4, perm_user, { 'x', 'system:user:list' }), true,
    'guard require_any_perm allowed')
  local g5 = new_res()
  eq(g_guard:require_any_perm(new_req(), g5, perm_user, { 'x', 'y' }), false, 'guard require_any_perm denied')
  eq(g5.status, 403, 'guard require_any_perm denied status')
  local g6 = new_res()
  eq(g_guard:require_super(new_req(), g6, perm_user), false, 'guard require_super denied')
  eq(g6.status, 403, 'guard require_super denied status')
  local g7 = new_res()
  eq(g_guard:require_super(new_req(), g7, { is_super = true }), true, 'guard require_super allowed')
  local g8 = new_res()
  eq(g_guard:require_perm(new_req(), g8, nil, 'x'), false, 'guard require_perm no user')
  eq(g8.status, 401, 'guard require_perm no user status')
  local g9 = new_res()
  eq(g_guard:require_any_perm(new_req(), g9, nil, { 'x' }), false, 'guard require_any_perm no user')
  eq(g9.status, 401, 'guard require_any_perm no user status')
  local g10 = new_res()
  eq(g_guard:require_super(new_req(), g10, nil), false, 'guard require_super no user')
  eq(g10.status, 401, 'guard require_super no user status')
end

do
  -- UserService 关键规则
  local UserService = require "admin.service.user"
  local calls = { revoked = 0, revoke_keep = nil }
  local super_ctx = {
    id = 1, username = 'admin', is_super = true, permission_set = { }, sid_hash = 'sid-1',
  }
  local other_ctx = { id = 3, username = 'manager', is_super = false, permission_set = { } }
  local fake_pw = {
    hash = function (_, pw) return 'hashed:' .. pw end,
    verify = function (_, pw, stored) return stored == 'hashed:' .. pw end,
  }
  local fake_db = {
    is_duplicate_error = function () return false end,
    transaction = function (_, fn)
      local tx = { commit = function () end, execute = function () return { affected_rows = 1 } end }
      local ok, err = pcall(fn, tx)
      if not ok then return nil, tostring(err) end
      return true
    end,
  }
  local user_repo = {
    find_by_id = function (_, id)
      if id == 1 then
        return { { id = 1, username = 'admin', nickname = 'A', email = '', avatar = '', status = 1 } }
      end
      if id == 2 then
        return { { id = 2, username = 'op', nickname = 'O', email = '', avatar = '', status = 1 } }
      end
      return { }
    end,
    roles_by_user = function (_, id)
      if id == 1 then
        return { { id = 1, code = 'admin', name = '超管', is_super = 1 } }
      end
      return { }
    end,
    roles_by_users = function () return { } end,
    count_super_enabled = function () return 1 end,
    delete = function () return { affected_rows = 1 } end,
    update_status = function () return { affected_rows = 1 } end,
    update_profile = function () return { affected_rows = 1 } end,
    update_password = function () return { affected_rows = 1 } end,
    replace_roles = function () return true end,
    list = function () return { }, 0 end,
  }
  local rbac_repo = {
    list_roles = function ()
      return {
        { id = 1, code = 'admin', name = '超管', is_super = 1, status = 1 },
        { id = 2, code = 'operator', name = '操作员', is_super = 0, status = 1 },
      }
    end,
  }
  local auth_repo = {
    revoke_user_sessions = function (_, id, keep)
      calls.revoked = calls.revoked + 1
      calls.revoke_keep = keep
      return { affected_rows = 1 }
    end,
  }
  local log_repo = { write_operation = function () return { affected_rows = 1 } end }
  local setting_repo = {
    get = function (_, key)
      eq(key, Constants.SETTING_PAGE_SIZE, 'user service reads page_size setting key')
      return { { lula_key = Constants.SETTING_PAGE_SIZE, lula_value = '20' } }
    end,
  }
  local svc = UserService({
    db = fake_db, user = user_repo, rbac = rbac_repo, auth = auth_repo,
    password = fake_pw, log = log_repo, setting = setting_repo,
  })
  eq(svc:remove(super_ctx, { id = 1 }).code, 400, 'user service cannot delete self')
  eq(svc:set_status(super_ctx, { id = 1, status = 0 }).code, 400, 'user service cannot disable self')
  eq(svc:set_status(super_ctx, { id = 2, status = 0 }).code, 200, 'user service disable other ok')
  check(calls.revoked == 1, 'user service disable revokes sessions')
  eq(svc:set_status(other_ctx, { id = 1, status = 0 }).code, 400,
    'user service protect last super when disabling')
  eq(svc:remove(other_ctx, { id = 1 }).code, 400, 'user service protect last super when deleting')
  eq(svc:assign_roles(other_ctx, { id = 2, role_ids = { 1 } }).code, 403,
    'user service non-super cannot assign super role')
  eq(svc:assign_roles(super_ctx, { id = 1, role_ids = { 2 } }).code, 400,
    'user service cannot modify own roles')
  eq(svc:assign_roles(super_ctx, { id = 2, role_ids = { 2 } }).code, 200,
    'user service assign roles ok')
  eq(svc:assign_roles(super_ctx, { id = 2, role_ids = { 99 } }).code, 400,
    'user service reject unknown role')
  eq(svc:reset_password(super_ctx, { id = 2, password = '123' }).code, 400,
    'user service reset password min length')
  eq(svc:reset_password(super_ctx, { id = 2, password = 'secret1' }).code, 200,
    'user service reset password ok')
  check(calls.revoke_keep == nil, 'user service reset other keeps no session')
  eq(svc:reset_password(super_ctx, { id = 1, password = 'secret1' }).code, 200,
    'user service reset self ok')
  eq(calls.revoke_keep, 'sid-1', 'user service reset self keeps current session')
  eq(svc:update(super_ctx, { id = 2, nickname = '新昵称', email = 'op@example.com' }).code, 200,
    'user service update ok')
  eq(svc:update(super_ctx, { id = 2, email = 'bad-email' }).code, 400, 'user service update bad email')
  eq(svc:create(super_ctx, { username = 'newbie', password = '123' }).code, 400,
    'user service create weak password')
  eq(svc:create(super_ctx, { username = 'newbie', password = 'secret1', email = 'bad' }).code, 400,
    'user service create bad email')
  eq(svc:create(other_ctx, { username = 'newbie', password = 'secret1', role_ids = { 1 } }).code, 403,
    'user service non-super cannot create with super role')
  local list_res = svc:list(super_ctx, { })
  eq(list_res.code, 200, 'user service list empty query ok')
  eq(list_res.data.limit, 20, 'user service list default limit reads page_size setting')
  eq(svc:list(super_ctx, { limit = 30 }).data.limit, 30, 'user service list explicit limit wins')
end

do
  -- Paging: page_size 设置读取与回退
  local Paging = require "admin.core.paging"
  local repo = {
    get = function ()
      return { { lula_key = Constants.SETTING_PAGE_SIZE, lula_value = '20' } }
    end,
  }
  local page, limit, offset = Paging.parse({ page = 2 }, repo)
  eq(page, 2, 'paging default page')
  eq(limit, 20, 'paging default limit from setting')
  eq(offset, 20, 'paging offset with setting limit')
  eq(select(2, Paging.parse({ limit = 30 }, repo)), 30, 'paging explicit limit wins')
  eq(select(2, Paging.parse({ limit = 100 }, repo)), 100, 'paging limit at PAGE_MAX')
  eq(select(2, Paging.parse({ limit = 1000 }, repo)), Constants.PAGE_DEFAULT, 'paging over-limit falls back to default')
  eq(select(2, Paging.parse({ }, nil)), Constants.PAGE_DEFAULT, 'paging default without setting')
  local bad_repo = { get = function () return { { lula_value = '999' } } end }
  eq(select(2, Paging.parse({ }, bad_repo)), Constants.PAGE_DEFAULT, 'paging out-of-range setting fallback')
  local err_repo = { get = function () return nil, 'db down' end }
  eq(select(2, Paging.parse({ }, err_repo)), Constants.PAGE_DEFAULT, 'paging setting error fallback')
end

do
  -- RoleService 关键规则
  local RoleService = require "admin.service.role"
  local fake_db = {
    is_duplicate_error = function () return false end,
    transaction = function (_, fn)
      local tx = { commit = function () end, execute = function () return { affected_rows = 1 } end }
      local ok, err = pcall(fn, tx)
      if not ok then return nil, tostring(err) end
      return true
    end,
  }
  local calls = { replace_ids = nil }
  local rbac = {
    find_role = function (_, id)
      if id == 1 then
        return { { id = 1, code = 'admin', name = '超管', is_super = 1, status = 1 } }
      end
      if id == 2 then
        return { { id = 2, code = 'operator', name = '操作员', is_super = 0, status = 1 } }
      end
      return { }
    end,
    find_permission_by_code = function (_, code)
      if code == 'menu:home' then
        return { { id = 3, code = 'menu:home', name = '首页' } }
      end
      return { }
    end,
    user_count_by_role = function () return 3 end,
    list_permissions = function ()
      return {
        { id = 3, parent_id = 0, code = 'menu:home', name = '首页', perm_type = 2 },
        { id = 10, parent_id = 1, code = 'menu:system', name = '系统管理', perm_type = 1 },
        { id = 80, parent_id = 10, code = 'menu:system:user', name = '用户管理', perm_type = 2 },
        { id = 8001, parent_id = 80, code = 'system:user:list', name = '用户列表', perm_type = 3 },
        { id = 8101, parent_id = 80, code = 'system:role:list', name = '角色列表', perm_type = 3 },
      }
    end,
    permissions_by_role = function () return { { permission_id = 80 } } end,
    replace_role_permissions = function (_, _tx, _role_id, ids)
      calls.replace_ids = ids
      return true
    end,
    delete_role = function () return { affected_rows = 1 } end,
    create_role = function () return { last_insertid = 5 } end,
    update_role = function () return { affected_rows = 1 } end,
    list_roles = function () return { } end,
    all_role_permissions = function () return { } end,
  }
  local svc = RoleService({
    db = fake_db, rbac = rbac,
    log = { write_operation = function () return { affected_rows = 1 } end },
  })
  local super_ctx = { id = 1, username = 'admin', is_super = true }
  local normal_ctx = {
    id = 2, username = 'op', is_super = false,
    permission_set = {
      ['menu:system'] = true, ['menu:system:user'] = true, ['system:user:list'] = true,
    },
  }
  eq(svc:list(super_ctx).code, 200, 'role service list ok')
  eq(svc:remove(super_ctx, { id = 1 }).code, 400, 'role service cannot delete super role')
  eq(svc:remove(super_ctx, { id = 2 }).code, 400, 'role service reject delete role with users')
  eq(svc:create(normal_ctx, { code = 'x_role', name = 'X', is_super = 1 }).code, 403,
    'role service non-super cannot create super role')
  eq(svc:create(super_ctx, { code = '1bad', name = 'X' }).code, 400, 'role service code pattern')
  eq(svc:create(super_ctx, { code = 'auditor', name = '审计员' }).code, 200, 'role service create ok')
  check(calls.replace_ids ~= nil and #calls.replace_ids == 1 and calls.replace_ids[1] == 3,
    'role service create binds builtin home perm')
  eq(svc:update(super_ctx, { id = 1, name = '超管', status = 0, is_super = 0 }).code, 200,
    'role service update super keeps flags')
  eq(svc:update(normal_ctx, { id = 2, name = '操作员', is_super = 1 }).code, 403,
    'role service non-super cannot set is_super')
  eq(svc:assign_permissions(super_ctx, { id = 1, permission_ids = { 8001 } }).code, 400,
    'role service cannot assign super role permissions')
  local ap = svc:assign_permissions(super_ctx, { id = 2, permission_ids = { 8001 } })
  eq(ap.code, 200, 'role service assign permissions ok')
  eq(#ap.data.permission_ids, 4, 'role service assign permissions fills ancestors and home')
  local has_home = false
  for i = 1, #ap.data.permission_ids do
    if ap.data.permission_ids[i] == 3 then
      has_home = true
    end
  end
  check(has_home, 'role service assign permissions keeps builtin home')
  eq(svc:assign_permissions(normal_ctx, { id = 2, permission_ids = { 8101 } }).code, 403,
    'role service non-super cannot grant missing perm')
  eq(svc:assign_permissions(super_ctx, { id = 2, permission_ids = { 99999 } }).code, 400,
    'role service reject unknown permission')
end

do
  -- PermissionService 关键规则
  local PermissionService = require "admin.service.permission"
  local fake_db = { is_duplicate_error = function () return false end }
  local permissions = {
    { id = 4, parent_id = 0, code = 'menu:home', name = '首页', perm_type = 2, sort = 0, visible = 0, status = 1 },
    { id = 1, parent_id = 0, code = 'menu:system', name = '系统管理', perm_type = 1, sort = 1, visible = 1, status = 1 },
    { id = 2, parent_id = 1, code = 'menu:system:user', name = '用户管理', perm_type = 2, sort = 2, visible = 1, status = 1 },
    { id = 3, parent_id = 2, code = 'system:user:list', name = '用户列表', perm_type = 3, sort = 1, visible = 0, status = 1 },
  }
  local rbac = {
    list_permissions = function () return permissions end,
    find_permission = function (_, id)
      for i = 1, #permissions do
        if permissions[i].id == id then
          return { permissions[i] }
        end
      end
      return { }
    end,
    permission_child_count = function (_, id) return id == 1 and 1 or 0 end,
    permission_role_count = function () return 0 end,
    delete_permission = function () return { affected_rows = 1 } end,
    create_permission = function () return { last_insertid = 9 } end,
    update_permission = function () return { affected_rows = 1 } end,
  }
  local svc = PermissionService({
    db = fake_db, rbac = rbac,
    log = { write_operation = function () return { affected_rows = 1 } end },
  })
  local ctx = { id = 1, username = 'admin', is_super = true }
  local tree_res = svc:tree(ctx)
  eq(tree_res.code, 200, 'permission service tree ok')
  eq(#tree_res.data.tree, 2, 'permission service tree root count')
  eq(tree_res.data.tree[1].code, 'menu:home', 'permission service tree home root')
  eq(tree_res.data.tree[2].children[1].id, 2, 'permission service tree child')
  eq(svc:remove(ctx, { id = 4 }).code, 400, 'permission service reject delete builtin home')
  eq(svc:update(ctx, {
    id = 4, parent_id = 0, name = '首页', code = 'menu:home', perm_type = 2,
  }).code, 400, 'permission service reject edit builtin home')
  eq(svc:remove(ctx, { id = 1 }).code, 400, 'permission service reject delete with children')
  eq(svc:remove(ctx, { id = 3 }).code, 200, 'permission service delete leaf ok')
  eq(svc:create(ctx, { name = 'X', code = '' }).code, 400, 'permission service validate code')
  eq(svc:create(ctx, { name = 'X', code = 'x:y', perm_type = 9 }).code, 400, 'permission service validate type')
  eq(svc:create(ctx, { name = 'X', code = 'x:y', http_method = 'DELETE' }).code, 400,
    'permission service validate http method')
  eq(svc:update(ctx, {
    id = 1, parent_id = 2, name = '系统管理', code = 'menu:system', perm_type = 1,
  }).code, 400, 'permission service reject parent cycle')
end

do
  -- SettingService 关键规则
  local SettingService = require "admin.service.setting"
  local setting_rows = {
    { lula_key = 'site_name', lula_value = 'My Admin' },
    { lula_key = 'page_size', lula_value = '20' },
  }
  local calls = { revoke = 0, cleanup_sessions = 0, cleanup_challenges = 0, clear = 0, clear_all = 0, logs = { } }
  local setting_repo = {
    all = function () return setting_rows end,
    upsert = function () return { affected_rows = 1 } end,
  }
  local auth_repo = {
    revoke_all_sessions = function (_, keep)
      calls.revoke = calls.revoke + 1
      calls.keep = keep
      return { affected_rows = 2 }
    end,
    cleanup_sessions = function ()
      calls.cleanup_sessions = calls.cleanup_sessions + 1
      return { affected_rows = 3 }
    end,
    cleanup_challenges = function ()
      calls.cleanup_challenges = calls.cleanup_challenges + 1
      return { affected_rows = 4 }
    end,
  }
  local user_repo = {
    find_auth_by_id = function ()
      return { { id = 1, password_hash = 'hashed:pw' } }
    end,
  }
  local fake_pw = {
    verify = function (_, pw, stored) return stored == 'hashed:' .. pw end,
  }
  local log_repo = {
    write_operation = function (_, user_id)
      calls.logs[#calls.logs + 1] = user_id
      return { affected_rows = 1 }
    end,
    clear_login_logs_before = function ()
      calls.clear = calls.clear + 1
      return { affected_rows = 2 }
    end,
    clear_login_logs = function ()
      calls.clear_all = calls.clear_all + 1
      return { affected_rows = 5 }
    end,
  }
  local fake_db = {
    transaction = function (_, fn)
      local tx = { commit = function () end, execute = function () return { affected_rows = 1 } end }
      local ok, err = pcall(fn, tx)
      if not ok then return nil, tostring(err) end
      return true
    end,
  }
  local svc = SettingService({
    db = fake_db, setting = setting_repo, auth = auth_repo, user = user_repo,
    password = fake_pw, log = log_repo,
  })
  local super_ctx = { id = 1, username = 'admin', is_super = true, sid_hash = 'sid' }
  local normal_ctx = { id = 2, username = 'op', is_super = false }
  local get_res = svc:get_all(super_ctx)
  eq(get_res.code, 200, 'setting service get_all ok')
  eq(#get_res.data.items, 3, 'setting service items count')
  eq(get_res.data.items[1].value, 'My Admin', 'setting service item value')
  eq(get_res.data.items[2].value, '', 'setting service default value')
  local site_info_res = svc:site_info(super_ctx)
  eq(site_info_res.code, 200, 'setting site_info ok')
  eq(site_info_res.data.site_name, 'My Admin', 'setting site_info site_name')
  eq(site_info_res.data.announcement, '', 'setting site_info default announcement')
  eq(site_info_res.data.page_size, 20, 'setting site_info page_size')
  local pub_info_res = svc:public_info()
  eq(pub_info_res.code, 200, 'setting public_info ok')
  eq(pub_info_res.data.site_name, 'My Admin', 'setting public_info site_name')
  check(pub_info_res.data.announcement == nil, 'setting public_info hides announcement')
  eq(svc:update(super_ctx, { values = { unknown = 'x' } }).code, 400, 'setting service reject unknown key')
  eq(svc:update(super_ctx, { values = { page_size = 1000 } }).code, 400, 'setting service reject int range')
  eq(svc:update(super_ctx, { values = { page_size = 'bad' } }).code, 400, 'setting service reject int text')
  eq(svc:update(super_ctx, { values = { site_name = 'New Admin', page_size = '30' } }).code, 200,
    'setting service update ok')
  eq(svc:danger_cleanup(normal_ctx, { }).code, 403, 'setting danger non-super denied')
  eq(calls.cleanup_sessions, 0, 'setting danger denied before cleanup')
  local c = svc:danger_cleanup(super_ctx, { })
  eq(c.code, 200, 'setting danger cleanup ok')
  eq(c.data.sessions, 3, 'setting danger cleanup sessions')
  eq(c.data.challenges, 4, 'setting danger cleanup challenges')
  local rv = svc:danger_revoke_sessions(super_ctx, { })
  eq(rv.code, 200, 'setting danger revoke ok')
  eq(rv.data.revoked, 2, 'setting danger revoke count')
  eq(calls.keep, 'sid', 'setting danger revoke keeps current session')
  local rv2 = svc:danger_revoke_sessions(super_ctx, { keep_current = 0 })
  eq(rv2.data.keep_current, false, 'setting danger revoke keep_current false')
  check(calls.keep == nil, 'setting danger revoke all passes nil keep')
  eq(svc:danger_clear_logs(super_ctx, { days = 3 }).code, 400,
    'setting danger clear logs min days')
  local cl = svc:danger_clear_logs(super_ctx, { days = 30 })
  eq(cl.code, 200, 'setting danger clear logs ok')
  eq(cl.data.deleted, 2, 'setting danger clear logs deleted')
  eq(cl.data.all, false, 'setting danger clear logs all flag false')
  eq(svc:danger_clear_logs(super_ctx, { all = 'bad' }).code, 400,
    'setting danger clear logs reject invalid all')
  local cl_all = svc:danger_clear_logs(super_ctx, { all = true })
  eq(cl_all.code, 200, 'setting danger clear all logs ok')
  eq(cl_all.data.deleted, 5, 'setting danger clear all logs deleted')
  eq(cl_all.data.all, true, 'setting danger clear all logs flag')
  eq(calls.clear_all, 1, 'setting danger clear all calls repo')
  check(#calls.logs > 0, 'setting danger writes audit logs')
end

do
  -- ProfileService 部分字段更新保留未传字段
  local ProfileService = require "admin.service.profile"
  local updated = nil
  local svc = ProfileService({
    user = {
      find_by_id = function ()
        return { { id = 1, username = 'admin', nickname = 'A', email = 'a@b.c', avatar = '/a.png' } }
      end,
      update_profile = function (_, id, nickname, email, avatar)
        updated = { id = id, nickname = nickname, email = email, avatar = avatar }
        return { affected_rows = 1 }
      end,
    },
    auth = {
      revoke_user_sessions = function () return { affected_rows = 1 } end,
    },
    password = {
      verify = function () return true end,
      hash = function () return 'hashed' end,
    },
    log = { write_operation = function () return { affected_rows = 1 } end },
  })
  local ctx = { id = 1, username = 'admin', sid_hash = 'sid' }
  local res = svc:update(ctx, { nickname = 'B' })
  eq(res.code, 200, 'profile service update ok')
  eq(updated.nickname, 'B', 'profile service update nickname')
  eq(updated.email, 'a@b.c', 'profile service update keeps email')
  eq(updated.avatar, '/a.png', 'profile service update keeps avatar')
end

do
  -- LogService / DashboardService
  local LogService = require "admin.service.log"
  local DashboardService = require "admin.service.dashboard"
  local log_svc = LogService({
    log = {
      login_logs = function () return { }, 0 end,
      operation_logs = function () return { }, 0 end,
    },
    setting = {
      get = function () return { { lula_key = Constants.SETTING_PAGE_SIZE, lula_value = '20' } } end,
    },
  })
  local ctx = { id = 1 }
  local login_res = log_svc:login_logs(ctx, { })
  eq(login_res.code, 200, 'log service login empty query ok')
  eq(login_res.data.limit, 20, 'log service login default limit reads page_size setting')
  eq(log_svc:operation_logs(ctx, { }).data.limit, 20, 'log service operation default limit reads page_size setting')
  eq(log_svc:login_logs(ctx, { limit = 30 }).data.limit, 30, 'log service explicit limit wins')
  eq(log_svc:login_logs(ctx, { start = 'bad' }).code, 400, 'log service bad time rejected')
  eq(log_svc:login_logs(ctx, { result = 'x' }).code, 400, 'log service bad result rejected')

  local today = os.date('!%Y-%m-%d')
  local dash = DashboardService({
    user = {
      count = function () return 5 end,
      count_enabled = function () return 4 end,
    },
    rbac = { count_roles = function () return 2 end },
    log = {
      login_stats_today = function () return { ok_count = '3', fail_count = '1' } end,
      login_stats_daily = function ()
        return { { day = today, ok_count = 2, fail_count = 1 } }
      end,
      recent_logins = function ()
        return { { id = 1, username = 'admin', ip = '127.0.0.1', result = 1, reason = 'ok', created_at = 'x' } }
      end,
    },
    setting = {
      all = function ()
        return {
          { lula_key = 'site_name', lula_value = 'Demo' },
          { lula_key = 'site_announcement', lula_value = 'hello' },
        }
      end,
    },
  })
  local res = dash:stats({ id = 1, username = 'admin' })
  eq(res.code, 200, 'dashboard service ok')
  eq(res.data.user_total, 5, 'dashboard user_total')
  eq(res.data.user_enabled, 4, 'dashboard user_enabled')
  eq(res.data.role_total, 2, 'dashboard role_total')
  eq(res.data.today_ok, 3, 'dashboard today ok')
  eq(res.data.today_fail, 1, 'dashboard today fail')
  eq(#res.data.daily, 7, 'dashboard daily 7 days')
  eq(res.data.daily[7].ok_count, 2, 'dashboard daily last day ok')
  eq(res.data.recent[1].username, 'admin', 'dashboard recent')
  eq(res.data.site_name, 'Demo', 'dashboard site_name')
  eq(res.data.announcement, 'hello', 'dashboard announcement')
end

do
  -- DashboardService: lula 并发执行与错误处理
  local DashboardService = require "admin.service.dashboard"
  local lula = require "lula"
  local active, max_active = 0, 0
  local function slow(value, err)
    return function ()
      active = active + 1
      if active > max_active then
        max_active = active
      end
      lula.sleep(2)
      active = active - 1
      return value, err
    end
  end
  local today = os.date('!%Y-%m-%d')
  local svc = DashboardService({
    user = { count = slow(5), count_enabled = slow(4) },
    rbac = { count_roles = slow(2) },
    log = {
      login_stats_today = slow({ ok_count = '3', fail_count = '1' }),
      login_stats_daily = slow({ { day = today, ok_count = 2, fail_count = 1 } }),
      recent_logins = slow({
        { id = 1, username = 'admin', ip = '127.0.0.1', result = 1, reason = 'ok', created_at = 'x' },
      }),
    },
    setting = {
      all = slow({ { lula_key = 'site_name', lula_value = 'Demo' } }),
    },
  })
  local res = svc:stats({ id = 1 })
  eq(res.code, 200, 'dashboard parallel stats ok')
  eq(res.data.user_total, 5, 'dashboard parallel user_total')
  eq(res.data.user_enabled, 4, 'dashboard parallel user_enabled')
  eq(res.data.role_total, 2, 'dashboard parallel role_total')
  eq(res.data.today_ok, 3, 'dashboard parallel today_ok')
  eq(res.data.site_name, 'Demo', 'dashboard parallel site_name')
  eq(res.data.announcement, '', 'dashboard parallel default announcement')
  check(max_active >= 2, 'dashboard parallel queries overlap (max_active=' .. tostring(max_active) .. ')')

  local err_svc = DashboardService({
    user = {
      count = function () return nil, 'db down' end,
      count_enabled = function () return 4 end,
    },
    rbac = { count_roles = function () return 2 end },
    log = {
      login_stats_today = function () return { ok_count = 0, fail_count = 0 } end,
      login_stats_daily = function () return { } end,
      recent_logins = function () return { } end,
    },
  })
  eq(err_svc:stats({ id = 1 }).code, 500, 'dashboard parallel query error -> 500')

  local throw_svc = DashboardService({
    user = {
      count = function () error('boom') end,
      count_enabled = function () return 4 end,
    },
    rbac = { count_roles = function () return 2 end },
    log = {
      login_stats_today = function () return { ok_count = 0, fail_count = 0 } end,
      login_stats_daily = function () return { } end,
      recent_logins = function () return { } end,
    },
  })
  eq(throw_svc:stats({ id = 1 }).code, 500, 'dashboard parallel query throw -> 500')
end

do
  -- 系统管理路由注册检查
  local deps, calls, results = make_api_deps()
  deps.settings = {
    public_info = function ()
      calls.site_public = (calls.site_public or 0) + 1
      return Result.ok({ site_name = 'Demo' })
    end,
    site_info = function (_, user)
      calls.site_user = user
      return Result.ok({ site_name = 'Demo', announcement = 'hello' })
    end,
  }
  local server = new_server()
  Api.register(server, deps)
  local expect_paths = {
    '/api/admin/me/update', '/api/admin/me/password',
    '/api/admin/users', '/api/admin/users/create', '/api/admin/users/update',
    '/api/admin/users/delete', '/api/admin/users/status', '/api/admin/users/password',
    '/api/admin/users/roles',
    '/api/admin/roles', '/api/admin/roles/create', '/api/admin/roles/update',
    '/api/admin/roles/delete', '/api/admin/roles/permissions',
    '/api/admin/permissions', '/api/admin/permissions/create', '/api/admin/permissions/update',
    '/api/admin/permissions/delete',
    '/api/admin/login-logs', '/api/admin/operation-logs',
    '/api/admin/site', '/api/admin/site/public', '/api/admin/dashboard/stats',
    '/api/admin/settings', '/api/admin/settings/update',
    '/api/admin/settings/danger/revoke-sessions', '/api/admin/settings/danger/cleanup',
    '/api/admin/settings/danger/clear-logs',
  }
  for i = 1, #expect_paths do
    check(server.map[expect_paths[i]] ~= nil, 'system api route registered: ' .. expect_paths[i])
  end

  -- 站点公开信息: 无需登录, 仅返回站点名称
  local pub_res = new_res()
  server.map['/api/admin/site/public'](
    new_req({ method = 'GET', path = '/api/admin/site/public' }), pub_res)
  eq(pub_res.status, 200, 'site public api status')
  eq(pub_res.body.data.site_name, 'Demo', 'site public api site_name')
  check(pub_res.body.data.announcement == nil, 'site public api hides announcement')

  -- 站点信息: 需登录, 所有已登录用户可读 (不要求权限码)
  local site_unauth_res = new_res()
  server.map['/api/admin/site'](
    new_req({ method = 'GET', path = '/api/admin/site' }), site_unauth_res)
  eq(site_unauth_res.status, 401, 'site api requires login')
  results.auth_user = { id = 7, username = 'u', is_super = false, permission_set = { } }
  local site_res = new_res()
  server.map['/api/admin/site'](
    new_req({ method = 'GET', path = '/api/admin/site' }), site_res)
  eq(site_res.status, 200, 'site api status')
  eq(site_res.body.data.site_name, 'Demo', 'site api site_name')
  eq(site_res.body.data.announcement, 'hello', 'site api announcement')

  -- 仪表盘统计接口需要 dashboard:view 权限码 (不再登录即可访问)
  local Routes = require "admin.http.routes"
  local seen_perm = nil
  local perm_server = new_server()
  Routes.register(perm_server, {
    allowed_origins = { },
    guard = {
      require_auth = function ()
        return { id = 7, username = 'u', is_super = false, permission_set = { } }
      end,
      require_perm = function (_, req, res, user, code)
        seen_perm = code
        Response.fail(res, 403, '无权限执行该操作')
        return false
      end,
    },
    dashboard = {
      stats = function ()
        error('should not be called without permission')
      end,
    },
  })
  local perm_res = new_res()
  perm_server.map['/api/admin/dashboard/stats'](
    new_req({ method = 'GET', path = '/api/admin/dashboard/stats' }), perm_res)
  eq(seen_perm, 'dashboard:view', 'dashboard stats requires dashboard:view')
  eq(perm_res.status, 403, 'dashboard stats denied without permission')
end

do
  -- Db: 空闲断开 (MySQL 4031) 会话失效标记与有限重试
  local Db = require "admin.db"
  local err4031 = '{"errcode":"4031","sqlstate":"HY000","severity":"ERROR","info":"disconnected because of inactivity"}'

  -- install_utc_session 包装 session query/execute: 4031 标记连接失效 (state=false/noretry=true)
  local fake_pool = {
    _cls = function ()
      return {
        state = true,
        connect = function () return true end,
        query = function (_, sql)
          if sql == "SET time_zone = '+00:00'" then
            return { }
          end
          return nil, err4031
        end,
        execute = function () return nil, err4031 end,
      }
    end,
  }
  local db_helper = setmetatable({ }, { __index = Db })
  db_helper:install_utc_session(fake_pool)
  local session = fake_pool._cls({ })
  eq(session:connect(), true, 'db: wrapped connect ok')
  local qrows, qerr = session:query('SELECT 1')
  check(qrows == nil and qerr == err4031, 'db: session 4031 error passed through')
  eq(session.state, false, 'db: session 4031 marks state false')
  eq(session.noretry, true, 'db: session 4031 marks noretry true')
  session.state, session.noretry = true, nil
  local erows, eerr = session:execute('SELECT ?', 1)
  check(erows == nil and eerr == err4031, 'db: session execute 4031 error passed through')
  eq(session.state, false, 'db: session execute 4031 marks state false')
  eq(session.noretry, true, 'db: session execute 4031 marks noretry true')

  -- query/execute: 4031 后丢弃旧连接并重试成功
  local calls = 0
  local retry_pool = {
    max = 2,
    query = function ()
      calls = calls + 1
      if calls == 1 then
        return nil, err4031
      end
      return { { ok = 1 } }
    end,
    execute = function ()
      calls = calls + 1
      if calls == 1 then
        return nil, err4031
      end
      return { { ok = 1 } }
    end,
  }
  local db = setmetatable({ _pool = retry_pool }, { __index = Db })
  local rows = db:query('SELECT 1')
  eq(rows[1].ok, 1, 'db: query retries after 4031')
  eq(calls, 2, 'db: query retry calls')
  calls = 0
  local erows2 = db:execute('SELECT ?', 1)
  eq(erows2[1].ok, 1, 'db: execute retries after 4031')
  eq(calls, 2, 'db: execute retry calls')

  -- 重试耗尽 / 非 4031 不重试
  local fail_calls = 0
  local fail_db = setmetatable({
    _pool = {
      max = 1,
      query = function ()
        fail_calls = fail_calls + 1
        return nil, err4031
      end,
    },
  }, { __index = Db })
  local frows, ferr = fail_db:query('SELECT 1')
  check(frows == nil and ferr == err4031, 'db: 4031 returned after retries exhausted')
  eq(fail_calls, 2, 'db: 4031 attempts bounded by pool max')

  local other_calls = 0
  local other_db = setmetatable({
    _pool = {
      max = 4,
      query = function ()
        other_calls = other_calls + 1
        return nil, '{"errcode":"1062","sqlstate":"23000","severity":"ERROR","info":"dup"}'
      end,
    },
  }, { __index = Db })
  local orows, oerr = other_db:query('SELECT 1')
  check(orows == nil and oerr ~= nil, 'db: non-4031 error returned')
  eq(other_calls, 1, 'db: non-4031 error not retried')
  eq(other_db:is_duplicate_error('{"errcode":"1062","info":"dup"}'), true, 'db: duplicate error 1062')
  eq(other_db:is_duplicate_error(err4031), false, 'db: 4031 is not duplicate error')
  eq(other_db:is_duplicate_error('plain error'), false, 'db: plain error is not duplicate error')

  -- transaction: BEGIN 前 4031 可重试; 已进入回调后不自动重试
  local tx_calls = 0
  local entered_fn = false
  local tx_db = setmetatable({
    _pool = {
      max = 2,
      transaction = function (_, fn)
        tx_calls = tx_calls + 1
        if tx_calls == 1 then
          return nil, err4031
        end
        local tx = { commit = function () return true end }
        local ok, err = pcall(fn, tx)
        if not ok then
          return nil, err
        end
        return true
      end,
    },
  }, { __index = Db })
  local tx_ok, tx_err = tx_db:transaction(function ()
    entered_fn = true
  end)
  eq(tx_ok, false, 'db: transaction without commit returns false')
  check(tx_err ~= nil, 'db: transaction without commit message')
  eq(tx_calls, 2, 'db: transaction retried after BEGIN-stage 4031')
  check(entered_fn == true, 'db: transaction callback ran after retry')

  local fn_calls = 0
  local fn_tx_calls = 0
  local fn_db = setmetatable({
    _pool = {
      max = 2,
      transaction = function (_, fn)
        fn_tx_calls = fn_tx_calls + 1
        local tx = { commit = function () return true end }
        local ok, err = pcall(fn, tx)
        if not ok then
          return nil, err
        end
        return nil, err4031
      end,
    },
  }, { __index = Db })
  local fn_ok, fn_err = fn_db:transaction(function ()
    fn_calls = fn_calls + 1
  end)
  check(fn_ok == nil and fn_err == err4031, 'db: transaction error after fn entered returned')
  eq(fn_tx_calls, 1, 'db: transaction not retried after fn entered')
  eq(fn_calls, 1, 'db: transaction fn called once')
end

print(string.format('admin_test: %d passed, %d failed', passed, failed))
if not _G.__LULA_ADMIN_TEST_EMBEDDED then
  os.exit(failed > 0 and 1 or 0)
end
return passed, failed
