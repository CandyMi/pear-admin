-- lula/lualib/admin/cli/sync.lua — 子命令: 同步 admin 业务源码到 runtime
--
-- 白名单: cli / cli.cmd (runtime 根包装脚本, POSIX 保留可执行权限)、lualib/admin (含 CLI 入口与 cli/ 子命令)、
--         config/admin.example.json、sql/admin.sql、sql/seed.sql、sql/migrations、ecosystem.config.js、tests/*.lua。
-- 不触碰 runtime 的 config/admin.json 与 web/。

local Path = require "admin.cli.path"
local Fs = require "admin.cli.fs"
local Env = require "admin.cli.env"

local M = {
  summary = "同步 admin 业务源码到 runtime (lualib/admin 含 CLI 入口、cli/cli.cmd 包装脚本、配置示例、SQL 脚本(admin/seed)与迁移、PM2 配置、回归测试)",
  usage = "sync [--src DIR] [--runtime DIR]",
  options = {
    { name = "src", type = "string", value = "DIR", desc = "admin 源码根 (含 lualib/admin/init.lua 与 lualib/admin/cli.lua)" },
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (lula 骨架, 含 lualib/cccompatible.lua)" },
  },
}

local SYNC_DIRS = { "lualib/admin" }
local SYNC_FILES = {
  { path = "cli", required = true, exec = true },
  { path = "cli.cmd", required = true },
  { path = "config/admin.example.json", required = true },
  { path = "sql/admin.sql", required = true },
  { path = "sql/seed.sql", required = true },
  { path = "ecosystem.config.js", required = true },
  { path = "tests/admin_test.lua", required = true },
  { path = "tests/cli_test.lua", required = false },
}
-- 目录型白名单 (存在则复制; 不删除 runtime 中已有的迁移脚本, 保留历史迁移文件)
local SYNC_COPY_DIRS = { "sql/migrations" }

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
      local dst = Path.join(runtime, item.path)
      local ok, err = Fs.copy_file_sync(sp, dst, stats)
      if not ok then
        error(err, 0)
      end
      if item.exec then
        Fs.set_executable(dst)
      end
    elseif item.required then
      error("源码文件缺失: " .. sp, 0)
    end
  end
  for i = 1, #SYNC_COPY_DIRS do
    local rel = SYNC_COPY_DIRS[i]
    local sp = Path.join(src, rel)
    if Fs.is_dir(sp) then
      local ok, err = Fs.copy_tree(sp, Path.join(runtime, rel), stats)
      if not ok then
        error(err, 0)
      end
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
