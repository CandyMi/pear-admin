-- lula/lualib/admin/cli/test.lua — 子命令: 运行 admin 回归测试 (无 MySQL)
--
-- 同进程加载 tests/cli_test.lua 与 tests/admin_test.lua; 测试脚本通过返回 (passed, failed)
-- 支持嵌入, 直接由 lula 运行时仍保持 os.exit 退出码。
-- 约束: 须在目标 runtime 目录内执行 (测试脚本依赖 ./lualib 相对 cwd 的 package.path)。

local Path = require "admin.cli.path"
local Fs = require "admin.cli.fs"
local Env = require "admin.cli.env"

local M = {
  summary = "运行 admin 回归测试 (默认 tests/cli_test.lua 与 tests/admin_test.lua; 无需 MySQL)",
  usage = "test [--runtime DIR] [--test FILE]",
  options = {
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (须在 runtime 目录内执行)" },
    { name = "test", type = "string", value = "FILE", desc = "只运行指定的测试脚本 (相对当前目录或绝对路径)" },
  },
}

local DEFAULT_TESTS = { "tests/cli_test.lua", "tests/admin_test.lua" }

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  local runtime = Env.runtime(ctx, opts.runtime)
  if not Path.equal(Fs.real_or_self(ctx.cwd), Fs.real_or_self(runtime), ctx.platform) then
    error("test 需要在 runtime 目录内执行 (当前目录: " .. ctx.cwd .. ", runtime: " .. runtime .. ")", 0)
  end

  local files = { }
  if type(opts.test) == "string" and opts.test ~= "" then
    local f = Path.abs(opts.test, ctx.cwd)
    if not Fs.is_file(f) then
      error("测试文件不存在: " .. f, 0)
    end
    files[1] = f
  else
    for i = 1, #DEFAULT_TESTS do
      local p = Path.join(runtime, DEFAULT_TESTS[i])
      if Fs.is_file(p) then
        files[#files + 1] = p
      end
    end
    if #files == 0 then
      error("未找到测试文件 (tests/cli_test.lua、tests/admin_test.lua): 请先运行 sync/init 或使用 --test FILE", 0)
    end
  end

  local failed_files = 0
  local prev = rawget(_G, "__LULA_ADMIN_TEST_EMBEDDED")
  rawset(_G, "__LULA_ADMIN_TEST_EMBEDDED", true)
  for i = 1, #files do
    local f = files[i]
    local chunk, lerr = loadfile(f)
    if not chunk then
      failed_files = failed_files + 1
      io.stderr:write("[lula_admin] 加载测试失败: " .. f .. ": " .. tostring(lerr) .. "\n")
    else
      local ok, passed, failed = pcall(chunk)
      if not ok then
        failed_files = failed_files + 1
        io.stderr:write("[lula_admin] 测试异常: " .. f .. ": " .. tostring(passed) .. "\n")
      elseif type(failed) == "number" and failed > 0 then
        failed_files = failed_files + 1
      elseif type(failed) ~= "number" then
        -- 兼容不返回计数的脚本: 只要未抛错视为通过
        if type(passed) == "number" and passed == 0 then
          failed_files = failed_files + 1
        end
      end
    end
  end
  rawset(_G, "__LULA_ADMIN_TEST_EMBEDDED", prev)

  if failed_files > 0 then
    io.stderr:write(string.format("[lula_admin] test: %d test file(s) failed\n", failed_files))
    return 1
  end
  print("[lula_admin] test: all passed")
  return 0
end

return M
