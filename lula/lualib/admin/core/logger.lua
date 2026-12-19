-- lualib/admin/core/logger.lua — lula_admin 统一日志出口
--
-- 统一格式: [lula_admin][level][tag] msg
-- error/warn 写 stderr, 其余写 stdout; 内部错误细节只写服务端, 不返回客户端。
-- 用法: local Logger = require "admin.core.logger"; Logger.error('login', err)

local tostring = tostring

local Logger = { }

---comment 输出一行日志
---@param level string
---@param tag string
---@param msg any
local function write(level, tag, msg)
  local line = string.format('[lula_admin][%s][%s] %s', level, tostring(tag), tostring(msg))
  if level == 'error' or level == 'warn' then
    io.stderr:write(line .. '\n')
  else
    print(line)
  end
end

---comment 错误日志 (内部异常细节)
---@param tag string
---@param msg any
function Logger.error(tag, msg)
  write('error', tag, msg)
end

---comment 警告日志
---@param tag string
---@param msg any
function Logger.warn(tag, msg)
  write('warn', tag, msg)
end

---comment 信息日志
---@param tag string
---@param msg any
function Logger.info(tag, msg)
  write('info', tag, msg)
end

return Logger
