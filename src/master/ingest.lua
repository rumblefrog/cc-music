-- Song uploads. Drop .dfpwm files onto the master computer's screen (or put them in /upload by any
-- other means) and the master files them away by itself:
--
--   1. The drop is staged in /upload on the master's own drive, skipping songs already in the
--      library (same artist and title) and songs already waiting in /upload.
--   2. A background filer moves every staged song onto the fullest floppy that still has room,
--      loading floppies from the chest as needed and labelling blank ones as new "jb-NNN" floppies.
--      Songs that don't fit anywhere wait in /upload and are retried every minute, after every drop
--      and after every scan (add blank floppies to the chest to make room).
--
-- The artist and title come from the file name ("Artist__Title.dfpwm" or "Artist - Title.dfpwm").
-- Drops from older converters that include manifest-NN.json files still work: the manifest's title
-- and artist are used to name the file. Dropping a new jukebox.lua updates the master itself.
local U = require("master.util")
local L = require("master.library")
local Ch = require("master.changer")

local I = {}
I.DIR = "/upload"
I.busy = false     -- true while the filer is writing to floppies
I.last = nil       -- summary of the last upload, shown in the UI
I.pending = 0      -- songs waiting in /upload
I.problem = nil    -- why songs are still waiting, if they are

local RESERVE = 65536        -- left free on every floppy
local PER_FILE = 4096        -- filesystem slack allowed per file
local MASTER_RESERVE = 262144 -- left free on the master's own drive when staging
local RETRY_MS = 60000

local function size_of(h)
    local ok, size = pcall(h.seek, "end")
    pcall(h.seek, "set", 0)
    return ok and size or 0
end

local function read_all(h)
    local parts = {}
    while true do
        local chunk = h.read(65536)
        if not chunk or #chunk == 0 then break end
        parts[#parts + 1] = chunk
    end
    return table.concat(parts)
end

-- Copy from an open read handle to path. Returns true, or false and an error (and removes the
-- partial file).
local function copy_handle(h, path)
    pcall(h.seek, "set", 0)
    local out, err = fs.open(path, "wb")
    if not out then return false, err end
    local ok, e = pcall(function()
        while true do
            local chunk = h.read(65536)
            if not chunk or #chunk == 0 then break end
            out.write(chunk)
        end
    end)
    pcall(out.close)
    if not ok then pcall(fs.delete, path); return false, e end
    return true
end

local function copy_file(src, dst)
    local h, err = fs.open(src, "rb")
    if not h then return false, err end
    local ok, e = copy_handle(h, dst)
    h.close()
    if ok and fs.getSize(dst) ~= fs.getSize(src) then
        pcall(fs.delete, dst)
        return false, "short write"
    end
    return ok, e
end

--- A file name CC can store: no control characters or "*:<>?|/\.
function I.safe_name(name)
    name = name:gsub('[%c"%*:<>%?|/\\]', ""):gsub("%s+", " "):gsub("^[%s%.]+", ""):gsub("%s+$", "")
    return name
end

--- File name for a song with this artist and title (the form the converter writes).
function I.name_for(artist, title)
    local function part(s) return I.safe_name((s or ""):gsub("_+", " ")) end
    artist, title = part(artist), part(title)
    if title == "" then return nil end
    -- A leading "__" marks "no artist" when the title itself looks like "Artist - Title".
    if artist == "" and title:find("%s%-%s") then return "__" .. title .. ".dfpwm" end
    return (artist ~= "" and (artist .. "__") or "") .. title .. ".dfpwm"
end

local function key_of(name)
    local title, artist = L.parse_filename(name)
    return L.song_key(artist, title), artist, title
end

local function label_of(name)
    local title, artist = L.parse_filename(name)
    return artist ~= "" and (artist .. " - " .. title) or title
end

local function list_staged()
    if not fs.isDir(I.DIR) then return {} end
    local out = {}
    for _, name in ipairs(fs.list(I.DIR)) do
        local path = fs.combine(I.DIR, name)
        if name:lower():match("%.dfpwm$") and not fs.isDir(path) then
            out[#out + 1] = { name = name, path = path, size = fs.getSize(path) }
        end
    end
    return out
end

local function count_staged()
    I.pending = #list_staged()
    return I.pending
end

local function names_list(list, max)
    local out = {}
    for i = 1, math.min(#list, max) do out[i] = list[i] end
    local s = table.concat(out, ", ")
    if #list > max then s = s .. (", and %d more"):format(#list - max) end
    return s
end

---------------------------------------------------------------------------
-- Receiving a drop (never waits, so a second drop is never missed)
---------------------------------------------------------------------------
function I.handle(transfer)
    U.changed("ingest")
    local ok, err = pcall(function()
        local files = transfer.getFiles()
        local audio, records, self_update = {}, {}, nil

        for _, h in ipairs(files) do
            local name = h.getName():match("[^/\\]+$") or h.getName()
            local lname = name:lower()
            if lname:match("%.dfpwm$") then
                audio[#audio + 1] = { name = name, h = h, size = size_of(h) }
            elseif lname:match("%.json$") then
                -- Manifest from an older converter: only used for titles and artists.
                local okj, recs = pcall(textutils.unserializeJSON, read_all(h))
                if okj and type(recs) == "table" then
                    for _, r in ipairs(recs.songs or recs) do
                        if type(r) == "table" and type(r.file) == "string" then records[r.file] = r end
                    end
                end
            elseif lname == "jukebox.lua" or lname == "startup.lua" then
                self_update = read_all(h)
            else
                U.log("Ignoring %s (not a .dfpwm file)", name)
            end
        end

        if self_update then
            local fn, e = load(self_update, "=jukebox", "t", {})
            if not fn then
                U.log("New jukebox.lua does not compile: %s", tostring(e))
            else
                U.write_file("/startup.lua", self_update)
                U.log("Master updated; rebooting in 2 seconds")
                I.last = "Master updated, rebooting"
                U.changed("ingest")
                sleep(2)
                os.reboot()
            end
        end
        if #audio == 0 then return end

        if not fs.isDir(I.DIR) then fs.makeDir(I.DIR) end
        local have = L.key_set()
        for _, f in ipairs(list_staged()) do have[(key_of(f.name))] = true end

        local free = fs.getFreeSpace(I.DIR) - MASTER_RESERVE
        local staged, dups, full = 0, {}, {}
        for _, a in ipairs(audio) do
            local name = a.name
            local r = records[name]
            if r and type(r.title) == "string" and r.title ~= "" then
                name = I.name_for(type(r.artist) == "string" and r.artist or "", r.title) or name
            end
            name = I.safe_name(name)
            if not name:lower():match("%.dfpwm$") or #name <= 6 then name = "Untitled " .. U.epoch() .. ".dfpwm" end
            local key = key_of(name)
            if have[key] then
                dups[#dups + 1] = label_of(name)
            elseif a.size + PER_FILE > free then
                full[#full + 1] = label_of(name)
            else
                local okc, e = copy_handle(a.h, fs.combine(I.DIR, name))
                if okc then
                    staged = staged + 1
                    have[key] = true
                    free = free - a.size - PER_FILE
                else
                    U.log("Could not store %s: %s", name, tostring(e))
                    full[#full + 1] = label_of(name)
                end
            end
        end

        local msg = ("Received %d song%s"):format(staged, staged == 1 and "" or "s")
        if #dups > 0 then msg = msg .. (", skipped %d already in the library"):format(#dups) end
        if #full > 0 then msg = msg .. (", %d didn't fit on the master (drop them again later)"):format(#full) end
        I.last = msg
        U.log(msg)
        if #dups > 0 then U.log("Already have: %s", names_list(dups, 8)) end
        if #full > 0 then U.log("Not stored: %s", names_list(full, 8)) end
        count_staged()
        os.queueEvent("jb_upload")
    end)
    if transfer and transfer.getFiles then
        local okf, files = pcall(transfer.getFiles)
        for _, h in ipairs(okf and files or {}) do pcall(h.close) end
    end
    if not ok then
        I.last = "Upload failed: " .. tostring(err)
        U.log(I.last)
    end
    U.changed("ingest")
end

---------------------------------------------------------------------------
-- Filing staged songs onto floppies
---------------------------------------------------------------------------

-- Fullest known floppy that is in a chest or drive and has room for `bytes`, skipping `tried`.
local function fullest_with_room(bytes, tried)
    local best
    for label, info in pairs(L.disks) do
        if not tried[label] and info.free and info.free - RESERVE >= bytes + PER_FILE and Ch.where(label) then
            if not best or info.free < L.disks[best].free then best = label end
        end
    end
    return best
end

--- Move everything in /upload onto floppies. Returns the number of songs filed.
function I.file_pending()
    local staged = list_staged()
    I.pending = #staged
    if #staged == 0 then I.problem = nil; return 0 end
    -- Wait until every floppy has been read once, so duplicates and free space are known.
    if not Ch.scanned then I.problem = "waiting for the floppy scan"; return 0 end
    I.busy = true
    U.changed("ingest")

    -- Songs put in /upload by hand haven't been checked against the library yet.
    local have = L.key_set()
    local todo, dups = {}, {}
    for _, f in ipairs(staged) do
        local key = key_of(f.name)
        if have[key] then
            dups[#dups + 1] = label_of(f.name)
            fs.delete(f.path)
        else
            have[key] = true
            todo[#todo + 1] = f
        end
    end
    table.sort(todo, function(a, b) return a.size > b.size end)

    local filed, labels, problem = 0, {}, nil
    local tried = {}
    for _ = 1, 64 do
        if #todo == 0 then break end
        local smallest = todo[#todo].size
        local label = fullest_with_room(smallest, tried)
        local d, e, fresh
        if label then
            I.last = ("Filing %d song%s onto %s..."):format(#todo, #todo == 1 and "" or "s", label)
            U.changed("ingest")
            d, e = Ch.ensure(label, { lock = true })
        else
            label = Ch.next_free_label()
            I.last = ("Filing %d song%s onto a new floppy..."):format(#todo, #todo == 1 and "" or "s")
            U.changed("ingest")
            d, e = Ch.new_disk(label)
            fresh = true
            if d then U.log("Started new floppy %s in %s", label, d.name) end
        end
        if not d then
            if fresh then problem = tostring(e); break end
            U.log("Could not load %s: %s", label, tostring(e))
            tried[label] = true
        else
            local written, rest = {}, {}
            local okw, ew = pcall(function()
                for _, f in ipairs(todo) do
                    local dst = fs.combine(d.mount, f.name)
                    if fs.getFreeSpace(d.mount) - RESERVE < f.size + PER_FILE then
                        rest[#rest + 1] = f
                    elseif fs.exists(dst) and fs.getSize(dst) == f.size then
                        written[#written + 1] = f   -- already there (an earlier run stopped part way)
                    else
                        local okc, ec = copy_file(f.path, dst)
                        if okc then
                            written[#written + 1] = f
                        else
                            U.log("Could not write %s to %s: %s", f.name, label, tostring(ec))
                            rest[#rest + 1] = f
                        end
                    end
                end
            end)
            if not okw then U.log("Writing to %s failed: %s", label, tostring(ew)) end
            pcall(Ch.reindex, d)
            Ch.unlock(d)
            -- Only now that the floppy is indexed, so the songs are never in neither place.
            local done = {}
            for _, f in ipairs(written) do
                done[f] = true
                pcall(fs.delete, f.path)
            end
            local left = {}
            for _, f in ipairs(todo) do if not done[f] then left[#left + 1] = f end end
            todo = left
            filed = filed + #written
            if #written > 0 then labels[#labels + 1] = label end
            if #written == 0 then
                tried[label] = true
                if fresh then problem = "a new floppy had no room for these songs"; break end
            end
        end
    end
    if #todo > 0 and not problem then problem = "no floppy has room" end

    local msg
    if filed > 0 then
        msg = ("Added %d song%s to %s"):format(filed, filed == 1 and "" or "s", table.concat(labels, ", "))
    else
        msg = "Added no songs"
    end
    if #dups > 0 then msg = msg .. (", skipped %d already in the library"):format(#dups) end
    if #todo > 0 then msg = msg .. ("; %d waiting in /upload: %s"):format(#todo, problem) end
    if filed > 0 or #dups > 0 or problem ~= I.problem then U.log(msg) end
    if #dups > 0 then U.log("Already have: %s", names_list(dups, 8)) end
    I.last = msg
    I.problem = #todo > 0 and problem or nil
    I.pending = #todo
    I.busy = false
    U.changed("ingest")
    return filed
end

--- Receives drops.
function I.task()
    while true do
        local _, transfer = os.pullEvent("file_transfer")
        I.handle(transfer)
    end
end

--- Files staged songs: on boot (after the first scan), after every drop and scan, and every
-- minute while songs are waiting.
function I.filer_task()
    while true do
        local ok, err = pcall(I.file_pending)
        if not ok then
            I.busy = false
            I.last = "Upload failed: " .. tostring(err)
            U.log(I.last)
            U.changed("ingest")
        end
        local t = I.pending > 0 and os.startTimer(RETRY_MS / 1000) or nil
        while true do
            local ev, id = os.pullEvent()
            if ev == "jb_upload" or ev == "jb_scanned" or (ev == "timer" and id == t) then break end
        end
    end
end

--- Ask the filer to look at /upload now.
function I.kick()
    os.queueEvent("jb_upload")
end

return I
