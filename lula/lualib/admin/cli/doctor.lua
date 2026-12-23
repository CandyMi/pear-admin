-- lula/lualib/admin/cli/doctor.lua — 子命令: 检查 runtime 完整性
--
-- 只做本地文件/配置存在性检查, 不连接数据库; 用于确认 runtime 是否具备启动条件。

local Path = require "admin.cli.path"
local Fs = require "admin.cli.fs"
local Env = require "admin.cli.env"

local M = {
  summary = "检查 runtime 完整性 (lula 骨架 / admin 源码 / 前端资源 / 配置 / SQL 脚本 / PM2 配置)",
  usage = "doctor [--runtime DIR]",
  options = {
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (lula 骨架)" },
  },
}

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  local runtime = Env.runtime(ctx, opts.runtime)
  local ok_count, fail_count = 0, 0
  local function check(cond, msg)
    if cond then
      ok_count = ok_count + 1
      print("[ OK ] " .. msg)
    else
      fail_count = fail_count + 1
      print("[FAIL] " .. msg)
    end
  end
  local function join(rel)
    return Path.join(runtime, rel)
  end

  print("[lula_admin] doctor: platform=" .. tostring(ctx.platform) .. " runtime=" .. runtime)

  check(Env.is_runtime_skeleton(runtime), "lula 骨架: lualib/cccompatible.lua + scripts/")
  local exe = Path.exe_name("lula", ctx.platform)
  check(Fs.is_file(join(exe)), "lula 可执行文件: " .. exe)
  check(Fs.is_file(join("lualib/admin/init.lua")), "admin 源码: lualib/admin/init.lua")
  check(Fs.is_file(join("lualib/admin/cli.lua")), "admin CLI: lualib/admin/cli.lua")
  check(Fs.is_file(join("cli")) and Fs.is_file(join("cli.cmd")), "CLI 包装脚本: cli / cli.cmd")
  check(Fs.is_file(join("web/index.html")), "前端资源: web/index.html")
  check(Fs.is_file(join("config/admin.example.json")), "配置示例: config/admin.example.json")
  check(Fs.is_file(join("sql/admin.sql")), "数据库脚本: sql/admin.sql")
  check(Fs.is_file(join("sql/seed.sql")), "种子数据脚本: sql/seed.sql")
  check(Fs.is_dir(join("sql/migrations")), "数据库迁移目录: sql/migrations")
  check(Fs.is_file(join("ecosystem.config.js")), "PM2 配置: ecosystem.config.js")
  check(Fs.is_file(join("tests/admin_test.lua")), "回归测试: tests/admin_test.lua")
  check(Fs.is_file(join("tests/cli_test.lua")), "CLI 测试: tests/cli_test.lua")

  if Fs.is_file(join("config/admin.json")) then
    print("[ OK ] 运行配置: config/admin.json 存在")
  else
    print("[INFO] 运行配置: config/admin.json 不存在 (将使用默认值 + 环境变量)")
  end
  if Path.equal(Fs.real_or_self(ctx.cwd), Fs.real_or_self(runtime), ctx.platform) then
    print("[ OK ] 当前目录即 runtime")
  else
    print("[INFO] 当前目录不是 runtime: " .. ctx.cwd .. " (test/run 需在 runtime 目录内执行)")
  end

  print(string.format("[lula_admin] doctor: %d ok, %d failed", ok_count, fail_count))
  return fail_count == 0 and 0 or 1
end

return M
