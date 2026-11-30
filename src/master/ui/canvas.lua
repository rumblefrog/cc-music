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

function Canvas:hit(x, y)
    for i = #self.regions, 1, -1 do
        local r = self.regions[i]
        if x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] then return r[5], x - r[1] + 1, y - r[2] + 1 end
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
