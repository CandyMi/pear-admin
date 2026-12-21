-- lualib/admin/core/sqltext.lua — SQL 脚本文本拆分 (Lua.Admin.Core.SqlText)
--
-- 去掉 BOM / 空行 / 整行 `--` 注释后, 按引号与反引号外的分号拆分为语句数组。
-- 供初始化种子 (auth/seed.lua) 与 CLI 导入 / 迁移共用。
-- 用法: local SqlText = require "admin.core.sqltext"; local stmts = SqlText.split_sql(text)

local SqlText = { }

---comment 去掉 BOM、空行与整行 -- 注释, 按引号/反引号外分号拆分 SQL 语句
---@param text string
---@return string[]
function SqlText.split_sql(text)
  if type(text) ~= 'string' or text == '' then
    return { }
  end
  text = text:gsub('^\239\187\191', '')

  -- 1) 去掉空行与整行 -- 注释 (行内内容与字符串保持原样)
  local lines = { }
  for line in (text .. '\n'):gmatch('([^\n]*)\n') do
    line = line:gsub('\r$', '')
    local trimmed = line:match('^%s*(.-)%s*$')
    if trimmed ~= '' and trimmed:sub(1, 2) ~= '--' then
      lines[#lines + 1] = line
    end
  end
  local sql = table.concat(lines, '\n')

  -- 2) 按不在单/双引号与反引号内的分号拆分语句
  local stmts = { }
  local buf = { }
  local quote = nil
  local i, n = 1, #sql
  while i <= n do
    local ch = sql:sub(i, i)
    if quote then
      buf[#buf + 1] = ch
      if ch == '\\' and quote ~= '`' then
        local nx = sql:sub(i + 1, i + 1)
        if nx ~= '' then
          buf[#buf + 1] = nx
          i = i + 1
        end
      elseif ch == quote then
        quote = nil
      end
    else
      if ch == "'" or ch == '"' or ch == '`' then
        quote = ch
        buf[#buf + 1] = ch
      elseif ch == ';' then
        local stmt = table.concat(buf):match('^%s*(.-)%s*$')
        if stmt ~= '' then
          stmts[#stmts + 1] = stmt
        end
        buf = { }
      else
        buf[#buf + 1] = ch
      end
    end
    i = i + 1
  end
  local tail = table.concat(buf):match('^%s*(.-)%s*$')
  if tail ~= '' then
    stmts[#stmts + 1] = tail
  end
  return stmts
end

return SqlText
