-- zlib/png.lua — 文字转 PNG 图片 (验证码用途)
-- 依赖: libz (经 `zlib` 模块加载), LuaJIT ffi/bit
-- 运行: 纯 LuaJIT / `./lula` 均可 (需系统 libz)
--
-- 用法:
--   local png = require "zlib.png"
--   local code = png.random_text(4)                  -- 随机验证码文本
--   local data = png.render(code, { width = 120, height = 40 })
--   -- data 即 PNG 二进制 (8-bit RGBA), 可直接作为 HTTP `image/png` 响应体
--   -- 或 base64 内嵌: `data:image/png;base64,` .. crypto.b64encode(data)
--
-- 说明:
--   * 内嵌 5x7 ASCII 点阵字形 (0x20..0x7E), 非 ASCII 字符按 `?` 绘制
--   * 纯 Lua 生成 PNG (签名 + IHDR/IDAT/IEND, CRC32 + zlib 压缩), 不依赖宿主 C 函数
--   * 颜色支持: `0xRRGGBB` / `'#RGB'` `'#RRGGBB'` `'#RRGGBBAA'` / `{r, g, b, a?}`
--   * 画布不透明 (alpha 通道恒为 255), alpha 仅用于前景 (字形/干扰线/噪点) 混合
--   * 随机源: `ccrandom` (默认实例经 `ccsys.urandom` 播种, 与 uuid/ccbson 同模式);
--     指定 `seed` 时使用独立 `ccrandom` 流保证输出可复现 (仅测试/复现用)
--   * 对抗强化 (P0+P1) 默认关闭 (默认 `legacy` 旧版风格); 传 `legacy = false` 开启,
--     逐项可用选项关闭/调节:
--     - 字形: 随机缺口, 逐字符旋转/剪切/波浪位移, 双线性采样抗锯齿
--     - 排版: 水平抖动 + 随机重叠 + 基线抖动 + 相邻字符连接笔画
--     - 干扰: 折线粗线干扰线 (高 alpha) + 小块/短线段/斑点簇结构化噪点
--     - 几何基元: opt.shapes 开启后随机闭合多边形 (3..6 边, 含三角形, 前后穿插字形)
--     - 配色: 连续 HSV 随机前景色 (按背景亮度约束对比度)
--     - 背景: 低频四角渐变 + 低对比色块 + 稀疏周期斜纹 + 短划线纹理
--     - 后处理: RGB 边缘色散 + 颜色低位量化 (默认关闭有序抖动, 可用 opt.dither 开启)

local ffi = require "ffi"

local bit = require "bit"

local zlib = require "zlib"

local ccrandom = require "ccrandom"

local sys = require "ccsys"

-- 热点全局方法 upvalue 化 (LuaJIT 下避免每次查全局表)
local type, tonumber, tostring = type, tonumber, tostring
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local ceil, sin, cos, sqrt, PI = math.ceil, math.sin, math.cos, math.sqrt, math.pi
local str_byte, str_char, str_sub, str_rep = string.byte, string.char, string.sub, string.rep
local str_format, str_match = string.format, string.match
local tconcat = table.concat
local ffi_new, ffi_copy = ffi.new, ffi.copy
local band, lshift = bit.band, bit.lshift
local zcompress, zcrc32 = zlib.compress, zlib.crc32

---MARK: PNG - 颜色解析

---@alias Lua.Zlib.PngColor integer|string|number[]|table

---comment 解析颜色为 r, g, b, a (0..255), 非法输入抛错
---@param c Lua.Zlib.PngColor
---@return integer r, integer g, integer b, integer a
local function parse_color(c)
  local t = type(c)
  local r, g, b, a
  if t == 'number' then
    local n = floor(c) % 0x1000000
    r, g, b, a = floor(n / 65536), floor(n / 256) % 256, n % 256, 255
  elseif t == 'string' then
    local hex = str_match(c, '^#?(%x+)$')
    if not hex then
      error(str_format('[Lua.Zlib.Png error]: invalid color string %q.', c), 3)
    end
    if #hex == 3 or #hex == 4 then
      r = tonumber(str_rep(str_sub(hex, 1, 1), 2), 16)
      g = tonumber(str_rep(str_sub(hex, 2, 2), 2), 16)
      b = tonumber(str_rep(str_sub(hex, 3, 3), 2), 16)
      a = #hex == 4 and tonumber(str_rep(str_sub(hex, 4, 4), 2), 16) or 255
    elseif #hex == 6 or #hex == 8 then
      r = tonumber(str_sub(hex, 1, 2), 16)
      g = tonumber(str_sub(hex, 3, 4), 16)
      b = tonumber(str_sub(hex, 5, 6), 16)
      a = #hex == 8 and tonumber(str_sub(hex, 7, 8), 16) or 255
    else
      error(str_format('[Lua.Zlib.Png error]: invalid color string %q.', c), 3)
    end
  elseif t == 'table' then
    r = c[1] or c.r or 0
    g = c[2] or c.g or 0
    b = c[3] or c.b or 0
    a = c[4] or c.a or 255
  else
    error(str_format('[Lua.Zlib.Png error]: invalid color type %q.', t), 3)
  end
  r = max(0, min(255, floor(r)))
  g = max(0, min(255, floor(g)))
  b = max(0, min(255, floor(b)))
  a = max(0, min(255, floor(a)))
  return r, g, b, a
end

---MARK: 5x7 点阵字形
-- 字形数据: 每字符 5 列 x 7 行, 每列 1 字节, bit0 在最上方 (经典 5x7 ASCII 字体)
-- 按 ASCII 0x20..0x7E 顺序排列, 每字符 10 个十六进制字符 (5 字节)
local GLYPH_HEX = tconcat({
  -- 0x20..0x2F: 空格 ! " # $ % & ' ( ) * + , - . /
  '0000000000', '00005F0000', '0007000700', '147F147F14',
  '242A7F2A12', '2313086462', '3649552250', '0005030000',
  '001C224100', '0041221C00', '14083E0814', '08083E0808',
  '0050300000', '0808080808', '0060600000', '2010080402',
  -- 0x30..0x3F: 0-9 : ; < = > ?
  '3E5149453E', '00427F4000', '4261514946', '2141454B31',
  '1814127F10', '2745454539', '3C4A494930', '0171090503',
  '3649494936', '064949291E', '0036360000', '0056360000',
  '0008142241', '1414141414', '0041221408', '0201510906',
  -- 0x40..0x4F: @ A-O
  '324979413E', '7E1111117E', '7F49494936', '3E41414122',
  '7F4141221C', '7F49494941', '7F09090901', '3E4149497A',
  '7F0808087F', '00417F4100', '2040413F01', '7F08142241',
  '7F40404040', '7F020C027F', '7F0408107F', '3E4141413E',
  -- 0x50..0x5F: P-Z [ \ ] ^ _
  '7F09090906', '3E4151215E', '7F09192946', '4649494931',
  '01017F0101', '3F4040403F', '1F2040201F', '3F4038403F',
  '6314081463', '0708700807', '6151494543', '007F414100',
  '0204081020', '0041417F00', '0402010204', '4040404040',
  -- 0x60..0x6F: ` a-o
  '0001020400', '2054545478', '7F48444438', '3844444420',
  '384444487F', '3854545418', '087E090102', '0C5252523E',
  '7F08040478', '00447D4000', '2040443D00', '7F10284400',
  '00417F4000', '7C04180478', '7C08040478', '3844444438',
  -- 0x70..0x7E: p-z { | } ~
  '7C14141408', '081414187C', '7C08040408', '4854545420',
  '043F444020', '3C4040207C', '1C2040201C', '3C4030403C',
  '4428102844', '0C5050503C', '4464544C44', '0008364100',
  '00007F0000', '0041360800', '0804081008',
})

if #GLYPH_HEX ~= 95 * 10 then
  error('[Lua.Zlib.Png error]: invalid embedded glyph table.')
end

-- byte -> 字形 (0..94 对应 0x20..0x7E)
local GLYPHS = { }
for i = 0, 94 do
  local off = i * 10
  local g = { }
  for j = 0, 4 do
    g[j] = tonumber(str_sub(GLYPH_HEX, off + j * 2 + 1, off + j * 2 + 2), 16)
  end
  GLYPHS[i] = g
end

local GLYPH_QMARK = GLYPHS[0x3F - 0x20]

---comment 按 UTF-8 字符切分文本 (非法/截断字节按单字节处理)
---@param text string
---@return string[]
local function utf8_chars(text)
  local out = { }
  local k = 0
  local i, n = 1, #text
  while i <= n do
    local b = str_byte(text, i)
    local len = 1
    if b >= 0xF0 then len = 4
    elseif b >= 0xE0 then len = 3
    elseif b >= 0xC0 then len = 2 end
    if i + len - 1 > n then len = 1 end
    k = k + 1
    out[k] = str_sub(text, i, i + len - 1)
    i = i + len
  end
  return out
end

---MARK: 画布
-- 内部画布: 8-bit RGBA 缓冲 + 像素混合 / 矩形 / 线段绘制
-- 不用 class/metatable: 内部函数直接接收 canvas 表, 避免热点逐像素方法查找

---comment alpha 混合写入 (偏移已由调用方保证在画布内)
---@param buf ffi.cdata* @uint8_t[] 像素缓冲
---@param o   integer    @字节偏移
local function blend(buf, o, r, g, b, a)
  if a >= 255 then
    buf[o] = r
    buf[o + 1] = g
    buf[o + 2] = b
    buf[o + 3] = 255
  elseif a > 0 then
    local inv = 255 - a
    buf[o] = floor((buf[o] * inv + r * a + 127) / 255)
    buf[o + 1] = floor((buf[o + 1] * inv + g * a + 127) / 255)
    buf[o + 2] = floor((buf[o + 2] * inv + b * a + 127) / 255)
    buf[o + 3] = 255
  end
end

---@param width  integer
---@param height integer
---@param r      integer
---@param g      integer
---@param b      integer
---@return table
local function new_canvas(width, height, r, g, b)
  local buf = ffi_new('uint8_t[?]', width * height * 4)
  local n = width * height
  local o = 0
  for _ = 1, n do
    buf[o] = r
    buf[o + 1] = g
    buf[o + 2] = b
    buf[o + 3] = 255
    o = o + 4
  end
  return { width = width, height = height, buf = buf }
end

---comment 填充矩形 (越界裁剪, 内联像素写避免逐点方法调用)
local function fill_rect(canvas, x, y, w, h, r, g, b, a)
  local W, H = canvas.width, canvas.height
  local x0, y0 = max(0, x), max(0, y)
  local x1, y1 = min(W - 1, x + w - 1), min(H - 1, y + h - 1)
  if x0 > x1 or y0 > y1 then return end
  local buf = canvas.buf
  local row = y0 * W * 4
  local row_step = W * 4
  for _ = y0, y1 do
    local o = row + x0 * 4
    local o_end = row + x1 * 4
    while o <= o_end do
      blend(buf, o, r, g, b, a)
      o = o + 4
    end
    row = row + row_step
  end
end

---comment Bresenham 线段 (越界像素忽略); width > 1 时按方块印章绘制粗线
local function line(canvas, x0, y0, x1, y1, r, g, b, a, width)
  x0, y0, x1, y1 = floor(x0), floor(y0), floor(x1), floor(y1)
  local W, H, buf = canvas.width, canvas.height, canvas.buf
  local thick = width ~= nil and width > 1
  local half = thick and floor(width / 2) or 0
  local dx = abs(x1 - x0)
  local dy = -abs(y1 - y0)
  local sx = x0 < x1 and 1 or -1
  local sy = y0 < y1 and 1 or -1
  local err = dx + dy
  while true do
    if thick then
      fill_rect(canvas, x0 - half, y0 - half, width, width, r, g, b, a)
    elseif x0 >= 0 and y0 >= 0 and x0 < W and y0 < H then
      blend(buf, (y0 * W + x0) * 4, r, g, b, a)
    end
    if x0 == x1 and y0 == y1 then break end
    local e2 = 2 * err
    if e2 >= dy then
      err = err + dy
      x0 = x0 + sx
    end
    if e2 <= dx then
      err = err + dx
      y0 = y0 + sy
    end
  end
end

---comment 多段折线 (干扰线/连接笔画)
---@param canvas table
---@param pts    number[][] @节点数组 {{x, y}, ...}
---@param width? integer
local function polyline(canvas, pts, r, g, b, a, width)
  for i = 1, #pts - 1 do
    local p, q = pts[i], pts[i + 1]
    line(canvas, p[1], p[2], q[1], q[2], r, g, b, a, width)
  end
end

---MARK: PNG 编码
local PNG_SIG = '\137PNG\r\n\26\n'

---comment 32 位大端无符号整数
---@param n integer
---@return string
local function be32(n)
  n = n % 4294967296
  return str_char(
    floor(n / 16777216) % 256,
    floor(n / 65536) % 256,
    floor(n / 256) % 256,
    n % 256
  )
end

---comment PNG chunk: 长度 + 类型 + 数据 + CRC32(类型..数据)
---@param tag  string
---@param data string
---@return string
local function chunk(tag, data)
  return be32(#data) .. tag .. data .. be32(zcrc32(tag .. data))
end

-- 复用原始扫描行缓冲; 超过上限的大图每次单独分配, 避免长期占用大块内存
local SCRATCH_LIMIT = 65536
local scratch = ffi.new('uint8_t[?]', SCRATCH_LIMIT)

---comment 画布编码为 PNG (color type 6 = RGBA, bit depth 8, filter 0)
---@param canvas table
---@param level  integer
---@return string
local function encode(canvas, level)
  local w, h, buf = canvas.width, canvas.height, canvas.buf
  local rowbytes = w * 4
  local row_step = rowbytes + 1
  local rawsize = h * row_step
  ---@type ffi.cdata*
  local raw
  if rawsize <= SCRATCH_LIMIT then
    raw = scratch
  else
    raw = ffi_new('uint8_t[?]', rawsize)
  end
  for y = 0, h - 1 do
    local d = y * row_step
    -- 每行首字节为 filter type 0 (None)
    raw[d] = 0
    ffi_copy(raw + d + 1, buf + y * rowbytes, rowbytes)
  end
  local idat = zcompress(raw, rawsize, level)
  if not idat then
    error('[Lua.Zlib.Png error]: zlib compress failed.', 3)
  end
  local ihdr = be32(w) .. be32(h) .. '\8\6\0\0\0'
  return PNG_SIG
    .. chunk('IHDR', ihdr)
    .. chunk('IDAT', idat)
    .. chunk('IEND', '')
end

---MARK: 文字渲染
---comment 绘制一个 5x7 字形, 按 scale 放大 (legacy 路径, 无抗锯齿)
local function draw_glyph(canvas, glyph, x0, y0, scale, r, g, b, a)
  for col = 0, 4 do
    local bits = glyph[col]
    if bits ~= 0 then
      for row = 0, 6 do
        if band(bits, lshift(1, row)) ~= 0 then
          fill_rect(canvas, x0 + col * scale, y0 + row * scale, scale, scale, r, g, b, a)
        end
      end
    end
  end
end

---MARK: 字符变换渲染 (P0)
-- 每字符渲染到独立的 0/255 mask 小画布, 再经「波浪位移 + 旋转 + 剪切」逆映射 +
-- 双线性采样贴到主画布: 双线性本身即亚像素抗锯齿, 去除整像素台阶特征
---comment 把字形写入 mask (0/255); jag 为真时随机给块加毛刺/缺口
local function build_glyph_mask(glyph, scale, mw, mh, pad, jag, rng)
  local mask = ffi_new('uint8_t[?]', mw * mh)
  local rand = rng.rand
  local s = scale
  for col = 0, 4 do
    local bits = glyph[col]
    if bits ~= 0 then
      for row = 0, 6 do
        if band(bits, lshift(1, row)) ~= 0 then
          local x = pad + col * s
          local y = pad + row * s
          local x1, y1 = x + s, y + s
          if jag and rand(100) <= 5 then
            -- 缺口: 只削掉块的一条边 (不做外扩增粗, 避免降低人眼识别率)
            local cut = max(1, floor(s / 3))
            if rand(2) == 1 then x1 = x1 - cut else x = x + cut end
          end
          local xa, xb = max(x, 0), min(x1, mw)
          local ya, yb = max(y, 0), min(y1, mh)
          if xa < xb then
            for yy = ya, yb - 1 do
              local base = yy * mw
              for xx = xa, xb - 1 do
                mask[base + xx] = 255
              end
            end
          end
        end
      end
    end
  end
  return mask
end

---comment 把 mask 经逆变换 + 双线性采样贴到主画布 (中心 cx, cy)
---@param rot   number @旋转角 (弧度)
---@param shear number @剪切系数
---@param wave  number @波浪位移幅度 (像素)
---@param freq_x number @x 方向波浪频率 (弧度/像素)
---@param freq_y number @y 方向波浪频率 (弧度/像素)
---@param ph    number @波浪相位
local function blit_glyph(canvas, mask, mw, mh, cx, cy, rot, shear,
                          wave, freq_x, freq_y, ph, r, g, b)
  local W, H, buf = canvas.width, canvas.height, canvas.buf
  local cos_r, sin_r = cos(rot), sin(rot)
  local half_w, half_h = mw * 0.5, mh * 0.5
  local rad = ceil(sqrt(half_w * half_w + half_h * half_h) + wave + 2)
  local x0 = max(0, floor(cx - rad))
  local x1 = min(W - 1, ceil(cx + rad))
  local y0 = max(0, floor(cy - rad))
  local y1 = min(H - 1, ceil(cy + rad))
  if x0 > x1 or y0 > y1 then return end
  local has_wave = wave > 0
  local has_shear = shear ~= 0
  local ph2 = ph * 1.7
  for py = y0, y1 do
    local dy = py + 0.5 - cy
    local row = py * W * 4
    for px = x0, x1 do
      local dx = px + 0.5 - cx
      local sx, sy = dx, dy
      if has_wave then
        sx = dx - wave * sin(freq_y * dy + ph)
        sy = dy - wave * sin(freq_x * dx + ph2)
      end
      -- 逆旋转 (R(-rot))
      local ux = sx * cos_r + sy * sin_r
      local uy = sy * cos_r - sx * sin_r
      -- 逆剪切 (正向: x' = x + shear * y)
      local gx = has_shear and (ux - shear * uy) or ux
      local gy = uy
      local fx = gx + half_w - 0.5
      local fy = gy + half_h - 0.5
      local ix, iy = floor(fx), floor(fy)
      local tx, ty = fx - ix, fy - iy
      local xa = ix >= 0 and ix < mw
      local xb = ix + 1 >= 0 and ix + 1 < mw
      local ya = iy >= 0 and iy < mh
      local yb = iy + 1 >= 0 and iy + 1 < mh
      if (xa or xb) and (ya or yb) then
        local a00 = (xa and ya) and mask[iy * mw + ix] or 0
        local a10 = (xb and ya) and mask[iy * mw + ix + 1] or 0
        local a01 = (xa and yb) and mask[(iy + 1) * mw + ix] or 0
        local a11 = (xb and yb) and mask[(iy + 1) * mw + ix + 1] or 0
        if a00 ~= 0 or a10 ~= 0 or a01 ~= 0 or a11 ~= 0 then
          local top = a00 + (a10 - a00) * tx
          local bot = a01 + (a11 - a01) * tx
          local a = floor(top + (bot - top) * ty + 0.5)
          if a > 0 then
            blend(buf, row + px * 4, r, g, b, a)
          end
        end
      end
    end
  end
end

---MARK: 随机源
-- 默认实例惰性创建: 用 ccsys.urandom 播种 (与 crypto/uuid, ccbson 同模式),
-- 避免每个进程固定种子导致验证码可预测; 指定 opt.seed 时用独立 ccrandom 流复现
local default_rng
local function get_rng()
  if not default_rng then
    default_rng = ccrandom(256, sys.urandom(32))
  end
  return default_rng
end

---comment 把 ccrandom 实例适配为内部随机接口 (rand(n) -> 1..n, randf() -> [0,1))
local function make_rng(r)
  local random, randf64 = r.random, r.randf64
  return {
    rand = function(n)
      return random(r, 1, n)
    end,
    randf = function()
      return randf64(r)
    end,
  }
end

---MARK: 颜色与背景 (P1)
---comment 四舍五入并钳制到 0..255
local function clamp255(v)
  v = floor(v + 0.5)
  if v < 0 then return 0 elseif v > 255 then return 255 end
  return v
end

---comment HSV -> RGB (0..255), h∈[0,1), s/v∈[0,1]
local function hsv_to_rgb(h, s, v)
  local i = floor(h * 6)
  local f = h * 6 - i
  local p = v * (1 - s)
  local q = v * (1 - f * s)
  local t = v * (1 - (1 - f) * s)
  local m = i % 6
  local r, g, b
  if m == 0 then r, g, b = v, t, p
  elseif m == 1 then r, g, b = q, v, p
  elseif m == 2 then r, g, b = p, v, t
  elseif m == 3 then r, g, b = p, q, v
  elseif m == 4 then r, g, b = t, p, v
  else r, g, b = v, p, q end
  return clamp255(r * 255), clamp255(g * 255), clamp255(b * 255), 255
end

---comment 相对亮度 (0..1), 用于随机前景色的对比度约束
local function luminance(r, g, b)
  return (r * 299 + g * 587 + b * 114) / 255000
end

---comment 连续 HSV 随机前景色: 与背景亮度保持足够对比, 避免离散调色板可枚举
local function random_color(bg_lum, rng)
  local h = rng.randf()
  local s = 0.55 + rng.randf() * 0.45
  local v = bg_lum > 0.5 and (0.28 + rng.randf() * 0.4) or (0.62 + rng.randf() * 0.35)
  local r, g, b, a = hsv_to_rgb(h, s, v)
  return { r, g, b, a }
end

---comment 填充背景: 纯色(强度 0) 或 低频四角渐变 + 低对比色块 + 高频周期斜纹/短划线
local function paint_background(canvas, br, bg_, bb, strength, blocks, rng)
  local W, H, buf = canvas.width, canvas.height, canvas.buf
  if strength <= 0 then
    local o = 0
    for _ = 1, W * H do
      buf[o] = br
      buf[o + 1] = bg_
      buf[o + 2] = bb
      buf[o + 3] = 255
      o = o + 4
    end
    return
  end
  local rand = rng.rand
  local span = floor(8 + 14 * strength)
  local corners = { }
  for i = 1, 4 do
    corners[i] = {
      clamp255(br + rand(span * 2 + 1) - 1 - span),
      clamp255(bg_ + rand(span * 2 + 1) - 1 - span),
      clamp255(bb + rand(span * 2 + 1) - 1 - span),
    }
  end
  local c00, c10, c01, c11 = corners[1], corners[2], corners[3], corners[4]
  local inv_w = W > 1 and 1 / (W - 1) or 0
  local inv_h = H > 1 and 1 / (H - 1) or 0
  for y = 0, H - 1 do
    local ty = y * inv_h
    local r0 = c00[1] + (c01[1] - c00[1]) * ty
    local g0 = c00[2] + (c01[2] - c00[2]) * ty
    local b0 = c00[3] + (c01[3] - c00[3]) * ty
    local r1 = c10[1] + (c11[1] - c10[1]) * ty
    local g1 = c10[2] + (c11[2] - c10[2]) * ty
    local b1 = c10[3] + (c11[3] - c10[3]) * ty
    local row = y * W * 4
    for x = 0, W - 1 do
      local tx = x * inv_w
      local o = row + x * 4
      buf[o] = clamp255(r0 + (r1 - r0) * tx)
      buf[o + 1] = clamp255(g0 + (g1 - g0) * tx)
      buf[o + 2] = clamp255(b0 + (b1 - b0) * tx)
      buf[o + 3] = 255
    end
  end
  -- 低对比色块: 破坏纯色背景假设, 但对比度远低于前景
  for _ = 1, blocks do
    local bw = max(2, rand(max(2, floor(W * 0.35))))
    local bh = max(2, rand(max(2, floor(H * 0.35))))
    local bx = rand(W) - 1
    local by = rand(H) - 1
    local a = floor((4 + rand(10)) * strength)
    fill_rect(canvas, bx, by, bw, bh,
      clamp255(br + rand(81) - 40),
      clamp255(bg_ + rand(81) - 40),
      clamp255(bb + rand(81) - 40), a)
  end
  -- 周期斜纹 (周期 4..6, 稀疏): 破坏 patch 均值下采样, 同时控制 PNG 压缩率损失
  local period = 4 + rand(3)
  local ta = floor((3 + rand(3)) * strength)
  if ta < 1 then ta = 1 end
  local tr = clamp255(br + rand(161) - 80)
  local tg = clamp255(bg_ + rand(161) - 80)
  local tb = clamp255(bb + rand(161) - 80)
  for y = 0, H - 1 do
    local row = y * W * 4
    for x = (y % period), W - 1, period do
      blend(buf, row + x * 4, tr, tg, tb, ta)
    end
  end
  -- 随机短划线纹理
  local nshort = floor(W * H / 900) + 1
  for _ = 1, nshort do
    local x0, y0 = rand(W) - 1, rand(H) - 1
    local len = 3 + rand(max(3, floor(W / 4)))
    local dy = rand(3) - 2
    line(canvas, x0, y0, x0 + len, y0 + dy,
      clamp255(br + rand(121) - 60),
      clamp255(bg_ + rand(121) - 60),
      clamp255(bb + rand(121) - 60),
      floor((4 + rand(4)) * strength))
  end
end

---MARK: 干扰元素 (P0)
---comment 干扰线: legacy 为细直线 + 中低 alpha; 强化为折线 + 粗线 + 高 alpha + 共享调色板
local function paint_lines(canvas, palette, count, max_width, rng, legacy, aligned)
  if count <= 0 then return end
  local rand = rng.rand
  local pal_n = #palette
  local W, H = canvas.width, canvas.height
  if legacy then
    for _ = 1, count do
      local color = palette[rand(pal_n)]
      local a = 80 + rand(90) - 1
      line(canvas, rand(W) - 1, rand(H) - 1, rand(W) - 1, rand(H) - 1,
        color[1], color[2], color[3], a)
    end
    return
  end
  for _ = 1, count do
    local color = palette[rand(pal_n)]
    -- aligned (shapes 开启): 干扰 alpha 贴近字形 (200..255), 去掉「半透明=干扰」信号
    local a = aligned and (200 + rand(56) - 1) or (150 + rand(70) - 1)
    local width = 1 + rand(max_width) - 1
    -- 从随机一条边穿到对边, 中间 2..4 个随机折点 (折线/曲线形态, 覆盖字形)
    local side = rand(4)
    local x0, y0, x1, y1
    if side == 1 then
      x0, y0, x1, y1 = -2, rand(H) - 1, W + 2, rand(H) - 1
    elseif side == 2 then
      x0, y0, x1, y1 = W + 2, rand(H) - 1, -2, rand(H) - 1
    elseif side == 3 then
      x0, y0, x1, y1 = rand(W) - 1, -2, rand(W) - 1, H + 2
    else
      x0, y0, x1, y1 = rand(W) - 1, H + 2, rand(W) - 1, -2
    end
    local pts = { { x0, y0 } }
    local k = 2 + rand(3)
    local mx_amp = W * 0.18
    local my_amp = H * 0.18
    for i = 1, k do
      local t = i / (k + 1)
      pts[#pts + 1] = {
        x0 + (x1 - x0) * t + (rand(W) - W * 0.5) / W * mx_amp,
        y0 + (y1 - y0) * t + (rand(H) - H * 0.5) / H * my_amp,
      }
    end
    pts[#pts + 1] = { x1, y1 }
    polyline(canvas, pts, color[1], color[2], color[3], a, width)
  end
end

---comment 噪点: legacy 为单像素散点; 强化为小色块/短线段/斑点簇的混合结构
local function paint_noise(canvas, palette, count, scale, rng, legacy, aligned)
  if count <= 0 then return end
  local rand, randf = rng.rand, rng.randf
  local pal_n = #palette
  local W, H, buf = canvas.width, canvas.height, canvas.buf
  local total_px = W * H
  if legacy then
    -- 像素索引 1 次 + 颜色/alpha 合并 1 次 (保持旧随机序列)
    local noise_span = pal_n * 120
    for _ = 1, count do
      local o = (rand(total_px) - 1) * 4
      local ca = rand(noise_span) - 1
      local color = palette[floor(ca / 120) + 1]
      local a = 60 + ca % 120
      blend(buf, o, color[1], color[2], color[3], a)
    end
    return
  end
  local max_len = max(2, floor(scale))
  for _ = 1, count do
    local color = palette[rand(pal_n)]
    local r, g, b = color[1], color[2], color[3]
    local kind = rand(10)
    if kind <= 3 then
      -- 小色块 (1..3 px 方块)
      local s = 1 + rand(2) - 1
      local x, y = rand(W) - 1, rand(H) - 1
      local a = aligned and (150 + rand(106) - 1) or (80 + rand(121) - 1)
      fill_rect(canvas, x, y, s, s, r, g, b, a)
    elseif kind <= 6 then
      -- 短线段 (随机方向, 1..2 px 宽)
      local x, y = rand(W) - 1, rand(H) - 1
      local len = 2 + rand(max_len) - 1
      local ang = randf() * PI * 2
      local a = aligned and (150 + rand(106) - 1) or (100 + rand(121) - 1)
      line(canvas, x, y, x + len * cos(ang), y + len * sin(ang),
        r, g, b, a, rand(2))
    else
      -- 斑点簇 (中心 + 2..5 邻点)
      local cx, cy = rand(W) - 1, rand(H) - 1
      local n = 2 + rand(3)
      local a = aligned and (150 + rand(106) - 1) or (60 + rand(121) - 1)
      for _ = 1, n do
        local x, y = cx + rand(5) - 3, cy + rand(5) - 3
        if x >= 0 and y >= 0 and x < W and y < H then
          blend(buf, (y * W + x) * 4, r, g, b, a)
        end
      end
    end
  end
end

---comment 连接笔画: 相邻字符之间画短折线 (共享字符颜色, 高 alpha), 破坏连通域分割
local function paint_bridges(canvas, palette, centers, count, max_width, scale, rng)
  local n = #centers
  if n < 2 or count <= 0 then return end
  local rand, randf = rng.rand, rng.randf
  local pal_n = #palette
  for _ = 1, count do
    local i = rand(n - 1)
    local p, q = centers[i], centers[i + 1]
    local color = palette[rand(pal_n)]
    local a = 200 + rand(55) - 1
    local width = 1 + rand(max_width) - 1
    local x0 = p.x + (randf() * 2 - 1) * p.half
    local y0 = p.y + (randf() * 2 - 1) * p.half * 0.7
    local x1 = q.x + (randf() * 2 - 1) * q.half
    local y1 = q.y + (randf() * 2 - 1) * q.half * 0.7
    local mx = (x0 + x1) * 0.5 + (randf() * 2 - 1) * scale * 1.5
    local my = (y0 + y1) * 0.5 + (randf() * 2 - 1) * scale * 1.5
    polyline(canvas, { { x0, y0 }, { mx, my }, { x1, y1 } },
      color[1], color[2], color[3], a, width)
  end
end

---MARK: 几何干扰基元 (shapes)
-- opt.shapes > 0 时启用: 随机闭合多边形 (3..6 边, 含三角形) 无恒定曲率,
-- 无法用圆/环的单一参数描述; 与字形共享 palette 与 alpha 区间, 颜色/透明度分布重叠
---comment 以 (cx, cy) 为中心的随机闭合多边形轮廓 (顶点角度抖动 + 半径随机)
local function paint_polygon(canvas, color, alpha, width, cx, cy, radius, rng)
  local rand, randf = rng.rand, rng.randf
  local k = 3 + rand(4)
  local step_a = PI * 2 / k
  local rot = randf() * PI * 2
  local pts = { }
  for i = 0, k - 1 do
    local a = rot + i * step_a + (randf() - 0.5) * step_a * 0.6
    local rr = radius * (0.6 + randf() * 0.4)
    pts[i + 1] = { cx + cos(a) * rr, cy + sin(a) * rr }
  end
  pts[k + 1] = pts[1]
  polyline(canvas, pts, color[1], color[2], color[3], alpha, width)
end

---comment 随机位置画 count 个多边形干扰基元 (尺寸在字符量级, 高 alpha)
local function paint_shape(canvas, palette, count, scale, rng)
  if count <= 0 then return end
  local rand = rng.rand
  local pal_n = #palette
  local W, H = canvas.width, canvas.height
  local r_min = max(3, floor(scale * 1.2))
  local r_max = max(r_min + 1, floor(scale * 2.4))
  local sw = max(1, floor(scale / 2))
  for _ = 1, count do
    local color = palette[rand(pal_n)]
    local radius = r_min + rand(r_max - r_min) - 1
    local cx = rand(W) - 1
    local cy = rand(H) - 1
    local width = 1 + rand(sw) - 1
    local a = 200 + rand(56) - 1
    paint_polygon(canvas, color, a, width, cx, cy, radius, rng)
  end
end

---MARK: 后处理 (P1)
---comment 通道错位 (R/B 水平偏移) + 有序抖动 (2x2 相位) + 颜色量化 (截断低位, 压缩友好)
local function post_process(canvas, aberr, dither, quant)
  if aberr <= 0 and dither <= 0 and quant <= 0 then return end
  local qmask = quant > 0 and (256 - lshift(1, quant)) or 255
  local W, H, buf = canvas.width, canvas.height, canvas.buf
  local nbytes = W * H * 4
  local copy = ffi_new('uint8_t[?]', nbytes)
  ffi_copy(copy, buf, nbytes)
  local row_cells = W * 4
  for y = 0, H - 1 do
    local row = y * row_cells
    for x = 0, W - 1 do
      local o = row + x * 4
      local r, g, b = copy[o], copy[o + 1], copy[o + 2]
      if aberr > 0 then
        local xr = x - aberr
        if xr < 0 then xr = 0 end
        local xb = x + aberr
        if xb >= W then xb = W - 1 end
        local r2 = copy[row + xr * 4]
        local b2 = copy[row + xb * 4 + 2]
        -- 只在明显边缘处做色散 (平滑背景保持原值), 避免全图熵增高拖累压缩
        if abs(r - r2) + abs(b - b2) > 24 then
          r = floor((r + r2) * 0.5)
          b = floor((b + b2) * 0.5)
        end
      end
      if dither > 0 then
        local m = (x + lshift(y, 1)) % 4
        local d = m == 0 and -dither or (m == 1 and dither or 0)
        r = r + d
        if r < 0 then r = 0 elseif r > 255 then r = 255 end
        g = g + d
        if g < 0 then g = 0 elseif g > 255 then g = 255 end
        b = b + d
        if b < 0 then b = 0 elseif b > 255 then b = 255 end
      end
      if quant > 0 then
        r = band(r, qmask)
        g = band(g, qmask)
        b = band(b, qmask)
      end
      buf[o] = r
      buf[o + 1] = g
      buf[o + 2] = b
    end
  end
end

---MARK: 选项校验
local function to_int(v, name, lo, hi, level)
  if type(v) ~= 'number' or v ~= floor(v) or v < lo or (hi and v > hi) then
    error(str_format('[Lua.Zlib.Png error]: invalid option `%s` -> %s', name, tostring(v)), level or 3)
  end
  return v
end

local function to_num(v, name, lo, hi, level)
  if type(v) ~= 'number' or v ~= v or v < lo or (hi and v > hi) then
    error(str_format('[Lua.Zlib.Png error]: invalid option `%s` -> %s', name, tostring(v)), level or 3)
  end
  return v
end

local DEFAULT_COLORS = {
  0x1F4E79, -- 深蓝
  0xB03A2E, -- 砖红
  0x1E8449, -- 深绿
  0x6C3483, -- 紫
  0xB9770E, -- 赭黄
  0x2E4053, -- 蓝灰
}

local DEFAULT_CHARSET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'

---comment 构造调色板: `colors` 优先, 其次 `color` 单色, 否则按模式取随机连续 HSV / 内置默认调色板
---@param opt    Lua.Zlib.PngOptions
---@param mode   string  @'random' | 'fixed'
---@param bg_lum number  @背景相对亮度 (随机前景色的对比度约束)
---@param rng    table
---@param count  integer @随机调色板最少色数 (通常 ≥ 字符数)
---@return integer[][]
local function build_palette(opt, mode, bg_lum, rng, count)
  local src = opt.colors
  if src ~= nil and type(src) ~= 'table' then
    error('[Lua.Zlib.Png error]: option `colors` must be an array.', 3)
  end
  if src == nil and opt.color ~= nil then
    src = { opt.color }
  end
  local out = { }
  local k = 0
  if src ~= nil then
    for i = 1, #src do
      local r, g, b, a = parse_color(src[i])
      k = k + 1
      out[k] = { r, g, b, a }
    end
    if k == 0 then
      error('[Lua.Zlib.Png error]: option `colors` must not be empty.', 3)
    end
    return out
  end
  if mode == 'fixed' then
    for i = 1, #DEFAULT_COLORS do
      out[i] = { parse_color(DEFAULT_COLORS[i]) }
    end
    return out
  end
  local n = max(4, count)
  for i = 1, n do
    out[i] = random_color(bg_lum, rng)
  end
  return out
end

local MAX_DIM = 4096

---MARK: 公开 API

---@class Lua.Zlib.PngOptions
---@field width?      integer         @画布宽度(像素, 缺省按文字+padding 自动计算)
---@field height?     integer         @画布高度(像素, 缺省按文字+padding+jitter 自动计算)
---@field scale?      integer         @字形放大倍数(默认 3, 5x7 -> 15x21)
---@field spacing?    integer         @字符间距(像素, 默认等于 scale)
---@field padding?    integer         @自动尺寸时的边距(像素, 默认 4)
---@field jitter?     integer         @每字符垂直随机偏移幅度(像素, 默认等于 scale, 0 关闭)
---@field noise?      integer         @噪点单元数(默认 width*height/50 取整, 0 关闭)
---@field lines?      integer         @干扰线条数(默认 2, 0 关闭)
---@field color?      Lua.Zlib.PngColor   @前景单色(默认使用内置调色板)
---@field colors?     Lua.Zlib.PngColor[] @前景调色板(覆盖 color, 每个字符随机取色)
---@field bg?         Lua.Zlib.PngColor   @背景色(默认白色)
---@field seed?       integer         @随机种子(相同种子输出一致, 仅测试/复现; 默认 ccrandom 实例)
---@field level?      integer         @zlib 压缩级别 0-9(默认 6)
---@field legacy?     boolean         @默认 true 为旧版风格; 传 false 才启用强化特性
---@field variants?   boolean         @随机缺口/毛刺 (默认 true)
---@field rotate?     integer         @每字符最大旋转角(度, 默认 10, 0 关闭)
---@field shear?      number          @每字符最大剪切系数(默认 0.15, 0 关闭)
---@field distort?    integer         @波浪位移幅度(像素, 默认 floor(scale*0.5), 0 关闭)
---@field jitter_x?   integer         @每字符水平抖动幅度(像素, 默认 floor(scale/2), 0 关闭)
---@field overlap?    integer         @相邻字符允许重叠像素(默认 floor(scale/3), 0 关闭)
---@field bridges?    integer         @字符间连接笔画数(默认 1, 0 关闭)
---@field palette?    string          @调色板模式 'random'(连续 HSV, 默认) | 'fixed'(内置 6 色)
---@field bg_texture? number|boolean  @背景纹理强度 0..1(默认 1; false/0 关闭)
---@field bg_blocks?  integer         @背景低对比色块数(默认 6, 0 关闭)
---@field aberration? integer         @RGB 通道错位位移(像素, 默认 1, 0 关闭)
---@field dither?     integer         @最终像素有序抖动幅度(默认 0 关闭)
---@field quantize?   integer         @RGB 每通道截断低位数 0..7(默认 2, 压缩友好; 0 关闭)
---@field shapes?     integer         @随机闭合多边形(3..6 边)干扰基元数量(默认 0 关闭; 开启后干扰线与噪点 alpha 与字形同区间)

---@class Lua.Zlib.Png
local png = { }

local default_opt = { }

---comment 把文字渲染为 PNG 图片(验证码风格: 彩色字形 + 垂直抖动 + 干扰线 + 噪点)
---@param text string              @待渲染文字(内嵌 ASCII 5x7 字形, 非 ASCII 按 `?` 绘制)
---@param opt?  Lua.Zlib.PngOptions
---@return string @PNG 二进制数据(8-bit RGBA)
function png.render(text, opt)
  if type(text) ~= 'string' then
    error('[Lua.Zlib.Png error]: text must be a string.', 2)
  end
  opt = opt or default_opt

  local legacy = opt.legacy ~= false
  local scale   = to_int(opt.scale == nil and 3 or opt.scale, 'scale', 1, 64, 2)
  local spacing = to_int(opt.spacing == nil and scale or opt.spacing, 'spacing', 0, 4096, 2)
  local padding = to_int(opt.padding == nil and 4 or opt.padding, 'padding', 0, 4096, 2)
  local jitter  = to_int(opt.jitter == nil and scale or opt.jitter, 'jitter', 0, 4096, 2)
  local lines   = to_int(opt.lines == nil and 2 or opt.lines, 'lines', 0, 4096, 2)
  local noise   = opt.noise
  if noise ~= nil then
    noise = to_int(noise, 'noise', 0, 1000000, 2)
  end
  local level = to_int(opt.level == nil and 6 or opt.level, 'level', 0, 9, 2)

  -- 强化选项: 默认 legacy 关闭; 传 `legacy = false` 开启 (显式传入的选项仍做合法性校验)
  local rotate   = to_int(opt.rotate == nil and 10 or opt.rotate, 'rotate', 0, 90, 2)
  local shear    = to_num(opt.shear == nil and 0.15 or opt.shear, 'shear', 0, 1, 2)
  local distort  = to_int(opt.distort == nil and floor(scale * 0.5) or opt.distort, 'distort', 0, 4096, 2)
  local jitter_x = to_int(opt.jitter_x == nil and max(1, floor(scale / 2)) or opt.jitter_x, 'jitter_x', 0, 4096, 2)
  local overlap  = to_int(opt.overlap == nil and max(1, floor(scale / 3)) or opt.overlap, 'overlap', 0, 4096, 2)
  local bridges  = to_int(opt.bridges == nil and 1 or opt.bridges, 'bridges', 0, 1024, 2)
  local variants = opt.variants ~= false
  local aberration = to_int(opt.aberration == nil and 1 or opt.aberration, 'aberration', 0, 16, 2)
  local dither   = to_int(opt.dither == nil and 0 or opt.dither, 'dither', 0, 8, 2)
  local quantize = to_int(opt.quantize == nil and 2 or opt.quantize, 'quantize', 0, 7, 2)
  local shapes   = to_int(opt.shapes == nil and 0 or opt.shapes, 'shapes', 0, 1024, 2)
  local bg_blocks = to_int(opt.bg_blocks == nil and 6 or opt.bg_blocks, 'bg_blocks', 0, 1024, 2)
  local palette_mode = opt.palette or (legacy and 'fixed' or 'random')
  if palette_mode ~= 'random' and palette_mode ~= 'fixed' then
    error(str_format('[Lua.Zlib.Png error]: invalid option `palette` -> %s', tostring(palette_mode)), 2)
  end
  local bg_texture
  if opt.bg_texture == nil then
    bg_texture = legacy and 0 or 1
  elseif opt.bg_texture == true then
    bg_texture = 1
  elseif opt.bg_texture == false then
    bg_texture = 0
  else
    bg_texture = to_num(opt.bg_texture, 'bg_texture', 0, 1, 2)
  end
  local line_width = legacy and 1 or max(1, floor(scale / 2))
  if legacy then
    -- legacy: 关闭全部强化特性 (显式传入的选项已校验, 但行为回到旧版)
    rotate, shear, distort, jitter_x, overlap, bridges = 0, 0, 0, 0, 0, 0
    variants = false
    aberration, dither, quantize, shapes, bg_blocks, bg_texture = 0, 0, 0, 0, 0, 0
  end

  local chars = utf8_chars(text)
  local n = #chars
  local cell = 5 * scale
  local step = cell + spacing
  local text_w = n > 0 and (n * cell + (n - 1) * spacing) or 0
  local text_h = 7 * scale

  local width, height
  if opt.width ~= nil then
    width = to_int(opt.width, 'width', 1, MAX_DIM, 2)
  else
    width = max(1, text_w + padding * 2)
  end
  if opt.height ~= nil then
    height = to_int(opt.height, 'height', 1, MAX_DIM, 2)
  else
    height = max(1, text_h + padding * 2 + jitter * 2)
  end
  if width > MAX_DIM or height > MAX_DIM then
    error(str_format('[Lua.Zlib.Png error]: canvas size exceeds %d (got %dx%d).', MAX_DIM, width, height), 2)
  end

  -- 随机源: 默认 ccrandom 实例 (ccsys.urandom 播种); 显式 seed 时用独立 ccrandom 流 (复现)
  local rng
  if opt.seed ~= nil then
    local seed = to_int(opt.seed, 'seed', -2147483647, 2147483647, 2)
    rng = make_rng(ccrandom(128, abs(seed)))
  else
    rng = make_rng(get_rng())
  end
  local rand, randf = rng.rand, rng.randf

  local br, bg_, bb = parse_color(opt.bg or 0xFFFFFF)
  local bg_lum = luminance(br, bg_, bb)
  local palette = build_palette(opt, palette_mode, bg_lum, rng, n + 2)
  local canvas = new_canvas(width, height, br, bg_, bb)
  paint_background(canvas, br, bg_, bb, bg_texture, bg_blocks, rng)

  -- 自动噪点数按面积比例 (调用方显式传 0 可关闭)
  if noise == nil then
    noise = floor(width * height / 90)
  end

  local rotate_rad = rotate * PI / 180
  local pal_n = #palette
  local centers = { }

  -- 1) 字形排版: 逐字符随机重叠 → 整行居中
  local rel_x = { }
  local actual_w = 0
  if n > 0 then
    local acc = 0
    for i = 1, n do
      rel_x[i] = acc
      if i < n then
        if overlap > 0 then
          acc = acc + step - (rand(overlap + 1) - 1)
        else
          acc = acc + step
        end
      end
    end
    actual_w = acc + cell
  end
  local ox = floor((width - actual_w) / 2)
  local oy = floor((height - text_h) / 2)

  -- 2) 前置几何基元: 约 1/3 多边形画在字形之下 (字形压住它们)
  local shapes_before = floor(shapes / 3)
  if shapes_before > 0 then
    paint_shape(canvas, palette, shapes_before, scale, rng)
  end

  -- 3) 字形: 每字符随机调色板取色 + 垂直/水平抖动 + 随机缺口 + 变换渲染
  for i = 1, n do
    local ch = chars[i]
    local byte = #ch == 1 and str_byte(ch) or 0x3F
    local idx = byte - 0x20
    if idx < 0 or idx > 94 then idx = 0x3F - 0x20 end
    local color = palette[rand(pal_n)]
    local x = ox + rel_x[i]
    local y = oy + rand(jitter * 2 + 1) - 1 - jitter
    if jitter_x > 0 then
      x = x + rand(jitter_x * 2 + 1) - 1 - jitter_x
    end
    local cx = x + cell * 0.5
    local cy = y + text_h * 0.5
    centers[i] = { x = cx, y = cy, half = cell * 0.5 }
    if legacy then
      draw_glyph(canvas, GLYPHS[idx] or GLYPH_QMARK, x, y, scale,
        color[1], color[2], color[3], color[4])
    else
      -- 不做「加粗」变体: 5x7 点阵膨胀会把内孔糊实, 明显降低人眼识别率;
      -- 对抗特征交给旋转/剪切/重叠/干扰, 字形本身只做轻微缺口
      local jag = variants and rand(2) == 1
      local glyph = GLYPHS[idx] or GLYPH_QMARK
      local rot = rotate > 0 and (randf() * 2 - 1) * rotate_rad or 0
      local sh = shear > 0 and (randf() * 2 - 1) * shear or 0
      local wave = distort > 0 and randf() * distort or 0
      local fx = 0.16 + randf() * 0.24
      local fy = 0.16 + randf() * 0.24
      local ph = randf() * PI * 2
      local pad = ceil(scale * 2 + wave + 1)
      local mw = cell + pad * 2
      local mh = text_h + pad * 2
      local mask = build_glyph_mask(glyph, scale, mw, mh, pad, jag, rng)
      blit_glyph(canvas, mask, mw, mh, cx, cy, rot, sh, wave, fx, fy, ph,
        color[1], color[2], color[3])
    end
  end

  -- 4) 后置几何基元: 其余 2/3 多边形画在字形之上, 与字形前后穿插
  if shapes > shapes_before then
    paint_shape(canvas, palette, shapes - shapes_before, scale, rng)
  end

  -- 5) 连接笔画: 相邻字符间的短折线, 破坏连通域分割
  if not legacy and bridges > 0 and n > 1 then
    paint_bridges(canvas, palette, centers, bridges, line_width, scale, rng)
  end

  -- 6) 干扰线 (shapes 开启时 alpha 与字形同区间)
  local align = shapes > 0
  paint_lines(canvas, palette, lines, line_width, rng, legacy, align)

  -- 7) 噪点
  paint_noise(canvas, palette, noise, scale, rng, legacy, align)

  -- 8) 后处理: RGB 通道错位 + 有序抖动 + 颜色量化
  post_process(canvas, aberration, dither, quantize)

  return encode(canvas, level)
end

---comment 生成随机验证码文本(使用 ccrandom 默认实例, 由 ccsys.urandom 播种)
---@param len?     integer @长度(默认 4)
---@param charset? string  @字符集(默认去掉了 0/O/1/I 的数字+大写字母)
---@return string
function png.random_text(len, charset)
  len = len == nil and 4 or to_int(len, 'len', 0, 1024, 2)
  local chars = utf8_chars(charset or DEFAULT_CHARSET)
  local n = #chars
  if n == 0 then
    error('[Lua.Zlib.Png error]: charset must not be empty.', 2)
  end
  local rng = get_rng()
  local choice = rng.choice
  local out = { }
  for i = 1, len do
    out[i] = choice(rng, chars)
  end
  return tconcat(out)
end

return png
