-- Touch UI for the master's advanced monitor (also works on the computer's own screen with a mouse).
--
-- Design notes: a calm neutral palette (greys, one soft blue for things you can tap), rounded shapes,
-- generous spacing and one job per screen region: a sidebar to move around, a large title, roomy
-- two-line rows, and a now-playing bar. Every tap answers immediately: the touched control lights up
-- before it acts, sheets slide up, the sidebar selection glides, screens fade in and notices pop up
-- as a small capsule. Monitors from 56x20 characters up (a 6x4 advanced monitor is 61x26) get this
-- layout; below 72x34 it is drawn tighter (two-line rows, a slimmer sidebar and bar). Smaller screens
-- get a compact one-line layout.
local U = require("master.util")
local L = require("master.library")
local P = require("master.player")
local N = require("master.net")
local Ch = require("master.changer")
local I = require("master.ingest")
local Del = require("master.delete")
local Canvas = require("master.ui.canvas")
local BIG = require("shared.bigfont")

local A = {}
A.tab = "library"
A.sort = "title"
A.query = ""
A.scroll = { library = 1, queue = 1, search = 1, speakers = 1 }
A.popup = nil
A.toast, A.toast_until = nil, 0
A.actions = {}      -- callbacks provided by main: rescan(full), installer()

local cv, target, target_name, cfg
local C = colors

-- Colour roles. The 16 palette slots are repurposed, so the names below don't match the slot names.
local T = {
    bg = C.black,        -- window background
    side = C.gray,       -- sidebar and now-playing bar
    raised = C.brown,    -- selected rows, segmented controls, keys, sheets
    sep = C.cyan,        -- hairlines
    faint = C.blue,      -- tertiary text, empty track
    text = C.white,
    dim = C.lightGray,   -- secondary text
    accent = C.red,      -- soft blue: links and the song that is playing
    good = C.green,
    warn = C.orange,
    danger = C.purple,
}
-- Muted artwork tones, so the list has some life without getting loud.
local ART = { C.pink, C.magenta, C.lightBlue, C.yellow, C.lime }

local PALETTE = {
    [C.black] = 0x161618, [C.gray] = 0x1f1f22, [C.brown] = 0x2d2d31, [C.cyan] = 0x262629,
    [C.blue] = 0x57575d, [C.white] = 0xf2f2f4, [C.lightGray] = 0x9a9aa1, [C.red] = 0x4da3ff,
    [C.green] = 0x4cc477, [C.orange] = 0xe8a33d, [C.purple] = 0xff5a52,
    [C.pink] = 0xb98a95, [C.magenta] = 0x998bb8, [C.lightBlue] = 0x7f9fb8, [C.yellow] = 0xb8a77f,
    [C.lime] = 0x86a890,
}

-- Animation state (times are os.epoch milliseconds).
local anim = {
    until_t = 0,        -- keep redrawing quickly until this time
    press = nil,        -- { rect, t }: the control that was just touched
    pending = nil,      -- action to run once the press has shown
    tab_t = 0,          -- when the current tab was opened (content fades in)
    nav_from = nil,     -- sidebar highlight glides from this row
    toast_t = 0,        -- when the current toast appeared
}
local PRESS_MS, ACT_DELAY, SHEET_MS, NAV_MS, FADE_MS, TOAST_IN = 260, 0.09, 240, 180, 160, 160

local function animate(ms) anim.until_t = math.max(anim.until_t, U.epoch() + ms) end
local function ease(t) t = U.clamp(t, 0, 1); return 1 - (1 - t) * (1 - t) end

local function apply_palette(t)
    if not t.setPaletteColour then return end
    for c, rgb in pairs(PALETTE) do t.setPaletteColour(c, rgb) end
end

function A.init(config, tgt, name)
    cfg, target, target_name = config, tgt, name
    if target.setTextScale then target.setTextScale(cfg.text_scale or 1) end
    apply_palette(target)
    target.setBackgroundColor(C.black)
    target.clear()
    cv = Canvas.new(target)
end

function A.notify(msg, secs)
    A.toast, A.toast_until = msg, U.epoch() + (secs or 3) * 1000
    anim.toast_t = U.epoch()
    animate(TOAST_IN + 50)
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function cut(s, n)
    s = tostring(s or "")
    if n <= 0 then return "" end
    if #s > n then return n <= 1 and s:sub(1, n) or s:sub(1, n - 1) .. "\187" end
    return s
end

local function art_colour(s)
    local key = (s.artist ~= "" and s.artist) or s.title or ""
    local h = 0
    for i = 1, #key do h = (h * 31 + key:byte(i)) % 65536 end
    return ART[h % #ART + 1]
end

local function artist_of(s) return (s.artist and s.artist ~= "") and s.artist or "Unknown Artist" end

local function status_text(with_toast)
    if I.busy then return I.last or "Importing...", false end
    if with_toast and A.toast and U.epoch() < A.toast_until then return A.toast, false end
    if P.error then return P.error, true end
    if I.pending > 0 and I.problem then
        return ("%d song%s waiting: %s"):format(I.pending, I.pending == 1 and "" or "s", I.problem), true
    end
    if Ch.status ~= "idle" then return Ch.status, false end
    return nil
end

local function layout()
    local w, h = cv.w, cv.h
    if w >= 56 and h >= 20 and (w < 72 or h < 34) then
        -- Tight: 6x4 monitors and similar. Same look, denser.
        local bar_h = 6
        local side = 15
        return {
            wide = true, tight = true, w = w, h = h, side = side,
            x0 = side + 3, x1 = w - 4, index_x = w - 1,
            bar = h - bar_h + 1, bottom = h - bar_h,
            list_top = 7, row_h = 2,
        }
    end
    if w >= 70 and h >= 30 then
        local side = U.clamp(math.floor(w * 0.22), 16, 30)
        local bar_h = 8
        return {
            wide = true, w = w, h = h, side = side,
            x0 = side + 3, x1 = w - 4, index_x = w - 1,
            bar = h - bar_h + 1, bottom = h - bar_h,
            list_top = 7, row_h = 3,
        }
    end
    return {
        wide = false, w = w, h = h, side = 0, x0 = 2, x1 = w - 4, index_x = w - 1,
        bar = h - 2, bottom = h - 4, list_top = 3, row_h = 1,
    }
end

-- Rows and paging for a list that starts at y0.
local function pager(lay, key, y0, total, rh)
    local rows = math.max(1, math.floor((lay.bottom - y0 + 1) / (rh or lay.row_h)))
    local first = U.clamp(A.scroll[key] or 1, 1, math.max(1, total - rows + 1))
    A.scroll[key] = first
    return rows, first
end

local function scroll_to(key, i) A.scroll[key] = math.max(1, i) end

-- Page buttons ("^ 1 of 3 v") right-aligned on row y.
local function draw_pager(lay, key, y, total, rows, first)
    local pages = math.max(1, math.ceil(total / rows))
    local page = math.floor((first - 1) / rows) + 1
    if pages <= 1 then return end
    if lay.tight then
        -- "^ 1/3 v": small enough to share the row with a subtitle or links.
        local label = ("%d/%d"):format(page, pages)
        local x = lay.x1 - 3
        cv:pill(x, y, 4, 1, T.raised, T.bg)
        cv:center(x, y, 4, "\31", page < pages and T.text or T.faint, T.raised)
        cv:region(x, y, 4, 1, function() scroll_to(key, math.min(first + rows, math.max(1, total - rows + 1))) end)
        x = x - #label - 2
        cv:text(x + 1, y, label, T.dim, T.bg)
        x = x - 4
        cv:pill(x, y, 4, 1, T.raised, T.bg)
        cv:center(x, y, 4, "\30", page > 1 and T.text or T.faint, T.raised)
        cv:region(x, y, 4, 1, function() scroll_to(key, first - rows) end)
        return x
    end
    local label = ("%d of %d"):format(page, pages)
    local x = lay.x1 - 5
    cv:pill(x, y, 6, 1, T.raised, T.bg)
    cv:center(x, y, 6, "\31", page < pages and T.text or T.faint, T.raised)
    cv:region(x, y, 6, 1, function() scroll_to(key, math.min(first + rows, math.max(1, total - rows + 1))) end)
    x = x - #label - 2
    cv:text(x + 1, y, label, T.dim, T.bg)
    x = x - 6
    cv:pill(x, y, 6, 1, T.raised, T.bg)
    cv:center(x, y, 6, "\30", page > 1 and T.text or T.faint, T.raised)
    cv:region(x, y, 6, 1, function() scroll_to(key, first - rows) end)
    return x
end

-- Two-row tile for dense lists (a gap under it keeps stacked rows apart).
local function tile2(x, y, w, colour, under, glyph)
    cv:tile2(x, y, w, colour, under)
    if glyph then cv:center(x, y, w, glyph, T.bg, colour) end
end

local function tile(x, y, w, h, colour, under, glyph)
    cv:pill(x, y, w, h, colour, under)
    if glyph then cv:center(x, y + math.floor((h - 1) / 2), w, glyph, T.bg, colour) end
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
-- A song row: artwork tile, title, artist, duration, hairline. Returns nothing; registers the tap.
local function song_row(lay, s, x, y, w, on_tap, lead, rh)
    local playing = P.current == s
    rh = rh or lay.row_h
    if lay.wide and rh == 2 then
        -- Two lines, no hairline: title and duration, then the artist; a small artwork tile.
        local tx = x
        if lead then
            cv:text(x, y, lead, T.dim, T.bg)
            tx = x + #lead + 1
        end
        tile2(tx, y, 3, playing and T.text or art_colour(s), T.bg, playing and "\14" or nil)
        local dur = U.fmt_time(L.duration_ms(s))
        local text_x = tx + 5
        local tw = x + w - text_x - #dur - 2
        cv:text(text_x, y, cut(s.title, tw), playing and T.accent or T.text, T.bg)
        cv:text(text_x, y + 1, cut(artist_of(s), tw), T.dim, T.bg)
        cv:text(x + w - #dur, y, dur, T.dim, T.bg)
        cv:region(x, y, w, 2, on_tap)
    elseif lay.wide and rh == 3 then
        local tx = x
        if lead then
            cv:text(x, y, lead, T.dim, T.bg)
            tx = x + #lead + 1
        end
        tile(tx, y, 3, 2, playing and T.text or art_colour(s), T.bg, playing and "\14" or nil)
        local dur = U.fmt_time(L.duration_ms(s))
        local text_x = tx + 5
        local tw = x + w - text_x - #dur - 2
        cv:text(text_x, y, cut(s.title, tw), playing and T.accent or T.text, T.bg)
        cv:text(text_x, y + 1, cut(artist_of(s), tw), T.dim, T.bg)
        cv:text(x + w - #dur, y, dur, T.dim, T.bg)
        cv:hline(text_x, y + 2, x + w - text_x, T.sep, T.bg)
        cv:region(x, y, w, 3, on_tap)
    else
        local dur = U.fmt_time(L.duration_ms(s))
        local aw = math.floor(w * (lay.wide and 0.38 or 0.35))
        local tw = w - aw - #dur - 2
        cv:text(x, y, cut((lead and (lead .. " ") or "") .. s.title, tw), playing and T.accent or T.text, T.bg)
        cv:text(x + tw + 1, y, cut(artist_of(s), aw), T.dim, T.bg)
        cv:text(x + w - #dur, y, dur, T.dim, T.bg)
        cv:region(x, y, w, 1, on_tap)
    end
end

local function open_sheet(song, qi)
    A.popup = { song = song, qi = qi, t0 = U.epoch() }
    animate(SHEET_MS + 50)
end

-- A list of songs from y0 down to the bottom of the content area.
local function song_list(lay, key, y0, list, lead_fn, on_tap, rh)
    rh = rh or lay.row_h
    local rows, first = pager(lay, key, y0, #list, rh)
    for r = 0, rows - 1 do
        local i = first + r
        local s = list[i]
        if not s then break end
        local song, entry = s, nil
        if type(s) == "table" and s.song then song, entry = s.song, s end
        song_row(lay, song, lay.x0, y0 + r * rh, lay.x1 - lay.x0 + 1,
            function() on_tap(song, i, entry) end, lead_fn and lead_fn(i, entry), rh)
    end
    return rows, first
end

---------------------------------------------------------------------------
-- Header (large title + subtitle row)
---------------------------------------------------------------------------
local function header(lay, title, subtitle)
    if lay.wide then
        cv:big(lay.x0, 2, title, T.text, T.bg, BIG)
        if subtitle then cv:text(lay.x0, 5, subtitle, T.dim, T.bg) end
        return 5
    end
    if subtitle then cv:text(2, 2, cut(subtitle, lay.w - 2), T.dim, T.bg) end
    return 2
end

-- Text links in the accent colour, laid out left to right from x on row y. Returns the next free x.
local function links(x, y, items, bg)
    for _, it in ipairs(items) do
        cv:text(x, y, it[1], it.colour or T.accent, bg or T.bg)
        cv:region(x - 1, y, #it[1] + 2, 1, it[2])
        x = x + #it[1] + 3
    end
    return x
end

-- Segmented control, right-aligned so that it ends at x1.
local function segmented(x1, y, items, selected, under)
    local w = 0
    for _, it in ipairs(items) do w = w + #it[1] + 4 end
    local x = x1 - w + 1
    cv:pill(x, y, w, 1, T.raised, under)
    for _, it in ipairs(items) do
        local iw = #it[1] + 4
        if it[2] == selected then cv:pill(x, y, iw, 1, T.faint, T.raised) end
        cv:center(x, y, iw, it[1], T.text, it[2] == selected and T.faint or T.raised)
        cv:region(x, y, iw, 1, it[3])
        x = x + iw
    end
end

---------------------------------------------------------------------------
-- Views
---------------------------------------------------------------------------
local function view_library(lay)
    local list = L.sorted(A.sort)
    local nd = 0
    for _ in pairs(L.disks) do nd = nd + 1 end
    local y = header(lay, "Library", ("%d songs on %d floppies"):format(#L.songs, nd))
    local function set_sort(m) return function() A.sort = m; A.scroll.library = 1 end end
    local scan_new = function() A.notify("Scanning for new floppies..."); A.actions.rescan(false) end
    local scan_all = function() A.notify("Re-reading every floppy..."); A.actions.rescan(true) end
    if lay.wide then
        segmented(lay.x1, 3, { { "Title", "title", set_sort("title") }, { "Artist", "artist", set_sort("artist") } },
            A.sort, T.bg)
    else
        links(lay.w - 20, 2, { { "Scan", scan_new }, { "Full", scan_all } })
    end
    if #list == 0 then
        local cy = math.floor((lay.list_top + lay.bottom) / 2) - 1
        local cx, cw = lay.x0, lay.x1 - lay.x0 + 1
        cv:center(cx, cy, cw, "No Songs Yet", T.text)
        cv:center(cx, cy + 2, cw, "Put song floppies in the storage chests", T.dim)
        cv:center(cx, cy + 3, cw, "and tap Scan new, or drop .dfpwm files", T.dim)
        cv:center(cx, cy + 4, cw, "onto the master computer's screen.", T.dim)
        return
    end
    local rows, first = song_list(lay, "library", lay.list_top, list, nil, function(s) open_sheet(s) end)
    if lay.wide then
        draw_pager(lay, "library", y, #list, rows, first)
        -- A-Z index down the right edge, like the side index in Apple's lists.
        local letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        local avail = lay.bottom - lay.list_top + 1
        local step = avail >= #letters and 1 or 2
        local n = 0
        for i = 1, #letters, step do
            local ch = letters:sub(i, i)
            local yy = lay.list_top + n
            if yy > lay.bottom then break end
            cv:text(lay.index_x, yy, ch, T.dim, T.bg)
            cv:region(lay.index_x - 1, yy, 3, 1, function() A.scroll.library = L.jump_index(list, ch) end)
            n = n + 1
        end
    else
        local _, _ = rows, first
    end
end

local KEYS = { "1234567890", "QWERTYUIOP", "ASDFGHJKL'", "ZXCVBNM-&." }

-- On-screen keyboard from row ky0. on_key gets a character, " " for space or "\8" for delete.
-- opts.numeric: digits, minus, space and delete. opts.shift: a Shift key (opts.caps = it's on), and the
-- letter keys show the case they type. Returns the last row used.
local function keyboard(lay, x0, fw, ky0, on_key, opts)
    opts = opts or {}
    local kh, gap = 1, (lay.wide and not lay.tight) and 1 or 0
    local kw = U.clamp(math.floor((fw - 3) / 10) - 1, 2, 7)
    local function key(x, yy, w, label, fn, fg, bg)
        bg = bg or T.raised
        cv:pill(x, yy, w, kh, bg, T.bg)
        cv:center(x, yy, w, label, fg or T.text, bg)
        cv:region(x, yy, w, kh, fn)
    end
    local rows = opts.numeric and { KEYS[1] } or KEYS
    local last_y = ky0
    for r, row in ipairs(rows) do
        local ky = ky0 + (r - 1) * (kh + gap)
        local kx = x0 + (r - 1)
        for i = 1, #row do
            local ch = row:sub(i, i)
            local out = opts.caps and ch or ch:lower()
            key(kx + (i - 1) * (kw + 1), ky, kw, opts.shift and out or ch, function() on_key(out) end)
        end
        last_y = ky
    end
    local ky = last_y + kh + gap
    local sw = (kw + 1) * 5 - 1
    local sx = x0 + 3 + (kw + 1) * 2
    local lw = kw * 2 + 1
    if opts.numeric then
        key(sx - lw - 1, ky, lw, "-", function() on_key("-") end)
    elseif opts.shift then
        key(sx - lw - 1, ky, lw, "shift", function() on_key("\14") end, opts.caps and T.bg or T.dim,
            opts.caps and T.text or T.raised)
    end
    key(sx, ky, sw, "space", function() on_key(" ") end, T.dim)
    key(sx + sw + 1, ky, lw, "\27", function() on_key("\8") end)
    return ky
end

-- A one-row text field with a cursor.
local function field(x, y, w, text, placeholder)
    cv:pill(x, y, w, 1, T.raised, T.bg)
    if text == "" and placeholder then cv:text(x + 2, y, cut(placeholder, w - 4), T.dim, T.raised)
    else cv:text(x + 2, y, cut(text, w - 5) .. "_", T.text, T.raised) end
end

local function view_search(lay)
    local results = L.search(A.query)
    header(lay, "Search", nil)
    local x0, x1 = lay.x0, lay.x1
    local fy = lay.wide and 6 or 2
    local fw = x1 - x0 + 1
    field(x0, fy, fw, A.query, "Songs and artists")
    if A.query ~= "" then
        cv:text(x1 - 9, fy, "\215 Clear", T.dim, T.raised)
        cv:region(x1 - 10, fy, 11, 1, function() A.query = ""; A.scroll.search = 1 end)
    end
    local last_y = keyboard(lay, x0, fw, fy + 2, function(ch)
        if ch == "\8" then A.query = A.query:sub(1, -2) else A.query = A.query .. ch end
        A.scroll.search = 1
    end)
    local list_top = last_y + 2
    if lay.tight then
        -- One-line results so a useful number fit under the keyboard.
        cv:text(x0, list_top, A.query == "" and "All Songs" or ("%d results"):format(#results), T.text, T.bg)
        list_top = list_top + 1
        if list_top > lay.bottom then return end
        local rows, first = song_list(lay, "search", list_top, results, nil, function(s) open_sheet(s) end, 1)
        draw_pager(lay, "search", list_top - 1, #results, rows, first)
        return
    elseif lay.wide then
        cv:text(x0, list_top, A.query == "" and "All Songs" or ("%d results"):format(#results), T.text, T.bg)
        list_top = list_top + 2
    else
        cv:text(x0, list_top - 1, ("%d results"):format(#results), T.dim, T.bg)
    end
    if list_top > lay.bottom then return end
    local rows, first = song_list(lay, "search", list_top, results, nil, function(s) open_sheet(s) end)
    if lay.wide then draw_pager(lay, "search", list_top - 2, #results, rows, first) end
end

local function view_queue(lay)
    local sub = #P.queue == 1 and "1 song" or ("%d songs"):format(#P.queue)
    local y = header(lay, "Up Next", sub)
    if lay.wide then
        local on = P.autoplay
        local label = on and "Autoplay On" or "Autoplay Off"
        local w = #label + 4
        local ax = lay.x1 - w + 1
        cv:pill(ax, 3, w, 1, on and T.text or T.raised, T.bg)
        cv:center(ax, 3, w, label, on and T.bg or T.dim, on and T.text or T.raised)
        cv:region(ax, 3, w, 1, P.toggle_autoplay)
        links(lay.x0 + #sub + 3, y, { { "Shuffle", P.shuffle_queue }, { "Clear", P.clear_queue } })
    else
        links(lay.w - 24, 2, { { "Shuffle", P.shuffle_queue }, { "Clear", P.clear_queue } })
    end
    if #P.queue == 0 then
        local cy = math.floor((lay.list_top + lay.bottom) / 2) - 1
        local cx, cw = lay.x0, lay.x1 - lay.x0 + 1
        cv:center(cx, cy, cw, "Nothing Up Next", T.text)
        cv:center(cx, cy + 2, cw, P.autoplay and "Autoplay will keep the music going." or
            "Pick songs in Library or Search.", T.dim)
        return
    end
    local items = {}
    for i, e in ipairs(P.queue) do
        local s = L.by_id[e.id]
        items[#items + 1] = { song = s or { title = "?", artist = "", bytes = 0 }, auto = e.auto, qi = i }
    end
    local rows, first = song_list(lay, "queue", lay.list_top, items,
        function(i) return ("%2d"):format(i) end,
        function(s, i) if L.by_id[s.id or ""] then open_sheet(s, i) end end)
    if lay.wide then draw_pager(lay, "queue", y, #items, rows, first) end
end

---------------------------------------------------------------------------
-- Speakers: list, detail screen, rename / location editor
---------------------------------------------------------------------------
local function open_page(fn)
    return function()
        fn()
        anim.tab_t = U.epoch()
        animate(FADE_MS + 50)
    end
end

local function ago(t)
    if not t or t <= 0 then return "not since the master started" end
    local s = math.floor((U.epoch() - t) / 1000)
    if s < 10 then return "just now" end
    if s < 60 then return s .. " s ago" end
    if s < 3600 then return math.floor(s / 60) .. " min ago" end
    return math.floor(s / 3600) .. " h ago"
end

local function fmt_pos(p) return ("%d, %d, %d"):format(p[1], p[2], p[3]) end

local function draw_editor(lay)
    local e = A.edit
    local s = N.speakers[e.id]
    if not s then A.edit = nil; return end
    local x0, x1 = lay.x0, lay.x1
    local fw = x1 - x0 + 1
    local rename = e.kind == "rename"
    local sub
    if rename then sub = "New name for " .. (s.label or ("#" .. s.id))
    else
        local p, src = N.position(s)
        sub = (p and src == "gps") and ("GPS says " .. fmt_pos(p) .. ". A typed position is used only without GPS.")
            or "Block position of the speaker computer (F3), e.g. 120 64 -340"
    end
    header(lay, rename and "Rename" or "Location", cut(sub, fw))
    local fy = lay.wide and 7 or 3
    field(x0, fy, fw, e.text, rename and "Name" or "x y z")
    local last_y = keyboard(lay, x0, fw, fy + 2, function(ch)
        if ch == "\8" then e.text = e.text:sub(1, -2)
        elseif ch == "\14" then e.caps = not e.caps
        elseif #e.text < (rename and 32 or 24) then e.text = e.text .. ch end
    end, { numeric = not rename, shift = rename, caps = e.caps })
    -- Cancel / (Clear) / Save
    local by = last_y + 2
    local bh = lay.wide and 3 or 1
    local buttons = { { "Cancel", function() A.edit = nil end } }
    if not rename and s.manual_pos then
        buttons[#buttons + 1] = { "Clear", function() N.set_location(s.id, nil); A.edit = nil; A.notify("Location cleared") end }
    end
    buttons[#buttons + 1] = { "Save", function()
        if rename then
            local name = e.text:gsub("^%s+", ""):gsub("%s+$", "")
            if name == "" then A.notify("Type a name first"); return end
            N.rename(s.id, name)
            A.notify("Renamed to " .. name)
        else
            local x, y, z = e.text:match("^%s*(%-?%d+)[%s,]+(%-?%d+)[%s,]+(%-?%d+)%s*$")
            if not x then A.notify("Type three numbers: x y z"); return end
            N.set_location(s.id, tonumber(x), tonumber(y), tonumber(z))
            A.notify("Location saved")
        end
        A.edit = nil
    end, true }
    local bw = math.min(16, math.floor((fw - (#buttons - 1)) / #buttons))
    local bx = x1 - (#buttons * (bw + 1) - 1) + 1
    for _, b in ipairs(buttons) do
        local primary = b[3]
        cv:pill(bx, by, bw, bh, primary and T.text or T.raised, T.bg)
        cv:center(bx, by + math.floor((bh - 1) / 2), bw, b[1], primary and T.bg or T.text, primary and T.text or T.raised)
        cv:region(bx, by, bw, bh, b[2])
        bx = bx + bw + 1
    end
end

local function view_speaker_detail(lay, s)
    local on = N.online(s)
    local gain = N.gains[s.id] or 1
    local muted = gain <= 0
    local x0, x1 = lay.x0, lay.x1
    local w = x1 - x0 + 1
    local state = on and ((s.state == "playing") and "Playing" or "Idle") or "Offline"
    local name = s.label or ("speaker-" .. s.id)
    if lay.wide then
        local back = lay.tight and "\171 Back" or "\171 All Speakers"
        local bw = #back + 4
        local big_name = name
        local room = w - bw - 1
        if Canvas.big_width(big_name, BIG) > room then
            while #big_name > 1 and Canvas.big_width(big_name .. "..", BIG) > room do big_name = big_name:sub(1, -2) end
            big_name = big_name .. ".."
        end
        cv:big(x0, 2, big_name, T.text, T.bg, BIG)
        cv:pill(x1 - bw + 1, 3, bw, 1, T.raised, T.bg)
        cv:center(x1 - bw + 1, 3, bw, back, T.text, T.raised)
        cv:region(x1 - bw + 1, 2, bw, 3, open_page(function() A.detail = nil end))
        cv:text(x0, 5, ("Computer #%d  \183  "):format(s.id), T.dim, T.bg)
        cv:text(x0 + #("Computer #%d  \183  "):format(s.id), 5, state, on and T.good or T.dim, T.bg)
    else
        cv:text(2, 2, cut(name .. "  #" .. s.id .. "  " .. state, lay.w - 14), T.text, T.bg)
        links(lay.w - 8, 2, { { "Back", function() A.detail = nil end } })
    end

    local p, src = N.position(s)
    local loc = p and (fmt_pos(p) .. (src == "gps" and "  (GPS)" or "  (set by hand)")) or "Unknown - tap to set"
    local dist = (on and s.dist) and (("%d blocks from the master"):format(math.floor(s.dist + 0.5))) or "Unknown"
    local build = "Build " .. tostring(s.build or "?") .. (s.build == N.speaker_build and "  \183  up to date" or "  \183  update pending")
    if lay.tight then
        dist = (on and s.dist) and (("%d blocks away"):format(math.floor(s.dist + 0.5))) or "Unknown"
        build = tostring(s.build or "?") .. (s.build == N.speaker_build and "  \183  current" or "  \183  pending")
    end
    local rows = {
        { "Location", loc, open_page(function() A.edit = { kind = "loc", id = s.id, text = p and (("%d %d %d"):format(p[1], p[2], p[3])) or "" } end), not p },
        { "Distance", dist },
        { "Attached", N.kind(s) },
        { "Last seen", on and "just now" or ago(s.seen) },
        { "Software", build },
        { "Volume", nil },
    }
    local top = lay.wide and 7 or 3
    local pitch = (lay.wide and not lay.tight) and 2 or 1
    local card_h = #rows * pitch + (lay.wide and (lay.tight and 2 or 1) or 0)
    if lay.wide then cv:pill(x0, top, w, card_h, T.side, T.bg) end
    local cbg = lay.wide and T.side or T.bg
    for i, r in ipairs(rows) do
        local y = top + (lay.wide and 1 or 0) + (i - 1) * pitch
        cv:text(x0 + 2, y, r[1], T.text, cbg)
        if r[2] then
            local v = cut(r[2], w - 18)
            cv:text(x1 - 2 - #v - (r[3] and 2 or 0), y, v, r[4] and T.accent or T.dim, cbg)
        end
        if r[3] then
            cv:text(x1 - 2, y, "\16", T.faint, cbg)
            cv:region(x0, y, w, 1, r[3])
        end
        if r[1] == "Volume" then
            local vx = x1 - 15
            cv:text(vx, y, "-", T.text, cbg)
            cv:center(vx + 2, y, 9, muted and "Muted" or ("%d%%"):format(math.floor(gain * 100 + 0.5)), T.dim, cbg)
            cv:text(vx + 12, y, "+", T.text, cbg)
            cv:region(vx - 2, y, 4, 1, function() N.set_gain(s.id, gain - 0.1) end)
            cv:region(vx + 10, y, 5, 1, function() N.set_gain(s.id, gain + 0.1) end)
        end
        if pitch == 2 and i < #rows then cv:hline(x0 + 2, y + 1, w - 3, T.raised, cbg) end
    end

    -- Actions
    local by = top + card_h + (lay.wide and (lay.tight and 1 or 2) or 1)
    local bh = lay.wide and 3 or 1
    local acts = {
        { "Rename", open_page(function() A.edit = { kind = "rename", id = s.id, text = s.label or "" } end) },
        { muted and "Unmute" or "Mute", function() N.set_gain(s.id, muted and 1 or 0) end },
        { "Update", function() N.update(s.id); A.notify("Sent the latest speaker program") end },
        { "Forget", function() N.forget(s.id); A.detail = nil; A.notify("Forgot " .. name) end, true },
    }
    local bw = math.floor((w - (#acts - 1)) / #acts)
    for i, a in ipairs(acts) do
        local bx = x0 + (i - 1) * (bw + 1)
        cv:pill(bx, by, bw, bh, T.raised, T.bg)
        cv:center(bx, by + math.floor((bh - 1) / 2), bw, a[1], a[3] and T.danger or T.text, T.raised)
        cv:region(bx, by, bw, bh, a[2])
    end
    if not p and lay.wide and lay.tight and by + bh + 1 <= lay.bottom then
        cv:text(x0, by + bh + 1, cut("No GPS fix: tap Location to type it, or set up", w), T.faint, T.bg)
        if by + bh + 2 <= lay.bottom then
            cv:text(x0, by + bh + 2, cut("GPS hosts (Speakers \16 GPS disk).", w), T.faint, T.bg)
        end
    elseif not p and lay.wide and by + bh + 1 <= lay.bottom then
        cv:text(x0, by + bh + 1, cut("No GPS fix. Boot 4+ computers from a GPS disk to locate speakers", w), T.faint, T.bg)
        cv:text(x0, by + bh + 2, cut("automatically, or tap Location to type the position.", w), T.faint, T.bg)
    end
end

local function view_speakers(lay)
    if A.edit then return draw_editor(lay) end
    if A.detail then
        local s = N.speakers[A.detail]
        if s then return view_speaker_detail(lay, s) end
        A.detail = nil
    end
    local list = {}
    for _, s in pairs(N.speakers) do list[#list + 1] = s end
    table.sort(list, function(a, b)
        local oa, ob = N.online(a), N.online(b)
        if oa ~= ob then return oa end
        return a.id < b.id
    end)
    local sub = ("%d of %d online"):format(N.online_count(), #list)
    local y = header(lay, "Speakers", not lay.tight and sub or nil)
    local acts = {
        { "Resync", function() P.cmd("resync"); A.notify("Re-syncing all speakers") end },
        { "Update", function() N.update("*"); A.notify("Sent speaker update to everyone") end },
        { "Installer", function() local _, msg = A.actions.installer(); A.notify(msg, 6) end },
        { "GPS disk", function() local _, msg = A.actions.gps_disk(); A.notify(msg, 6) end },
    }
    if lay.tight then
        -- No room for the subtitle beside four links: it moves up next to the title (drawn below).
        links(lay.x0, y, acts)
    elseif lay.wide then links(lay.x0 + #sub + 3, y, acts) else links(lay.w - 30, 2, { acts[1], acts[3] }) end
    if #list == 0 then
        local cy = math.floor((lay.list_top + lay.bottom) / 2) - 1
        local cx, cw = lay.x0, lay.x1 - lay.x0 + 1
        cv:center(cx, cy, cw, "No Speakers Yet", T.text)
        cv:center(cx, cy + 2, cw, "Speaker computers announce themselves every 5 seconds.", T.dim)
        cv:center(cx, cy + 3, cw, "Make sure they have an ender modem and the same key.", T.dim)
        return
    end
    local rows, first = pager(lay, "speakers", lay.list_top, #list)
    local x, w = lay.x0, lay.x1 - lay.x0 + 1
    for r = 0, rows - 1 do
        local s = list[first + r]
        if not s then break end
        local yy = lay.list_top + r * lay.row_h
        local on = N.online(s)
        local gain = N.gains[s.id] or 1
        local muted = gain <= 0
        local detail = ("%s  \183  %s"):format(on and (s.state or "?") or "offline", N.kind(s))
        local p = N.position(s)
        if p then detail = detail .. "  \183  " .. fmt_pos(p) end
        if s.build ~= N.speaker_build then detail = detail .. "  \183  update pending" end
        local bx = x + w - 26
        local open = open_page(function() A.detail = s.id end)
        if lay.tight then
            -- Two lines: name, volume and a Mute chip; then state and position. +/- live on its screen.
            detail = on and (s.state or "?") or "offline"
            if (s.nmon or 0) > 0 then detail = detail .. "  \183  " .. (N.is_display(s) and "display" or "+ display") end
            if p then detail = detail .. "  \183  " .. fmt_pos(p) end
            if s.build ~= N.speaker_build then detail = detail .. "  \183  update pending" end
            local gain_txt = muted and "Muted" or ("%d%%"):format(math.floor(gain * 100 + 0.5))
            local mw = 8
            local mx = x + w - mw
            tile2(x, yy, 3, on and T.good or T.raised, T.bg)
            local name_w = mx - x - 5 - #gain_txt - 3
            local name = cut(s.label or "?", name_w - #tostring(s.id) - 2)
            cv:text(x + 5, yy, name, on and T.text or T.dim, T.bg)
            cv:text(x + 6 + #name, yy, "#" .. s.id, T.faint, T.bg)
            cv:text(mx - 2 - #gain_txt, yy, gain_txt, muted and T.warn or T.dim, T.bg)
            cv:text(x + 5, yy + 1, cut(detail, w - 7), T.dim, T.bg)
            cv:text(x + w - 1, yy + 1, "\16", T.faint, T.bg)
            cv:region(x, yy, mx - x - 1, 2, open)
            cv:region(x + w - 2, yy + 1, 2, 1, open)
            local label = on and (muted and "Unmute" or "Mute") or "Forget"
            cv:pill(mx, yy, mw, 1, muted and T.text or T.raised, T.bg)
            cv:center(mx, yy, mw, label, muted and T.bg or T.text, muted and T.text or T.raised)
            cv:region(mx, yy, mw, 1, function()
                if on then N.set_gain(s.id, gain > 0 and 0 or 1) else N.forget(s.id) end
            end)
        else
        if lay.wide then
            tile(x, yy, 3, 2, on and T.good or T.raised, T.bg)
            local name = cut(s.label or "?", bx - x - 14)
            cv:text(x + 5, yy, name, on and T.text or T.dim, T.bg)
            cv:text(x + 7 + #name, yy, "#" .. s.id, T.faint, T.bg)
            cv:text(x + 5, yy + 1, cut(detail, w - 8), T.dim, T.bg)
            cv:text(x + w - 1, yy + 1, "\16", T.faint, T.bg)
            cv:hline(x + 5, yy + 2, w - 5, T.sep, T.bg)
            cv:region(x, yy, w, 3, open)
        else
            cv:text(x, yy, "\7", on and T.good or T.faint, T.bg)
            cv:text(x + 2, yy, cut((s.label or "?") .. "  " .. detail, bx - x - 3), on and T.text or T.dim, T.bg)
            cv:region(x, yy, bx - x - 1, 1, open)
        end
        -- Volume stepper and mute / forget
        cv:pill(bx, yy, 13, 1, T.raised, T.bg)
        cv:text(bx + 1, yy, "-", T.text, T.raised)
        cv:center(bx + 3, yy, 7, ("%d%%"):format(math.floor(gain * 100 + 0.5)), muted and T.dim or T.text, T.raised)
        cv:text(bx + 11, yy, "+", T.text, T.raised)
        cv:region(bx, yy, 4, 1, function() N.set_gain(s.id, gain - 0.1) end)
        cv:region(bx + 9, yy, 4, 1, function() N.set_gain(s.id, gain + 0.1) end)
        local label = on and (muted and "Unmute" or "Mute") or "Forget"
        local mx = bx + 15
        cv:pill(mx, yy, 10, 1, muted and T.text or T.raised, T.bg)
        cv:center(mx, yy, 10, label, muted and T.bg or T.text, muted and T.text or T.raised)
        cv:region(mx, yy, 10, 1, function()
            if on then N.set_gain(s.id, gain > 0 and 0 or 1) else N.forget(s.id) end
        end)
        end
    end
    if lay.tight then
        if not draw_pager(lay, "speakers", 3, #list, rows, first) then
            cv:text(lay.x1 - #sub + 1, 3, sub, T.dim, T.bg)
        end
    elseif lay.wide then draw_pager(lay, "speakers", y, #list, rows, first) end
end

---------------------------------------------------------------------------
-- Action sheet
---------------------------------------------------------------------------
-- Dim everything behind a sheet or dialog. Tapping outside it closes it.
local function dim_behind(lay)
    local fg_dim = { [T.text] = T.faint, [T.accent] = T.faint, [T.good] = T.faint, [T.warn] = T.faint,
        [T.danger] = T.faint, [T.dim] = T.raised, [T.faint] = T.raised, [T.sep] = T.side, [T.bg] = T.bg,
        [T.side] = T.bg, [T.raised] = T.side }
    local bg_dim = { [T.side] = T.bg, [T.raised] = T.side, [T.text] = T.faint, [T.accent] = T.raised,
        [T.good] = T.raised, [T.faint] = T.raised }
    for _, c in ipairs(ART) do fg_dim[c] = T.raised; bg_dim[c] = T.raised end
    cv:recolour(fg_dim, bg_dim)
    cv:region(1, 1, lay.w, lay.h, function() A.popup = nil end)
end

-- Words of s in lines of at most n characters.
local function wrap(s, n)
    local lines, line = {}, ""
    for word in s:gmatch("%S+") do
        if line == "" then line = word
        elseif #line + 1 + #word <= n then line = line .. " " .. word
        else lines[#lines + 1] = line; line = word end
    end
    if line ~= "" then lines[#lines + 1] = line end
    for i, l in ipairs(lines) do lines[i] = cut(l, n) end
    return lines
end

-- What deleting the song will do besides erasing it: one sentence, or nil.
local function delete_note(s)
    local use = P.uses(s.id)
    if use == "current" then
        if P.state == "playing" or P.state == "loading" then return "It's playing now: the music skips to the next song." end
        return "It's paused now: playback stops."
    elseif use == "queued" then
        return "It also comes out of Up Next."
    end
end

local function confirm_delete(s)
    A.popup = nil
    A.notify("Deleting " .. s.title .. "...")
    Del.request(s, function(ok, err)
        if ok then A.notify("Deleted " .. s.title)
        else A.notify("Couldn't delete " .. s.title .. ": " .. tostring(err), 8) end
    end)
end

-- "Delete this song?" Asked before a song's file is erased from its floppy.
local function draw_confirm(lay)
    local p = A.popup
    local s = p.song
    dim_behind(lay)
    local note = delete_note(s)
    local where = "floppy " .. tostring(s.disk)
    if not lay.wide then
        local lines = { { "Delete " .. s.title .. "?", T.text } }
        local function add(text, colour)
            for _, l in ipairs(wrap(text, lay.w - 2)) do lines[#lines + 1] = { l, colour } end
        end
        add("Erases it from " .. where .. ". This can't be undone.", T.dim)
        if note then add(note, T.warn) end
        local h = #lines + 2
        local y = math.max(1, lay.h - h)
        y = y + math.floor((h + 1) * (1 - ease((U.epoch() - (p.t0 or 0)) / SHEET_MS)) + 0.5)
        cv:fill(1, y, lay.w, h + 1, T.raised)
        cv:region(1, y, lay.w, h + 1, function() end)
        for i, l in ipairs(lines) do cv:text(2, y + i - 1, cut(l[1], lay.w - 2), l[2], T.raised) end
        local by = y + #lines
        cv:text(3, by, "Delete", T.danger, T.raised)
        cv:region(1, by, lay.w, 1, function() confirm_delete(s) end)
        cv:text(3, by + 1, "Cancel", T.accent, T.raised)
        cv:region(1, by + 1, lay.w, 1, function() A.popup = nil end)
        return
    end

    local w = U.clamp(math.floor(lay.w * 0.5), 34, 48)
    local msg = wrap("Erases it from " .. where .. ".", w - 4)
    for _, l in ipairs(wrap("This can't be undone.", w - 4)) do msg[#msg + 1] = l end
    local warn = note and wrap(note, w - 4) or {}
    local k = #msg + #warn
    local h = 10 + k
    local x = math.floor((lay.w - w) / 2) + 1
    local y = math.max(2, math.floor((lay.bar - h) / 2) + 1)
    y = y + math.floor((lay.h - y + 1) * (1 - ease((U.epoch() - (p.t0 or 0)) / SHEET_MS)) + 0.5)
    cv:pill(x, y, w, h, T.raised, T.bg)
    cv:region(x, y, w, h, function() end)
    cv:center(x, y + 1, w, "Delete this song?", T.text, T.raised)
    -- The song, as in the action sheet.
    tile(x + 2, y + 3, 3, 2, art_colour(s), T.raised)
    cv:text(x + 7, y + 3, cut(s.title, w - 9), T.text, T.raised)
    cv:text(x + 7, y + 4, cut(artist_of(s) .. "  \183  " .. U.fmt_time(L.duration_ms(s)), w - 9), T.dim, T.raised)
    local ly = y + 6
    for _, l in ipairs(msg) do cv:center(x, ly, w, l, T.dim, T.raised); ly = ly + 1 end
    for _, l in ipairs(warn) do cv:center(x, ly, w, l, T.warn, T.raised); ly = ly + 1 end
    -- Cancel | Delete, split by hairlines.
    local by = y + h - 3
    cv:hline(x, by - 1, w, T.faint, T.raised, 48)
    local half = math.floor(w / 2)
    for r = 0, 2 do cv:sub(x + half, by + r, 1 + 4 + 16, T.faint, T.raised) end
    cv:center(x, by + 1, half, "Cancel", T.accent, T.raised)
    cv:region(x, by, half, 3, function() A.popup = nil end)
    cv:center(x + half + 1, by + 1, w - half - 1, "Delete", T.danger, T.raised)
    cv:region(x + half + 1, by, w - half - 1, 3, function() confirm_delete(s) end)
end

local function draw_sheet(lay)
    local p = A.popup
    if p.confirm then return draw_confirm(lay) end
    local s = p.song
    local acts
    if p.qi then
        acts = {
            { "Play Now", function() P.cmd("play_queue_index", p.qi) end },
            { "Move to Top", function() P.move(p.qi, 1) end },
            { "Remove from Up Next", function() P.remove(p.qi) end, true },
        }
    else
        acts = {
            { "Play Now", function() P.cmd("play", s) end },
            { "Play Next", function() P.enqueue(s, true); A.notify("Playing next: " .. s.title) end },
            { "Add to Up Next", function() P.enqueue(s); A.notify("Added to Up Next: " .. s.title) end },
            { "Delete Song", function() A.popup = { song = s, confirm = true, t0 = U.epoch() }; animate(SHEET_MS + 50) end, true },
        }
    end
    dim_behind(lay)

    local function act(fn) return function() A.popup = nil; fn() end end
    if not lay.wide then
        local h = #acts + 3
        local y = math.max(1, lay.h - h)
        y = y + math.floor((h + 1) * (1 - ease((U.epoch() - (p.t0 or 0)) / SHEET_MS)) + 0.5)
        cv:fill(1, y, lay.w, h, T.raised)
        cv:text(2, y, cut(s.title .. "  -  " .. artist_of(s), lay.w - 2), T.text, T.raised)
        for i, a in ipairs(acts) do
            cv:text(3, y + i, a[1], a[3] and T.danger or T.text, T.raised)
            cv:region(1, y + i, lay.w, 1, act(a[2]))
        end
        cv:text(3, y + #acts + 1, "Cancel", T.text, T.raised)
        cv:region(1, y + #acts + 1, lay.w, 1, function() A.popup = nil end)
        return
    end

    local w = U.clamp(math.floor(lay.w * 0.45), 30, 46)
    local h = 4 + #acts * 3
    local total = h + 1 + 3
    local x = math.floor((lay.w - w) / 2) + 1
    local y = math.max(2, math.floor((lay.h - total) / 2) + 1)
    -- Slide up from the bottom edge when it opens.
    y = y + math.floor((lay.h - y + 1) * (1 - ease((U.epoch() - (p.t0 or 0)) / SHEET_MS)) + 0.5)
    cv:pill(x, y, w, h, T.raised, T.bg)
    cv:region(x, y, w, h, function() end)
    -- Song header
    tile(x + 2, y + 1, 3, 2, art_colour(s), T.raised)
    cv:text(x + 7, y + 1, cut(s.title, w - 9), T.text, T.raised)
    local meta = artist_of(s) .. "  \183  " .. U.fmt_time(L.duration_ms(s))
    cv:text(x + 7, y + 2, cut(meta, w - 9), T.dim, T.raised)
    for i, a in ipairs(acts) do
        local ay = y + 4 + (i - 1) * 3
        cv:hline(x, ay - 1, w, T.faint, T.raised, 48)
        cv:center(x, ay + 1, w, a[1], a[3] and T.danger or T.text, T.raised)
        cv:region(x, ay, w, 3, act(a[2]))
    end
    local cy = y + h + 1
    cv:pill(x, cy, w, 3, T.raised, T.bg)
    cv:center(x, cy + 1, w, "Cancel", T.accent, T.raised)
    cv:region(x, cy, w, 3, function() A.popup = nil end)
end

---------------------------------------------------------------------------
-- Now-playing bar
---------------------------------------------------------------------------
-- The play / pause button: a pill with its glyph, in a slot w cells wide and h tall (w even).
-- A glyph can only sit on a cell, so its centre is where the font puts it: the one-cell play
-- triangle centres on the middle of a cell, the two-cell "||" on the line between two cells. The
-- pill follows the glyph. Paused, it is the w - 1 cells from the slot's left edge, centred on the
-- triangle. Playing, it is w - 1 cells wide again but starts and ends half a cell in (teletext
-- half-cells), so it is centred on "||" and on the slot. `under` is the colour behind the slot.
local function transport_button(x, y, w, h, playing, fg, bg, under)
    local gy = y + math.floor((h - 1) / 2)
    if playing then
        cv:fill(x + 1, y, w - 2, h, bg)
        for i = 0, h - 1 do
            local top, bottom = h > 1 and i == 0, h > 1 and i == h - 1
            -- the right column of the first cell and the left column of the last, rounded at the
            -- corners like Canvas:pill
            cv:sub(x, y + i, 2 + 8 + 32 - (top and 2 or 0) - (bottom and 32 or 0), bg, under)
            cv:sub(x + w - 1, y + i, 1 + 4 + 16 - (top and 1 or 0) - (bottom and 16 or 0), bg, under)
        end
        cv:text(x + math.floor(w / 2) - 1, gy, "||", fg, bg)
    else
        cv:fill(x + w - 1, y, 1, h, under)
        cv:pill(x, y, w - 1, h, bg, under)
        cv:text(x + math.floor(w / 2) - 1, gy, "\16", fg, bg)
    end
end

local function draw_bar(lay)
    local y = lay.bar
    local w = lay.w
    cv:fill(1, y, w, lay.h - y + 1, T.side)
    local s = P.current
    local pos, dur = P.position(), P.duration()
    local state = P.state
    local playing = state == "playing" or state == "loading"

    local title = s and s.title or "Not Playing"
    local sub = s and artist_of(s) or ""
    if state == "loading" then sub = "Loading..." end

    local seek = function(rx, bw) if dur > 0 then P.cmd("seek", (rx - 1) / bw * dur) end end
    local function track(x, yy, bw, frac, fg, rest, fn)
        local filled = math.floor(bw * frac + 0.5)
        cv:hline(x, yy, bw, rest, T.side)
        if filled > 0 then cv:hline(x, yy, filled, fg, T.side) end
        if fn then cv:region(x, yy, bw, 1, function(rx) fn(rx, bw) end) end
    end

    if not lay.wide then
        cv:text(2, y, cut(title .. (sub ~= "" and ("  -  " .. sub) or ""), w - 3), s and T.text or T.dim, T.side)
        local tl, tr = U.fmt_time(pos), "-" .. U.fmt_time(math.max(0, dur - pos))
        cv:text(2, y + 1, tl, T.dim, T.side)
        cv:text(w - #tr, y + 1, tr, T.dim, T.side)
        local bx, bw = #tl + 3, w - #tl - #tr - 4
        track(bx, y + 1, bw, dur > 0 and pos / dur or 0, T.text, T.faint, seek)
        local btn = {
            { "\17\17", function() P.cmd("prev") end },
            { "", function() P.cmd("toggle") end, true, 4 }, -- play / pause, drawn below
            { "\16\16", function() P.cmd("next") end },
            { "Shuffle", P.toggle_shuffle, P.shuffle },
            { ({ off = "Repeat", all = "Rep all", one = "Rep one" })[P.repeat_mode], P.cycle_repeat, P.repeat_mode ~= "off" },
            { "-", function() P.set_volume(P.volume - 0.25) end },
            { "+", function() P.set_volume(P.volume + 0.25) end },
        }
        local x = 2
        for _, b in ipairs(btn) do
            local bw2 = b[4] or (#b[1] + 2)
            local hot = b[3]
            if b[4] then
                transport_button(x, y + 2, bw2, 1, playing, T.bg, T.text, T.side)
                cv:region(x, y + 2, bw2, 1, b[2])
            else
                cv:button(x, y + 2, bw2, 1, b[1], hot and T.bg or T.text, hot and T.text or T.raised, b[2])
            end
            x = x + bw2 + 1
        end
        return
    end

    if lay.tight then
        -- Row y is padding. y+1..y+3: artwork, title and artist, the transport, then shuffle and
        -- repeat stacked on the right. y+4: times and progress, then volume. y+5: padding.
        local rx = w - 1
        local tw2 = 12
        local tgx = rx - tw2 + 1
        local function chip(yy, label, on, fn)
            cv:pill(tgx, yy, tw2, 1, on and T.text or T.raised, T.side)
            cv:center(tgx, yy, tw2, label, on and T.bg or T.dim, on and T.text or T.raised)
            cv:region(tgx, yy, tw2, 1, fn)
        end
        chip(y + 1, "Shuffle", P.shuffle, P.toggle_shuffle)
        chip(y + 3, ({ off = "Repeat", all = "Repeat All", one = "Repeat One" })[P.repeat_mode],
            P.repeat_mode ~= "off", P.cycle_repeat)

        local pw = 8
        local nx = tgx - 2 - 5             -- next button (5 wide)
        local px = nx - 1 - pw             -- play / pause pill
        local vx0 = px - 1 - 5             -- previous button
        transport_button(px, y + 1, pw, 3, playing, T.bg, T.text, T.side)
        cv:region(px, y + 1, pw, 3, function() P.cmd("toggle") end)
        cv:center(vx0, y + 2, 5, "\17\17", T.text, T.side)
        cv:region(vx0, y + 1, 5, 3, function() P.cmd("prev") end)
        cv:center(nx, y + 2, 5, "\16\16", T.text, T.side)
        cv:region(nx, y + 1, 5, 3, function() P.cmd("next") end)

        tile(3, y + 1, 5, 3, s and art_colour(s) or T.raised, T.side, "\14")
        local tx = 9
        local tw = vx0 - tx - 2
        cv:text(tx, y + 1, cut(title, tw), s and T.text or T.dim, T.side)
        cv:text(tx, y + 2, cut(sub, tw), T.dim, T.side)

        local py = y + 4
        local tl, tr = U.fmt_time(pos), "-" .. U.fmt_time(math.max(0, dur - pos))
        local vw = 8
        local vx = rx - vw - 1
        cv:text(vx - 2, py, "-", T.dim, T.side)
        cv:region(vx - 3, py, 3, 1, function() P.set_volume(P.volume - 0.25) end)
        track(vx, py, vw, P.volume / 3, T.dim, T.faint, function(r, bw2) P.set_volume(3 * r / bw2) end)
        cv:text(vx + vw + 1, py, "+", T.dim, T.side)
        cv:region(vx + vw, py, 3, 1, function() P.set_volume(P.volume + 0.25) end)
        cv:text(3, py, tl, T.dim, T.side)
        local bx = 3 + #tl + 1
        local bw = vx - 5 - #tr - bx
        cv:text(bx + bw + 1, py, tr, T.dim, T.side)
        track(bx, py, bw, dur > 0 and U.clamp(pos / dur, 0, 1) or 0, T.text, T.faint, seek)
        return
    end

    -- Artwork + title
    local art_x = 3
    tile(art_x, y + 1, 6, 4, s and art_colour(s) or T.raised, T.side, "\14")
    local cx = math.floor(w / 2) + 1
    local prev_x = cx - 5 - 9
    local tx = art_x + 8
    local tw = prev_x - tx - 2
    cv:text(tx, y + 2, cut(title, tw), s and T.text or T.dim, T.side)
    cv:text(tx, y + 3, cut(sub, tw), T.dim, T.side)

    -- Transport: previous, play/pause, next
    local pw = 10
    local px = cx - math.floor(pw / 2)
    transport_button(px, y + 1, pw, 3, playing, T.bg, T.text, T.side)
    cv:region(px, y + 1, pw, 3, function() P.cmd("toggle") end)
    cv:center(px - 9, y + 2, 7, "\17\17", T.text, T.side)
    cv:region(px - 9, y + 1, 7, 3, function() P.cmd("prev") end)
    cv:center(px + pw + 2, y + 2, 7, "\16\16", T.text, T.side)
    cv:region(px + pw + 2, y + 1, 7, 3, function() P.cmd("next") end)

    -- Progress under the transport
    local tl, tr = U.fmt_time(pos), "-" .. U.fmt_time(math.max(0, dur - pos))
    local bw = 2 * math.floor(w * 0.18)
    local bx = cx - math.floor(bw / 2)
    local py = y + 5
    cv:text(bx - #tl - 1, py, tl, T.dim, T.side)
    cv:text(bx + bw + 1, py, tr, T.dim, T.side)
    track(bx, py, bw, dur > 0 and U.clamp(pos / dur, 0, 1) or 0, T.text, T.faint, seek)

    -- Shuffle / repeat toggles and volume on the right
    local rx = w - 1
    local rep = ({ off = "Repeat", all = "Repeat All", one = "Repeat One" })[P.repeat_mode]
    local function toggle(x, label, on, fn, bw2)
        cv:pill(x, y + 2, bw2, 1, on and T.text or T.raised, T.side)
        cv:center(x, y + 2, bw2, label, on and T.bg or T.dim, on and T.text or T.raised)
        cv:region(x, y + 1, bw2, 3, fn)
    end
    local rep_w = 12
    toggle(rx - rep_w + 1, rep, P.repeat_mode ~= "off", P.cycle_repeat, rep_w)
    toggle(rx - rep_w - 10, "Shuffle", P.shuffle, P.toggle_shuffle, 9)
    local vw = 12
    local vx = rx - vw - 1
    cv:text(vx - 2, py, "-", T.dim, T.side)
    cv:region(vx - 3, py, 3, 1, function() P.set_volume(P.volume - 0.25) end)
    track(vx, py, vw, P.volume / 3, T.dim, T.faint, function(r, bw2) P.set_volume(3 * r / bw2) end)
    cv:text(vx + vw + 1, py, "+", T.dim, T.side)
    cv:region(vx + vw, py, 3, 1, function() P.set_volume(P.volume + 0.25) end)
end

---------------------------------------------------------------------------
-- Sidebar (wide) / tab strip (compact)
---------------------------------------------------------------------------
local TABS = {
    { "library", "Library" },
    { "search", "Search" },
    { "queue", "Up Next" },
    { "speakers", "Speakers" },
}

local function tab_count(id)
    if id == "queue" then return #P.queue > 0 and tostring(#P.queue) or nil end
    if id == "speakers" then return tostring(N.online_count()) end
end

local function select_tab(id)
    return function()
        if A.tab ~= id then
            for i, t in ipairs(TABS) do if t[1] == A.tab then anim.nav_from = 3 + (i - 1) * 3 + 1 end end
            A.tab = id
            anim.tab_t = U.epoch()
            animate(math.max(NAV_MS, FADE_MS) + 50)
        end
        A.popup = nil
        A.detail, A.edit = nil, nil
    end
end

local function draw_nav(lay)
    if not lay.wide then
        cv:fill(1, 1, lay.w, 1, T.side)
        local x = 2
        for _, t in ipairs(TABS) do
            local n = tab_count(t[1])
            local label = t[2] .. (n and (" " .. n) or "")
            local active = A.tab == t[1]
            cv:text(x, 1, label, active and T.accent or T.dim, T.side)
            cv:region(x - 1, 1, #label + 2, 1, select_tab(t[1]))
            x = x + #label + 3
        end
        local st, bad = status_text(true)
        if st and lay.w - x > 4 then
            local str = cut(st, lay.w - x - 1)
            cv:text(lay.w - #str, 1, str, bad and T.warn or T.dim, T.side)
        end
        return
    end
    local sw = lay.side
    cv:fill(1, 1, sw, lay.bar - 1, T.side)
    cv:text(3, 2, "\14", T.dim, T.side)
    cv:text(5, 2, cut(cfg.title or "Jukebox", sw - 6), T.text, T.side)
    -- Selection highlight, gliding from the previous tab when it changes.
    local function item_y(i) return 3 + (i - 1) * 3 + 1 end
    local sel_i = 1
    for i, t in ipairs(TABS) do if t[1] == A.tab then sel_i = i end end
    local hy = item_y(sel_i)
    if anim.nav_from then
        local k = ease((U.epoch() - anim.tab_t) / NAV_MS)
        hy = math.floor(anim.nav_from + (hy - anim.nav_from) * k + 0.5)
        if k >= 1 then anim.nav_from = nil end
    end
    cv:pill(2, hy, sw - 2, 3, T.raised, T.side)
    for i, t in ipairs(TABS) do
        local y = item_y(i)
        local active = A.tab == t[1]
        local bg = T.side
        for r = 0, 2 do if y + r >= hy and y + r <= hy + 2 then bg = T.raised end end
        cv:text(4, y + 1, t[2], active and T.text or T.dim, bg)
        local n = tab_count(t[1])
        if n then cv:text(sw - 1 - #n, y + 1, n, T.dim, bg) end
        cv:region(1, y, sw, 3, select_tab(t[1]))
    end
    -- Library maintenance
    local fy = 3 + #TABS * 3 + (lay.tight and 2 or 3)
    if lay.tight then
        local function side_link(yy, label, fn)
            cv:text(4, yy, label, T.accent, T.side)
            cv:region(1, yy, sw, 1, fn)
        end
        side_link(fy, "Scan new", function() A.notify("Scanning for new floppies..."); A.actions.rescan(false) end)
        side_link(fy + 1, "Full scan", function() A.notify("Re-reading every floppy..."); A.actions.rescan(true) end)
        local st, bad = status_text()
        local y = lay.bar - 1
        if y > fy + 2 then
            if st then cv:text(3, y, cut(st, sw - 3), bad and T.warn or T.dim, T.side)
            elseif os.date then cv:text(3, y, os.date("%H:%M"), T.faint, T.side) end
        end
        return
    end
    cv:text(3, fy, "Floppies", T.dim, T.side)
    local function side_link(yy, label, fn)
        cv:text(4, yy, label, T.accent, T.side)
        cv:region(1, yy, sw, 1, fn)
    end
    side_link(fy + 2, "Scan new", function() A.notify("Scanning for new floppies..."); A.actions.rescan(false) end)
    side_link(fy + 4, "Full scan", function() A.notify("Re-reading every floppy..."); A.actions.rescan(true) end)
    -- Status at the bottom of the sidebar
    local st, bad = status_text()
    local y = lay.bar - 3
    if st then
        local a, b = st:sub(1, sw - 4), st:sub(sw - 3)
        if #b > 0 then
            local cutat = a:match("^.*() ")
            if cutat and cutat > 4 then a, b = st:sub(1, cutat - 1), st:sub(cutat + 1) end
        end
        cv:text(3, y, cut(a, sw - 4), bad and T.warn or T.dim, T.side)
        cv:text(3, y + 1, cut(b, sw - 4), bad and T.warn or T.dim, T.side)
    elseif os.date then
        cv:text(3, y + 1, os.date("%H:%M"), T.faint, T.side)
    end
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
-- Notices pop up as a capsule just above the now-playing bar, rising out from behind it.
local function draw_toast(lay)
    if not lay.wide or not A.toast then return end
    local now = U.epoch()
    if now >= A.toast_until then return end
    local msg = cut(A.toast, lay.x1 - lay.x0 - 6)
    local w = #msg + 6
    local x = lay.x0 + math.floor((lay.x1 - lay.x0 + 1 - w) / 2)
    local rise = ease((now - anim.toast_t) / TOAST_IN)
    local y = lay.bar - math.floor(3 * rise + 0.5)
    local fading = A.toast_until - now < 400
    cv:pill(x, y, w, 3, fading and T.side or T.raised, T.bg)
    cv:center(x, y + 1, w, msg, fading and T.dim or T.text, fading and T.side or T.raised)
end

-- Touch feedback: the touched control lights up, then settles back over PRESS_MS.
local LIGHT1 = { [T.bg] = T.raised, [T.side] = T.raised, [T.raised] = T.faint, [T.text] = T.dim }
local LIGHT2 = { [T.bg] = T.side, [T.side] = T.raised, [T.raised] = T.faint }
local function draw_press()
    local p = anim.press
    if not p then return end
    local age = U.epoch() - p.t
    if age >= PRESS_MS then anim.press = nil; return end
    local r = p.rect
    cv:recolour_rect(r[1], r[2], r[3], r[4], {}, age < PRESS_MS / 2 and LIGHT1 or LIGHT2)
end

-- New screens fade in: for the first moment everything in the content area is drawn dimmer.
local FADE = { [T.text] = T.dim, [T.dim] = T.faint, [T.accent] = T.faint }
for _, c in ipairs(ART) do FADE[c] = T.raised end

function A.draw()
    if not cv then return end
    cv:clear(T.bg)
    local lay = layout()
    if A.tab == "library" then view_library(lay)
    elseif A.tab == "search" then view_search(lay)
    elseif A.tab == "queue" then view_queue(lay)
    elseif A.tab == "speakers" then view_speakers(lay) end
    if U.epoch() - anim.tab_t < FADE_MS then
        local bgmap = {}
        for _, c in ipairs(ART) do bgmap[c] = T.raised end
        cv:recolour_rect(lay.side + 1, 1, lay.w, lay.bottom, FADE, bgmap)
    end
    draw_toast(lay)
    draw_nav(lay)
    draw_bar(lay)
    if A.popup then draw_sheet(lay) end
    draw_press()
    cv:flush()
end

local function run(fn, rx, ry)
    local ok, err = pcall(fn, rx, ry)
    if not ok then U.log("UI error: %s", tostring(err)) end
end

-- Run the action of the last touch. If it opened a sheet or another screen, the press highlight is done.
local function run_pending()
    local p = anim.pending
    if not p then return end
    anim.pending = nil
    local popup, tab = A.popup, A.tab
    run(p[1], p[2], p[3])
    if A.popup ~= popup or A.tab ~= tab then anim.press = nil end
end

local act_timer
--- A touch lights up the control at once; its action runs a moment later so the press is visible.
function A.touch(x, y)
    run_pending()
    local fn, rx, ry, r = cv:hit(x, y)
    if fn then
        anim.press = { rect = r, t = U.epoch() }
        anim.pending = { fn, rx, ry }
        animate(PRESS_MS + 50)
        act_timer = os.startTimer(ACT_DELAY)
    end
    A.draw()
end

function A.task()
    A.draw()
    local tick = os.startTimer(0.5)
    local fast = false
    local pending = false
    while true do
        -- Redraw every 50 ms while something is animating, otherwise twice a second.
        local want_fast = U.epoch() < anim.until_t
        if want_fast and not fast then tick = os.startTimer(0.05) end
        fast = want_fast
        local ev, a, b, c = os.pullEvent()
        if ev == "timer" and a == act_timer then
            act_timer = nil
            run_pending()
            A.draw()
        elseif ev == "monitor_touch" and a == target_name then
            A.touch(b, c)
        elseif ev == "mouse_click" and target_name == "term" then
            A.touch(b, c)
        elseif ev == "mouse_scroll" and target_name == "term" then
            local k = A.tab
            A.scroll[k] = math.max(1, (A.scroll[k] or 1) + a * 3)
            A.draw()
        elseif ev == "monitor_resize" and a == target_name then
            cv:resize()
            A.draw()
        elseif ev == "jb_changed" then
            if not pending then pending = true; os.queueEvent("jb_redraw") end
        elseif ev == "jb_redraw" then
            pending = false
            A.draw()
        elseif ev == "timer" and a == tick then
            A.draw()
            tick = os.startTimer(U.epoch() < anim.until_t and 0.05 or 0.5)
        end
    end
end

return A
