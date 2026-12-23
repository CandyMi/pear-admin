-- lula/lualib/admin/cli/path.lua — 跨平台路径工具 (内部统一使用 '/' 作为规范分隔符)
--
-- 不依赖 ccfs/lfs, 纯字符串操作, 便于单元测试; Windows 路径同样以 '/' 规范化后交给文件系统 API.
-- 用法: local Path = require "admin.cli.path"; Path.join(runtime, "web")

local Path = { }

local function default_platform()
  return (jit and jit.os) or 'Unknown'
end

---comment 将路径分隔符统一为 '/'
---@param p string
---@return string
function Path.to_slash(p)
  if type(p) ~= 'string' then
    p = tostring(p)
  end
  return (p:gsub('\\', '/'))
end

---comment 是否为 Windows 平台
---@param platform? string @缺省取 jit.os (便于测试注入)
---@return boolean
function Path.is_windows(platform)
  return (platform or default_platform()) == 'Windows'
end

---comment 是否为绝对路径 ('/'、'C:/' 或 UNC '//server')
---@param p string
---@return boolean
function Path.is_abs(p)
  p = Path.to_slash(p)
  return p:sub(1, 1) == '/' or p:match('^%a:/') ~= nil
end

---comment 规范化路径: 统一分隔符、折叠 '.'/'..'/重复斜杠、去掉末尾斜杠
---@param p string
---@return string
function Path.normalize(p)
  p = Path.to_slash(p)
  if p == '' then
    return '.'
  end
  local prefix = ''
  local rest = p
  if p:sub(1, 2) == '//' then
    prefix = '//'
    rest = p:sub(3)
  elseif p:sub(1, 1) == '/' then
    prefix = '/'
    rest = p:sub(2)
  elseif p:match('^%a:/') then
    prefix = p:sub(1, 3)
    rest = p:sub(4)
  elseif p:match('^%a:') then
    prefix = p:sub(1, 2)
    rest = p:sub(3)
  end
  local parts = { }
  for seg in rest:gmatch('[^/]+') do
    if seg == '.' then
      -- 跳过
    elseif seg == '..' then
      local last = parts[#parts]
      if last and last ~= '..' then
        parts[#parts] = nil
      elseif prefix == '' then
        parts[#parts + 1] = '..'
      end
      -- 绝对路径下 '..' 越过根: 忽略
    else
      parts[#parts + 1] = seg
    end
  end
  local body = table.concat(parts, '/')
  if prefix == '/' or prefix == '//' then
    return prefix .. body
  end
  if prefix ~= '' then
    if prefix:sub(-1) == '/' then
      if body == '' then
        return prefix
      end
      return prefix .. body
    end
    return prefix .. body
  end
  if body == '' then
    return '.'
  end
  return body
end

---comment 拼接路径并规范化 (后段的前导斜杠不会重置路径, 与常见 path.join 语义一致)
---@vararg string
---@return string
function Path.join(...)
  local n = select('#', ...)
  local parts = { }
  for i = 1, n do
    local v = select(i, ...)
    if v ~= nil and v ~= '' then
      parts[#parts + 1] = Path.to_slash(tostring(v))
    end
  end
  if #parts == 0 then
    return '.'
  end
  local out = parts[1]
  for i = 2, #parts do
    local b = parts[i]:gsub('^/+', '')
    if out:sub(-1) == '/' then
      out = out .. b
    else
      out = out .. '/' .. b
    end
  end
  return Path.normalize(out)
end

---comment 绝对化: 相对路径按 base 拼接 (调用方传入 cwd 等绝对目录)
---@param p string
---@param base? string
---@return string
function Path.abs(p, base)
  p = Path.to_slash(tostring(p or ''))
  if Path.is_abs(p) then
    return Path.normalize(p)
  end
  if p == '' then
    p = '.'
  end
  base = Path.normalize(base or '.')
  return Path.join(base, p)
end

---comment 父目录
---@param p string
---@return string
function Path.dirname(p)
  p = Path.normalize(p)
  if p == '/' or p == '//' or p:match('^%a:/$') then
    return p
  end
  local dir = p:match('^(.*)/[^/]+$')
  if not dir or dir == '' then
    if p:sub(1, 1) == '/' then
      return '/'
    end
    return '.'
  end
  if dir:match('^%a:$') then
    return dir .. '/'
  end
  return dir
end

---comment 文件名部分
---@param p string
---@return string
function Path.basename(p)
  p = Path.normalize(p)
  if p == '/' or p == '//' or p:match('^%a:/$') then
    return ''
  end
  return p:match('([^/]+)$') or p
end

---comment 平台可执行文件名 (Windows 追加 .exe)
---@param base string
---@param platform? string
---@return string
function Path.exe_name(base, platform)
  if Path.is_windows(platform) then
    return base .. '.exe'
  end
  return base
end

---comment 路径比较 (规范化后比较; Windows 忽略大小写)
---@param a string
---@param b string
---@param platform? string
---@return boolean
function Path.equal(a, b, platform)
  a = Path.normalize(tostring(a or ''))
  b = Path.normalize(tostring(b or ''))
  if Path.is_windows(platform) then
    a = a:lower()
    b = b:lower()
  end
  return a == b
end

return Path
