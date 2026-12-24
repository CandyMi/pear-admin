-- lualib/admin/db.lua — lula_admin 数据库封装类 (Lua.Admin.Db, MySQL 连接池 + UTC 会话)
--
-- 对 database.mysql 的薄封装:
--   - db:query(sql, ...)     → 行数组; 带参数时走预处理绑定(?), 无参数走原始 query
--   - db:execute(stmt, ...)  → { affected_rows, last_insertid, ... } (失败 nil, err)
--   - db:transaction(fn)     → fn(tx) 内必须显式 tx:commit() 才提交; 未提交自动回滚
--                              返回 true(已提交) / false(未提交已回滚) / nil, err(出错已回滚)
--   - db:connect() / db:close()
--   - db:is_duplicate_error(err) → 是否 MySQL 唯一键冲突 (1062)
--
-- UTC 会话: 每个新建连接建连成功后执行 SET time_zone = '+00:00'。
-- 注意 lula 的 db:on_connect 只在连接池"从空到非空"时执行一次 (见 database/base/init.lua),
-- 扩容出的新连接不会重复执行; time_zone 是连接级会话变量, 必须每个连接都设置,
-- 因此这里包装连接池的建连构造器 (pool._cls), 在每个 session:connect() 成功后执行一次。
--
-- 连接失败不无限重试: pool:noretry() 让 DB 不可用时立即返回错误, 由 HTTP 层转 500。
-- 空闲连接保活与失效重试:
--   - 启用连接池心跳 (lula heartbeat, 默认 30s 空闲 ping), 避免 MySQL wait_timeout 断开空闲连接;
--   - 若服务端仍返回 4031 (ER_CLIENT_INTERACTION_TIMEOUT, 空闲超时断开), 包装 session 标记连接失效
--     (state=false/noretry=true 让连接池丢弃该连接), 并在 query/execute 层做有限次数重试;
--   - transaction 仅在尚未进入回调 (BEGIN 阶段) 且为 4031 时重试, 已执行回调后不自动重试。
-- 失败返回 (nil, err), 不抛异常。
-- 用法: local Db = require "admin.db"; local db = Db(cfg.db); db:connect()

local MySQL = require "database.mysql"
local ccjson = require "ccjson"
local class = require "class"

local type, select, tostring, tonumber = type, select, tostring, tonumber
local pcall = pcall

-- 查询失败时丢弃失效连接并重试的最大次数 (只针对 4031 空闲断开, 语句未服务端执行, 可安全重试)
local MAX_IDLE_RETRY_ATTEMPTS = 16

---comment 提取 MySQL 错误 JSON 中的 errcode (非法 JSON/普通字符串返回 nil)
---@param err any
---@return string?
local function mysql_errcode(err)
  if type(err) ~= 'string' then
    return nil
  end
  local ok, tab = pcall(ccjson.decode, err)
  if ok and type(tab) == 'table' and tab.errcode ~= nil then
    return tostring(tab.errcode)
  end
  return err:match('"errcode":"(%d+)"')
end

---comment 是否为空闲超时被服务端断开 (MySQL 4031, 语句未执行)
---@param err any
---@return boolean
local function is_idle_disconnect_error(err)
  return mysql_errcode(err) == '4031'
end

---comment 包装 session 的 query/execute: 收到 4031 时标记连接失效, 交由连接池丢弃并重试
---@param session table
local function wrap_idle_disconnect(session)
  local raw_query = session.query
  if type(raw_query) == 'function' then
    session.query = function (self, ...)
      local ret, err = raw_query(self, ...)
      if is_idle_disconnect_error(err) then
        self.state = false
        self.noretry = true
      end
      return ret, err
    end
  end
  local raw_execute = session.execute
  if type(raw_execute) == 'function' then
    session.execute = function (self, ...)
      local ret, err = raw_execute(self, ...)
      if is_idle_disconnect_error(err) then
        self.state = false
        self.noretry = true
      end
      return ret, err
    end
  end
end

---@class Lua.Admin.Db
---@field private _pool Lua.Database.MySQL @MySQL 连接池 (database.mysql 实例)
local Db = class.class('Lua.Admin.Db')

---comment 构造 (ctor 模板: 公共状态初始化后调 init)
---@param opt? Lua.Admin.DbConfig
function Db:ctor(opt)
  self:init(opt)
end

---comment 为连接池的每个新建连接注入 UTC 会话设置 (内部步骤, 亦供单测直接验证)
--- 覆写 pool._cls 的构造器: 每次 dbcreate 调 cls(opt) 得到 session 后, 覆写实例的 connect,
--- 在原始 connect 成功后执行 SET time_zone = '+00:00'; 失败则视为建连失败(该连接不入池)。
--- 注意: 用普通函数覆写 pool._cls (lula 的 dbcreate 直接以 `cls(opt)` 调用), 不引入额外元表。
---@param pool table @连接池对象 (需有 _cls 构造器字段)
function Db:install_utc_session(pool)
  local raw_cls = pool._cls
  if not raw_cls then
    return
  end
  ---@diagnostic disable-next-line: inject-field
  pool._cls = function (opt)
    local session = raw_cls(opt)
    wrap_idle_disconnect(session)
    local raw_connect = session.connect
    session.connect = function (self, ...)
      -- 原始 connect 成功返回 true (单值), 失败返回 false/nil, err
      local ok, connected, err = raw_connect(self, ...)
      if not ok then
        return ok, connected, err
      end
      local ret, qerr = self:query("SET time_zone = '+00:00'")
      if not ret then
        return false, qerr or '[lua_admin db]: SET time_zone failed'
      end
      return ok, connected, err
    end
    return session
  end
end

---comment 创建连接池并安装 UTC 会话注入 (不自动连接; 启动时调用 db:connect(), 或首次使用时惰性建连)
---@param opt? Lua.Admin.DbConfig
function Db:init(opt)
  opt = opt or { }
  local pool = MySQL({
    host = opt.host or '127.0.0.1',
    port = opt.port or 3306,
    database = opt.database or 'lula_admin',
    username = opt.username or 'root',
    password = opt.password or '',
    max = opt.max or 4,
    charset = 'utf8mb4',
    read_timeout = opt.read_timeout or 5000,
  })
  self:install_utc_session(pool)
  -- DB 不可用时立即失败, 不让请求协程在连接池里无限等待
  pool:noretry()
  self._pool = pool
  -- 启用连接池空闲心跳 (lula heartbeat): 周期性 ping 避免 MySQL wait_timeout 断开空闲连接
  if type(pool.heartbeat) == 'function' then
    pool:heartbeat()
  end
end

---comment 启动时建立首个连接 (会触发 UTC 会话设置)
---@return boolean? ok, string? err
function Db:connect()
  local ok, err = self._pool:connect()
  if not ok then
    return nil, err
  end
  return true
end

---comment 关闭连接池
function Db:close()
  pcall(self._pool.close, self._pool)
end

---comment 执行连接池调用; 遇到 4031 空闲断开时丢弃失效连接并有限重试
--- 最多尝试次数受连接池上限约束 (封顶 MAX_IDLE_RETRY_ATTEMPTS + 1), 避免配置异常时无限循环。
---@param mode string @'query' | 'execute'
---@param sql string
---@param ... any
---@return any, string?
function Db:_pool_call(mode, sql, ...)
  local max_conn = tonumber(self._pool.max) or 1
  local max_attempts = math.min(max_conn, MAX_IDLE_RETRY_ATTEMPTS) + 1
  local attempt = 1
  while true do
    local ret, err
    if mode == 'execute' then
      ret, err = self._pool:execute(sql, ...)
    else
      ret, err = self._pool:query(sql)
    end
    if not is_idle_disconnect_error(err) or attempt >= max_attempts then
      return ret, err
    end
    attempt = attempt + 1
  end
end

---comment 查询: 返回行数组
--- 传了绑定参数时走预处理语句 (execute 对 SELECT 返回行数组), 否则走原始 query。
---@param sql string
---@param ... any @`?` 绑定参数
---@return table? rows, string? err
function Db:query(sql, ...)
  if select('#', ...) > 0 then
    return self:_pool_call('execute', sql, ...)
  end
  return self:_pool_call('query', sql)
end

---comment 执行写入/更新语句
---@param stmt string
---@param ... any @`?` 绑定参数
---@return table? result, string? err @result: { affected_rows, last_insertid, ... }
function Db:execute(stmt, ...)
  return self:_pool_call('execute', stmt, ...)
end

---comment 事务: fn(tx) 内必须显式 tx:commit() 才提交, 未提交自动回滚
---@param fn fun(tx:Lua.Database.Transaction.Session):...
---@return boolean? ok, string? err @true=已提交; false=fn 正常返回但未提交(已回滚); nil, err=出错已回滚
function Db:transaction(fn)
  local max_conn = tonumber(self._pool.max) or 1
  local max_attempts = math.min(max_conn, MAX_IDLE_RETRY_ATTEMPTS) + 1
  local attempt = 1
  while true do
    local committed = false
    local entered = false
    local ok, info = self._pool:transaction(function (tx)
      entered = true
      local raw_commit = tx.commit
      tx.commit = function (self)
        local ret = raw_commit(self)
        committed = true
        return ret
      end
      return fn(tx)
    end)
    if ok then
      if not committed then
        return false, 'transaction rolled back: fn returned without commit'
      end
      return true
    end
    -- fn 抛错 / BEGIN/ROLLBACK 失败: 仅当尚未进入回调且为 4031 空闲断开 (BEGIN 未执行) 时重试
    if not entered and is_idle_disconnect_error(info) and attempt < max_attempts then
      attempt = attempt + 1
    else
      return nil, info
    end
  end
end

---comment 判断 MySQL 错误是否为唯一键冲突 (ER_DUP_ENTRY = 1062)
--- lula 的 MySQL 错误是 JSON 字符串: {"errcode":"1062","sqlstate":"23000","severity":"ERROR","info":"..."}
---@param err any
---@return boolean
function Db:is_duplicate_error(err)
  return mysql_errcode(err) == '1062'
end

return class.module('Lua.Admin.Db', Db)
