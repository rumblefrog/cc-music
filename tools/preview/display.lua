-- Records now-playing displays (monitor strips on display computers) in the simulated world while a
-- master plays, pauses and skips songs. Writes a frame log that tools/preview/display.py renders.
--
-- Usage (from the repository root):
--   lua5.2 tools/preview/display.lua build/preview/display-frames.txt
--
-- Frame log format, one record per line:
--   D <i> <bx> <by> <label>      display i is a monitor bx x by blocks (header, one per display)
--   F <i> <w> <h> <scale>        display i changed; followed by "P <16 hex colours>" and h rows:
--                                "<text as hex> <fg blit> <bg blit>"
--   S <ms>                       end of one 50 ms tick (after the F records of the displays that changed)
--   C <text>                     caption for the frames that follow
package.path = "src/?.lua;tests/?.lua;" .. package.path

local out_path = arg and arg[1] or "build/preview/display-frames.txt"

local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

local saved_arg = arg
arg = { "--no-secret" }
dofile("tools/build.lua")
arg = saved_arg

local Sim = require("sim")
local sim = Sim.new()

local KEY = "PREVIEWKEY3456789ABC"
local master_src = read("dist/jukebox.lua"):gsub('"@@MASTER_SECRET@@"', '"' .. KEY .. '"', 1)
local speaker_src = read("dist/speaker.lua"):gsub('"@@SECRET@@"', '"' .. KEY .. '"', 1)

-- A few invented songs, one with a long title so it scrolls everywhere.
local SONGS = {
    { "Neon Harbor", "The Paper Kites Club", 214 },
    { "Paper Planes Over Paris", "Ada Fairweather", 219 },
    { "The Long Way Home Through the Bamboo Forest", "Kaito Mori", 302 },
    { "Elytra", "Skyline Theory", 199 },
}
local chest = sim:make_chest("minecraft:chest_0", 27)
local disk = sim:new_disk("jb-001")
disk.id = 101
local pattern = ("\170\85"):rep(512)
for _, s in ipairs(SONGS) do
    local bytes = s[3] * 6000
    disk.fs.files[s[2] .. "__" .. s[1] .. ".dfpwm"] = pattern:rep(math.ceil(bytes / #pattern)):sub(1, bytes)
end
chest.slots[1] = disk
sim:make_drive("drive_0")
sim:make_drive("drive_1")

local master = sim:add_computer({ id = 1, label = "jukebox", pos = { 0, 64, 0 } })
sim:write_file(master, "/startup.lua", master_src)
sim:write_file(master, "/jukebox/config.lua", "{ autoplay = false }")
sim:attach(master, "top", sim:make_modem("top"))
sim:attach(master, "monitor_0", sim:make_monitor("monitor_0", 61, 26))
sim:attach_wired(master)
master.autostart = false -- the displays come up first

---------------------------------------------------------------------------
-- Display computers: an ender modem and a monitor strip, no speakers.
---------------------------------------------------------------------------
local SIZES = {
    { 8, 1, "8x1" }, { 6, 1, "6x1" }, { 4, 1, "4x1" }, { 3, 1, "3x1" }, { 2, 1, "2x1" },
}
local DEFAULT_PALETTE = { 0xF0F0F0, 0xF2B233, 0xE57FD8, 0x99B2F2, 0xDEDE6C, 0x7FCC19, 0xF2B2CC, 0x4C4C4C,
    0x999999, 0x4C99B2, 0xB266E5, 0x3366CC, 0x7F664C, 0x57A64E, 0xCC4C4C, 0x111111 }
local function log2(c) return math.floor(math.log(c) / math.log(2) + 0.5) end

local displays = {}
for i, sz in ipairs(SIZES) do
    local c = sim:add_computer({ id = 20 + i, label = "display-" .. sz[3], pos = { 10 * i, 70, 5 } })
    sim:write_file(c, "/startup.lua", speaker_src)
    sim:attach(c, "back", sim:make_modem("back"))
    local mon = sim:make_monitor("top", nil, nil, { sz[1], sz[2] })
    local d = { mon = mon, label = sz[3], bx = sz[1], by = sz[2], fg = {}, bg = {}, palette = {} }
    for k = 1, 16 do d.palette[k] = DEFAULT_PALETTE[k] end
    local function reset()
        for y = 1, mon.h do d.fg[y] = ("0"):rep(mon.w); d.bg[y] = ("f"):rep(mon.w) end
    end
    reset()
    local base_blit, base_clear = mon.methods.blit, mon.methods.clear
    local function splice(row, x, s) return (row:sub(1, x - 1) .. s .. row:sub(x + #s)):sub(1, mon.w) end
    mon.methods.blit = function(text, fg, bg)
        local x, y = mon.x, mon.y
        base_blit(text, fg, bg)
        if d.fg[y] then d.fg[y] = splice(d.fg[y], x, fg); d.bg[y] = splice(d.bg[y], x, bg) end
    end
    mon.methods.clear = function() base_clear(); reset() end
    mon.on_resize = reset
    local function set_palette(col, rgb) d.palette[log2(col) + 1] = rgb end
    mon.methods.setPaletteColour, mon.methods.setPaletteColor = set_palette, set_palette
    sim:attach(c, "top", mon)
    displays[i] = d
end

---------------------------------------------------------------------------
-- Frame capture
---------------------------------------------------------------------------
local out = assert(io.open(out_path, "wb"))
for i, d in ipairs(displays) do out:write(("D %d %d %d %s\n"):format(i, d.bx, d.by, d.label)) end
local function hex(s) return (s:gsub(".", function(ch) return ("%02x"):format(ch:byte()) end)) end
local function capture()
    for i, d in ipairs(displays) do
        local mon = d.mon
        local parts = {}
        for k = 1, 16 do parts[k] = ("%06x"):format(d.palette[k]) end
        local pal = table.concat(parts, " ")
        local key = mon.w .. "x" .. mon.h .. pal .. table.concat(mon.rows) .. table.concat(d.fg) .. table.concat(d.bg)
        if key ~= d.last_key then
            d.last_key = key
            out:write(("F %d %d %d %s\nP %s\n"):format(i, mon.w, mon.h, tostring(mon.scale), pal))
            for y = 1, mon.h do out:write(hex(mon.rows[y]), " ", d.fg[y], " ", d.bg[y], "\n") end
        end
    end
    out:write(("S %d\n"):format(sim.now))
end
sim.on_tick = capture

local function caption(s) out:write("C ", s, "\n") end
local function hold(ms) sim:run_for(ms) end
local function type_cmd(s)
    for ch in s:gmatch(".") do sim:queue(master, "char", ch) end
    sim:queue(master, "key", 257)
end
local function shows(d, text)
    for y = 1, d.mon.h do if d.mon.rows[y]:find(text, 1, true) then return true end end
end

---------------------------------------------------------------------------
-- The scripted session
---------------------------------------------------------------------------
sim.strict = true
caption("Displays boot before the jukebox: waiting for it")
sim:start()
capture()
hold(4000)
caption("Jukebox on, nothing playing yet")
sim:boot(master)
assert(sim:run_until(function() return shows(displays[1], "Nothing playing") end, 30000), "displays never heard the master")
hold(3000)
caption("Playing: a short title")
type_cmd("play neon harbor")
assert(sim:run_until(function() return shows(displays[1], "Paper Kites") end, 10000), "no song on the display")
hold(6000)
caption("Paused")
type_cmd("pause")
hold(3500)
type_cmd("play")
caption("A long title scrolls")
type_cmd("play long way home")
assert(sim:run_until(function() return shows(displays[1], "Kaito Mori") end, 10000), "long title not shown")
hold(16000)
caption("Next song")
type_cmd("play paper planes")
hold(9000)
caption("Stopped: back to idle")
type_cmd("stop")
hold(4000)

out:close()
for _, d in ipairs(displays) do
    print(("%s: %dx%d at text scale %s"):format(d.label, d.mon.w, d.mon.h, tostring(d.mon.scale)))
end
for _, c in ipairs(sim.computers) do
    if c.crash then print("crash on #" .. c.id .. ": " .. c.crash) end
end
print(("wrote %s (%.1f s)"):format(out_path, sim.now / 1000))
