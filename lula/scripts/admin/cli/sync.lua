-- lula/scripts/admin/cli/sync.lua — 子命令: 同步 admin 业务源码到 runtime
--
-- 白名单: lualib/admin、scripts/admin (整体替换)、config/admin.example.json、sql/admin.sql、ecosystem.config.js、tests/*.lua。
-- 不触碰 runtime 的 config/admin.json 与 web/。

local Path = require "cli.path"
local Fs = require "cli.fs"
local Env = require "cli.env"

local M = {
  summary = "同步 admin 业务源码到 runtime (lualib/admin、scripts/admin、配置示例、SQL 脚本、PM2 配置、回归测试)",
  usage = "sync [--src DIR] [--runtime DIR]",
  options = {
    { name = "src", type = "string", value = "DIR", desc = "admin 源码根 (含 lualib/admin/init.lua 与 scripts/admin)" },
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (lula 骨架, 含 lualib/cccompatible.lua)" },
  },
}

local SYNC_DIRS = { "lualib/admin", "scripts/admin" }
local SYNC_FILES = {
  { path = "config/admin.example.json", required = true },
  { path = "sql/admin.sql", required = true },
  { path = "ecosystem.config.js", required = true },
  { path = "tests/admin_test.lua", required = true },
  { path = "tests/cli_test.lua", required = false },
}

---comment 同步白名单文件 (配置示例、SQL 脚本、PM2 配置与回归测试; 供 sync/link/init 复用)
---@param src string
---@param runtime string
---@param stats? table @{ files, bytes }
---@return table stats
function M.sync_files(src, runtime, stats)
  stats = stats or { files = 0, bytes = 0 }
  for i = 1, #SYNC_FILES do
    local item = SYNC_FILES[i]
    local sp = Path.join(src, item.path)
    if Fs.is_file(sp) then
      local ok, err = Fs.copy_file_sync(sp, Path.join(runtime, item.path), stats)
      if not ok then
        error(err, 0)
      end
    elseif item.required then
      error("源码文件缺失: " .. sp, 0)
    end
  end
  return stats
end

---comment 同步 admin 源码 (供 sync 与 init 子命令复用)
---@param ctx table
---@param opts table @{ src?, runtime? }
---@return table stats @{ files, bytes }
function M.sync_admin(ctx, opts)
  opts = opts or { }
  local runtime = Env.runtime(ctx, opts.runtime)
  local src = Env.source(ctx, opts.src)
  if Fs.same(src, runtime, ctx.platform) then
    error("源码目录与 runtime 目录相同, 拒绝同步: " .. src, 0)
  end
  local stats = { files = 0, bytes = 0 }
  for i = 1, #SYNC_DIRS do
    local rel = SYNC_DIRS[i]
    local sp = Path.join(src, rel)
    if not Fs.is_dir(sp) then
      error("源码目录缺失: " .. sp, 0)
    end
    local ok, err = Fs.replace_dir(sp, Path.join(runtime, rel), stats)
    if not ok then
      error(err, 0)
    end
  end
  M.sync_files(src, runtime, stats)
  print(string.format("[lula_admin] sync: src=%s runtime=%s files=%d bytes=%d",
    src, runtime, stats.files, stats.bytes))
  return stats
end

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  M.sync_admin(ctx, opts)
  return 0
end

return M
