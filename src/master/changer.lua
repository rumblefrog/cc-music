-- Disk changer: moves song floppies between storage chests and disk drives on the wired network.
--
-- Uses only CC:Tweaked: any inventory on the wired modem network can push a floppy into a disk drive
-- on the same network (chest.pushItems(drive, slot)) and pull it back out (chest.pullItems(drive, 1)).
-- Floppies are identified by their label ("jb-NNN"), which is also the item's display name.
local U = require("master.util")
local L = require("master.library")

local Ch = {}
Ch.drives = {}      -- name -> { name, label, mount, locks, used, home }
Ch.drive_list = {}
Ch.invs = {}        -- inventory names
Ch.loc = {}         -- label -> { inv, slot }   (floppies sitting in chests)
Ch.unknown = {}     -- floppies in chests we haven't identified: { inv, slot, nbt }
Ch.blanks = {}      -- never-used / empty floppies in chests: { inv, slot }
Ch.status = "idle"
Ch.scanned = false   -- true once the first scan after boot has finished

local DISK_ITEM = "computercraft:disk"
local busy = false
local jobs = {}

local function call(name, method, ...)
    local ok, a, b = pcall(peripheral.call, name, method, ...)
    if not ok then return nil, a end
    return a, b
end

local function acquire()
    while busy do os.pullEvent("jb_changer_free") end
    busy = true
end

local function release()
    busy = false
    os.queueEvent("jb_changer_free")
end

local function set_status(s)
    Ch.status = s
    U.changed("changer")
end

local function contains(list, v)
    for _, x in ipairs(list) do if x == v then return true end end
    return false
end

function Ch.discover(cfg)
    Ch.drive_list, Ch.invs = {}, {}
    local old = Ch.drives
    Ch.drives = {}
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "drive") then
            if not cfg.drives or contains(cfg.drives, name) then
                local d = old[name] or { name = name, locks = 0, used = 0 }
                Ch.drives[name] = d
                Ch.drive_list[#Ch.drive_list + 1] = d
            end
        elseif peripheral.hasType(name, "inventory") then
            if not cfg.inventories or contains(cfg.inventories, name) then
                Ch.invs[#Ch.invs + 1] = name
            end
        end
    end
    table.sort(Ch.drive_list, function(a, b) return a.name < b.name end)
    table.sort(Ch.invs)
end

local function refresh_drive(d)
    if call(d.name, "isDiskPresent") and call(d.name, "hasData") then
        d.mount = call(d.name, "getMountPath")
        d.label = call(d.name, "getDiskLabel")
        d.present = true
    else
        d.mount, d.label = nil, nil
        d.present = call(d.name, "isDiskPresent") and true or false
    end
end

function Ch.refresh_drives()
    for _, d in ipairs(Ch.drive_list) do refresh_drive(d) end
end

--- Re-read the contents of every storage chest. One peripheral call per chest, plus one per
-- floppy we haven't seen before.
function Ch.refresh_invs()
    Ch.loc, Ch.unknown, Ch.blanks = {}, {}, {}
    for _, inv in ipairs(Ch.invs) do
        local items = call(inv, "list") or {}
        for slot, item in pairs(items) do
            if item.name == DISK_ITEM then
                local label
                if item.nbt == nil then
                    label = "blank"   -- a floppy that has never been used has no components at all
                else
                    label = L.nbt[item.nbt]
                    if not label then
                        local detail = call(inv, "getItemDetail", slot)
                        local dn = detail and detail.displayName
                        if dn and L.disk_number(dn) then
                            label = dn
                            L.nbt[item.nbt] = dn
                        end
                    end
                end
                if label == "blank" then
                    Ch.blanks[#Ch.blanks + 1] = { inv = inv, slot = slot }
                elseif label == "foreign" then
                    -- someone else's floppy (or the installer disk): leave it alone
                elseif label then
                    Ch.loc[label] = { inv = inv, slot = slot }
                else
                    Ch.unknown[#Ch.unknown + 1] = { inv = inv, slot = slot, nbt = item.nbt }
                end
            end
        end
    end
end

function Ch.refresh()
    Ch.refresh_drives()
    Ch.refresh_invs()
    U.changed("changer")
end

--- Where is a disk? Returns "drive", drive | "chest", loc | nil
function Ch.where(label)
    for _, d in ipairs(Ch.drive_list) do
        if d.label == label and d.mount then return "drive", d end
    end
    if Ch.loc[label] then return "chest", Ch.loc[label] end
    return nil
end

local function free_slot_in(inv)
    local size = call(inv, "size")
    local items = call(inv, "list")
    if not size or not items then return nil end
    for slot = 1, size do
        if not items[slot] then return slot end
    end
    return nil
end

-- Move whatever is in drive d back into a chest. Must hold the lock.
local function unload(d)
    if not call(d.name, "isDiskPresent") then d.label, d.mount = nil, nil; return true end
    local label = call(d.name, "getDiskLabel")
    local targets = {}
    if d.home then targets[1] = d.home end
    for _, inv in ipairs(Ch.invs) do targets[#targets + 1] = { inv = inv } end
    for _, t in ipairs(targets) do
        local slot = t.slot or free_slot_in(t.inv)
        if slot then
            local moved = call(t.inv, "pullItems", d.name, 1, 1, slot)
            if moved == 1 then
                if label and L.disk_number(label) then
                    Ch.loc[label] = { inv = t.inv, slot = slot }
                    local item = (call(t.inv, "getItemDetail", slot)) or {}
                    if item.nbt then L.nbt[item.nbt] = label end
                else
                    Ch.blanks[#Ch.blanks + 1] = { inv = t.inv, slot = slot }
                end
                d.label, d.mount, d.home = nil, nil, nil
                return true
            end
        end
    end
    U.log("No room to unload %s from %s", tostring(label), d.name)
    return false
end

local function pick_drive(avoid)
    local best
    for _, d in ipairs(Ch.drive_list) do
        if d.locks == 0 and d ~= avoid then
            if not d.present then return d end
            if not best or d.used < best.used then best = d end
        end
    end
    return best
end

local function wait_mount(d)
    for _ = 1, 40 do
        if call(d.name, "hasData") then
            d.mount = call(d.name, "getMountPath")
            d.label = call(d.name, "getDiskLabel")
            d.present = true
            if d.mount then return true end
        end
        sleep(0.05)
    end
    refresh_drive(d)
    return d.mount ~= nil
end

-- Load the floppy at loc into a free drive. Must hold the lock.
local function load_from(loc, avoid)
    local d = pick_drive(avoid)
    if not d then return nil, "all drives busy" end
    if d.present and not unload(d) then return nil, "could not empty " .. d.name end
    local moved, err = call(loc.inv, "pushItems", d.name, loc.slot, 1)
    if moved ~= 1 then
        return nil, ("could not move floppy from %s slot %d into %s (%s)"):format(loc.inv, loc.slot, d.name,
            tostring(err or "nothing moved; are the chest and drive on the same wired network?"))
    end
    d.home = { inv = loc.inv, slot = loc.slot }
    d.present = true
    if not wait_mount(d) then return nil, "floppy did not mount in " .. d.name end
    d.used = U.epoch()
    return d
end

--- Make sure the floppy `label` is in a drive. Returns the drive record (with .mount) or nil, err.
-- With opts.lock the drive is locked (never unloaded) until Ch.unlock(d).
function Ch.ensure(label, opts)
    opts = opts or {}
    acquire()
    local ok, d, err = pcall(function()
        local kind, x = Ch.where(label)
        if kind ~= "drive" then
            if kind == nil then Ch.refresh_invs(); kind, x = Ch.where(label) end
            if kind == "chest" then
                set_status("loading " .. label)
                local loc = x
                local d, e = load_from(loc, opts.avoid)
                if not d then return nil, e end
                Ch.loc[label] = nil
                if d.label ~= label then return nil, "expected " .. label .. " but drive has " .. tostring(d.label) end
                x = d
            elseif kind == nil then
                return nil, "floppy " .. label .. " not found in any chest or drive"
            end
        end
        x.used = U.epoch()
        if opts.lock then x.locks = x.locks + 1 end
        return x
    end)
    set_status("idle")
    release()
    if not ok then return nil, d end
    return d, err
end

function Ch.unlock(d)
    if d and d.locks > 0 then d.locks = d.locks - 1 end
end

--- Load a blank floppy, label it, and return its drive (locked).
function Ch.new_disk(label)
    acquire()
    local ok, d, err = pcall(function()
        if #Ch.blanks == 0 then Ch.refresh_invs() end
        while #Ch.blanks > 0 do
            local loc = table.remove(Ch.blanks, 1)
            local d, e = load_from(loc)
            if not d then return nil, e end
            local files = fs.list(d.mount)
            if #files == 0 then
                call(d.name, "setDiskLabel", label)
                d.label = label
                d.locks = d.locks + 1
                return d
            end
            -- Not actually blank; leave it for the scanner.
            unload(d)
        end
        -- Maybe an empty floppy is already sitting in a drive.
        for _, d in ipairs(Ch.drive_list) do
            if d.locks == 0 and d.mount and not L.disk_number(d.label) and #fs.list(d.mount) == 0 then
                call(d.name, "setDiskLabel", label)
                d.label = label
                d.locks = d.locks + 1
                return d
            end
        end
        return nil, "no blank floppies left: put empty floppy disks in a storage chest"
    end)
    release()
    if not ok then return nil, d end
    return d, err
end

--- First "jb-NNN" label not used by any indexed, stored or loaded floppy.
function Ch.next_free_label()
    local n = 1
    while L.disks[L.label_for(n)] or Ch.where(L.label_for(n)) do n = n + 1 end
    return L.label_for(n)
end

--- Index the floppy currently in drive d, labelling it if needed.
local function index_drive(d)
    local songs, disk_no, warnings = L.read_disk(d.mount)
    for _, w in ipairs(warnings) do U.log("%s: %s", d.mount, w) end
    local label = d.label
    if not L.disk_number(label) then
        if #songs == 0 then return nil end -- blank or foreign disk, leave it alone
        local want = disk_no and L.label_for(disk_no)
        if want and (L.disks[want] == nil) and Ch.where(want) == nil then label = want
        else label = Ch.next_free_label() end
        call(d.name, "setDiskLabel", label)
        d.label = label
        U.log("Labelled floppy in %s as %s", d.name, label)
    end
    L.set_disk(label, songs, fs.getFreeSpace(d.mount), fs.getCapacity and fs.getCapacity(d.mount) or nil)
    return label, #songs
end

--- Re-index the floppy in drive d (after writing new songs to it).
function Ch.reindex(d)
    return index_drive(d)
end

local function locked(fn, ...)
    acquire()
    local res = table.pack(pcall(fn, ...))
    set_status("idle")
    release()
    if not res[1] then U.log("Changer error: %s", tostring(res[2])); return nil, res[2] end
    return table.unpack(res, 2, res.n)
end

--- Identify every floppy we don't know yet (new floppies, floppies in drives not indexed).
-- With full = true, re-read every floppy. The changer lock is taken per floppy so playback can
-- still load its disks in between.
function Ch.scan_new(full)
    local todo = locked(function()
        Ch.refresh_drives()
        Ch.refresh_invs()
        for _, d in ipairs(Ch.drive_list) do
            if d.mount and (full or not L.disks[d.label or ""]) then
                set_status("scanning " .. d.name)
                local label, n = index_drive(d)
                if label then U.log("Indexed %s: %d songs", label, n) end
            end
        end
        -- Labelled floppies first, so new labels never collide with ones we haven't read yet.
        local todo = {}
        for label, loc in pairs(Ch.loc) do
            if full or not L.disks[label] then
                todo[#todo + 1] = { inv = loc.inv, slot = loc.slot, label = label }
            end
        end
        table.sort(todo, function(a, b) return a.label < b.label end)
        for _, u in ipairs(Ch.unknown) do todo[#todo + 1] = u end
        return todo
    end) or {}

    local seen = {}
    for _, d in ipairs(Ch.drive_list) do if d.label then seen[d.label] = true end end
    for i, loc in ipairs(todo) do
        locked(function()
            set_status(("scanning %d/%d"):format(i, #todo))
            if loc.label and Ch.loc[loc.label] == nil then return end -- moved meanwhile (playback took it)
            local d, e = load_from(loc)
            if not d then U.log("Scan: %s", e); return end
            if loc.label then Ch.loc[loc.label] = nil end
            local label, n = index_drive(d)
            if label then
                seen[label] = true
                U.log("Indexed %s: %d songs", label, n)
            elseif loc.nbt then
                -- Remember it so we don't load it again on every scan.
                local empty = #fs.list(d.mount) == 0
                L.nbt[loc.nbt] = empty and "blank" or "foreign"
                if empty then d.blank = true end
                U.log("Floppy in %s slot %d is %s", loc.inv, loc.slot, empty and "blank" or "not a song disk")
            end
        end)
    end

    if full then
        locked(function()
            Ch.refresh_invs()
            for label in pairs(L.disks) do
                if not seen[label] and Ch.where(label) == nil then
                    U.log("Floppy %s is missing; removing its songs", label)
                    L.forget_disk(label)
                end
            end
        end)
    end
    L.save()
    U.changed("library")
    Ch.scanned = true
    os.queueEvent("jb_scanned")
end

--- Ask the background worker to do something.
function Ch.request(job)
    jobs[#jobs + 1] = job
    os.queueEvent("jb_changer_job")
end

function Ch.prefetch(label)
    if not label then return end
    if Ch.where(label) == "drive" then return end
    Ch.request({ kind = "prefetch", label = label })
end

--- Background worker: prefetches and scans without blocking playback.
function Ch.task()
    while true do
        while #jobs > 0 do
            local job = table.remove(jobs, 1)
            if job.kind == "prefetch" then
                local d, err = Ch.ensure(job.label, { avoid = job.avoid })
                if not d then U.log("Prefetch %s: %s", job.label, tostring(err)) end
            elseif job.kind == "scan" then
                Ch.scan_new(job.full)
            end
        end
        local ev = os.pullEvent()
        if ev == "disk" or ev == "disk_eject" then
            if not busy then Ch.refresh_drives(); U.changed("changer") end
        elseif ev == "peripheral" or ev == "peripheral_detach" then
            -- handled by main (rediscover)
        end
    end
end

function Ch.locked_drive_count()
    local n = 0
    for _, d in ipairs(Ch.drive_list) do if d.locks > 0 then n = n + 1 end end
    return n
end

return Ch
