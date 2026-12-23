-- lula/lualib/admin/cli/fs.lua — 跨平台文件系统操作 (基于框架 ccfs, 供 CLI 子命令共用)
--
-- lula 的 lfs.attributes 对符号链接返回 mode='link' (不跟随), 因此删除/判断链接时不会误入目标目录。
-- ccfs.dir 在本框架实现中直接返回目录项数组; 路径统一使用 cli.path 规范化形式 ('/')。
-- 用法: local Fs = require "admin.cli.fs"; Fs.replace_dir(src, dst, stats)

local ccfs = require "ccfs"
local Path = require "admin.cli.path"

local Fs = { }

---comment 读取路径属性 (nil 表示不存在)
---@param p string
---@return table?
function Fs.attributes(p)
  return ccfs.attributes(p)
end

---comment 为文件添加可执行权限 (POSIX; Windows 无此概念直接返回 true)
---@param path string
---@return boolean
function Fs.set_executable(path)
  local osname = (jit and jit.os) or ''
  if osname == 'Windows' then
    return true
  end
  local escaped = tostring(path):gsub('"', '\\"')
  local ok, _, code = os.execute('chmod +x "' .. escaped .. '"')
  return ok == true or ok == 0 or code == 0
end

---comment 列出目录项名称 (不含 . 与 ..; 失败返回 nil, err)
---@param dir string
---@return string[]? names, string? err
function Fs.list_dir(dir)
  local list, derr = ccfs.dir(dir)
  if type(list) ~= 'table' then
    return nil, '无法读取目录: ' .. tostring(dir) .. (derr and (': ' .. tostring(derr)) or '')
  end
  local names = { }
  for i = 1, #list do
    local name = list[i]
    if name ~= '.' and name ~= '..' then
      names[#names + 1] = name
    end
  end
  return names
end

---comment 路径是否存在
---@param p string
---@return boolean
function Fs.exists(p)
  return ccfs.attributes(p) ~= nil
end

---comment 路径是否为符号链接 (不跟随)
---@param p string
---@return boolean
function Fs.is_link(p)
  local st = ccfs.attributes(p)
  return st ~= nil and st.mode == 'link'
end

---comment 路径是否为普通文件
---@param p string
---@return boolean
function Fs.is_file(p)
  local st = ccfs.attributes(p)
  return st ~= nil and st.mode == 'file'
end

---comment 路径是否为目录 (符号链接按目标判断)
---@param p string
---@return boolean
function Fs.is_dir(p)
  local st = ccfs.attributes(p)
  if not st then
    return false
  end
  if st.mode == 'directory' then
    return true
  end
  if st.mode == 'link' then
    local real = ccfs.realpath(p)
    local rst = real and ccfs.attributes(real)
    return rst ~= nil and rst.mode == 'directory'
  end
  return false
end

---comment 解析真实路径 (规范化); 不存在时返回 nil
---@param p string
---@return string?
function Fs.realpath(p)
  local real = ccfs.realpath(p)
  if type(real) ~= 'string' or real == '' then
    return nil
  end
  return Path.normalize(real)
end

---comment 真实路径, 解析失败退化为规范化路径
---@param p string
---@return string
function Fs.real_or_self(p)
  return Fs.realpath(p) or Path.normalize(p)
end

---comment 两个路径是否指向同一位置 (解析符号链接后比较)
---@param a string
---@param b string
---@param platform? string
---@return boolean
function Fs.same(a, b, platform)
  return Path.equal(Fs.real_or_self(a), Fs.real_or_self(b), platform)
end

---comment 当前工作目录 (规范化绝对路径)
---@return string?
function Fs.currentdir()
  local cwd = ccfs.currentdir()
  if type(cwd) ~= 'string' or cwd == '' then
    return nil
  end
  return Path.normalize(cwd)
end

---comment 递归创建目录 (等价 mkdir -p; 已存在则成功)
---@param path string
---@return boolean? ok, string? err
function Fs.mkdir_p(path)
  path = Path.normalize(path)
  if Fs.is_dir(path) then
    return true
  end
  if path == '/' or path == '//' or path == '.' or path:match('^%a:/$') then
    return true
  end
  local prefix = ''
  local rest = path
  if path:sub(1, 1) == '/' then
    prefix = '/'
    rest = path:sub(2)
  elseif path:match('^%a:/') then
    prefix = path:sub(1, 2)
    rest = path:sub(4)
  elseif path:match('^%a:') then
    prefix = path:sub(1, 2)
    rest = path:sub(3)
  end
  for seg in rest:gmatch('[^/]+') do
    if prefix == '' then
      prefix = seg
    elseif prefix == '/' then
      prefix = '/' .. seg
    elseif prefix:match('^%a:$') then
      prefix = prefix .. '/' .. seg
    else
      prefix = prefix .. '/' .. seg
    end
    if not Fs.is_dir(prefix) then
      local ok, err = ccfs.mkdir(prefix)
      if not ok and not Fs.is_dir(prefix) then
        return nil, '创建目录失败: ' .. prefix .. (err and (': ' .. tostring(err)) or '')
      end
    end
  end
  return true
end

---comment 删除文件/符号链接, 或递归删除真实目录 (符号链接只删除链接本身)
---@param path string
---@return boolean? ok, string? err
function Fs.remove_path(path)
  local st = ccfs.attributes(path)
  if not st then
    return true
  end
  if st.mode == 'directory' then
    local list, derr = ccfs.dir(path)
    if type(list) ~= 'table' then
      return nil, '无法读取目录: ' .. tostring(path) .. (derr and (': ' .. tostring(derr)) or '')
    end
    for i = 1, #list do
      local name = list[i]
      if name ~= '.' and name ~= '..' then
        local ok, err = Fs.remove_path(Path.join(path, name))
        if not ok then
          return nil, err
        end
      end
    end
  end
  local ok, err = os.remove(path)
  if not ok then
    return nil, err or ('无法删除: ' .. tostring(path))
  end
  return true
end

---comment 复制单个文件 (64KB 分块, 覆盖目标)
---@param src string
---@param dst string
---@return boolean? ok, string? err
function Fs.copy_file(src, dst)
  local fin, rerr = io.open(src, 'rb')
  if not fin then
    return nil, rerr or ('无法读取: ' .. tostring(src))
  end
  local fout, werr = io.open(dst, 'wb')
  if not fout then
    fin:close()
    return nil, werr or ('无法写入: ' .. tostring(dst))
  end
  while true do
    local chunk = fin:read(65536)
    if not chunk then
      break
    end
    local ok, e = fout:write(chunk)
    if not ok then
      fin:close()
      fout:close()
      return nil, e or ('写入失败: ' .. tostring(dst))
    end
  end
  fin:close()
  fout:close()
  return true
end

---comment 记录文件统计
---@param stats? table @{ files, bytes }
---@param st table?
local function add_stat(stats, st)
  if stats then
    stats.files = (stats.files or 0) + 1
    stats.bytes = (stats.bytes or 0) + ((st and st.size) or 0)
  end
end

---comment 递归复制目录内容到目标 (不删除目标已有文件; 跳过 '.' 开头项)
---@param src_dir string
---@param dst_dir string
---@param stats? table @{ files, bytes }
---@return boolean? ok, string? err
function Fs.copy_tree(src_dir, dst_dir, stats)
  local mok, merr = Fs.mkdir_p(dst_dir)
  if not mok then
    return nil, merr
  end
  local list, derr = ccfs.dir(src_dir)
  if type(list) ~= 'table' then
    return nil, '无法读取目录: ' .. tostring(src_dir) .. (derr and (': ' .. tostring(derr)) or '')
  end
  for i = 1, #list do
    local name = list[i]
    if name ~= '.' and name ~= '..' and name:sub(1, 1) ~= '.' then
      local sp = Path.join(src_dir, name)
      local st = ccfs.attributes(sp)
      if st then
        if st.mode == 'directory' then
          local ok, err = Fs.copy_tree(sp, Path.join(dst_dir, name), stats)
          if not ok then
            return nil, err
          end
        elseif st.mode == 'file' then
          local ok, err = Fs.copy_file(sp, Path.join(dst_dir, name))
          if not ok then
            return nil, err
          end
          add_stat(stats, st)
        end
      end
    end
  end
  return true
end

---comment 替换目录: 先移除目标 (含旧链接/旧目录), 再复制源码目录内容
---@param src_dir string
---@param dst_dir string
---@param stats? table @{ files, bytes }
---@return boolean? ok, string? err
function Fs.replace_dir(src_dir, dst_dir, stats)
  local ok, err = Fs.remove_path(dst_dir)
  if not ok then
    return nil, err
  end
  return Fs.copy_tree(src_dir, dst_dir, stats)
end

---comment 同步单个文件 (目标为链接/旧文件时先移除, 必要时创建父目录)
---@param src string
---@param dst string
---@param stats? table @{ files, bytes }
---@return boolean? ok, string? err
function Fs.copy_file_sync(src, dst, stats)
  local ok, err = Fs.remove_path(dst)
  if not ok then
    return nil, err
  end
  local mok, merr = Fs.mkdir_p(Path.dirname(dst))
  if not mok then
    return nil, merr
  end
  ok, err = Fs.copy_file(src, dst)
  if not ok then
    return nil, err
  end
  add_stat(stats, ccfs.attributes(src))
  return true
end

---comment 创建目录符号链接 (POSIX; 调用方需自行确保是开发场景)
---@param src string @链接目标 (不存在时按原样使用)
---@param dst string @链接路径
---@return boolean? ok, string? err
function Fs.link_dir(src, dst)
  local real = Fs.realpath(src) or Path.normalize(src)
  local ok, err = ccfs.link(real, dst, true)
  if not ok then
    return nil, err or ('创建链接失败: ' .. tostring(dst))
  end
  return true
end

return Fs
