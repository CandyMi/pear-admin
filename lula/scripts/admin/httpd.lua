-- lula/scripts/admin/httpd.lua — 兼容入口: 等价于 `./cli run`
--
-- 保留该脚本供 PM2 等既有调用方式使用 (cwd 需为 runtime, 且 lualib/admin 已安装);
-- 新用法请使用 ./cli run (Windows: cli.cmd run) 或 ./lula scripts/admin/cli.lua run。

local source = debug.getinfo(1, 'S').source or ''
if source:sub(1, 1) == '@' then
  source = source:sub(2)
end
local dir = source:match('^(.*)[/\\][^/\\]+$') or '.'
local chunk, err = loadfile(dir .. '/cli.lua')
if not chunk then
  io.stderr:write('[lula_admin] ' .. tostring(err) .. '\n')
  os.exit(1)
end
local ok, cerr = pcall(chunk, 'run')
if not ok then
  io.stderr:write('[lula_admin] ' .. tostring(cerr) .. '\n')
  os.exit(1)
end
os.exit(0)
