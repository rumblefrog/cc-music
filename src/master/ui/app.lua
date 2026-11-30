-- Touch UI for the master's advanced monitor (also works on the computer's own screen with a mouse).
local U = require("master.util")
local L = require("master.library")
local P = require("master.player")
local N = require("master.net")
local Ch = require("master.changer")
local I = require("master.ingest")
local Canvas = require("master.ui.canvas")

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
local THEME = {
    bg = C.black, panel = C.gray, bar = C.gray, text = C.white, dim = C.lightGray,
    accent = C.cyan, accent2 = C.lightBlue, good = C.lime, bad = C.red, warn = C.orange,
    row = C.black, row_alt = C.brown, sel = C.blue, button = C.gray, button_hot = C.cyan,
}

local function apply_palette(t)
    if not t.setPaletteColour then return end
    t.setPaletteColour(C.black, 0x0f1419)
    t.setPaletteColour(C.gray, 0x253040)
    t.setPaletteColour(C.brown, 0x161d26) -- used as alternate row stripe
    t.setPaletteColour(C.lightGray, 0x8b98a9)
    t.setPaletteColour(C.cyan, 0x2fb8c8)
    t.setPaletteColour(C.lightBlue, 0x7fd3ff)
    t.setPaletteColour(C.blue, 0x1f5f8b)
    t.setPaletteColour(C.lime, 0x6ee07a)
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
end

---------------------------------------------------------------------------
-- Layout helpers
---------------------------------------------------------------------------
local function layout()
    local w, h = cv.w, cv.h
    local compact = h < 30
    local panel_h = compact and 4 or 8
    return {
        w = w, h = h, compact = compact,
        top = 3, bottom = h - panel_h, panel = h - panel_h + 1,
        row_h = compact and 1 or 2, btn_h = compact and 1 or 3,
    }
end

local function song_line(s, width)
    local dur = U.fmt_time(L.duration_ms(s))
    local aw = math.floor(width * 0.35)
    local tw = width - aw - #dur - 3
    return U.fit(s.title, tw) .. " " .. U.fit(s.artist, aw) .. " " .. dur .. " "
end

-- Scrollable list in the content area. items: array; draw_item(item, i, x, y, w, row_h, bg)
local function draw_list(lay, key, y0, items, draw_item, on_tap)
    local x, w = 1, lay.w - 6
    local y1 = lay.bottom
    local rows = math.max(1, math.floor((y1 - y0 + 1) / lay.row_h))
    local total = #items
    local first = U.clamp(A.scroll[key] or 1, 1, math.max(1, total - rows + 1))
    A.scroll[key] = first
    for r = 0, rows - 1 do
        local i = first + r
        local y = y0 + r * lay.row_h
        local bg = (r % 2 == 0) and THEME.row or THEME.row_alt
        local item = items[i]
        cv:fill(x, y, w, lay.row_h, bg)
        if item then
            draw_item(item, i, x, y, w, lay.row_h, bg)
            cv:region(x, y, w, lay.row_h, function() on_tap(item, i) end)
        end
    end
    -- Scroll buttons
    local sx = lay.w - 4
    local bh = math.min(3, math.floor((y1 - y0 + 1) / 3))
    local function scroll_by(n) return function() A.scroll[key] = U.clamp(first + n, 1, math.max(1, total - rows + 1)) end end
    cv:fill(sx - 1, y0, 6, y1 - y0 + 1, THEME.bg)
    cv:button(sx, y0, 5, bh, "\30", THEME.text, THEME.button, scroll_by(-rows))
    cv:button(sx, y1 - bh + 1, 5, bh, "\31", THEME.text, THEME.button, scroll_by(rows))
    local pages = math.max(1, math.ceil(total / rows))
    local page = math.floor((first - 1) / rows) + 1
    local mid = math.floor((y0 + bh + y1 - bh) / 2)
    cv:center(sx, mid, 5, ("%d"):format(page), THEME.dim)
    cv:center(sx, mid + 1, 5, "/" .. pages, THEME.dim)
    -- Tapping the track between the arrows scrolls by half a page.
    cv:region(sx, y0 + bh, 5, mid - y0 - bh, scroll_by(-math.max(1, math.floor(rows / 2))))
    cv:region(sx, mid + 2, 5, (y1 - bh) - (mid + 2) + 1, scroll_by(math.max(1, math.floor(rows / 2))))
    return rows
end

local function draw_song_item(s, i, x, y, w, rh, bg)
    local playing = P.current == s
    local fg = playing and THEME.accent or THEME.text
    if rh >= 2 then
        cv:text(x + 1, y, U.fit((playing and "\16 " or "") .. s.title, w - 9), fg, bg)
        cv:text(x + 1, y + 1, U.fit(s.artist ~= "" and s.artist or "Unknown artist", w - 9), THEME.dim, bg)
        cv:text(x + w - 7, y, ("%6s"):format(U.fmt_time(L.duration_ms(s))), THEME.dim, bg)
    else
        cv:text(x + 1, y, song_line(s, w - 1), fg, bg)
    end
end

---------------------------------------------------------------------------
-- Views
---------------------------------------------------------------------------
local function open_song_popup(song, qi)
    A.popup = { song = song, qi = qi }
end

local function view_library(lay)
    local list = L.sorted(A.sort)
    local y = 2
    cv:fill(1, y, lay.w, 1, THEME.bg)
    cv:text(2, y, "Sort:", THEME.dim)
    cv:button(8, y, 7, 1, "Title", THEME.text, A.sort == "title" and THEME.sel or THEME.button,
        function() A.sort = "title"; A.scroll.library = 1 end)
    cv:button(16, y, 8, 1, "Artist", THEME.text, A.sort == "artist" and THEME.sel or THEME.button,
        function() A.sort = "artist"; A.scroll.library = 1 end)
    local nd = 0
    for _ in pairs(L.disks) do nd = nd + 1 end
    local info = ("%d songs on %d floppies"):format(#L.songs, nd)
    local bx = lay.w - 22
    cv:text(26, y, U.fit(info, math.max(0, bx - 27)), THEME.dim)
    cv:button(bx, y, 10, 1, "Scan new", THEME.text, THEME.button, function()
        A.notify("Scanning for new floppies..."); A.actions.rescan(false) end)
    cv:button(bx + 11, y, 11, 1, "Full scan", THEME.text, THEME.button, function()
        A.notify("Re-reading every floppy..."); A.actions.rescan(true) end)

    local y0 = 3
    if not lay.compact and lay.w >= 60 then
        -- A-Z jump bar
        local letters = "#ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        local cw = math.max(2, math.floor((lay.w - 6) / #letters))
        cv:fill(1, 3, lay.w, 1, THEME.bg)
        for i = 1, #letters do
            local ch = letters:sub(i, i)
            local x = 1 + (i - 1) * cw
            cv:button(x, 3, cw - 1, 1, ch, THEME.accent2, THEME.panel, function()
                A.scroll.library = L.jump_index(list, ch)
            end)
        end
        y0 = 5
    end
    if #list == 0 then
        cv:center(1, y0 + 2, lay.w, "No songs yet.", THEME.dim)
        cv:center(1, y0 + 4, lay.w, "Put song floppies in the storage chests and tap \"Scan new\",", THEME.dim)
        cv:center(1, y0 + 5, lay.w, "or drop .dfpwm files onto the master computer's screen.", THEME.dim)
        return
    end
    draw_list(lay, "library", y0, list, draw_song_item, function(s) open_song_popup(s) end)
end

local KEYS = { "1234567890", "QWERTYUIOP", "ASDFGHJKL'", "ZXCVBNM-&." }

local function view_search(lay)
    local y = 2
    cv:fill(1, y, lay.w, 1, THEME.bg)
    cv:text(2, y, "Search:", THEME.dim)
    cv:fill(10, y, lay.w - 30, 1, THEME.panel)
    cv:text(11, y, U.fit(A.query .. "_", lay.w - 32), THEME.text, THEME.panel)
    cv:button(lay.w - 19, y, 6, 1, "\27", THEME.text, THEME.button, function()
        A.query = A.query:sub(1, -2); A.scroll.search = 1 end)
    cv:button(lay.w - 12, y, 8, 1, "Clear", THEME.text, THEME.button, function()
        A.query = ""; A.scroll.search = 1 end)

    -- On-screen keyboard
    local kh = lay.compact and 1 or 2
    local kw = U.clamp(math.floor((lay.w - 8) / 13) - 1, 2, 7)
    local y0 = 4
    for r, row in ipairs(KEYS) do
        local ky = y0 + (r - 1) * (kh + (lay.compact and 0 or 1))
        local kx = 2 + (r - 1)
        for i = 1, #row do
            local ch = row:sub(i, i)
            cv:button(kx + (i - 1) * (kw + 1), ky, kw, kh, ch, THEME.text, THEME.button, function()
                A.query = A.query .. ch:lower(); A.scroll.search = 1 end)
        end
        if r == #KEYS then
            local sx = kx + #row * (kw + 1)
            cv:button(sx, ky, kw * 2 + 1, kh, "Space", THEME.text, THEME.button, function()
                A.query = A.query .. " "; A.scroll.search = 1 end)
        end
    end
    local list_top = y0 + #KEYS * (kh + (lay.compact and 0 or 1)) + 1
    local results = L.search(A.query)
    cv:text(2, list_top - 1, ("%d results"):format(#results), THEME.dim)
    if list_top <= lay.bottom then
        draw_list(lay, "search", list_top, results, draw_song_item, function(s) open_song_popup(s) end)
    end
end

local function view_queue(lay)
    local y = 2
    cv:fill(1, y, lay.w, 1, THEME.bg)
    local nxt = P.up_next()
    cv:text(2, y, ("%d in queue"):format(#P.queue), THEME.dim)
    cv:button(16, y, 9, 1, "Shuffle", THEME.text, THEME.button, function() P.shuffle_queue() end)
    cv:button(26, y, 7, 1, "Clear", THEME.text, THEME.button, function() P.clear_queue() end)
    if nxt then cv:text(35, y, U.fit("Up next: " .. nxt.title, lay.w - 36), THEME.accent2) end
    if #P.queue == 0 then
        cv:center(1, 6, lay.w, "The queue is empty.", THEME.dim)
        cv:center(1, 7, lay.w, P.autoplay and "Autoplay will pick random songs." or "Pick songs in Library or Search.", THEME.dim)
        return
    end
    draw_list(lay, "queue", 3, P.queue, function(e, i, x, yy, w, rh, bg)
        local s = L.by_id[e.id]
        if not s then return end
        cv:text(x + 1, yy, ("%3d"):format(i), THEME.dim, bg)
        local label = s.title .. (e.auto and "  (autoplay)" or "")
        if rh >= 2 then
            cv:text(x + 5, yy, U.fit(label, w - 14), THEME.text, bg)
            cv:text(x + 5, yy + 1, U.fit(s.artist, w - 14), THEME.dim, bg)
            cv:text(x + w - 7, yy, ("%6s"):format(U.fmt_time(L.duration_ms(s))), THEME.dim, bg)
        else
            cv:text(x + 5, yy, song_line({ title = label, artist = s.artist, bytes = s.bytes }, w - 5), THEME.text, bg)
        end
    end, function(e, i)
        local s = L.by_id[e.id]
        if s then open_song_popup(s, i) end
    end)
end

local function view_speakers(lay)
    local y = 2
    cv:fill(1, y, lay.w, 1, THEME.bg)
    local list = {}
    for _, s in pairs(N.speakers) do list[#list + 1] = s end
    table.sort(list, function(a, b)
        local oa, ob = N.online(a), N.online(b)
        if oa ~= ob then return oa end
        return a.id < b.id
    end)
    cv:text(2, y, ("%d online / %d known"):format(N.online_count(), #list), THEME.dim)
    cv:button(24, y, 14, 1, "Update all", THEME.text, THEME.button, function()
        N.update("*"); A.notify("Sent speaker update to everyone") end)
    cv:button(39, y, 9, 1, "Resync", THEME.text, THEME.button, function()
        P.cmd("resync"); A.notify("Re-syncing all speakers") end)
    cv:button(49, y, 16, 1, "Installer disk", THEME.text, THEME.button, function()
        local ok, msg = A.actions.installer(); A.notify(msg, 6) end)
    if #list == 0 then
        cv:center(1, 6, lay.w, "No speakers have checked in yet.", THEME.dim)
        cv:center(1, 8, lay.w, "Speaker computers announce themselves every 5 seconds.", THEME.dim)
        cv:center(1, 9, lay.w, "Make sure they have an ender modem and the same key.", THEME.dim)
        return
    end
    local lay2 = { w = lay.w, h = lay.h, bottom = lay.bottom, row_h = 1 }
    draw_list(lay2, "speakers", 4, list, function(s, i, x, yy, w, rh, bg)
        local on = N.online(s)
        cv:text(x + 1, yy, "\7", on and THEME.good or THEME.bad, bg)
        local gain = N.gains[s.id] or 1
        local line = ("%-18s #%-5d %-8s %d spk  %3d%%"):format(
            U.fit(s.label or "?", 18), s.id, on and (s.state or "?") or "offline",
            s.nspk or 0, math.floor(gain * 100 + 0.5))
        if s.build ~= N.speaker_build then line = line .. "  old build " .. tostring(s.build) end
        cv:text(x + 3, yy, U.fit(line, w - 22), on and THEME.text or THEME.dim, bg)
        local bx = x + w - 18
        cv:button(bx, yy, 4, 1, "-", THEME.text, THEME.button, function() N.set_gain(s.id, gain - 0.1) end)
        cv:button(bx + 5, yy, 4, 1, "+", THEME.text, THEME.button, function() N.set_gain(s.id, gain + 0.1) end)
        cv:button(bx + 10, yy, 7, 1, on and "mute" or "forget", THEME.text, THEME.button, function()
            if on then N.set_gain(s.id, gain > 0 and 0 or 1) else N.forget(s.id) end
        end)
    end, function() end)
end

local function draw_popup(lay)
    local p = A.popup
    local s = p.song
    local h = lay.compact and 5 or 9
    local y = math.max(3, lay.bottom - h + 1)
    cv:fill(1, y, lay.w, h, THEME.panel)
    cv:fill(1, y, lay.w, 1, THEME.accent)
    cv:text(2, y, U.fit(s.title .. (s.artist ~= "" and ("  -  " .. s.artist) or ""), lay.w - 4), C.black, THEME.accent)
    local meta = ("%s   %s   floppy %s"):format(U.fmt_time(L.duration_ms(s)), s.album or "", s.disk or "?")
    cv:text(2, y + 1, U.fit(meta, lay.w - 4), THEME.dim, THEME.panel)
    local bh = lay.compact and 1 or 3
    local by = y + (lay.compact and 3 or 4)
    local buttons
    if p.qi then
        buttons = {
            { "\16 Play now", function() P.cmd("play_queue_index", p.qi) end },
            { "Move to top", function() P.move(p.qi, 1) end },
            { "Remove", function() P.remove(p.qi) end },
            { "Cancel", function() end },
        }
    else
        buttons = {
            { "\16 Play now", function() P.cmd("play", s) end },
            { "Play next", function() P.enqueue(s, true); A.notify("Playing next: " .. s.title) end },
            { "+ Queue", function() P.enqueue(s); A.notify("Queued: " .. s.title) end },
            { "Cancel", function() end },
        }
    end
    local bw = math.floor((lay.w - 2 - (#buttons - 1)) / #buttons)
    for i, b in ipairs(buttons) do
        local bx = 2 + (i - 1) * (bw + 1)
        cv:button(bx, by, bw, bh, b[1], i == 1 and C.black or THEME.text, i == 1 and THEME.accent or THEME.button,
            function() A.popup = nil; b[2]() end)
    end
    -- Swallow taps elsewhere in the popup, close it when tapping outside.
    cv:region(1, 1, lay.w, lay.bottom, function() A.popup = nil end)
    for i = 1, #buttons do
        local bx = 2 + (i - 1) * (bw + 1)
        local fn = buttons[i][2]
        cv:region(bx, by, bw, bh, function() A.popup = nil; fn() end)
    end
end

local function draw_panel(lay)
    local y = lay.panel
    cv:fill(1, y, lay.w, lay.h - y + 1, THEME.panel)
    local s = P.current
    local pos, dur = P.position(), P.duration()
    local state = P.state

    -- Title
    local title = s and s.title or (state == "stopped" and "Nothing playing" or "...")
    local artist = s and s.artist or ""
    if lay.compact then
        cv:text(2, y, U.fit(title .. (artist ~= "" and ("  -  " .. artist) or ""), lay.w - 12), THEME.text, THEME.panel)
    else
        cv:text(2, y + 1, U.fit(title, lay.w - 20), THEME.text, THEME.panel)
        cv:text(2, y + 2, U.fit(artist, lay.w - 20), THEME.dim, THEME.panel)
    end
    local st_text = ({ playing = "PLAYING", paused = "PAUSED", loading = "LOADING", stopped = "STOPPED" })[state] or state
    local st_col = ({ playing = THEME.good, paused = THEME.warn, loading = THEME.accent2 })[state] or THEME.dim
    cv:text(lay.w - #st_text - 1, lay.compact and y or y + 1, st_text, st_col, THEME.panel)

    -- Progress bar
    local py = lay.compact and y + 1 or y + 3
    local tl, tr = U.fmt_time(pos), U.fmt_time(dur)
    local bx = #tl + 3
    local bw = lay.w - bx - #tr - 2
    cv:text(2, py, tl, THEME.text, THEME.panel)
    cv:text(lay.w - #tr, py, tr, THEME.text, THEME.panel)
    local filled = dur > 0 and math.floor(bw * pos / dur + 0.5) or 0
    cv:fill(bx, py, bw, 1, THEME.bg)
    cv:fill(bx, py, filled, 1, THEME.accent)
    if bw > 0 then
        cv:region(bx, py, bw, 1, function(rx) if dur > 0 then P.cmd("seek", (rx - 1) / bw * dur) end end)
    end

    -- Buttons
    local by = lay.compact and y + 2 or y + 5
    local bh = lay.btn_h
    local playing = state == "playing" or state == "loading"
    local rep = ({ off = "Repeat", all = "Rep: all", one = "Rep: one" })[P.repeat_mode]
    local buttons = {
        { "\17\17", function() P.cmd("prev") end },
        { "-10s", function() P.cmd("skip", -10000) end },
        { playing and "|| Pause" or "\16 Play", function() P.cmd("toggle") end, true },
        { "+10s", function() P.cmd("skip", 10000) end },
        { "\16\16", function() P.cmd("next") end },
        { "Shuffle", P.toggle_shuffle, P.shuffle },
        { rep, P.cycle_repeat, P.repeat_mode ~= "off" },
        { "Auto", P.toggle_autoplay, P.autoplay },
        { "Vol -", function() P.set_volume(P.volume - 0.25) end },
        { ("%d%%"):format(math.floor(P.volume / 3 * 100 + 0.5)), function() end },
        { "Vol +", function() P.set_volume(P.volume + 0.25) end },
    }
    local gap = 1
    local avail = lay.w - 2 - gap * (#buttons - 1)
    local need = 0
    for _, b in ipairs(buttons) do need = need + #b[1] + 2 end
    local extra = math.floor((avail - need) / #buttons)
    local x = 2
    for i, b in ipairs(buttons) do
        local w = math.max(2, #b[1] + 2 + extra)
        if i == #buttons then w = math.max(2, lay.w - x) end
        local hot = b[3]
        cv:button(x, by, w, bh, b[1], hot and C.black or THEME.text, hot and THEME.accent or THEME.button, b[2])
        x = x + w + gap
    end
end

local function draw_top(lay)
    cv:fill(1, 1, lay.w, 1, THEME.bar)
    cv:text(2, 1, "\14 " .. (cfg.title or "Jukebox"), THEME.accent, THEME.bar)
    local tabs = {
        { "library", "Library" },
        { "search", "Search" },
        { "queue", ("Queue (%d)"):format(#P.queue) },
        { "speakers", ("Speakers (%d)"):format(N.online_count()) },
    }
    local x = #(cfg.title or "Jukebox") + 6
    for _, t in ipairs(tabs) do
        local w = #t[2] + 2
        local active = A.tab == t[1]
        cv:button(x, 1, w, 1, t[2], active and C.black or THEME.text, active and THEME.accent or THEME.bar, function()
            A.tab = t[1]; A.popup = nil
        end)
        x = x + w + 1
    end
    -- Right side status
    local status
    if I.busy then status = I.last or "Importing..."
    elseif A.toast and U.epoch() < A.toast_until then status = A.toast
    elseif P.error then status = "! " .. P.error
    elseif Ch.status ~= "idle" then status = Ch.status
    else status = os.date and os.date("%H:%M") or "" end
    local room = lay.w - x - 1
    if room > 3 then
        local s = U.fit(status, room)
        cv:text(lay.w - #s, 1, s, P.error and THEME.warn or THEME.dim, THEME.bar)
    end
end

function A.draw()
    if not cv then return end
    cv:clear(THEME.bg)
    local lay = layout()
    draw_top(lay)
    if A.tab == "library" then view_library(lay)
    elseif A.tab == "search" then view_search(lay)
    elseif A.tab == "queue" then view_queue(lay)
    elseif A.tab == "speakers" then view_speakers(lay) end
    if A.popup then draw_popup(lay) end
    draw_panel(lay)
    cv:flush()
end

function A.touch(x, y)
    local fn, rx, ry = cv:hit(x, y)
    if fn then
        local ok, err = pcall(fn, rx, ry)
        if not ok then U.log("UI error: %s", tostring(err)) end
    end
    A.draw()
end

function A.task()
    A.draw()
    local tick = os.startTimer(0.5)
    local pending = false
    while true do
        local ev, a, b, c = os.pullEvent()
        if ev == "monitor_touch" and a == target_name then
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
            tick = os.startTimer(0.5)
        end
    end
end

return A
