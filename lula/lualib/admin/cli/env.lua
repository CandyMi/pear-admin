-- lula/lualib/admin/cli/env.lua — runtime / 源码 / 前端目录定位 (不写死目录名与当前位置)
--
-- 解析优先级: 显式参数 > 环境变量 > 从 CLI 脚本位置/CWD 向上按标志文件探测。
-- 环境变量兼容旧名: LULA_ADMIN_APP_DIR (作为 runtime 兜底), LULA_ADMIN_SRC, LULA_ADMIN_WEB_SRC/DST。
-- 标志文件:
--   runtime 骨架: lualib/cccompatible.lua + scripts/
--   admin 源码:   lualib/admin/init.lua + lualib/admin/cli.lua
--   前端源:       index.html + component/ (目录本身或其 web/ 子目录, 仓库根 web/ 即前端源码根)
-- 用法: local Env = require "admin.cli.env"; local runtime = Env.runtime(ctx, opts.runtime)

local Path = require "admin.cli.path"
local Fs = require "admin.cli.fs"

local Env = { }

---comment 读取进程环境变量 (失败返回空表; 测试可向 ctx.env 注入)
---@return table<string,string>
function Env.getenvironments()
  local ok, ccsys = pcall(require, "ccsys")
  if not ok or type(ccsys) ~= "table" then
    return { }
  end
  local ok2, env = pcall(ccsys.getenvironments)
  if ok2 and type(env) == "table" then
    return env
  end
  return { }
end

---comment 是否为 lula 运行骨架目录
---@param dir string
---@return boolean
function Env.is_runtime_skeleton(dir)
  return Fs.is_file(Path.join(dir, "lualib/cccompatible.lua"))
    and Fs.is_dir(Path.join(dir, "scripts"))
end

---comment 是否为 admin 业务源码目录
---@param dir string
---@return boolean
function Env.is_admin_source(dir)
  return Fs.is_file(Path.join(dir, "lualib/admin/init.lua"))
    and Fs.is_file(Path.join(dir, "lualib/admin/cli.lua"))
end

---comment 是否为前端静态资源源目录
---@param dir string
---@return boolean
function Env.is_web_source(dir)
  return Fs.is_file(Path.join(dir, "index.html"))
    and Fs.is_dir(Path.join(dir, "component"))
end

---comment 由起始目录逐级向上 (含起始目录本身), 防止死循环
---@param start string
---@param max_depth? integer
---@return string[]
local function upward(start, max_depth)
  local dirs = { }
  local cur = Path.normalize(start)
  max_depth = max_depth or 32
  for _ = 1, max_depth do
    dirs[#dirs + 1] = cur
    local parent = Path.dirname(cur)
    if parent == cur then
      break
    end
    cur = parent
  end
  return dirs
end

---comment 从 start 向上查找满足条件的最近目录
---@param start string
---@param predicate fun(dir:string):boolean
---@return string?
function Env.find_up(start, predicate)
  local dirs = upward(start)
  for i = 1, #dirs do
    if predicate(dirs[i]) then
      return dirs[i]
    end
  end
  return nil
end

local function env_value(ctx, name)
  local v = ctx.env and ctx.env[name]
  if type(v) == "string" and v ~= "" then
    return v
  end
  return nil
end

local function explicit_or_nil(raw)
  if type(raw) == "string" and raw ~= "" then
    return raw
  end
  return nil
end

---comment 定位 runtime 目录 (lula 骨架)
---@param ctx table @{ cwd, cli_dir, env, platform }
---@param raw? string @--runtime 参数
---@return string @规范化的绝对路径
function Env.runtime(ctx, raw)
  local explicit = explicit_or_nil(raw)
    or env_value(ctx, "LULA_ADMIN_RUNTIME")
    or env_value(ctx, "LULA_ADMIN_APP_DIR")
  local dir
  if explicit then
    dir = Path.abs(explicit, ctx.cwd)
    if not Fs.is_dir(dir) then
      error("runtime 目录不存在: " .. dir, 0)
    end
  else
    -- 1) CLI 自身所在骨架 (runtime/lualib/admin/cli.lua)
    dir = Env.find_up(ctx.cli_dir, Env.is_runtime_skeleton)
    -- 2) 当前目录向上查找已部署 admin 的骨架 (避免误把 lula 构建仓库当 runtime)
    if not dir then
      dir = Env.find_up(ctx.cwd, function (d)
        return Env.is_runtime_skeleton(d) and Env.is_admin_source(d)
      end)
    end
    if not dir then
      error("无法确定 runtime 目录, 请使用 --runtime <dir> 或环境变量 LULA_ADMIN_RUNTIME", 0)
    end
  end
  dir = Path.normalize(dir)
  if not Env.is_runtime_skeleton(dir) then
    error("不是有效的 lula 骨架目录 (需包含 lualib/cccompatible.lua 与 scripts/): " .. dir, 0)
  end
  return dir
end

---comment 定位 admin 业务源码目录
---@param ctx table
---@param raw? string @--src 参数
---@return string
function Env.source(ctx, raw)
  local explicit = explicit_or_nil(raw) or env_value(ctx, "LULA_ADMIN_SRC")
  if explicit then
    local dir = Path.abs(explicit, ctx.cwd)
    if not Env.is_admin_source(dir) then
      error("不是有效的 admin 源码目录 (需包含 lualib/admin/init.lua 与 lualib/admin/cli.lua): " .. dir, 0)
    end
    return dir
  end
  local dir = Env.find_up(ctx.cli_dir, Env.is_admin_source)
    or Env.find_up(ctx.cwd, Env.is_admin_source)
  if not dir then
    error("无法确定 admin 源码目录, 请使用 --src <dir> 或环境变量 LULA_ADMIN_SRC", 0)
  end
  return dir
end

---comment 在指定目录处解析前端源目录: 目录本身或 <dir>/web 为前端根 (index.html + component/)
-- runtime 骨架目录 (含部署产物 web/) 不作为前端源码, 避免把 <runtime>/web 误当源目录。
---@param dir string
---@return string?
local function web_source_at(dir)
  if Env.is_runtime_skeleton(dir) then
    return nil
  end
  if Env.is_web_source(dir) then
    return dir
  end
  local nested = Path.join(dir, "web")
  if Env.is_web_source(nested) then
    return nested
  end
  return nil
end

---comment 由 start 逐级向上查找前端源目录 (目录本身或 web/ 子目录)
---@param start string
---@return string?
local function find_up_web(start)
  local dirs = upward(start)
  for i = 1, #dirs do
    local found = web_source_at(dirs[i])
    if found then
      return found
    end
  end
  return nil
end

---comment 定位前端静态资源源目录 (未找到返回 nil, 显式指定无效时报错)
-- 支持显式传入前端根 (<repo>/web) 或包含 web/ 子目录的仓库根 (<repo>)。
---@param ctx table
---@param raw? string @--src/--web 参数
---@param source? string @admin 源码目录 (用于尝试其上级仓库根 / 仓库 web/)
---@return string?
function Env.web(ctx, raw, source)
  local explicit = explicit_or_nil(raw) or env_value(ctx, "LULA_ADMIN_WEB_SRC")
  if explicit then
    local dir = Path.abs(explicit, ctx.cwd)
    local found = web_source_at(dir)
    if not found then
      error("不是有效的前端源目录 (需包含 index.html 与 component/, 或为其 web/ 子目录): " .. dir, 0)
    end
    return found
  end
  if source then
    local found = web_source_at(Path.dirname(source))
    if found then
      return found
    end
  end
  return find_up_web(ctx.cli_dir) or find_up_web(ctx.cwd)
end

---comment 前端同步目标目录 (默认 <runtime>/web; 支持 --dst 与 LULA_ADMIN_WEB_DST)
---@param ctx table
---@param raw? string @--dst 参数
---@param runtime string
---@return string
function Env.web_dst(ctx, raw, runtime)
  local explicit = explicit_or_nil(raw) or env_value(ctx, "LULA_ADMIN_WEB_DST")
  if explicit then
    return Path.abs(explicit, ctx.cwd)
  end
  return Path.join(runtime, "web")
end

return Env
