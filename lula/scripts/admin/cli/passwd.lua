-- lula/scripts/admin/cli/passwd.lua — 子命令: 离线生成用户密码哈希
--
-- 不连接数据库, 仅按当前 admin.auth.password 的算法配置 (PBKDF2-HMAC-SHA256, 固定 iter)
-- 对输入字符串生成可写入 lula_admin_user.password_hash 的哈希串:
--   pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>
-- 输出: stdout 仅打印一行哈希串 (便于脚本捕获), 由开发者自行写入数据库或用后台重置密码。
-- 用法: <runtime>/cli passwd <明文>   (等价: ./lula scripts/admin/cli.lua passwd <明文>)
--       或: printf '%s' '<明文>' | <runtime>/cli passwd
-- 提示: 明文直接作为命令行参数会进入 shell 历史与进程列表, 敏感场景建议用管道从 stdin 传入。
-- 约束: 需在含 lualib 的 runtime 目录内执行 (依赖 cwd 下的 lualib 与 admin 源码)。

local M = {
  summary = "离线生成密码哈希 (不连接数据库; 输出可直接填入 lula_admin_user.password_hash)",
  usage = "passwd <password>",
  options = { },
  positionals = true,
}

---comment 生成密码哈希 (供 run 与单测复用; 不连接数据库)
---@param password string
---@return string? stored, string? err
function M.hash_password(password)
  if type(password) ~= 'string' or password == '' then
    return nil, '密码不能为空'
  end
  if #password > 256 then
    return nil, '密码长度不能超过 256'
  end
  -- 延迟加载: --help 不依赖 cwd 下的 lualib
  local ok, Password = pcall(require, "admin.auth.password")
  if not ok then
    return nil, '加载 admin.auth.password 失败 (请在 runtime 目录内执行): ' .. tostring(Password)
  end
  return Password():hash(password)
end

---comment 从 stdin 读取密码 (去掉结尾一个换行; 用于管道避免命令行明文泄露)
---@return string?
local function read_stdin()
  local f = io.stdin
  if not f then
    return nil
  end
  local s = f:read("*a")
  if type(s) ~= "string" then
    return nil
  end
  s = s:gsub("\r\n$", "")
  s = s:gsub("\n$", "")
  return s
end

---comment 子命令入口 (位置参数: 明文密码; 不传时读 stdin)
---@param ctx table
---@param opts table
---@param rest? string[]
---@return integer code
function M.run(ctx, opts, rest)
  rest = rest or { }
  local password
  if #rest > 1 then
    error("密码含空格时请用引号包裹, 或从 stdin 传入", 0)
  elseif #rest == 1 then
    password = rest[1]
  else
    password = read_stdin()
    if not password or password == "" then
      error("用法: ./cli passwd <密码> (或从 stdin 传入)", 0)
    end
  end
  local stored, err = M.hash_password(password)
  if not stored then
    error("生成密码哈希失败: " .. tostring(err), 0)
  end
  print(stored)
  return 0
end

return M
