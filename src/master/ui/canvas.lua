-- Minimal double-buffered canvas with touch regions. Only rows that changed since the last frame are
-- sent to the monitor, which keeps network traffic and flicker down on big monitors.
local Canvas = {}
Canvas.__index = Canvas

local HEX = {}
for i = 0, 15 do HEX[2 ^ i] = ("0123456789abcdef"):sub(i + 1, i + 1) end

function Canvas.new(target)
    local self = setmetatable({ target = target, last = {} }, Canvas)
    self:resize()
    return self
end

function Canvas:resize()
    self.w, self.h = self.target.getSize()
    self.last = {}
    self:clear()
end

function Canvas:clear(bg)
    local b = HEX[bg or colors.black]
    self.ch, self.fg, self.bg = {}, {}, {}
    for y = 1, self.h do
        local c, f, g = {}, {}, {}
        for x = 1, self.w do c[x] = " "; f[x] = "0"; g[x] = b end
        self.ch[y], self.fg[y], self.bg[y] = c, f, g
    end
    self.regions = {}
end

function Canvas:fill(x, y, w, h, bg)
    local b = HEX[bg]
    for yy = math.max(1, y), math.min(self.h, y + h - 1) do
        local c, g = self.ch[yy], self.bg[yy]
        for xx = math.max(1, x), math.min(self.w, x + w - 1) do c[xx] = " "; g[xx] = b end
    end
end

--- Draw text; bg = nil keeps the existing background.
function Canvas:text(x, y, s, fg, bg)
    if y < 1 or y > self.h then return end
    s = tostring(s)
    local c, f, g = self.ch[y], self.fg[y], self.bg[y]
    local fh, bh = HEX[fg or colors.white], bg and HEX[bg]
    for i = 1, #s do
        local xx = x + i - 1
        if xx >= 1 and xx <= self.w then
            c[xx] = s:sub(i, i)
            f[xx] = fh
            if bh then g[xx] = bh end
        end
    end
end

function Canvas:center(x, y, w, s, fg, bg)
    s = tostring(s)
    if #s > w then s = s:sub(1, w) end
    self:text(x + math.floor((w - #s) / 2), y, s, fg, bg)
end

--- Register a touch region (later registrations win).
function Canvas:region(x, y, w, h, fn)
    self.regions[#self.regions + 1] = { x, y, x + w - 1, y + h - 1, fn }
end

--- A filled button with a centred label.
function Canvas:button(x, y, w, h, label, fg, bg, fn)
    self:fill(x, y, w, h, bg)
    self:center(x, y + math.floor((h - 1) / 2), w, label, fg, bg)
    if fn then self:region(x, y, w, h, fn) end
end

--- Set one cell to an exact character (a one-byte string) and colours.
function Canvas:cell(x, y, ch, fg, bg)
    if x < 1 or x > self.w or y < 1 or y > self.h then return end
    self.ch[y][x] = ch
    self.fg[y][x] = HEX[fg]
    self.bg[y][x] = HEX[bg]
end

--- A 2x3 "teletext" cell: bits 1 TL, 2 TR, 4 ML, 8 MR, 16 BL, 32 BR are drawn in `on`, the rest in `off`.
function Canvas:sub(x, y, bits, on, off)
    if bits >= 32 then bits, on, off = 63 - bits, off, on end
    self:cell(x, y, string.char(128 + bits), on, off)
end

--- A filled rectangle with its corner sub-pixels cut away, which reads as rounded on a monitor.
-- `under` is the colour behind the shape.
function Canvas:pill(x, y, w, h, bg, under)
    self:fill(x, y, w, h, bg)
    if w < 2 then return end
    if h == 1 then
        return -- one-row shapes are too thin to round without looking jagged
    else
        self:sub(x, y, 63 - 1, bg, under)
        self:sub(x + w - 1, y, 63 - 2, bg, under)
        self:sub(x, y + h - 1, 63 - 16, bg, under)
        self:sub(x + w - 1, y + h - 1, 63 - 32, bg, under)
    end
end

--- A rounded two-row tile whose bottom sub-pixel row is left empty, so tiles in consecutive rows
-- stay apart.
function Canvas:tile2(x, y, w, bg, under)
    self:fill(x, y, w, 1, bg)
    for xx = x, x + w - 1 do self:sub(xx, y + 1, 15, bg, under) end
    if w < 2 then return end
    self:sub(x, y, 63 - 1, bg, under)
    self:sub(x + w - 1, y, 63 - 2, bg, under)
    self:sub(x, y + 1, 15 - 4, bg, under)
    self:sub(x + w - 1, y + 1, 15 - 8, bg, under)
end

--- A thin horizontal line through the middle of a row (one sub-pixel high).
function Canvas:hline(x, y, w, fg, bg, bits)
    for xx = x, x + w - 1 do self:sub(xx, y, bits or 12, fg, bg) end
end

--- Large text: each font pixel becomes one sub-pixel, so glyphs are 3 rows tall. Returns the width in cells.
--- Width in characters of s drawn with Canvas:big.
function Canvas.big_width(s, font)
    local first, rows, data = font.first, font.rows, font.data
    local n = 0
    for i = 1, #s do
        local c = s:byte(i)
        if c == 32 then n = n + 3
        else
            local base = (c - first) * rows
            local lo, hi = 7, -1
            for r = 1, rows do
                local m = data:byte(base + r) - 48
                for b = 0, 5 do
                    if math.floor(m / 2 ^ b) % 2 == 1 then
                        if b < lo then lo = b end
                        if b > hi then hi = b end
                    end
                end
            end
            n = n + (hi >= lo and (hi - lo + 1) or 0) + 1
        end
    end
    return math.ceil(n / 2)
end

function Canvas:big(x, y, s, fg, bg, font)
    local first, rows, data = font.first, font.rows, font.data
    -- Lay the string out as a sub-pixel bitmap with proportional spacing.
    local cols = {}
    for i = 1, #s do
        local c = s:byte(i)
        if c == 32 then
            cols[#cols + 1] = 0; cols[#cols + 1] = 0; cols[#cols + 1] = 0
        else
            local base = (c - first) * rows
            local masks, lo, hi = {}, 7, -1
            for r = 1, rows do
                local m = data:byte(base + r) - 48
                masks[r] = m
                for b = 0, 5 do
                    if math.floor(m / 2 ^ b) % 2 == 1 then
                        if b < lo then lo = b end
                        if b > hi then hi = b end
                    end
                end
            end
            for b = lo, hi do
                local col = 0
                for r = 1, rows do
                    if math.floor(masks[r] / 2 ^ b) % 2 == 1 then col = col + 2 ^ (r - 1) end
                end
                cols[#cols + 1] = col
            end
            cols[#cols + 1] = 0
        end
    end
    local cw = math.ceil(#cols / 2)
    local function px(cx, r) local col = cols[cx]; return col and math.floor(col / 2 ^ r) % 2 == 1 end
    for cy = 0, math.ceil(rows / 3) - 1 do
        for cx = 0, cw - 1 do
            local bits = 0
            local l, rgt = cx * 2 + 1, cx * 2 + 2
            for k = 0, 2 do
                local r = cy * 3 + k
                if px(l, r) then bits = bits + 2 ^ (k * 2) end
                if px(rgt, r) then bits = bits + 2 ^ (k * 2 + 1) end
            end
            self:sub(x + cx, y + cy, bits, fg, bg)
        end
    end
    return cw
end

--- Recolour the cells inside a rectangle (x1, y1)..(x2, y2).
function Canvas:recolour_rect(x1, y1, x2, y2, fg_map, bg_map)
    local f2, b2 = {}, {}
    for k, v in pairs(fg_map) do f2[HEX[k]] = HEX[v] end
    for k, v in pairs(bg_map) do b2[HEX[k]] = HEX[v] end
    for y = math.max(1, y1), math.min(self.h, y2) do
        local f, g = self.fg[y], self.bg[y]
        for x = math.max(1, x1), math.min(self.w, x2) do
            f[x] = f2[f[x]] or f[x]
            g[x] = b2[g[x]] or g[x]
        end
    end
end

--- Recolour everything drawn so far (used to dim the screen behind a sheet). map: colour -> colour.
function Canvas:recolour(fg_map, bg_map)
    local f2, b2 = {}, {}
    for k, v in pairs(fg_map) do f2[HEX[k]] = HEX[v] end
    for k, v in pairs(bg_map) do b2[HEX[k]] = HEX[v] end
    for y = 1, self.h do
        local f, g = self.fg[y], self.bg[y]
        for x = 1, self.w do
            f[x] = f2[f[x]] or f[x]
            g[x] = b2[g[x]] or g[x]
        end
    end
end

function Canvas:hit(x, y)
    for i = #self.regions, 1, -1 do
        local r = self.regions[i]
        if x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] then return r[5], x - r[1] + 1, y - r[2] + 1, r end
    end
end

function Canvas:flush()
    local t = self.target
    for y = 1, self.h do
        local a, b, c = table.concat(self.ch[y]), table.concat(self.fg[y]), table.concat(self.bg[y])
        local key = a .. b .. c
        if self.last[y] ~= key then
            t.setCursorPos(1, y)
            t.blit(a, b, c)
            self.last[y] = key
        end
    end
end

return Canvas
