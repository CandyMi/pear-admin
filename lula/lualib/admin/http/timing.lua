-- lualib/admin/http/timing.lua — 请求级 Server-Timing 分段计时 (Lua.Admin.Http.Timing)
--
-- 需同时满足: 配置 http.timing=true (App:register 会调用 httpd enable_timing 并打开本模块开关),
-- 且响应对象支持 set_timing_callback (lua httpd 默认支持)。未开启时 for_request 返回 no-op,
-- 阶段函数直接执行, 不产生计时开销。
-- 用法:
--   local timing = Timing.for_request(res)
--   local rows = timing:run('nosql_find', function () return repo:find(q) end)
-- 阶段名使用固定的小写 ASCII 名称 (如 nosql_find / db_update / build), 不要拼入用户输入。

local Timing = { }

local enabled = false
local unpack = table.unpack or unpack
local select = select

---comment 打包多返回值 (保留 nil 元素数量)
local function pack(...)
  return { n = select('#', ...), ... }
end

local noop = { }

---comment 未开启计时时的空实现: 直接执行函数, 不触碰框架响应对象
---@param name string
---@param fn fun(...):...
---@return ...
function noop:run(name, fn, ...)
  return fn(...)
end

---@class Lua.Admin.Http.TimingContext
---@field res Lua.Httpd.Server.Response
local Context = { }

---comment 包裹一个耗时阶段: 执行 fn(...) 并把 `name; dur=<ms>` 记录到 Server-Timing
---@param name string @Server-Timing 阶段名
---@param fn fun(...):...
---@return ...
function Context:run(name, fn, ...)
  local args = pack(...)
  local rets = pack()
  local timed = self.res:set_timing_callback(name, function ()
    rets = pack(fn(unpack(args, 1, args.n)))
  end)
  timed()
  return unpack(rets, 1, rets.n)
end

---comment 设置全局开关 (由 App:register 按配置调用)
---@param v boolean
function Timing.set_enabled(v)
  enabled = v == true
end

---comment 是否已开启分段计时
---@return boolean
function Timing.is_enabled()
  return enabled
end

---comment 为当前请求创建计时上下文 (未开启或响应对象不支持时返回 no-op)
---@param res Lua.Httpd.Server.Response
---@return Lua.Admin.Http.TimingContext|table
function Timing.for_request(res)
  if not enabled then
    return noop
  end
  if type(res) ~= 'table' or type(res.set_timing_callback) ~= 'function' then
    return noop
  end
  return setmetatable({ res = res }, { __index = Context })
end

return Timing
