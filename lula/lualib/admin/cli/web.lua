-- lula/lualib/admin/cli/web.lua — 子命令: 同步前端白名单资源到 runtime/web
--
-- 白名单 (源目录默认自动探测 <repo>/web, 也支持直接传入仓库根):
--   文件: index.html, login.html, init.html
--   目录: component/, admin/, view/, config/   (递归复制)
-- 跳过 '.' 开头项; 缺失项跳过并打印提示; 不删除目标中已有的其他文件。

local Path = require "admin.cli.path"
local Fs = require "admin.cli.fs"
local Env = require "admin.cli.env"

local M = {
  summary = "同步前端白名单资源到 runtime/web (index/login/init.html + component/admin/view/config)",
  usage = "web [--src DIR] [--runtime DIR] [--dst DIR]",
  options = {
    { name = "src", type = "string", value = "DIR", desc = "前端静态资源根目录 (默认 <repo>/web; 含 index.html 与 component/, 也可传仓库根)" },
    { name = "runtime", type = "string", value = "DIR", desc = "运行目录 (默认目标 <runtime>/web)" },
    { name = "dst", type = "string", value = "DIR", desc = "前端目标目录 (默认 <runtime>/web)" },
  },
}

local WEB_FILES = { "index.html", "login.html", "init.html" }
local WEB_DIRS = { "component", "admin", "view", "config" }

---comment 同步前端资源 (供 web 与 init 子命令复用)
---@param ctx table
---@param opts table @{ src?, runtime?, dst? }
---@return table stats @{ files, bytes, skipped }
function M.sync_web(ctx, opts)
  opts = opts or { }
  local runtime = Env.runtime(ctx, opts.runtime)
  local src = Env.web(ctx, opts.src)
  if not src then
    error("无法确定前端源目录, 请使用 --src <dir> 或环境变量 LULA_ADMIN_WEB_SRC", 0)
  end
  local dst = Env.web_dst(ctx, opts.dst, runtime)
  local mok, merr = Fs.mkdir_p(dst)
  if not mok then
    error(merr, 0)
  end
  local stats = { files = 0, bytes = 0, skipped = 0 }
  for i = 1, #WEB_FILES do
    local name = WEB_FILES[i]
    local sp = Path.join(src, name)
    if Fs.is_file(sp) then
      local ok, err = Fs.copy_file_sync(sp, Path.join(dst, name), stats)
      if not ok then
        error(err, 0)
      end
    else
      stats.skipped = stats.skipped + 1
      print("[lula_admin web] skip missing file: " .. name)
    end
  end
  for i = 1, #WEB_DIRS do
    local name = WEB_DIRS[i]
    local sp = Path.join(src, name)
    if Fs.is_dir(sp) then
      local ok, err = Fs.copy_tree(sp, Path.join(dst, name), stats)
      if not ok then
        error(err, 0)
      end
    else
      stats.skipped = stats.skipped + 1
      print("[lula_admin web] skip missing dir: " .. name)
    end
  end
  print(string.format("[lula_admin] web: src=%s dst=%s files=%d bytes=%d skipped=%d",
    src, dst, stats.files, stats.bytes, stats.skipped))
  return stats
end

---comment 子命令入口
---@param ctx table
---@param opts table
---@return integer code
function M.run(ctx, opts)
  M.sync_web(ctx, opts)
  return 0
end

return M
