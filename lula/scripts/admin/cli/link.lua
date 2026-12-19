-- lula/scripts/admin/cli/link.lua — 子命令: 开发期在 runtime 下创建 admin 源码符号链接 (仅 POSIX)
--
-- 创建 runtime/lualib/admin -> <src>/lualib/admin 与 runtime/scripts/admin -> <src>/scripts/admin。
-- 目标已存在且不是链接时拒绝; Windows 不支持符号链接开发链接, 请使用 sync。

local Path = require "cli.path"
local Fs = require "cli.fs"
local Env = require "cli.env"
local Sync = require "cli.sync"

local M = {
  summary = "开发期在 runtime 下创建 admin 源码符号链接 (仅 POSIX; Windows 请用 sync)",
  usage = "link [--src DIR] [--runtime DIR]",
  options = {
    { name = "src", type = "string", value = "DIR", desc = "admin 源码根" },
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (lula 骨架)" },
  },
}

local LINK_DIRS = { "lualib/admin", "scripts/admin" }

---comment 创建 admin 源码链接 (供 link 与 init --link 复用)
---@param ctx table
---@param opts table @{ src?, runtime? }
---@return integer count
function M.link_admin(ctx, opts)
  opts = opts or { }
  if ctx.platform == "Windows" then
    error("Windows 不支持开发符号链接, 请使用 sync 子命令", 0)
  end
  local runtime = Env.runtime(ctx, opts.runtime)
  local src = Env.source(ctx, opts.src)
  if Fs.same(src, runtime, ctx.platform) then
    error("源码目录与 runtime 目录相同, 拒绝链接: " .. src, 0)
  end
  local src_real = Fs.realpath(src) or Path.normalize(src)
  local count = 0
  for i = 1, #LINK_DIRS do
    local rel = LINK_DIRS[i]
    local sp = Path.join(src_real, rel)
    if not Fs.is_dir(sp) then
      error("源码目录缺失: " .. sp, 0)
    end
    local dp = Path.join(runtime, rel)
    local mok, merr = Fs.mkdir_p(Path.dirname(dp))
    if not mok then
      error(merr, 0)
    end
    if Fs.exists(dp) then
      if not Fs.is_link(dp) then
        error("目标已存在且不是链接: " .. dp .. " (请先移除或改用 sync)", 0)
      end
      local ok, err = os.remove(dp)
      if not ok then
        error("无法移除旧链接: " .. dp .. ": " .. tostring(err), 0)
      end
    end
    local sp_real = Fs.realpath(sp) or sp
    local ok, err = Fs.link_dir(sp_real, dp)
    if not ok then
      error(err, 0)
    end
    count = count + 1
    print("[lula_admin] link: " .. dp .. " -> " .. sp_real)
  end
  -- 配置示例、SQL 脚本、PM2 配置与测试文件仍按真实文件同步 (不随目录链接)
  Sync.sync_files(src_real, runtime)
  print(string.format("[lula_admin] link: linked %d dirs (src=%s runtime=%s)", count, src, runtime))
  return count
end

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  M.link_admin(ctx, opts)
  return 0
end

return M
