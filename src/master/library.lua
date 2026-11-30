-- Song library: an index of every song on every floppy, cached on the master.
--
-- Each floppy holds "Artist__Title.dfpwm" files at its root (see L.parse_filename). Floppies written
-- by older versions may also hold JSON manifests (songs.json / manifest-NN.json, arrays of
-- {id, file, title, artist, album, duration, bytes, disk}); those are still read and win over the
-- file name. Floppies are labelled "jb-NNN".
local U = require("master.util")
local proto = require("shared.proto")

local L = {}
local DB = U.DIR .. "/library.db"

L.songs = {}       -- array of song records
L.by_id = {}
L.disks = {}       -- label -> { label=, songs=n, free=, capacity=, scanned=epoch }
L.nbt = {}         -- inventory item nbt hash -> label | "blank"
L.version = 0      -- bumped on every change (views use it to invalidate caches)

local sorted_cache = {}

local function touch()
    L.version = L.version + 1
    sorted_cache = {}
    U.changed("library")
end

function L.label_for(n) return ("jb-%03d"):format(n) end
function L.disk_number(label)
    local n = label and label:match("^jb%-(%d+)$")
    return n and tonumber(n)
end

function L.duration_ms(song) return math.floor((song.bytes or 0) / proto.RATE * 1000) end

function L.load()
    local t = U.load_table(DB)
    if t then
        L.songs = t.songs or {}
        L.disks = t.disks or {}
        L.nbt = t.nbt or {}
    end
    L.by_id = {}
    for _, s in ipairs(L.songs) do L.by_id[s.id] = s end
    touch()
end

function L.save()
    local songs = {}
    for i, s in ipairs(L.songs) do
        songs[i] = { id = s.id, file = s.file, title = s.title, artist = s.artist, album = s.album,
            bytes = s.bytes, disk = s.disk }
    end
    U.save_table(DB, { songs = songs, disks = L.disks, nbt = L.nbt })
end

--- Artist and title from a song's file name:
--   "Artist__Title.dfpwm"   what the converter writes; hyphens anywhere stay as they are
--   "Artist - Title.dfpwm"  for files named by hand; split on the first " - "
--   "Title.dfpwm"           no artist
-- Underscores become spaces.
function L.parse_filename(name)
    local base = name:gsub("%.[dD][fF][pP][wW][mM]$", "")
    local artist, title = base:match("^(.-)__(.+)$")
    if not artist then artist, title = base:match("^(.-)%s+%-%s+(.+)$") end
    local function clean(s)
        return ((s or ""):gsub("_", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
    end
    title, artist = clean(title or base), clean(artist)
    if title == "" then title = clean(base) end
    return title, artist
end
local title_from_file = L.parse_filename

--- Key used to spot the same song twice: artist and title, lowercased, without spaces or punctuation.
function L.song_key(artist, title)
    local function n(s) return ((s or ""):lower():gsub("[%s%p]", "")) end
    return n(artist) .. "\0" .. n(title)
end

--- Set of the keys of every song in the library.
function L.key_set()
    local set = {}
    for _, s in ipairs(L.songs) do set[L.song_key(s.artist, s.title)] = s end
    return set
end

local function str(v)
    if v == nil or v == textutils.json_null then return "" end
    return tostring(v)
end

--- Read every manifest and audio file at a mounted floppy's root.
-- Returns songs (without .disk set), the disk number named by the manifests (or nil),
-- and a list of warnings.
function L.read_disk(mount)
    local manifest, disk_no, warnings = {}, nil, {}
    local files = fs.list(mount)
    table.sort(files)
    for _, name in ipairs(files) do
        if name:lower():match("%.json$") and not fs.isDir(fs.combine(mount, name)) then
            local data = U.read_file(fs.combine(mount, name))
            local ok, recs = pcall(textutils.unserializeJSON, data or "")
            if ok and type(recs) == "table" then
                if recs.songs then recs = recs.songs end
                for _, r in ipairs(recs) do
                    if type(r) == "table" and type(r.file) == "string" then
                        manifest[r.file] = r
                        if disk_no == nil and tonumber(r.disk) then disk_no = tonumber(r.disk) end
                    end
                end
            else
                warnings[#warnings + 1] = "bad manifest " .. name
            end
        end
    end
    local songs = {}
    for _, name in ipairs(files) do
        if name:lower():match("%.dfpwm$") then
            local path = fs.combine(mount, name)
            local r = manifest[name] or {}
            local t, a = title_from_file(name)
            local song = {
                id = str(r.id) ~= "" and str(r.id) or name:gsub("%.dfpwm$", ""),
                file = name,
                title = str(r.title) ~= "" and str(r.title) or t,
                artist = str(r.artist) ~= "" and str(r.artist) or a,
                album = str(r.album),
                bytes = fs.getSize(path),
            }
            songs[#songs + 1] = song
        end
    end
    return songs, disk_no, warnings
end

--- Replace everything we know about one disk.
function L.set_disk(label, songs, free, capacity)
    local keep = {}
    for _, s in ipairs(L.songs) do
        if s.disk ~= label then keep[#keep + 1] = s end
    end
    for _, s in ipairs(songs) do
        s.disk = label
        if L.by_id[s.id] and L.by_id[s.id].disk ~= label then
            -- Same id on two disks: keep both, disambiguate the newcomer.
            s.id = s.id .. "@" .. label
        end
        keep[#keep + 1] = s
    end
    L.songs = keep
    L.by_id = {}
    for _, s in ipairs(L.songs) do L.by_id[s.id] = s end
    L.disks[label] = { label = label, songs = #songs, free = free, capacity = capacity, scanned = U.epoch() }
    touch()
    L.save()
end

function L.forget_disk(label)
    L.set_disk(label, {}, nil, nil)
    L.disks[label] = nil
    L.save()
end

local function lower(s) return (s or ""):lower() end
local function strip_article(s)
    return (s:gsub("^the%s+", ""))
end

--- Songs sorted by "title" or "artist". Cached until the library changes.
function L.sorted(mode)
    local c = sorted_cache[mode]
    if c then return c end
    c = {}
    for i, s in ipairs(L.songs) do c[i] = s end
    -- Keys are kept per mode: the cached lists for both modes share the same song records.
    local field = mode == "artist" and "_ka" or "_kt"
    if mode == "artist" then
        for _, s in ipairs(c) do s._ka = strip_article(lower(s.artist)) .. "\0" .. lower(s.title) end
    else
        for _, s in ipairs(c) do s._kt = strip_article(lower(s.title)) end
    end
    table.sort(c, function(a, b) return a[field] < b[field] end)
    c.key = field
    sorted_cache[mode] = c
    return c
end

--- Index of the first song whose sort key starts with `ch` (a letter, or "#" for anything else).
function L.jump_index(list, ch)
    ch = ch:lower()
    for i, s in ipairs(list) do
        local first = (s[list.key or "_kt"] or ""):sub(1, 1)
        if ch == "#" then
            if not first:match("%a") then return i end
        elseif first >= ch then
            return i
        end
    end
    return #list
end

function L.search(query)
    query = lower(query)
    if query == "" then return L.sorted("title") end
    local words = {}
    for w in query:gmatch("%S+") do words[#words + 1] = w end
    local out = {}
    for _, s in ipairs(L.sorted("title")) do
        local hay = s._hay
        if not hay then
            hay = lower(s.title .. " " .. s.artist .. " " .. (s.album or ""))
            s._hay = hay
        end
        local ok = true
        for _, w in ipairs(words) do
            if not hay:find(w, 1, true) then ok = false; break end
        end
        if ok then out[#out + 1] = s end
    end
    return out
end

function L.random()
    if #L.songs == 0 then return nil end
    return L.songs[math.random(1, #L.songs)]
end

return L
