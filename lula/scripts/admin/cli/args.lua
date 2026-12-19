-- lula/scripts/admin/cli/args.lua — CLI 参数解析 (纯函数, 不依赖文件系统)
--
-- 支持: 位置参数、--key value、--key=value、布尔开关 --flag、-- 结束选项、-h/--help。
-- 选项规格: { { name = 'runtime', type = 'string'|'boolean', value = 'DIR', default = ..., desc = '...' }, ... }
-- 用法错误通过 error(msg, 0) 抛出, 由 cli.lua 统一输出并返回退出码 2。

local Args = { }

---comment 解析参数
---@param argv string[]
---@param options? table[]
---@return table opts, string[] rest
function Args.parse(argv, options)
  options = options or { }
  local spec = { }
  for i = 1, #options do
    spec[options[i].name] = options[i]
  end
  local opts, rest = { }, { }
  local function fail(msg)
    error(msg, 0)
  end
  local i, n = 1, #argv
  while i <= n do
    local a = argv[i]
    if a == '--' then
      for j = i + 1, n do
        rest[#rest + 1] = argv[j]
      end
      break
    elseif a == '-h' or a == '--help' then
      opts.help = true
      i = i + 1
    elseif a:sub(1, 2) == '--' then
      local name, val = a:match('^%-%-([^=]+)=(.*)$')
      if not name then
        name = a:sub(3)
        val = nil
      end
      local o = spec[name]
      if not o then
        fail('未知选项: --' .. name)
      end
      if (o.type or 'string') == 'boolean' then
        if val ~= nil then
          fail('选项 --' .. name .. ' 不接受值')
        end
        opts[name] = true
      else
        if val == nil then
          i = i + 1
          if i > n then
            fail('选项 --' .. name .. ' 缺少值')
          end
          val = argv[i]
          if val:sub(1, 2) == '--' then
            fail('选项 --' .. name .. ' 缺少值')
          end
        end
        if val == '' then
          fail('选项 --' .. name .. ' 的值不能为空')
        end
        opts[name] = val
      end
      i = i + 1
    elseif a:sub(1, 1) == '-' and #a > 1 then
      fail('未知选项: ' .. a)
    else
      rest[#rest + 1] = a
      i = i + 1
    end
  end
  for i2 = 1, #options do
    local o = options[i2]
    if opts[o.name] == nil then
      if (o.type or 'string') == 'boolean' then
        opts[o.name] = o.default == true
      else
        opts[o.name] = o.default
      end
    end
  end
  return opts, rest
end

---comment 生成子命令帮助文本
---@param name string
---@param cmd table @子命令模块 { summary, usage, options }
---@return string
function Args.render_help(name, cmd)
  local lines = { }
  lines[#lines + 1] = '用法: cli.lua ' .. (cmd.usage or name)
  if cmd.summary then
    lines[#lines + 1] = ''
    lines[#lines + 1] = cmd.summary
  end
  lines[#lines + 1] = ''
  lines[#lines + 1] = '选项:'
  local options = cmd.options or { }
  for i = 1, #options do
    local o = options[i]
    local left
    if (o.type or 'string') == 'boolean' then
      left = '--' .. o.name
    else
      left = '--' .. o.name .. ' ' .. (o.value or 'VALUE')
    end
    lines[#lines + 1] = string.format('  %-22s %s', left, o.desc or '')
  end
  lines[#lines + 1] = string.format('  %-22s %s', '-h, --help', '显示帮助')
  lines[#lines + 1] = ''
  lines[#lines + 1] = '全局选项: --debug  出错时输出完整堆栈'
  return table.concat(lines, '\n')
end

return Args
