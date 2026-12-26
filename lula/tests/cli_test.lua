-- lula/tests/cli_test.lua — CLI 公共模块回归测试 (args/path/fs/env; 无需 MySQL)
-- 运行: cd <runtime> && ./cli test (Windows: cli.cmd test; 等价: ./lula lualib/admin/cli.lua test)
--       或 cd <runtime> && ./lula tests/cli_test.lua
-- 依赖: runtime/lualib/admin/cli.lua 与 cli/ 已存在 (init/sync 后); 相对 cwd 的 ./lualib
local searched = { }
local src_env = os.getenv('LULA_ADMIN_SRC')
if type(src_env) == 'string' and src_env ~= '' then
  local root = src_env:gsub('\\', '/') .. '/lualib'
  searched[#searched + 1] = root .. '/?.lua'
  searched[#searched + 1] = root .. '/?/init.lua'
end
searched[#searched + 1] = './lualib/?.lua'
searched[#searched + 1] = './lualib/?/init.lua'
package.path = table.concat(searched, ';') .. ';' .. package.path

local Args = require 'admin.cli.args'
local Path = require 'admin.cli.path'
local Fs = require 'admin.cli.fs'
local Env = require 'admin.cli.env'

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

local function write_file(path, content)
  Fs.mkdir_p(Path.dirname(path))
  local f = assert(io.open(path, 'wb'))
  f:write(content or '')
  f:close()
end

local function read_file(path)
  local f = assert(io.open(path, 'rb'))
  local c = f:read('*a')
  f:close()
  return c
end

-- ── 1. 模块加载与 args 解析 ─────────────────────────────────────────────
do
  for _, name in ipairs({ 'admin.cli', 'admin.cli.args', 'admin.cli.path', 'admin.cli.fs', 'admin.cli.env', 'admin.cli.sql', 'admin.cli.migrate', 'admin.cli.passwd' }) do
    local ok, mod = pcall(require, name)
    check(ok and mod ~= nil, 'require ' .. name .. ': ' .. tostring(mod))
  end
  local ok_cli, Cli = pcall(require, 'admin.cli')
  check(ok_cli and type(Cli) == 'table' and type(Cli.main) == 'function', 'require admin.cli exports main')

  local spec = {
    { name = 'runtime', type = 'string' },
    { name = 'src', type = 'string' },
    { name = 'mode', type = 'string', default = 'copy' },
    { name = 'link', type = 'boolean' },
    { name = 'dry', type = 'boolean', default = true },
  }
  local opts, rest = Args.parse({ '--runtime', '/tmp/rt', '--src=/tmp/src', '--link', 'pos' }, spec)
  eq(opts.runtime, '/tmp/rt', 'args: --name value')
  eq(opts.src, '/tmp/src', 'args: --name=value')
  eq(opts.link, true, 'args: boolean flag')
  eq(opts.dry, true, 'args: default boolean')
  eq(opts.mode, 'copy', 'args: default string')
  eq(#rest, 1, 'args: positional count')
  eq(rest[1], 'pos', 'args: positional value')

  local o2, r2 = Args.parse({ '--link', '--', '--runtime', 'x' }, spec)
  eq(o2.link, true, 'args: flag before --')
  eq(#r2, 2, 'args: -- keeps rest')
  eq(r2[1], '--runtime', 'args: rest first')

  local o3 = Args.parse({ '-h' }, spec)
  eq(o3.help, true, 'args: -h sets help')
  local o4 = Args.parse({ '--help' }, spec)
  eq(o4.help, true, 'args: --help sets help')

  check(not pcall(Args.parse, { '--unknown' }, spec), 'args: unknown long option rejected')
  check(not pcall(Args.parse, { '-x' }, spec), 'args: unknown short option rejected')
  check(not pcall(Args.parse, { '--runtime' }, spec), 'args: missing value rejected')
  check(not pcall(Args.parse, { '--runtime=' }, spec), 'args: empty value rejected')
  check(not pcall(Args.parse, { '--runtime', '--link' }, spec), 'args: next option as value rejected')
  check(not pcall(Args.parse, { '--link=true' }, spec), 'args: boolean value rejected')

  local spec_ttl = {
    { name = 'static-ttl', type = 'string' },
  }
  local o_ttl = Args.parse({ '--static-ttl', '3600' }, spec_ttl)
  eq(o_ttl['static-ttl'], '3600', 'args: hyphenated option')

  local Run = require 'admin.cli.run'
  eq(Run.parse_static_ttl(nil), nil, 'run: static-ttl nil')
  eq(Run.parse_static_ttl(''), nil, 'run: static-ttl empty')
  eq(Run.parse_static_ttl('3600'), 3600, 'run: static-ttl number')
  eq(Run.parse_static_ttl('0'), 0, 'run: static-ttl zero')
  check(not pcall(Run.parse_static_ttl, 'abc'), 'run: static-ttl invalid rejected')
  check(not pcall(Run.parse_static_ttl, '1.5'), 'run: static-ttl float rejected')
  check(not pcall(Run.parse_static_ttl, '-1'), 'run: static-ttl negative rejected')
  check(not pcall(Run.parse_static_ttl, '31536001'), 'run: static-ttl too large rejected')

  local ropts = Args.parse({ '--timing', '--timing-origin', 'http://127.0.0.1:8000' }, Run.options)
  eq(ropts.timing, true, 'run: --timing flag')
  eq(ropts['timing-origin'], 'http://127.0.0.1:8000', 'run: --timing-origin value')
  check(not pcall(Args.parse, { '--timing-origin' }, Run.options), 'run: --timing-origin requires value')
  local origins = Run.parse_origins('http://127.0.0.1:8000, http://localhost:8000, http://127.0.0.1:8000')
  eq(#origins, 2, 'run: parse_origins dedup')
  eq(origins[1], 'http://127.0.0.1:8000', 'run: parse_origins first')
  eq(origins[2], 'http://localhost:8000', 'run: parse_origins second')
  check(not pcall(Run.parse_origins, 'http://localhost:8000/'), 'run: parse_origins rejects invalid')

  local Sql = require 'admin.cli.sql'
  eq(Sql.quote_identifier('lula_admin'), '`lula_admin`', 'sql: quote identifier')
  eq(Sql.quote_identifier('a`b'), '`a``b`', 'sql: quote identifier escapes backtick')
  local sql_text = [[
-- 整行注释; 不应被拆分
CREATE DATABASE IF NOT EXISTS `lula_admin`
  DEFAULT CHARACTER SET utf8mb4;
USE `lula_admin`;
CREATE TABLE t (id INT, note VARCHAR(32) DEFAULT 'a;b', `x;y` INT);
INSERT INTO t VALUES (1, 'it''s ok');
-- 末尾注释
]]
  local stmts = Sql.split_sql(sql_text)
  eq(#stmts, 4, 'sql: split statement count')
  eq(stmts[1], 'CREATE DATABASE IF NOT EXISTS `lula_admin`\n  DEFAULT CHARACTER SET utf8mb4',
    'sql: skip full-line comment')
  check(stmts[3]:find("'a;b'", 1, true) ~= nil, 'sql: keep semicolon in string')
  check(stmts[3]:find('`x;y`', 1, true) ~= nil, 'sql: keep semicolon in backtick')
  eq(#Sql.split_sql(''), 0, 'sql: empty input')
  eq(#Sql.split_sql('-- only comment\n'), 0, 'sql: comment-only input')

  local help = Args.render_help('sync', {
    summary = '测试摘要',
    usage = 'sync [--x]',
    options = { { name = 'x', desc = '示例选项' } },
  })
  check(help:find('用法: ./cli sync [--x]', 1, true) ~= nil, 'args: help contains usage')
  check(help:find('--x VALUE', 1, true) ~= nil, 'args: help contains option')
  check(help:find('-h, --help', 1, true) ~= nil, 'args: help contains -h')
end

-- ── 2. path 跨平台路径工具 ──────────────────────────────────────────────
do
  eq(Path.normalize('a//b/./c/../d/'), 'a/b/d', 'path: normalize relative')
  eq(Path.normalize('/a/../../b'), '/b', 'path: normalize root dotdot')
  eq(Path.normalize('C:\\a\\b\\..\\c'), 'C:/a/c', 'path: normalize windows')
  eq(Path.normalize('C:/'), 'C:/', 'path: normalize drive root')
  eq(Path.normalize('./'), '.', 'path: normalize dot')
  eq(Path.normalize('/'), '/', 'path: normalize root')
  eq(Path.normalize('../../a'), '../../a', 'path: normalize leading dotdot')

  eq(Path.join('/a/', '/b'), '/a/b', 'path: join leading slash')
  eq(Path.join('C:/', 'tmp', 'x'), 'C:/tmp/x', 'path: join drive')
  eq(Path.join('a', '', 'b'), 'a/b', 'path: join skips empty')

  eq(Path.dirname('/a/b.txt'), '/a', 'path: dirname')
  eq(Path.dirname('/a'), '/', 'path: dirname root child')
  eq(Path.dirname('a'), '.', 'path: dirname relative')
  eq(Path.dirname('C:/a'), 'C:/', 'path: dirname drive')
  eq(Path.basename('/a/b.txt'), 'b.txt', 'path: basename')
  eq(Path.basename('/'), '', 'path: basename root')

  eq(Path.abs('x', '/base'), '/base/x', 'path: abs relative')
  eq(Path.abs('/x/y', '/base'), '/x/y', 'path: abs absolute')
  eq(Path.abs('../x', '/base/dir'), '/base/x', 'path: abs dotdot')

  eq(Path.exe_name('lula', 'Windows'), 'lula.exe', 'path: exe Windows')
  eq(Path.exe_name('lula', 'Linux'), 'lula', 'path: exe Linux')
  eq(Path.equal('C:/A/b', 'c:/a/B', 'Windows'), true, 'path: equal Windows case-insensitive')
  eq(Path.equal('/A/b', '/a/b', 'Linux'), false, 'path: equal POSIX case-sensitive')
end

-- ── 3. fs 文件操作 (临时目录) ───────────────────────────────────────────
do
  local tmp = os.getenv('TMPDIR') or os.getenv('TEMP') or os.getenv('TMP') or '/tmp'
  tmp = Path.to_slash(tmp):gsub('/+$', '')
  local base = Path.join(tmp, 'lula_admin_cli_test_' .. tostring(os.time()) .. '_' .. tostring({ }):match('0x%x+'))

  local function cleanup()
    Fs.remove_path(base)
  end
  local ok, err = xpcall(function ()
    local deep = Path.join(base, 'a/b/c')
    local mok = Fs.mkdir_p(deep)
    check(mok == true, 'fs: mkdir_p nested')
    check(Fs.is_dir(deep), 'fs: mkdir_p result is dir')

    local src_file = Path.join(base, 'src.txt')
    write_file(src_file, 'hello')
    local dst_file = Path.join(base, 'copy.txt')
    check(Fs.copy_file(src_file, dst_file) == true, 'fs: copy_file')
    eq(read_file(dst_file), 'hello', 'fs: copy_file content')

    local tree_src = Path.join(base, 'tree_src')
    write_file(Path.join(tree_src, 'one.txt'), '1')
    write_file(Path.join(tree_src, 'sub/two.txt'), '2')
    write_file(Path.join(tree_src, '.hidden'), 'h')
    local tree_dst = Path.join(base, 'tree_dst')
    local stats = { files = 0, bytes = 0 }
    check(Fs.copy_tree(tree_src, tree_dst, stats) == true, 'fs: copy_tree')
    eq(read_file(Path.join(tree_dst, 'sub/two.txt')), '2', 'fs: copy_tree nested file')
    check(not Fs.exists(Path.join(tree_dst, '.hidden')), 'fs: copy_tree skips dot entries')
    eq(stats.files, 2, 'fs: copy_tree stats files')

    write_file(Path.join(tree_dst, 'stale.txt'), 'old')
    check(Fs.replace_dir(tree_src, tree_dst, stats) == true, 'fs: replace_dir')
    check(not Fs.exists(Path.join(tree_dst, 'stale.txt')), 'fs: replace_dir removes old')
    check(Fs.is_file(Path.join(tree_dst, 'one.txt')), 'fs: replace_dir copies new')

    local cfg_src = Path.join(base, 'cfg.example')
    write_file(cfg_src, 'example')
    local cfg_dst = Path.join(base, 'sub/cfg.json')
    check(Fs.copy_file_sync(cfg_src, cfg_dst, stats) == true, 'fs: copy_file_sync')
    eq(read_file(cfg_dst), 'example', 'fs: copy_file_sync content')

    if not Path.is_windows() then
      local real_dir = Path.join(base, 'real_dir')
      write_file(Path.join(real_dir, 'keep.txt'), 'keep')
      local link_dir = Path.join(base, 'link_dir')
      check(Fs.link_dir(real_dir, link_dir) == true, 'fs: link_dir')
      check(Fs.is_link(link_dir), 'fs: is_link')
      check(Fs.is_dir(link_dir), 'fs: link resolves as dir')
      check(Fs.remove_path(link_dir) == true, 'fs: remove link')
      check(not Fs.exists(link_dir), 'fs: link removed')
      check(Fs.is_file(Path.join(real_dir, 'keep.txt')), 'fs: link target preserved')
    end

    check(Fs.remove_path(base) == true, 'fs: remove_path recursive')
    check(not Fs.exists(base), 'fs: base removed')
    return true
  end, debug.traceback)
  if not ok then
    failed = failed + 1
    io.stderr:write('FAIL: fs test runtime error: ' .. tostring(err) .. '\n')
  end
  cleanup()
end

-- ── 4. env 目录定位 ─────────────────────────────────────────────────────
do
  local tmp = os.getenv('TMPDIR') or os.getenv('TEMP') or os.getenv('TMP') or '/tmp'
  tmp = Path.to_slash(tmp):gsub('/+$', '')
  local root = Path.join(tmp, 'lula_admin_cli_env_' .. tostring(os.time()) .. '_' .. tostring({ }):match('0x%x+'))
  local rt = Path.join(root, 'my_runtime')
  local other_rt = Path.join(root, 'other_rt')
  local repo = Path.join(root, 'repo')
  local src = Path.join(repo, 'lula')
  local web = Path.join(repo, 'web')
  local empty = Path.join(root, 'empty')

  local ok, err = xpcall(function ()
    -- runtime 骨架 (含已部署的前端产物 web/)
    write_file(Path.join(rt, 'lualib/cccompatible.lua'), '')
    Fs.mkdir_p(Path.join(rt, 'scripts'))
    write_file(Path.join(rt, 'lualib/admin/cli.lua'), '-- stub')
    write_file(Path.join(rt, 'web/index.html'), '')
    write_file(Path.join(rt, 'web/component/pear/pear.js'), '')
    write_file(Path.join(other_rt, 'lualib/cccompatible.lua'), '')
    Fs.mkdir_p(Path.join(other_rt, 'scripts'))
    -- admin 源码
    write_file(Path.join(src, 'lualib/admin/init.lua'), '')
    write_file(Path.join(src, 'lualib/admin/cli.lua'), '-- stub')
    -- 前端源 (仓库 web/ 子目录)
    write_file(Path.join(web, 'index.html'), '')
    write_file(Path.join(web, 'component/pear/pear.js'), '')
    Fs.mkdir_p(empty)

    local function ctx(over)
      local c = {
        platform = (jit and jit.os) or 'Linux',
        cwd = root,
        env = { },
        cli_dir = Path.join(rt, 'lualib/admin'),
      }
      for k, v in pairs(over or { }) do
        c[k] = v
      end
      return c
    end

    eq(Env.is_runtime_skeleton(rt), true, 'env: runtime skeleton')
    eq(Env.is_admin_source(src), true, 'env: admin source')
    eq(Env.is_web_source(web), true, 'env: web source (repo/web)')
    eq(Env.is_web_source(repo), false, 'env: repo root is not web source')

    eq(Env.runtime(ctx()), rt, 'env: runtime from cli_dir')
    eq(Env.runtime(ctx({ env = { LULA_ADMIN_RUNTIME = other_rt } })), other_rt, 'env: runtime env override')
    eq(Env.runtime(ctx({ env = { LULA_ADMIN_APP_DIR = other_rt } })), other_rt, 'env: runtime legacy APP_DIR')
    eq(Env.runtime(ctx({ env = { LULA_ADMIN_RUNTIME = other_rt } }), rt), rt, 'env: runtime arg beats env')
    check(not pcall(Env.runtime, ctx(), Path.join(root, 'missing')), 'env: missing runtime rejected')
    check(not pcall(Env.runtime, ctx({ cli_dir = root, cwd = empty })), 'env: unresolved runtime rejected')

    eq(Env.source(ctx({ cli_dir = Path.join(src, 'lualib/admin') })), src, 'env: source from cli_dir')
    eq(Env.source(ctx({ env = { LULA_ADMIN_SRC = src } })), src, 'env: source env override')
    check(not pcall(Env.source, ctx(), Path.join(root, 'missing')), 'env: invalid source rejected')

    eq(Env.web(ctx({ cli_dir = Path.join(src, 'lualib/admin'), cwd = src }), nil, src), web, 'env: web from source parent web/')
    eq(Env.web(ctx({ cli_dir = Path.join(src, 'lualib/admin'), cwd = src })), web, 'env: web from cli_dir up')
    eq(Env.web(ctx({ cli_dir = root, cwd = src }), repo), web, 'env: web explicit repo root resolves to web/')
    eq(Env.web(ctx({ cli_dir = root, cwd = root }), web), web, 'env: web explicit web dir')
    eq(Env.web(ctx({ cwd = repo, env = { LULA_ADMIN_WEB_SRC = repo } })), web, 'env: web from env repo root')
    check(not pcall(Env.web, ctx(), Path.join(root, 'missing')), 'env: invalid web rejected')
    check(Env.web(ctx({ cli_dir = Path.join(rt, 'lualib/admin'), cwd = rt })) == nil, 'env: runtime web not treated as source')
    check(Env.web(ctx({ cli_dir = rt, cwd = empty })) == nil, 'env: web not found returns nil')

    eq(Env.web_dst(ctx(), nil, rt), Path.join(rt, 'web'), 'env: web_dst default')
    eq(Env.web_dst(ctx({ cwd = root, env = { LULA_ADMIN_WEB_DST = 'dist' } }), nil, rt),
      Path.join(root, 'dist'), 'env: web_dst env override')
    eq(Env.web_dst(ctx({ cwd = root, env = { LULA_ADMIN_WEB_DST = 'dist' } }), '/x/y', rt),
      '/x/y', 'env: web_dst arg beats env')
    return true
  end, debug.traceback)
  if not ok then
    failed = failed + 1
    io.stderr:write('FAIL: env test runtime error: ' .. tostring(err) .. '\n')
  end
  Fs.remove_path(root)
end

-- ── 5. passwd 离线密码哈希 ──────────────────────────────────────────────
do
  local P = require 'admin.cli.passwd'
  local h1, e1 = P.hash_password('secret')
  check(type(h1) == 'string'
    and h1:find('^pbkdf2%$sha256%$iter=120000%$[0-9a-f]+%$[0-9a-f]+$') ~= nil,
    'passwd: format: ' .. tostring(e1))
  local h2 = P.hash_password('secret')
  check(type(h2) == 'string' and h2 ~= h1, 'passwd: random salt per call')
  local bad1, err1 = P.hash_password('')
  check(bad1 == nil and type(err1) == 'string', 'passwd: empty rejected')
  check(P.hash_password(nil) == nil, 'passwd: nil rejected')
  check(P.hash_password(string.rep('x', 257)) == nil, 'passwd: too long rejected')
  local okv, Password = pcall(require, 'admin.auth.password')
  if okv and Password then
    check(Password():verify('secret', h1) == true, 'passwd: verify ok')
    check(Password():verify('wrong', h1) == false, 'passwd: verify wrong')
  end

  -- 子命令入口: 位置参数输出一行哈希; 多参数/空密码报错
  local old_print = print
  local out = { }
  print = function (...)
    out[#out + 1] = table.concat({ ... }, ' ')
  end
  local ok1, code1 = pcall(P.run, { }, { }, { 'secret' })
  local ok3 = pcall(P.run, { }, { }, { '' })
  local ok2, err2 = pcall(P.run, { }, { }, { 'a b', 'c' })
  print = old_print
  check(ok1 and code1 == 0 and #out == 1 and out[1]:find('^pbkdf2%$', 1) ~= nil,
    'passwd: positional argument prints hash')
  check(not ok3, 'passwd: empty positional rejected')
  check(not ok2 and type(err2) == 'string', 'passwd: extra positional rejected')
end

-- ── 6. migrate 迁移规划 ─────────────────────────────────────────────────
do
  local Migrate = require 'admin.cli.migrate'
  eq(Migrate.version_of('0001_add_report.sql'), '0001_add_report', 'migrate: version from filename')
  eq(Migrate.version_of('README.md'), nil, 'migrate: ignore non-sql')
  eq(Migrate.version_of('.hidden.sql'), nil, 'migrate: ignore dot file')
  eq(Migrate.version_of('noext'), nil, 'migrate: ignore no extension')
  eq(Migrate.version_of(nil), nil, 'migrate: ignore nil')

  local sum = Migrate.checksum('abc')
  eq(sum, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', 'migrate: checksum sha256')

  local files = {
    { version = '0001_a', name = '0001_a.sql', checksum = 'a' },
    { version = '0002_b', name = '0002_b.sql', checksum = 'b' },
    { version = '0003_c', name = '0003_c.sql', checksum = 'c' },
  }
  local plan = Migrate.plan(files, { ['0001_a'] = 'a', ['0002_b'] = 'changed', ['0099_old'] = 'z' })
  eq(#plan.applied, 1, 'migrate: plan applied')
  eq(#plan.pending, 1, 'migrate: plan pending')
  eq(plan.pending[1].version, '0003_c', 'migrate: plan pending version')
  eq(#plan.drift, 1, 'migrate: plan drift')
  eq(plan.drift[1].version, '0002_b', 'migrate: plan drift version')
  eq(#plan.missing, 1, 'migrate: plan missing')
  eq(plan.missing[1].version, '0099_old', 'migrate: plan missing version')

  -- 扫描目录: 只取 .sql, 忽略 README/隐藏文件, 按版本升序
  local tmp = os.getenv('TMPDIR') or os.getenv('TEMP') or os.getenv('TMP') or '/tmp'
  tmp = Path.to_slash(tmp):gsub('/+$', '')
  local dir = Path.join(tmp, 'lula_admin_cli_migrate_' .. tostring(os.time()) .. '_' .. tostring({ }):match('0x%x+'))
  Fs.mkdir_p(dir)
  write_file(Path.join(dir, '0002_second.sql'), 'SELECT 2;')
  write_file(Path.join(dir, '0001_first.sql'), 'SELECT 1;')
  write_file(Path.join(dir, 'README.md'), '# doc')
  write_file(Path.join(dir, '.hidden.sql'), 'SELECT 3;')
  local list, lerr = Migrate.scan_dir(dir)
  check(type(list) == 'table', 'migrate: scan_dir ok: ' .. tostring(lerr))
  eq(#list, 2, 'migrate: scan_dir counts sql only')
  eq(list[1].version, '0001_first', 'migrate: scan_dir sorted first')
  eq(list[2].version, '0002_second', 'migrate: scan_dir sorted second')
  eq(#Migrate.scan_dir(Path.join(dir, 'missing')), 0, 'migrate: scan_dir missing dir')

  -- set_executable (sync 复制 cli 包装脚本到 runtime 根后添加执行权限)
  local exec_file = Path.join(dir, 'exec_probe.lua')
  write_file(exec_file, '-- probe')
  check(Fs.set_executable(exec_file) == true, 'fs: set_executable returns true')
  local osname = (jit and jit.os) or ''
  if osname ~= 'Windows' then
    local probe_ok = os.execute('test -x "' .. exec_file:gsub('"', '\\"') .. '"')
    check(probe_ok == true or probe_ok == 0, 'fs: set_executable adds x permission')
  end
  Fs.remove_path(dir)

  local Sql = require 'admin.cli.sql'
  check(Sql.is_db_control('USE `x`'), 'migrate: sql.is_db_control USE')
  check(Sql.is_db_control('CREATE DATABASE foo'), 'migrate: sql.is_db_control CREATE DATABASE')
  check(not Sql.is_db_control('CREATE TABLE foo (id INT)'), 'migrate: sql.is_db_control table')
end

print(string.format('cli_test: %d passed, %d failed', passed, failed))
if not _G.__LULA_ADMIN_TEST_EMBEDDED then
  os.exit(failed > 0 and 1 or 0)
end
return passed, failed
