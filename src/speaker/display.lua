-- Now-playing display: the song title and a progress bar on every monitor attached to the computer.
--
-- Built for a short strip of advanced monitors (any width x 1 tall) used as signage. There are no
-- controls. A computer with an ender modem and a monitor but no speakers is a display only; a speaker
-- computer with a monitor attached shows it too.
--
-- The layout is picked per monitor from its size:
--   big      title in large blocky letters (3 rows), artist and state, then time and progress bar.
--            On a 5-row monitor (any 1-tall strip) the artist line goes above the title instead.
--            Used at the largest text scale that gives 5+ rows and 24+ columns (a 3x1 strip or wider).
--   compact  title, artist and progress bar in plain text, for narrow monitors.
-- Titles that don't fit scroll as a marquee. Every display scrolls in step with the others, because
-- the scroll is timed from when the song started on the master.
local BIG = require("shared.bigfont")

local D = {}
D.monitors = {}   -- list of { name, m, w, h, scale, big, last = {} }

local floor, max, min = math.floor, math.max, math.min

-- Colours (blit hex digits) and the palette set on each monitor: dark, like the master's monitor.
local BG, TEXT, DIM, TRACK, ACCENT, WARN = "f", "0", "8", "7", "b", "1"
local PALETTE = {
    [colors.black] = 0x161618, [colors.white] = 0xf2f2f4, [colors.lightGray] = 0x9a9aa1,
    [colors.gray] = 0x3a3a3f, [colors.blue] = 0x4da3ff, [colors.orange] = 0xe8a33d,
}

local HOLD_MS = 2500        -- a long title rests at its start this long before (and between) scrolls
local BIG_STEP_MS = 90      -- big title: one half-cell per step
local SMALL_STEP_MS = 220   -- plain text: one cell per step
local GAP = "     "         -- between the end of a scrolling title and its next start

---------------------------------------------------------------------------
-- Song state, from the master's INFO broadcasts
---------------------------------------------------------------------------
local info = {}         -- title, artist, state, pos, dur, name
local info_t = 0        -- master's clock when it sent info (pos was measured then)
local anchor = 0        -- epoch ms the current title started scrolling from
local master_ok = false

--- New song info from the master. sent_at is the message's timestamp.
function D.set_info(t, sent_at)
    local key = tostring(t.title) .. "\0" .. tostring(t.artist)
    local old = tostring(info.title) .. "\0" .. tostring(info.artist)
    info, info_t = t, sent_at
    if key ~= old then anchor = sent_at - (tonumber(t.pos) or 0) end
end

function D.set_online(ok) master_ok = ok end

local function position(now)
    local dur = tonumber(info.dur) or 0
    local p = tonumber(info.pos) or 0
    if info.state == "playing" then p = p + (now - info_t) end
    return max(0, min(p, dur)), dur
end

local function fmt_time(ms)
    local s = floor(ms / 1000)
    return ("%d:%02d"):format(floor(s / 60), s % 60)
end

---------------------------------------------------------------------------
-- Monitors
---------------------------------------------------------------------------
--- Character size of a monitor bx x by blocks at a text scale (CC:Tweaked's own formula).
local function size_at(bx, by, scale)
    return max(1, floor((bx * 64 - 20) / (6 * scale) + 0.5)), max(1, floor((by * 64 - 20) / (9 * scale) + 0.5))
end

--- Pick the text scale and layout for a monitor.
local function fit(mon)
    local m = mon.m
    m.setTextScale(0.5)
    local w, h = m.getSize()
    -- Work out the monitor's size in blocks from its size at scale 0.5.
    local bx, by = max(1, floor((w * 3 + 20) / 64 + 0.5)), max(1, floor((h * 4.5 + 20) / 64 + 0.5))
    local scale, big
    for s = 5, 1, -0.5 do
        local cw, ch = size_at(bx, by, s)
        if ch >= 5 and cw >= 24 then scale, big = s, true; break end
    end
    if not scale then
        for s = 5, 0.5, -0.5 do
            local cw, ch = size_at(bx, by, s)
            if ch >= 3 and cw >= 16 then scale = s; break end
        end
    end
    scale = scale or 0.5
    if scale ~= 0.5 then m.setTextScale(scale) end
    mon.scale, mon.big = scale, big or false
    mon.w, mon.h = m.getSize()
    mon.blocks = bx .. "x" .. by
    mon.last = {}
    if m.setPaletteColour then
        for c, rgb in pairs(PALETTE) do m.setPaletteColour(c, rgb) end
    end
    m.setBackgroundColour(colors.black)
    m.clear()
end

--- Find every monitor attached (directly or over wired modems) and set it up.
function D.attach()
    local list = {}
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "monitor") then
            local mon = { name = name, m = peripheral.wrap(name) }
            local ok = pcall(fit, mon)
            if ok then list[#list + 1] = mon end
        end
    end
    D.monitors = list
    return #list
end

--- A monitor was resized (blocks added or removed). Ignores the resizes our own text scale changes cause.
function D.resized(name)
    for _, mon in ipairs(D.monitors) do
        if mon.name == name then
            local w, h = mon.m.getSize()
            if w ~= mon.w or h ~= mon.h then pcall(fit, mon) end
        end
    end
end

function D.describe()
    local out = {}
    for _, mon in ipairs(D.monitors) do
        out[#out + 1] = ("%s (%s blocks, %dx%d at scale %s)"):format(mon.name, mon.blocks or "?", mon.w, mon.h, mon.scale)
    end
    return out
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local Buf = {}
Buf.__index = Buf

local function new_buf(w, h)
    local b = setmetatable({ w = w, h = h, ch = {}, fg = {}, bg = {} }, Buf)
    for y = 1, h do
        local c, f, g = {}, {}, {}
        for x = 1, w do c[x] = " "; f[x] = TEXT; g[x] = BG end
        b.ch[y], b.fg[y], b.bg[y] = c, f, g
    end
    return b
end

function Buf:put(x, y, ch, fg, bg)
    if y < 1 or y > self.h or x < 1 or x > self.w then return end
    self.ch[y][x] = ch
    self.fg[y][x] = fg
    if bg then self.bg[y][x] = bg end
end

function Buf:text(x, y, s, fg, bg, limit)
    s = tostring(s)
    if limit and #s > limit then s = s:sub(1, max(0, limit)) end
    for i = 1, #s do self:put(x + i - 1, y, s:sub(i, i), fg, bg) end
end

--- A 2x3 "teletext" cell: bits 1 TL, 2 TR, 4 ML, 8 MR, 16 BL, 32 BR.
function Buf:sub(x, y, bits, on, off)
    if bits >= 32 then bits, on, off = 63 - bits, off, on end
    self:put(x, y, string.char(128 + bits), on, off)
end

function Buf:flush(mon)
    local m, last = mon.m, mon.last
    for y = 1, self.h do
        local a, b, c = table.concat(self.ch[y]), table.concat(self.fg[y]), table.concat(self.bg[y])
        local key = a .. b .. c
        if last[y] ~= key then
            m.setCursorPos(1, y)
            m.blit(a, b, c)
            last[y] = key
        end
    end
end

-- Big-text column bitmaps (each column a mask of font rows, bit 0 = top), with proportional spacing.
local col_cache = { s = nil, cols = nil }
local function big_cols(s)
    if col_cache.s == s then return col_cache.cols end
    local first, rows, data = BIG.first, BIG.rows, BIG.data
    local cols = {}
    for i = 1, #s do
        local c = s:byte(i)
        if c < first or c > 126 then c = 63 end -- "?" for anything the font lacks
        if c == 32 then
            cols[#cols + 1] = 0; cols[#cols + 1] = 0; cols[#cols + 1] = 0
        else
            local base = (c - first) * rows
            local masks, lo, hi = {}, 7, -1
            for r = 1, rows do
                local m = data:byte(base + r) - 48
                masks[r] = m
                for b = 0, 5 do
                    if floor(m / 2 ^ b) % 2 == 1 then
                        if b < lo then lo = b end
                        if b > hi then hi = b end
                    end
                end
            end
            for b = lo, hi do
                local col = 0
                for r = 1, rows do
                    if floor(masks[r] / 2 ^ b) % 2 == 1 then col = col + 2 ^ (r - 1) end
                end
                cols[#cols + 1] = col
            end
            cols[#cols + 1] = 0
        end
    end
    if cols[#cols] == 0 then cols[#cols] = nil end -- no trailing gap
    col_cache.s, col_cache.cols = s, cols
    return cols
end

--- Scroll offset (in steps) for a strip `len` steps long shown `room` steps wide, or 0 when it fits.
-- Returns the offset and whether it is moving.
local function marquee(len, room, gap, step_ms, now)
    if len <= room then return 0, false end
    local period = len + gap
    local cycle = HOLD_MS + period * step_ms
    local t = (now - anchor) % cycle
    if t < HOLD_MS then return 0, false end
    return floor((t - HOLD_MS) / step_ms) % period, true
end

--- Draw s in big letters in cells x..x+w-1, rows y..y+2. Returns true while it is scrolling.
local function big_title(b, x, y, w, s, fg, now)
    local cols = big_cols(s)
    local room = w * 2
    local gap = 10
    local off, moving = marquee(#cols, room, gap, BIG_STEP_MS, now)
    local period = #cols + gap
    local looping = #cols > room
    local function px(i, r)
        if looping then i = (i - 1) % period + 1 end
        local col = cols[i]
        return r >= 0 and col and floor(col / 2 ^ r) % 2 == 1
    end
    for cy = 0, 2 do
        for cx = 0, w - 1 do
            local l, rt = off + cx * 2 + 1, off + cx * 2 + 2
            local bits = 0
            for k = 0, 2 do
                local r = cy * 3 + k - 1 -- one sub-pixel row of padding above the letters
                if px(l, r) then bits = bits + 2 ^ (k * 2) end
                if px(rt, r) then bits = bits + 2 ^ (k * 2 + 1) end
            end
            b:sub(x + cx, y + cy, bits, fg, BG)
        end
    end
    return looping
end

--- Draw s in plain text in cells x..x+w-1 of row y, scrolling it when too long.
local function small_title(b, x, y, w, s, fg, now)
    if #s <= w then b:text(x, y, s, fg, BG); return false end
    local strip = s .. GAP
    local off = marquee(#s, w, #GAP, SMALL_STEP_MS, now)
    local shown = (strip .. strip):sub(off + 1, off + w)
    b:text(x, y, shown, fg, BG)
    return true
end

local function cut(s, w)
    if #s <= w then return s end
    if w <= 2 then return s:sub(1, w) end
    return s:sub(1, w - 2) .. ".."
end

--- A thin progress bar in cells x..x+w-1 of row y, filled to frac (0..1), with half-cell precision.
local function bar(b, x, y, w, frac, fill)
    local halves = floor(frac * w * 2 + 0.5)
    for i = 0, w - 1 do
        local done = halves - i * 2
        if done >= 2 then b:sub(x + i, y, 12, fill, BG)
        elseif done == 1 then b:sub(x + i, y, 4, fill, BG)
        else b:sub(x + i, y, 12, TRACK, BG) end
    end
end

local function progress_row(b, x, y, w, now, playing)
    local pos, dur = position(now)
    local l, r = fmt_time(pos), fmt_time(dur)
    if not playing or w < #l + #r + 6 then
        bar(b, x, y, w, playing and dur > 0 and pos / dur or 0, playing and ACCENT or TRACK)
        return
    end
    local fill = info.state == "paused" and DIM or ACCENT
    b:text(x, y, l, DIM, BG)
    b:text(x + w - #r, y, r, DIM, BG)
    bar(b, x + #l + 1, y, w - #l - #r - 2, dur > 0 and pos / dur or 0, fill)
end

--- What to show: the title line, the line under it and its colour, and whether a song is up.
local function content()
    local title = info.title and tostring(info.title) or nil
    local playing = master_ok and title ~= nil and info.state ~= "stopped"
    if not playing then
        local name = tostring(info.name or "Jukebox")
        if not master_ok then return name, "Waiting for the jukebox...", WARN, false, "Waiting..." end
        return name, "Nothing playing", DIM, false
    end
    local artist = info.artist and tostring(info.artist) or ""
    if artist == "" then artist = "Unknown Artist" end
    return title, artist, DIM, true
end

local function state_label()
    if info.state == "paused" then return "Paused", WARN end
    if info.state == "loading" then return "Loading", DIM end
end

local function draw_big(b, now)
    local title, sub, sub_fg, playing = content()
    local w, h = b.w, b.h
    local pad = 2   -- cells of padding left and right
    local x, cw = 1 + pad, w - 2 * pad
    -- 5 rows: title (3), the line under it, progress. Spare rows go above, between and below.
    -- The title never sits on the monitor's top row. CC:Tweaked paints the margin above the top row in
    -- each cell's background colour, and a teletext cell with its bottom-right sub-pixel lit is drawn
    -- inverted (background = the text colour), so tall letters there left lit dashes along the top
    -- edge. With exactly 5 rows the line under the title moves above it instead.
    local extra = h - 5
    local top, y, py
    if extra == 0 then
        y, top, py = 1, 2, 5
    else
        local gap = extra >= 2 and 1 or 0
        top = 2 + floor((extra - 1 - gap) / 2)
        y = top + 3 + gap
        py = y + 1
    end
    local moving = big_title(b, x, top, cw, title, playing and TEXT or DIM, now)
    local label, label_fg = state_label()
    local room = cw
    if playing and label then
        room = cw - #label - 2
        b:text(x + cw - #label, y, label, label_fg, BG)
    end
    if playing then
        b:text(x, y, "\14", ACCENT, BG)
        b:text(x + 2, y, cut(sub, room - 2), sub_fg, BG)
    else
        b:text(x, y, cut(sub, room), sub_fg, BG)
    end
    progress_row(b, x, py, cw, now, playing)
    return moving
end

local function draw_compact(b, now)
    local title, sub, sub_fg, playing, short = content()
    local w, h = b.w, b.h
    local x, cw = w >= 12 and 2 or 1, w >= 12 and w - 2 or w
    if short and #sub > cw then sub = short end
    local lines = min(h, 3)
    local y = 1 + floor((h - lines) / 2)
    local moving = small_title(b, x, y, cw, title, playing and TEXT or DIM, now)
    if lines >= 3 then
        local label, label_fg = state_label()
        local room = cw
        if playing and label and cw >= #label + 8 then
            room = cw - #label - 1
            b:text(x + cw - #label, y + 1, label, label_fg, BG)
        end
        b:text(x, y + 1, cut(sub, room), sub_fg, BG)
    end
    if lines >= 2 then progress_row(b, x, y + lines - 1, cw, now, playing) end
    return moving
end

--- Redraw every monitor. Returns the seconds until the next redraw is due, or nil with no monitors.
function D.draw(now)
    if #D.monitors == 0 then return nil end
    local moving = false
    for _, mon in ipairs(D.monitors) do
        local b = new_buf(mon.w, mon.h)
        local ok, res = pcall(mon.big and draw_big or draw_compact, b, now)
        if ok then
            if res then moving = true end
            pcall(b.flush, b, mon)
        end
    end
    if moving then return 0.1 end
    if master_ok and info.state == "playing" then
        return max(0.05, (1000 - floor(position(now)) % 1000) / 1000)
    end
    return 1
end

return D
