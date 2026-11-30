-- Drag-and-drop ingest: drop .dfpwm files (and their manifest-NN.json) onto the master computer's
-- screen and they are written to the right floppy (loading a blank one if needed) and indexed.
-- Dropping a new jukebox.lua updates the master itself.
local U = require("master.util")
local L = require("master.library")
local Ch = require("master.changer")

local I = {}
I.busy = false
I.last = nil   -- summary of the last import, shown in the UI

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

local function copy_to(h, path)
    pcall(h.seek, "set", 0)
    local out = fs.open(path, "wb")
    if not out then return false end
    while true do
        local chunk = h.read(65536)
        if not chunk or #chunk == 0 then break end
        out.write(chunk)
    end
    out.close()
    return true
end

-- Pick a disk for files that don't say which disk they belong to.
local function auto_label(bytes)
    local best
    for label, info in pairs(L.disks) do
        if info.free and info.free > bytes + 300000 and Ch.where(label) then
            if not best or info.free < L.disks[best].free then best = label end
        end
    end
    return best or Ch.next_free_label()
end

function I.handle(transfer)
    if I.busy then
        U.log("Still importing the previous drop; drop again when it finishes")
        return
    end
    I.busy = true
    U.changed("ingest")
    local ok, err = pcall(function()
        local files = transfer.getFiles()
        local audio, manifests, records, self_update = {}, {}, {}, nil

        for _, h in ipairs(files) do
            local name = h.getName():match("[^/\\]+$") or h.getName()
            local lname = name:lower()
            if lname:match("%.dfpwm$") then
                audio[#audio + 1] = { name = name, h = h, size = size_of(h) }
            elseif lname:match("%.json$") then
                local data = read_all(h)
                manifests[#manifests + 1] = { name = name, data = data }
                local okj, recs = pcall(textutils.unserializeJSON, data)
                if okj and type(recs) == "table" then
                    for _, r in ipairs(recs.songs or recs) do
                        if type(r) == "table" and r.file then records[r.file] = r end
                    end
                else
                    U.log("Ignoring unreadable manifest %s", name)
                end
            elseif lname == "jukebox.lua" or lname == "startup.lua" then
                self_update = read_all(h)
            else
                U.log("Ignoring %s (not .dfpwm/.json)", name)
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

        if #audio == 0 then
            if #manifests > 0 then U.log("Dropped manifests but no .dfpwm files") end
            return
        end

        -- Group audio by target floppy.
        local groups, order = {}, {}
        local unassigned, unassigned_bytes = {}, 0
        for _, a in ipairs(audio) do
            local r = records[a.name]
            local disk = r and tonumber(r.disk)
            if disk then
                local label = L.label_for(disk)
                if not groups[label] then groups[label] = { files = {}, bytes = 0 }; order[#order + 1] = label end
                table.insert(groups[label].files, a)
                groups[label].bytes = groups[label].bytes + a.size
            else
                unassigned[#unassigned + 1] = a
                unassigned_bytes = unassigned_bytes + a.size
            end
        end
        if #unassigned > 0 then
            local label = auto_label(unassigned_bytes)
            if not groups[label] then groups[label] = { files = {}, bytes = 0 }; order[#order + 1] = label end
            for _, a in ipairs(unassigned) do table.insert(groups[label].files, a) end
            groups[label].bytes = groups[label].bytes + unassigned_bytes
        end

        local added, failed = 0, 0
        for _, label in ipairs(order) do
            local g = groups[label]
            I.last = ("Importing %d songs to %s..."):format(#g.files, label)
            U.changed("ingest")
            local d, e
            if L.disks[label] or Ch.where(label) then
                d, e = Ch.ensure(label, { lock = true })
            else
                d, e = Ch.new_disk(label)
                if d then U.log("Started new floppy %s in %s", label, d.name) end
            end
            if not d then
                U.log("Import to %s failed: %s", label, tostring(e))
                failed = failed + #g.files
            else
                local ok2, e2 = pcall(function()
                    local free = fs.getFreeSpace(d.mount)
                    if free < g.bytes + 4096 then
                        error(("%s has %d KB free but these files need %d KB"):format(label,
                            math.floor(free / 1024), math.floor(g.bytes / 1024)))
                    end
                    for _, a in ipairs(g.files) do
                        if copy_to(a.h, fs.combine(d.mount, a.name)) then added = added + 1
                        else failed = failed + 1; U.log("Could not write %s", a.name) end
                    end
                    for _, m in ipairs(manifests) do
                        local mp = fs.combine(d.mount, m.name)
                        if m.name:lower() == "songs.json" and fs.exists(mp) then
                            -- Don't clobber a cumulative manifest; keep this batch beside it.
                            mp = fs.combine(d.mount, ("manifest-%d.json"):format(U.epoch() % 1000000))
                        end
                        U.write_file(mp, m.data)
                    end
                    Ch.reindex(d)
                end)
                Ch.unlock(d)
                if not ok2 then
                    U.log("Import to %s failed: %s", label, tostring(e2))
                    failed = failed + #g.files
                end
            end
        end
        I.last = ("Imported %d songs%s"):format(added, failed > 0 and (", " .. failed .. " failed (see log)") or "")
        U.log(I.last)
    end)
    for _, h in ipairs((pcall(transfer.getFiles) and transfer.getFiles()) or {}) do pcall(h.close) end
    I.busy = false
    if not ok then
        I.last = "Import failed: " .. tostring(err)
        U.log(I.last)
    end
    U.changed("ingest")
end

function I.task()
    while true do
        local _, transfer = os.pullEvent("file_transfer")
        I.handle(transfer)
    end
end

return I
