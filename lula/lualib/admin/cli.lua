-- lula/lualib/admin/cli.lua — lula_admin 跨平台 CLI 入口 (脚手架 / 运维子命令)
--
-- 推荐通过 runtime 根包装脚本调用: ./cli <command> [options] (Windows: cli.cmd <command> [options])
-- 等价直接调用 (cwd 需为 runtime): ./lula lualib/admin/cli.lua <command> [options]
-- 由 lula 宿主运行: <lula> lualib/admin/cli.lua <command> [options]
-- 宿主把 argv 经 ... 传入 (没有 arg 全局表), 入口最后必须显式 os.exit (宿主事件循环不会自行结束)。
-- 子命令实现位于同目录 cli/<command>.lua, 公共模块位于 cli/{args,path,fs,env}.lua, 模块名 admin.cli.*。
-- 也会被 require: require 'admin.cli' 只导出 { main = function (...) return code end } (供宿主脚本复用)。
-- 最低骨架要求: lula 宿主支持参数透传 (...)。
-- 用法: ./cli --help / ./cli <command> --help

local function script_path()
  local info = debug and debug.getinfo and debug.getinfo(1, 'S')
  local source = info and info.source or ''
  if source:sub(1, 1) == '@' then
    source = source:sub(2)
  end
  if source == '' then
    return nil
  end
  source = source:gsub('\\', '/')
  if source:sub(1, 1) ~= '/' and not source:match('^%a:/') then
    local ok, ccfs = pcall(require, 'ccfs')
    if ok and ccfs and type(ccfs.currentdir) == 'function' then
      local cwd = ccfs.currentdir()
      if type(cwd) == 'string' and cwd ~= '' then
        source = cwd:gsub('\\', '/') .. '/' .. source
      end
    end
  end
  return source
end

-- 入口位于 <lualib>/admin/cli.lua; 把 lualib 根加入 package.path,
-- 使源码目录引导 (bootstrap 时 runtime 尚未安装 lualib/admin) 也能 require 'admin.cli.*'
local script = script_path()
local cli_dir = script and script:match('^(.*)/[^/]+$') or '.'
local lualib_root = script and script:match('^(.*)/[^/]+/[^/]+$') or nil
if lualib_root then
  package.path = lualib_root .. '/?.lua;' .. lualib_root .. '/?/init.lua;' .. package.path
end

local Args = require 'admin.cli.args'
local Path = require 'admin.cli.path'
local Fs = require 'admin.cli.fs'
local Env = require 'admin.cli.env'

local COMMANDS = { 'init', 'sync', 'link', 'web', 'sql', 'migrate', 'passwd', 'test', 'run', 'doctor' }

local M = { }

local function fail(msg, code)
  io.stderr:write('[lula_admin cli] ' .. tostring(msg) .. '\n')
  return code or 1
end

local function load_command(name)
  local ok, mod = pcall(require, 'admin.cli.' .. name)
  if not ok then
    return nil, tostring(mod)
  end
  return mod
end

local function overview(exe)
  local lines = {
    'lula_admin cli — runtime 脚手架/运维命令 (跨平台)',
    '',
    '用法: ./cli <command> [options]   (Windows: cli.cmd <command> [options]; 等价: ' .. exe .. ' lualib/admin/cli.lua <command> [options])',
    '',
    '命令:',
  }
  for i = 1, #COMMANDS do
    local name = COMMANDS[i]
    local mod = load_command(name)
    local summary = (type(mod) == 'table' and mod.summary) or ''
    lines[#lines + 1] = string.format('  %-8s %s', name, summary)
  end
  lines[#lines + 1] = ''
  lines[#lines + 1] = '全局选项:'
  lines[#lines + 1] = '  --debug             出错时输出完整堆栈'
  lines[#lines + 1] = '  -h, --help          显示帮助'
  lines[#lines + 1] = ''
  lines[#lines + 1] = '示例:'
  lines[#lines + 1] = '  ./cli init --runtime <runtime> --src <admin源码>'
  lines[#lines + 1] = '  ./cli sync --src <admin源码> --runtime <runtime>'
  lines[#lines + 1] = '  ./cli test'
  lines[#lines + 1] = '  ./cli run'
  return table.concat(lines, '\n')
end

local function collect_args(...)
  local n = select('#', ...)
  local out = { }
  for i = 1, n do
    out[i] = select(i, ...)
  end
  return out
end

---comment CLI 主入口 (返回退出码, 不调用 os.exit)
---@param ... string @命令行参数 (宿主经 ... 传入)
---@return integer code
function M.main(...)
  local argv = collect_args(...)
  local platform = (jit and jit.os) or 'Unknown'
  local cwd = Fs.currentdir() or Path.normalize('.')
  local exe = Path.exe_name('lula', platform)

  -- 全局 --debug (在 -- 之前剥离)
  local debug_mode = false
  do
    local clean = { }
    local after = false
    for i = 1, #argv do
      local a = argv[i]
      if not after and a == '--debug' then
        debug_mode = true
      else
        clean[#clean + 1] = a
        if a == '--' then
          after = true
        end
      end
    end
    argv = clean
  end

  if #argv == 0 or argv[1] == '-h' or argv[1] == '--help' or argv[1] == 'help' then
    local target = argv[1] == 'help' and argv[2] or nil
    if target then
      local mod, err = load_command(target)
      if type(mod) ~= 'table' then
        return fail('未知命令: ' .. tostring(target) .. ' (可用: ' .. table.concat(COMMANDS, ', ') .. ')', 2)
      end
      print(Args.render_help(target, mod))
    else
      print(overview(exe))
    end
    return 0
  end

  local name = table.remove(argv, 1)
  if name:sub(1, 1) == '-' then
    return fail('未知命令或选项: ' .. name .. ' (运行 ./cli --help 查看用法)', 2)
  end
  if not name:match('^[%w_%-]+$') then
    return fail('非法命令名: ' .. tostring(name), 2)
  end
  local cmd, cerr = load_command(name)
  if type(cmd) ~= 'table' then
    if tostring(cerr):find('not found', 1, true) then
      return fail('未知命令: ' .. name .. ' (可用: ' .. table.concat(COMMANDS, ', ') .. ')', 2)
    end
    return fail('加载子命令失败 (' .. name .. '): ' .. tostring(cerr), 1)
  end
  if type(cmd.run) ~= 'function' then
    return fail('未知命令: ' .. name .. ' (可用: ' .. table.concat(COMMANDS, ', ') .. ')', 2)
  end

  local ctx = {
    platform = platform,
    cwd = cwd,
    env = Env.getenvironments(),
    cli_dir = cli_dir,
    script = script,
    debug = debug_mode,
  }
  local pok, opts, rest = pcall(Args.parse, argv, cmd.options)
  if not pok then
    io.stderr:write('[lula_admin cli] ' .. tostring(opts) .. '\n')
    io.stderr:write(Args.render_help(name, cmd) .. '\n')
    return 2
  end
  if opts.help then
    print(Args.render_help(name, cmd))
    return 0
  end
  if rest and #rest > 0 and not cmd.positionals then
    io.stderr:write('[lula_admin cli] 多余的位置参数: ' .. table.concat(rest, ' ') .. '\n')
    return 2
  end

  local rok, code = xpcall(function ()
    return cmd.run(ctx, opts, rest or { })
  end, debug.traceback)
  if not rok then
    local msg = tostring(code)
    if debug_mode then
      io.stderr:write(msg .. '\n')
    else
      io.stderr:write('[lula_admin cli] ' .. (msg:match('^[^\n]*') or msg) .. '\n')
    end
    return 1
  end
  return tonumber(code) or 0
end

-- 作为模块被 require 时只导出 M; 作为主脚本运行时执行并显式 os.exit (宿主事件循环不会自行结束)
local is_module = select('#', ...) == 1 and ... == 'admin.cli'
if is_module then
  return M
end
os.exit(M.main(...) or 0)
