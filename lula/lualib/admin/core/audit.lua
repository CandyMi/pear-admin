-- lualib/admin/core/audit.lua — 操作审计日志写入辅助
--
-- 写操作日志失败只记录错误, 不影响主流程。
-- 用法: local Audit = require "admin.core.audit"; Audit.write(log_repo, user_ctx, 'user:create', 'user:1', 'detail', meta, 1)

local Logger = require "admin.core.logger"
local Text = require "admin.core.text"

local type = type

local Audit = { }

---comment 写入一条操作审计日志
---@param log table? @Repo.Log (需提供 write_operation)
---@param user_ctx table? @当前登录用户上下文
---@param action string @操作标识
---@param target string @操作对象
---@param detail string @详情摘要
---@param meta table? @{ ip, user_agent }
---@param result integer? @1=成功 0=失败 (默认 1)
function Audit.write(log, user_ctx, action, target, detail, meta, result)
  if not log or type(log.write_operation) ~= 'function' then
    return
  end
  local ok, err = log:write_operation(
    user_ctx and user_ctx.id or nil,
    Text.clamp(user_ctx and user_ctx.username or '', 64),
    Text.clamp(action or '', 64),
    Text.clamp(target or '', 128),
    Text.clamp(detail or '', 1024),
    Text.clamp(meta and meta.ip or '', 64),
    Text.clamp(meta and meta.user_agent or '', 255),
    result == 0 and 0 or 1
  )
  if not ok then
    Logger.error('audit', err)
  end
end

return Audit
