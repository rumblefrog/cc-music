-- Records the master's monitor UI in the simulated world while a scripted session taps through it.
-- Writes a frame log that tools/preview/render.py turns into a video.
--
-- Usage (from the repository root):
--   lua5.2 tools/preview/record.lua build/preview/frames.txt [width height] [delete]
--
-- Frame log format, one record per line:
--   F <ms>                   the monitor changed; followed by "P <16 hex colours>" and one line per row:
--                            "<text as hex> <fg blit> <bg blit>"
--   S <ms>                   the monitor is unchanged at this time
--   T <x> <y>                a touch at character cell x, y (applies to the next frame)
--   C <text>                 caption for the frames that follow
--   M <w> <h>                monitor size (first line)
package.path = "src/?.lua;tests/?.lua;" .. package.path

local out_path = arg and arg[1] or "build/preview/frames.txt"

local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

-- Build the generic dist files (same as the tests do).
local saved_arg = arg
arg = { "--no-secret" }
dofile("tools/build.lua")
arg = saved_arg

local Sim = require("sim")
local sim = Sim.new()

local KEY = "PREVIEWKEY3456789ABC"
local master_src = read("dist/jukebox.lua"):gsub('"@@MASTER_SECRET@@"', '"' .. KEY .. '"', 1)
local speaker_src = read("dist/speaker.lua"):gsub('"@@SECRET@@"', '"' .. KEY .. '"', 1)

---------------------------------------------------------------------------
-- A plausible library: invented songs spread over a few floppies.
---------------------------------------------------------------------------
local SONGS = {
    { "Neon Harbor", "The Paper Kites Club", 214 }, { "Midnight Arcade", "Lumen Drive", 241 },
    { "Copper Skies", "Ada Fairweather", 198 }, { "Glass Lanterns", "Northbound", 263 },
    { "Redstone Heart", "Pixel Parade", 187 }, { "Low Tide", "Marisol", 232 },
    { "Wandering Creeper", "Blocky Boys", 176 }, { "Afterglow Avenue", "Lumen Drive", 255 },
    { "Paper Planes Over Paris", "Ada Fairweather", 219 }, { "Static Bloom", "Velvet Circuit", 248 },
    { "Night Swim", "Marisol", 207 }, { "Obsidian", "Northbound", 291 },
    { "Bamboo Forest Rain", "Kaito Mori", 302 }, { "Hollow Moon", "The Paper Kites Club", 226 },
    { "Elytra", "Skyline Theory", 199 }, { "Sugar Cane Summer", "Pixel Parade", 183 },
    { "Deep Dark", "Velvet Circuit", 274 }, { "Firefly Waltz", "Ada Fairweather", 238 },
    { "Ice Spikes", "Kaito Mori", 211 }, { "Golden Hour", "Skyline Theory", 245 },
    { "Village at Dawn", "Blocky Boys", 168 }, { "Kelp Garden", "Marisol", 229 },
    { "Nether Express", "Lumen Drive", 202 }, { "Quiet Library", "Kaito Mori", 256 },
    { "Under the Willow", "Northbound", 233 }, { "Vinyl Daydream", "Velvet Circuit", 221 },
    { "Xylophone Caves", "Pixel Parade", 194 }, { "Yesterday's Rain", "The Paper Kites Club", 247 },
    { "Zero Gravity", "Skyline Theory", 236 }, { "1999 Forever", "Velvet Circuit", 218 },
    { "Amethyst Geode", "Kaito Mori", 205 }, { "Beacon", "Northbound", 268 },
}
local PER_DISK = 8
local disks = {}
local byte_pattern = ("\170\85"):rep(512)
for i, s in ipairs(SONGS) do
    local d = math.floor((i - 1) / PER_DISK) + 1
    disks[d] = disks[d] or { songs = {} }
    local bytes = s[3] * 6000
    table.insert(disks[d].songs, { file = s[2] .. "__" .. s[1] .. ".dfpwm", bytes = bytes })
end

local chest = sim:make_chest("minecraft:chest_0", 27)
for d, info in ipairs(disks) do
    local disk = sim:new_disk(("jb-%03d"):format(d))
    disk.id = 100 + d
    for _, s in ipairs(info.songs) do
        local n = math.ceil(s.bytes / #byte_pattern)
        disk.fs.files[s.file] = byte_pattern:rep(n):sub(1, s.bytes)
    end
    chest.slots[d] = disk
end
sim:make_drive("drive_0")
sim:make_drive("drive_1")

local master = sim:add_computer({ id = 1, label = "jukebox", pos = { 100, 70, -200 } })
sim:write_file(master, "/startup.lua", master_src)
sim:write_file(master, "/jukebox/config.lua", "{ autoplay = true }")
sim:attach(master, "top", sim:make_modem("top"))

-- Monitor size in characters (text scale 1): a 6x4 advanced monitor is 61 x 26 (the default),
-- 8x6 is 82 x 40. Pass others as the 2nd and 3rd arguments.
local W, H = tonumber(arg and arg[2]) or 61, tonumber(arg and arg[3]) or 26
local mon = sim:make_monitor("monitor_0", W, H)
local fgrows, bgrows, palette = {}, {}, {}
local DEFAULT_PALETTE = { 0xF0F0F0, 0xF2B233, 0xE57FD8, 0x99B2F2, 0xDEDE6C, 0x7FCC19, 0xF2B2CC, 0x4C4C4C,
    0x999999, 0x4C99B2, 0xB266E5, 0x3366CC, 0x7F664C, 0x57A64E, 0xCC4C4C, 0x111111 }
for i = 1, 16 do palette[i] = DEFAULT_PALETTE[i] end
local cur_bg = "f"
local function clear_colours()
    for y = 1, H do fgrows[y] = ("0"):rep(W); bgrows[y] = cur_bg:rep(W) end
end
clear_colours()
local base_blit, base_clear = mon.methods.blit, mon.methods.clear
local function splice(row, x, s) return (row:sub(1, x - 1) .. s .. row:sub(x + #s)):sub(1, W) end
mon.methods.blit = function(text, fg, bg)
    local x, y = mon.x, mon.y
    base_blit(text, fg, bg)
    if fgrows[y] then fgrows[y] = splice(fgrows[y], x, fg); bgrows[y] = splice(bgrows[y], x, bg) end
end
mon.methods.clear = function() base_clear(); clear_colours() end
local function set_palette(c, rgb)
    local i = math.floor(math.log(c) / math.log(2) + 0.5) + 1
    palette[i] = rgb
end
mon.methods.setPaletteColour, mon.methods.setPaletteColor = set_palette, set_palette
local function set_bg(c)
    cur_bg = ("0123456789abcdef"):sub(math.floor(math.log(c) / math.log(2) + 0.5) + 1):sub(1, 1)
end
mon.methods.setBackgroundColor, mon.methods.setBackgroundColour = set_bg, set_bg
sim:attach(master, "monitor_0", mon)
sim:attach_wired(master)

-- Two speakers get a GPS fix; the lobby one has none (no GPS hosts in range).
local SPEAKER_POS = { { 112, 68, -187, true }, { 131, 64, -214, true }, { 84, 71, -236, false } }
for i, label in ipairs({ "dance-floor", "bar", "lobby" }) do
    local sp = SPEAKER_POS[i]
    local c = sim:add_computer({ id = 10 + i, label = label, pos = { sp[1], sp[2], sp[3] }, gps = sp[4] })
    sim:write_file(c, "/startup.lua", speaker_src)
    sim:attach(c, "back", sim:make_modem("back"))
    for j = 1, (i == 1 and 2 or 1) do
        local sp = sim:make_speaker(j == 1 and "top" or "left")
        sim:attach(c, sp.name, sp)
    end
end

---------------------------------------------------------------------------
-- Frame capture
---------------------------------------------------------------------------
local out = assert(io.open(out_path, "wb"))
out:write(("M %d %d\n"):format(W, H))
local last_key
local function hex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end
local function capture()
    local parts = {}
    for i = 1, 16 do parts[i] = ("%06x"):format(palette[i]) end
    local pal = table.concat(parts, " ")
    local key = pal .. table.concat(mon.rows) .. table.concat(fgrows) .. table.concat(bgrows)
    if key == last_key then
        out:write(("S %d\n"):format(sim.now))
        return
    end
    last_key = key
    out:write(("F %d\nP %s\n"):format(sim.now, pal))
    for y = 1, H do out:write(hex(mon.rows[y]), " ", fgrows[y], " ", bgrows[y], "\n") end
end

sim.on_tick = capture -- one frame per 50 ms tick (20 fps)

local function caption(s) out:write("C ", s, "\n") end
local function hold(ms) sim:run_for(ms) end

local function tap(x, y, after)
    out:write(("T %d %d\n"):format(x, y))
    sim:queue(master, "monitor_touch", "monitor_0", x, y)
    hold(after or 1200)
end

local function find(text, row)
    for y = row or 1, row or H do
        local x = mon.rows[y]:find(text, 1, true)
        if x then return x, y end
    end
    error("not on the monitor: " .. text .. "\n" .. table.concat(mon.rows, "\n"))
end

local function tap_text(text, after, row)
    local x, y = find(text, row)
    tap(x + math.floor((#text - 1) / 2), y, after)
end

local function screen_has(text)
    for y = 1, H do if mon.rows[y]:find(text, 1, true) then return true end end
end

local function tap_index(ch, after)
    -- Short monitors show every other letter; use the nearest one shown at or before ch.
    for c = ch:byte(), ("A"):byte(), -1 do
        for y = 1, H do
            if mon.rows[y]:sub(W - 1, W - 1) == string.char(c) then return tap(W - 1, y, after) end
        end
    end
    error("index letter not on the monitor: " .. ch .. "\n" .. table.concat(mon.rows, "\n"))
end

-- Speakers online, read from the sidebar ("Speakers  3").
function N_online()
    for y = 1, H do
        local n = mon.rows[y]:match("Speakers%s+(%d+)")
        if n then return tonumber(n) end
    end
    return 0
end

---------------------------------------------------------------------------
-- The scripted session
---------------------------------------------------------------------------
sim.strict = true
caption("Master starts up and indexes the song floppies in the storage chest")
sim:start()
capture()
assert(sim:run_until(function() return screen_has(#SONGS .. " songs on") end, 60000), "scan did not finish")
assert(sim:run_until(function() return N_online() == 3 end, 15000), "speakers did not check in")
hold(1500)

-- Helpers that work at any monitor size.
local function find_last(text)
    for y = H, 1, -1 do
        local x = mon.rows[y]:find(text, 1, true)
        if x then return x, y end
    end
end
local function tap_last(text, after)
    local x, y = find_last(text)
    assert(x, "not on the monitor: " .. text .. "\n" .. table.concat(mon.rows, "\n"))
    tap(x + math.floor((#text - 1) / 2), y, after)
end
-- The play / pause button: "||" or a lone play triangle, in the bottom rows.
local function tap_play(after)
    for y = H, H - 8, -1 do
        local row = mon.rows[y]
        local x = row:find("||", 1, true) or row:find("[^\16]\16[^\16]")
        if x then
            if row:sub(x, x) ~= "|" then x = x + 1 end
            return tap(x, y, after)
        end
    end
    error("no play button\n" .. table.concat(mon.rows, "\n"))
end
-- The progress row: the one with the time remaining ("-3:21").
local function progress_row()
    for y = H, 1, -1 do if mon.rows[y]:find("%-%d+:%d%d") then return y end end
    error("no progress bar")
end
-- An on-screen keyboard key (a letter with spaces around it, first match from the top).
local function tap_key(ch, after)
    for y = 4, H do
        local x = mon.rows[y]:find(" " .. ch .. " ", 1, true)
        if x then return tap(x + 1, y, after or 450) end
    end
    error("key not on the monitor: " .. ch)
end
local function tap_any(list, after)
    for _, t in ipairs(list) do if find_last(t) then return tap_last(t, after) end end
    error("none of these on the monitor: " .. table.concat(list, ", "))
end

-- A song in the library list (not the now-playing bar), found from the top.
local function tap_in_list(text, after)
    for y = 1, H - 9 do
        local x = mon.rows[y]:find(text, 1, true)
        if x then return tap(x + math.floor((#text - 1) / 2), y, after) end
    end
    error("not in the list: " .. text .. "\n" .. table.concat(mon.rows, "\n"))
end
-- Title of the song in the now-playing bar.
local function now_playing()
    for y = H - (H < 34 and 5 or 7), H do
        for _, s in ipairs(SONGS) do
            if mon.rows[y]:find(s[1], 1, true) then return s[1] end
        end
    end
end
-- Open a song's action sheet from the library: jump to its letter, then tap it.
local function open_song(title, after)
    tap_text("Library", 600)
    tap_index(title:sub(1, 1):upper(), 900)
    tap_in_list(title, after)
end

-- Deleting songs (also run on its own: pass "delete" as the 4th argument).
local function delete_tour()
    caption("Delete a song: tap it, then Delete Song")
    open_song("Kelp Garden", 1500)
    tap_last("Delete Song", 1200)
    caption("It asks first, and says which floppy the song is erased from")
    hold(3500)
    caption("Cancel keeps the song")
    tap_last("Cancel", 1800)
    caption("Delete erases it from its floppy and the library")
    open_song("Kelp Garden", 1200)
    tap_last("Delete Song", 1500)
    tap_last("Delete  ", 1800)
    caption("Gone from the library: one song fewer")
    hold(2000)
    local title = now_playing()
    if title then
        caption("The playing song: it warns the music will skip")
        open_song(title, 1200)
        tap_last("Delete Song", 4000)
        caption("Delete: the next song starts")
        tap_last("Delete  ", 6000)
    end
end

if arg and arg[4] == "delete" then
    caption("A song is playing, with more in Up Next")
    open_song("Glass Lanterns", 800)
    tap_last("Play Now", 1500)
    open_song("Beacon", 800)
    tap_last("Add to Up Next", 1500)
    hold(1500)
    delete_tour()
    caption("Back to the library")
    tap_text("Library", 3000)
    out:close()
    print(("wrote %s (%.1f s of video)"):format(out_path, sim.now / 1000))
    return
end

caption("Library: every song, sorted by title")
hold(2500)
caption("Page through the list")
tap_last("\31", 1500)
tap_last("\31", 1500)
caption("The A-Z index on the right jumps to a letter")
tap_index("N", 2000)
caption("Sort by artist")
tap_last("Artist", 2200)
tap_last("Title", 1200)
tap_index("A", 1200)

caption("Tap a song for its action sheet")
tap_last("Deep Dark", 2000)
caption("Play Now")
tap_last("Play Now", 6000)

caption("Add more: Add to Up Next / Play Next")
tap_last("Beacon", 1000)
tap_last("Add to Up Next", 1200)
tap_last("Copper Skies", 1000)
tap_last("Add to Up Next", 1200)
tap_last("Bamboo Forest Rain", 1000)
tap_last("Play Next", 1500)

caption("Up Next")
tap_text("Up Next", 2500)
caption("Tap a queued song: play now, move to top, remove")
tap_last("Copper Skies", 2000)
tap_last("Move to Top", 2000)

caption("Pause and resume")
tap_play(2500)
tap_play(3000)

caption("Tap anywhere on the progress bar to seek")
tap(math.floor(W / 2), progress_row(), 3000)

caption("Next track")
tap_last("\16\16", 4000)
caption("Previous track")
tap_last("\17\17", 3500)

caption("Shuffle, repeat and volume")
tap_last("Shuffle", 1000)
tap_last("Repeat", 1000)
tap_last("Repeat All", 1000)
tap_last("Repeat One", 1000)
tap(W - 8, progress_row(), 1500)

caption("Search with the on-screen keyboard")
tap_text("Search", 1500)
for _, ch in ipairs({ "N", "I", "G", "H", "T" }) do tap_key(ch, 500) end
hold(1500)
caption("Tap a result")
tap_last("Night Swim", 2000)
tap_last("Cancel", 1200)
tap_text("Clear", 1500)

caption("Speakers: every speaker computer, its state, position and volume")
tap_text("Speakers", 3500)

caption("Tap a speaker for its details")
tap_last("dance-floor", 3500)
caption("Rename it from the monitor: the speaker computer relabels itself")
tap_last("Rename", 1500)
for _ = 1, #"dance-floor" do tap_last("\27", 120) end
tap_last("shift", 500)
tap_key("S", 450)
tap_last("shift", 450)
for _, ch in ipairs({ "t", "a", "g", "e" }) do tap_key(ch) end
hold(800)
tap_last("Save", 4500)
caption("No GPS here: type the position instead")
tap_any({ "All Speakers", "\171 Back" }, 2000)
tap_last("lobby", 2500)
tap_last("Unknown - tap to set", 1500)
for _, k in ipairs({ "8", "4", " ", "7", "1", " ", "-", "2", "3", "6" }) do
    if k == " " then tap_last("space", 400)
    elseif k == "-" then tap_any({ "    -    ", "   -   ", "  -  " }, 400)
    else tap_key(k, 400) end
end
hold(800)
tap_last("Save", 3500)
caption("Speakers list with the new name and positions")
tap_any({ "All Speakers", "\171 Back" }, 3500)

delete_tour()

caption("Back to the library")
tap_text("Library", 3000)

out:close()
print(("wrote %s (%.1f s of video)"):format(out_path, sim.now / 1000))
