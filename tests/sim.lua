-- A small CC:Tweaked world simulator for testing the jukebox off-server (Lua 5.2+).
--
-- It models what matters for this project: per-computer event queues and coroutines, tick-based
-- timers, os.epoch, wireless modems (broadcast to every open channel), speakers (with the same
-- buffering rules as CC:Tweaked's DfpwmState), disk drives with floppies that mount as /disk, /disk2..,
-- chests with pushItems/pullItems, monitors with touch, and an in-memory filesystem.

local Sim = {}
Sim.__index = Sim

local TICK = 50

---------------------------------------------------------------------------
-- In-memory filesystem
---------------------------------------------------------------------------
local MemFS = {}
MemFS.__index = MemFS

function MemFS.new(capacity)
    return setmetatable({ files = {}, dirs = { [""] = true }, capacity = capacity or 1e9 }, MemFS)
end

local function norm(path)
    local parts = {}
    for p in tostring(path):gmatch("[^/\\]+") do
        if p == ".." then table.remove(parts)
        elseif p ~= "." then parts[#parts + 1] = p end
    end
    return table.concat(parts, "/")
end

function MemFS:used()
    local n = 0
    for _, v in pairs(self.files) do n = n + math.max(500, #v) end
    return n
end

local function parent(p) return p:match("^(.*)/[^/]*$") or "" end

function MemFS:mkdirs(p)
    if p == "" then return end
    self:mkdirs(parent(p))
    self.dirs[p] = true
end

---------------------------------------------------------------------------
-- Simple serialization helpers (textutils subset)
---------------------------------------------------------------------------
local function serialize(v, indent)
    local t = type(v)
    if t == "string" then return ("%q"):format(v):gsub("\\\n", "\\n") end
    if t == "number" then
        if v == math.floor(v) and math.abs(v) < 2^53 then return ("%d"):format(v) end
        return ("%.17g"):format(v)
    end
    if t == "boolean" or t == "nil" then return tostring(v) end
    if t == "table" then
        local out, n = {}, 0
        for i, x in ipairs(v) do n = i; out[#out + 1] = serialize(x) end
        for k, x in pairs(v) do
            if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then
                local key
                if type(k) == "string" and k:match("^[%a_][%w_]*$") then key = k
                else key = "[" .. serialize(k) .. "]" end
                out[#out + 1] = key .. "=" .. serialize(x)
            end
        end
        return "{" .. table.concat(out, ",") .. "}"
    end
    error("cannot serialize " .. t)
end

local json_null = setmetatable({}, { __tostring = function() return "null" end })

local function json_decode(s)
    local pos = 1
    local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
    local value
    local function str()
        pos = pos + 1
        local out = {}
        while true do
            local c = s:sub(pos, pos)
            if c == "" then error("unterminated string") end
            if c == '"' then pos = pos + 1; break end
            if c == "\\" then
                local e = s:sub(pos + 1, pos + 1)
                local map = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
                if e == "u" then
                    local code = tonumber(s:sub(pos + 2, pos + 5), 16)
                    out[#out + 1] = code < 256 and string.char(code) or "?"
                    pos = pos + 6
                else
                    out[#out + 1] = map[e] or e
                    pos = pos + 2
                end
            else
                out[#out + 1] = c
                pos = pos + 1
            end
        end
        return table.concat(out)
    end
    function value()
        ws()
        local c = s:sub(pos, pos)
        if c == "{" then
            pos = pos + 1
            local t = {}
            ws()
            if s:sub(pos, pos) == "}" then pos = pos + 1; return t end
            while true do
                ws()
                local k = str()
                ws(); assert(s:sub(pos, pos) == ":"); pos = pos + 1
                t[k] = value()
                ws()
                local d = s:sub(pos, pos); pos = pos + 1
                if d == "}" then return t end
                assert(d == ",", "bad object")
            end
        elseif c == "[" then
            pos = pos + 1
            local t = {}
            ws()
            if s:sub(pos, pos) == "]" then pos = pos + 1; return t end
            while true do
                t[#t + 1] = value()
                ws()
                local d = s:sub(pos, pos); pos = pos + 1
                if d == "]" then return t end
                assert(d == ",", "bad array")
            end
        elseif c == '"' then return str()
        elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return json_null
        else
            local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
            assert(num and #num > 0, "bad json at " .. pos)
            pos = pos + #num
            return tonumber(num)
        end
    end
    return value()
end

local function deepcopy(v)
    if type(v) ~= "table" then
        if type(v) == "function" then return nil end
        return v
    end
    local t = {}
    for k, x in pairs(v) do t[deepcopy(k)] = deepcopy(x) end
    return t
end

---------------------------------------------------------------------------
-- World
---------------------------------------------------------------------------
function Sim.new()
    local self = setmetatable({
        now = 0, base = 1764500000000, computers = {}, timers = {}, next_timer = 1,
        wired = {}, speakers = {}, drives = {}, next_disk_id = 1, log = {},
    }, Sim)
    return self
end

function Sim:epoch() return self.base + self.now end

function Sim:queue(c, ...)
    if not c.alive then return end
    c.queue[#c.queue + 1] = table.pack(...)
end

-- Make a floppy item.
function Sim:new_disk(label)
    return { kind = "disk", label = label, fs = MemFS.new(64 * 1024 * 1024) }
end

---------------------------------------------------------------------------
-- Peripherals
---------------------------------------------------------------------------
local function item_nbt(d)
    if d.id == nil and d.label == nil then return nil end
    return ("h%s:%s"):format(tostring(d.id), tostring(d.label))
end

function Sim:make_chest(name, size)
    local chest = { name = name, slots = {}, size = size or 27 }
    local sim = self
    chest.types = { "minecraft:chest", "inventory" }
    chest.inv = {
        get = function(slot) return chest.slots[slot] end,
        put = function(slot, item) chest.slots[slot] = item end,
        size = chest.size,
    }
    local function target_inv(nm)
        local p = sim.wired[nm]
        if not p or not p.inv then error("Target '" .. tostring(nm) .. "' is not an inventory", 0) end
        return p
    end
    local function move(src, sslot, dst, dslot)
        local item = src.inv.get(sslot)
        if not item then return 0 end
        if dslot then
            if dst.inv.get(dslot) then return 0 end
        else
            for s = 1, dst.inv.size do if not dst.inv.get(s) then dslot = s; break end end
            if not dslot then return 0 end
        end
        src.inv.put(sslot, nil)
        dst.inv.put(dslot, item)
        return 1
    end
    chest.methods = {
        size = function() return chest.size end,
        list = function()
            local t = {}
            for s = 1, chest.size do
                local it = chest.slots[s]
                if it then t[s] = { name = "computercraft:disk", count = 1, nbt = item_nbt(it) } end
            end
            return t
        end,
        getItemDetail = function(slot)
            local it = chest.slots[slot]
            if not it then return nil end
            return { name = "computercraft:disk", count = 1, nbt = item_nbt(it), displayName = it.label or "Floppy Disk" }
        end,
        pushItems = function(to, from, limit, toSlot) return move(chest, from, target_inv(to), toSlot) end,
        pullItems = function(fromName, fromSlot, limit, toSlot) return move(target_inv(fromName), fromSlot, chest, toSlot) end,
    }
    self.wired[name] = chest
    return chest
end

function Sim:make_drive(name)
    local sim = self
    local drive = { name = name, types = { "drive" }, item = nil, mount = nil, owner = nil }
    local function unmount()
        if drive.mount and drive.owner then
            drive.owner.mounts[drive.mount] = nil
            sim:queue(drive.owner, "disk_eject", name)
        end
        drive.mount = nil
    end
    drive.inv = {
        size = 1,
        get = function(slot) if slot == 1 then return drive.item end end,
        put = function(slot, item)
            if slot ~= 1 then return end
            if item == nil then unmount(); drive.item = nil
            else drive.item = item; drive.mount_at = sim.now + TICK end
        end,
    }
    drive.tick = function()
        if drive.item and not drive.mount and drive.mount_at and sim.now >= drive.mount_at and drive.owner then
            local d = drive.item
            if not d.id then d.id = sim.next_disk_id; sim.next_disk_id = sim.next_disk_id + 1 end
            local mname = "disk"
            local n = 2
            while drive.owner.mounts[mname] do mname = "disk" .. n; n = n + 1 end
            drive.mount = mname
            drive.owner.mounts[mname] = d.fs
            sim:queue(drive.owner, "disk", name)
        end
    end
    drive.methods = {
        isDiskPresent = function() return drive.item ~= nil end,
        hasData = function() return drive.mount ~= nil end,
        getMountPath = function() return drive.mount end,
        getDiskLabel = function() return drive.item and drive.item.label end,
        setDiskLabel = function(l) if drive.item then drive.item.label = l end end,
        getDiskID = function() return drive.item and drive.item.id end,
    }
    self.wired[name] = drive
    self.drives[#self.drives + 1] = drive
    return drive
end

function Sim:make_speaker(name)
    local sim = self
    local sp = { name = name, types = { "speaker" }, pending = nil, client_end = -1e18, unplayed = false,
        timeline = {}, owner = nil, active = false }
    local function playing() return sp.unplayed or sp.client_end >= sim.now end
    sp.methods = {
        playAudio = function(pcm, vol)
            assert(type(pcm) == "table", "bad argument #1 (table expected)")
            local n = #pcm
            if n <= 0 then error("Cannot play empty audio", 0) end
            if n > 128 * 1024 then error("Audio data is too large", 0) end
            for i = 1, n, 997 do
                local v = pcm[i]
                if type(v) ~= "number" or v < -128 or v > 127 then error("table item #" .. i .. " out of range", 0) end
            end
            if not sp.active or not playing() then
                sp.active, sp.client_end, sp.unplayed, sp.pending = true, sim.now, true, nil
            end
            if sp.pending then return false end
            local copy = {}
            for i = 1, n do copy[i] = pcm[i] end
            sp.pending = { pcm = copy, vol = vol or 1 }
            return true
        end,
        stop = function() sp.should_stop = true end,
        playNote = function() return true end,
        playSound = function() return true end,
    }
    sp.tick = function()
        if sp.should_stop then
            -- Like CC:Tweaked: the stop takes effect on the next server tick and also discards
            -- anything queued with playAudio since.
            sp.should_stop = false
            sp.pending = nil
            sp.active = false
            sp.timeline[#sp.timeline + 1] = { stop = sim.now }
            return
        end
        if sp.active and sp.pending and sim.now >= sp.client_end - 500 then
            local start = math.max(sim.now, sp.client_end)
            local p = sp.pending
            sp.pending = nil
            sp.unplayed = false
            sp.timeline[#sp.timeline + 1] = { start = start, sent = sim.now, pcm = p.pcm, vol = p.vol }
            sp.client_end = start + #p.pcm / 48
            if sp.owner then sim:queue(sp.owner, "speaker_audio_empty", name) end
        end
    end
    self.speakers[#self.speakers + 1] = sp
    return sp
end

function Sim:make_modem(name)
    local sim = self
    local m = { name = name, types = { "modem" }, open = {}, owner = nil }
    m.methods = {
        isWireless = function() return true end,
        open = function(ch) m.open[ch] = true end,
        close = function(ch) m.open[ch] = nil end,
        isOpen = function(ch) return m.open[ch] == true end,
        closeAll = function() m.open = {} end,
        transmit = function(ch, reply, payload)
            sim.transmissions = (sim.transmissions or 0) + 1
            if sim.on_transmit then sim.on_transmit(m.owner, ch, reply, payload) end
            for _, c in ipairs(sim.computers) do
                if c ~= m.owner and c.alive then
                    for pname, p in pairs(c.peripherals) do
                        if p.types[1] == "modem" and p.open and p.open[ch] then
                            local dist = 64
                            local a, b = m.owner and m.owner.pos, c.pos
                            if a and b then
                                dist = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
                            end
                            sim:queue(c, "modem_message", pname, ch, reply, deepcopy(payload), dist)
                        end
                    end
                end
            end
        end,
    }
    return m
end

--- A monitor of w x h characters. Or, with blocks = { bx, by }, a monitor bx x by blocks big whose
-- size in characters follows its text scale like CC:Tweaked's (w and h are then ignored).
function Sim:make_monitor(name, w, h, blocks)
    local sim = self
    local mon = { name = name, types = { "monitor" }, w = w or 82, h = h or 40, rows = {}, x = 1, y = 1,
        scale = 1, blocks = blocks }
    local function clear()
        mon.rows = {}
        for y = 1, mon.h do mon.rows[y] = (" "):rep(mon.w) end
    end
    local function size_for(scale)
        local bx, by = blocks[1], blocks[2]
        return math.max(1, math.floor((bx * 64 - 20) / (6 * scale) + 0.5)),
            math.max(1, math.floor((by * 64 - 20) / (9 * scale) + 0.5))
    end
    if blocks then mon.w, mon.h = size_for(1) end
    clear()
    mon.methods = {
        getSize = function() return mon.w, mon.h end,
        setTextScale = function(s)
            assert(s >= 0.5 and s <= 5 and s * 2 == math.floor(s * 2), "bad text scale " .. tostring(s))
            mon.scale = s
            if blocks then
                local w2, h2 = size_for(s)
                if w2 ~= mon.w or h2 ~= mon.h then
                    mon.w, mon.h = w2, h2
                    clear()
                    if mon.on_resize then mon.on_resize() end
                    -- Like CC:Tweaked, a size change (text scale included) tells the computer.
                    if sim.started and mon.owner then sim:queue(mon.owner, "monitor_resize", name) end
                end
            end
        end,
        getTextScale = function() return mon.scale end,
        isColour = function() return true end,
        isColor = function() return true end,
        setPaletteColour = function() end,
        setPaletteColor = function() end,
        setBackgroundColor = function() end,
        setBackgroundColour = function() end,
        setTextColor = function() end,
        setTextColour = function() end,
        clear = clear,
        setCursorPos = function(x, y) mon.x, mon.y = x, y end,
        blit = function(text, fg, bg)
            assert(#text == #fg and #fg == #bg, "blit arguments must be the same length")
            local row = mon.rows[mon.y]
            if row then
                mon.rows[mon.y] = (row:sub(1, mon.x - 1) .. text .. row:sub(mon.x + #text)):sub(1, mon.w)
            end
        end,
        write = function(s) mon.methods.blit(s, ("0"):rep(#s), ("f"):rep(#s)) end,
    }
    return mon
end

-- Find text on a monitor; returns x, y of the first match.
function Sim.find_text(mon, text)
    for y = 1, mon.h do
        local x = mon.rows[y]:find(text, 1, true)
        if x then return x, y end
    end
end

---------------------------------------------------------------------------
-- Computers
---------------------------------------------------------------------------
function Sim:add_computer(opts)
    local c = {
        id = opts.id, label = opts.label, root = opts.root or MemFS.new(64 * 1024 * 1024), mounts = {},
        peripherals = {}, queue = {}, alive = false, output = {}, settings = {},
        pos = opts.pos, gps_pos = opts.gps and opts.pos or nil,
    }
    c.wired_access = opts.wired or false
    self.computers[#self.computers + 1] = c
    return c
end

function Sim:attach(c, side, p)
    c.peripherals[side] = p
    p.owner = c
    if self.started then self:queue(c, "peripheral", side) end
end

function Sim:attach_wired(c)
    c.wired_access = true
    for name, p in pairs(self.wired) do
        if p.types[1] == "drive" then p.owner = c end
    end
end

function Sim:write_file(c, path, data)
    local p = norm(path)
    c.root:mkdirs(parent(p))
    c.root.files[p] = data
end

function Sim:read_file(c, path)
    return c.root.files[norm(path)]
end

local function build_env(sim, c)
    local env = {}
    local function resolve(path)
        local p = norm(path)
        local first, rest = p:match("^([^/]+)/?(.*)$")
        if first and c.mounts[first] then return c.mounts[first], rest, first end
        return c.root, p, nil
    end

    local fs = {}
    fs.combine = function(a, ...)
        local parts = { a, ... }
        return norm(table.concat(parts, "/"))
    end
    fs.getDir = function(p) return parent(norm(p)) end
    fs.getName = function(p) p = norm(p); return p:match("[^/]+$") or "root" end
    fs.exists = function(path)
        local f, p, mount = resolve(path)
        if mount and p == "" then return true end
        return f.files[p] ~= nil or f.dirs[p] == true
    end
    fs.isDir = function(path)
        local f, p, mount = resolve(path)
        if mount and p == "" then return true end
        return f.dirs[p] == true
    end
    fs.isReadOnly = function(path) return norm(path):match("^rom") ~= nil end
    fs.list = function(path)
        local f, p, mount = resolve(path)
        if not (f.dirs[p] or (mount and p == "")) then error("/" .. norm(path) .. ": Not a directory", 2) end
        local seen, out = {}, {}
        local prefix = p == "" and "" or p .. "/"
        local function add(k)
            if k:sub(1, #prefix) == prefix then
                local rest = k:sub(#prefix + 1)
                local name = rest:match("^[^/]+")
                if name and not seen[name] then seen[name] = true; out[#out + 1] = name end
            end
        end
        for k in pairs(f.files) do add(k) end
        for k in pairs(f.dirs) do if k ~= "" then add(k) end end
        if f == c.root and p == "" then
            for m in pairs(c.mounts) do if not seen[m] then out[#out + 1] = m end end
        end
        table.sort(out)
        return out
    end
    fs.makeDir = function(path) local f, p = resolve(path); f:mkdirs(p) end
    fs.delete = function(path)
        local f, p = resolve(path)
        f.files[p] = nil
        f.dirs[p] = nil
        for k in pairs(f.files) do if k:sub(1, #p + 1) == p .. "/" then f.files[k] = nil end end
    end
    fs.getSize = function(path)
        local f, p = resolve(path)
        if not f.files[p] then error("/" .. norm(path) .. ": No such file", 2) end
        return #f.files[p]
    end
    fs.getFreeSpace = function(path) local f = resolve(path); return f.capacity - f:used() end
    fs.getCapacity = function(path) local f = resolve(path); return f.capacity end
    fs.move = function(a, b)
        local fa, pa = resolve(a)
        local fb, pb = resolve(b)
        assert(fa.files[pa], "move: no such file " .. a)
        if fb.files[pb] then error("File exists", 2) end
        fb:mkdirs(parent(pb))
        fb.files[pb] = fa.files[pa]
        fa.files[pa] = nil
    end
    fs.copy = function(a, b)
        local fa, pa = resolve(a)
        local fb, pb = resolve(b)
        fb:mkdirs(parent(pb))
        fb.files[pb] = fa.files[pa]
    end
    fs.open = function(path, mode)
        local f, p = resolve(path)
        if mode == "r" or mode == "rb" then
            local data = f.files[p]
            if not data then return nil, "/" .. norm(path) .. ": No such file" end
            local pos = 1
            local h = {}
            h.readAll = function() local s = data:sub(pos); pos = #data + 1; return s end
            h.read = function(n)
                if pos > #data then return nil end
                if n == nil then
                    local b = data:byte(pos); pos = pos + 1
                    if mode == "rb" then return b end
                    return string.char(b)
                end
                local s = data:sub(pos, pos + n - 1); pos = pos + #s; return s
            end
            h.readLine = function()
                if pos > #data then return nil end
                local e = data:find("\n", pos, true)
                local s = data:sub(pos, (e or #data + 1) - 1)
                pos = (e or #data) + 1
                return s
            end
            h.seek = function(whence, off)
                whence = whence or "cur"; off = off or 0
                if whence == "set" then pos = off + 1 elseif whence == "cur" then pos = pos + off
                else pos = #data + off + 1 end
                return pos - 1
            end
            h.close = function() end
            return h
        elseif mode == "w" or mode == "wb" or mode == "a" or mode == "ab" then
            local buf = {}
            if (mode == "a" or mode == "ab") and f.files[p] then buf[1] = f.files[p] end
            f:mkdirs(parent(p))
            f.files[p] = table.concat(buf)
            local h = {}
            h.write = function(s)
                if type(s) == "number" and mode == "wb" then s = string.char(s) end
                buf[#buf + 1] = tostring(s)
                f.files[p] = table.concat(buf)
            end
            h.writeLine = function(s) h.write(tostring(s) .. "\n") end
            h.flush = function() end
            h.close = function() f.files[p] = table.concat(buf) end
            return h
        end
        error("bad mode " .. tostring(mode))
    end

    local function all_peripherals()
        local t = {}
        for side, p in pairs(c.peripherals) do t[side] = p end
        if c.wired_access then for name, p in pairs(sim.wired) do t[name] = p end end
        return t
    end
    local peripheral = {}
    peripheral.getNames = function()
        local out = {}
        for n in pairs(all_peripherals()) do out[#out + 1] = n end
        table.sort(out)
        return out
    end
    peripheral.isPresent = function(n) return all_peripherals()[n] ~= nil end
    peripheral.getType = function(n) local p = all_peripherals()[n]; return p and table.unpack(p.types) end
    peripheral.hasType = function(n, t)
        local p = all_peripherals()[n]
        if not p then return nil end
        for _, x in ipairs(p.types) do if x == t then return true end end
        return false
    end
    peripheral.call = function(n, m, ...)
        local p = all_peripherals()[n]
        if not p then error("No peripheral attached", 2) end
        local fn = p.methods[m]
        if not fn then error("No such method " .. m, 2) end
        return fn(...)
    end
    peripheral.wrap = function(n)
        local p = all_peripherals()[n]
        if not p then return nil end
        local w = {}
        for k, fn in pairs(p.methods) do w[k] = fn end
        return w
    end
    peripheral.find = function(t, filter)
        local out = {}
        for _, n in ipairs(peripheral.getNames()) do
            if peripheral.hasType(n, t) then
                local w = peripheral.wrap(n)
                if not filter or filter(n, w) then out[#out + 1] = w end
            end
        end
        return table.unpack(out)
    end

    local os_ = {}
    os_.epoch = function() return sim:epoch() end
    os_.clock = function() return sim.now / 1000 end
    os_.time = function() return (sim.now / 1000 / 50) % 24 end
    os_.date = os.date
    os_.getComputerID = function() return c.id end
    os_.computerID = os_.getComputerID
    os_.getComputerLabel = function() return c.label end
    os_.setComputerLabel = function(l) c.label = l end
    os_.queueEvent = function(...) sim:queue(c, ...) end
    os_.startTimer = function(t)
        local id = sim.next_timer
        sim.next_timer = id + 1
        local ticks = math.max(1, math.ceil((t * 1000 - 1e-6) / TICK))
        sim.timers[id] = { at = sim.now + ticks * TICK, c = c }
        return id
    end
    os_.cancelTimer = function(id) sim.timers[id] = nil end
    os_.pullEventRaw = function(filter) return coroutine.yield(filter) end
    os_.pullEvent = function(filter)
        local ev = table.pack(coroutine.yield(filter))
        if ev[1] == "terminate" then error("Terminated", 0) end
        return table.unpack(ev, 1, ev.n)
    end
    os_.reboot = function()
        c.reboot_pending = true
        while true do coroutine.yield("__never__") end
    end
    os_.shutdown = function()
        c.shutdown_pending = true
        while true do coroutine.yield("__never__") end
    end

    local function sleep(t)
        local id = os_.startTimer(t or 0)
        repeat local _, p = os_.pullEvent("timer") until p == id
    end

    local term = {}
    for _, k in ipairs({ "clear", "clearLine", "setCursorPos", "setTextColor", "setTextColour", "setBackgroundColor",
        "setBackgroundColour", "setCursorBlink", "scroll", "setPaletteColour", "setPaletteColor" }) do
        term[k] = function() end
    end
    term.getSize = function() return 51, 19 end
    term.getCursorPos = function() return 1, 1 end
    term.isColour = function() return true end
    term.isColor = term.isColour
    term.write = function(s) c.output[#c.output + 1] = tostring(s) end
    term.blit = function(s) c.output[#c.output + 1] = tostring(s) end

    local colors = {}
    local names = { "white", "orange", "magenta", "lightBlue", "yellow", "lime", "pink", "gray", "lightGray",
        "cyan", "purple", "blue", "brown", "green", "red", "black" }
    for i, n in ipairs(names) do colors[n] = 2 ^ (i - 1) end
    colors.grey, colors.lightGrey = colors.gray, colors.lightGray

    local parallel = {}
    local function run_until_limit(fns, limit)
        local routines, filters = {}, {}
        for i, f in ipairs(fns) do routines[i] = coroutine.create(f) end
        local count, living = #routines, #routines
        local ev = { n = 0 }
        while true do
            for n = 1, count do
                local r = routines[n]
                if r then
                    if filters[r] == nil or filters[r] == ev[1] or ev[1] == "terminate" then
                        local ok, param = coroutine.resume(r, table.unpack(ev, 1, ev.n))
                        if not ok then error(param, 0) end
                        filters[r] = param
                        if coroutine.status(r) == "dead" then
                            routines[n] = nil
                            living = living - 1
                            if living <= limit then return n end
                        end
                    end
                end
            end
            ev = table.pack(coroutine.yield())
        end
    end
    parallel.waitForAny = function(...) return run_until_limit({ ... }, #{ ... } - 1) end
    parallel.waitForAll = function(...) return run_until_limit({ ... }, 0) end

    local textutils = {
        serialize = function(t) return serialize(t) end,
        unserialize = function(s)
            local fn = load("return " .. s, "unserialize", "t", {})
            if not fn then return nil end
            local ok, v = pcall(fn)
            if ok then return v end
        end,
        unserializeJSON = function(s) return json_decode(s) end,
        json_null = json_null,
    }
    textutils.serialise = textutils.serialize

    local settings = {
        get = function(k) if c.settings[k] == nil and k == "shell.allow_disk_startup" then return true end return c.settings[k] end,
        set = function(k, v) c.settings[k] = v end,
        save = function() end,
    }

    env.fs, env.peripheral, env.os, env.term, env.colors, env.colours = fs, peripheral, os_, term, colors, colors
    env.parallel, env.textutils, env.settings, env.sleep = parallel, textutils, settings, sleep
    env.keys = { enter = 257, numPadEnter = 335, backspace = 259, delete = 261, left = 263, right = 262,
        up = 265, down = 264, home = 268, ["end"] = 269, tab = 258, pageUp = 266, pageDown = 267 }
    -- GPS: a computer with opts.pos set has a fix (as if GPS hosts were in range); others get nil.
    env.gps = { locate = function()
        if c.gps_pos then return c.gps_pos[1], c.gps_pos[2], c.gps_pos[3] end
    end }
    env.shell = { getRunningProgram = function() return "startup.lua" end, run = function() end }
    env.print = function(...)
        local t = {}
        for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end
        c.output[#c.output + 1] = table.concat(t, " ")
    end
    env.write = function(s) c.output[#c.output + 1] = tostring(s) end
    env.printError = env.print
    env.read = function()
        -- c.input: one line, or a list of lines typed one per read() (blocks once they run out).
        if type(c.input) ~= "table" then return c.input or "" end
        if #c.input > 0 then return table.remove(c.input, 1) end
        while true do coroutine.yield("__never__") end
    end
    env.require = function(n) error("module '" .. n .. "' not found", 2) end
    env.bit32 = bit32
    env._HOST = "sim"
    setmetatable(env, { __index = _G })
    env._G = env
    return env
end

function Sim:boot(c)
    c.alive = true
    c.queue = {}
    c.mounts = c.mounts or {}
    c.reboot_pending = false
    c.boots = (c.boots or 0) + 1
    -- Re-mount any floppies in drives this computer owns.
    local env = build_env(self, c)
    c.env = env
    local src = c.program or self:read_file(c, "/startup.lua")
    assert(src, "computer " .. c.id .. " has no startup.lua")
    local fn = type(src) == "function" and src or assert(load(src, "=startup", "t", env))
    c.co = coroutine.create(function() return fn(env) end)
    c.filter = nil
    self:resume(c, {})
end

function Sim:resume(c, ev)
    if not c.alive then return end
    local t0 = os.clock()
    local ok, res = coroutine.resume(c.co, table.unpack(ev, 1, ev.n))
    c.cpu = (c.cpu or 0) + (os.clock() - t0)
    if not ok then
        c.crash = tostring(res)
        c.alive = false
        self.log[#self.log + 1] = ("computer %d crashed: %s"):format(c.id, tostring(res))
        if self.strict then error(("computer %d crashed: %s"):format(c.id, tostring(res)), 0) end
        return
    end
    if coroutine.status(c.co) == "dead" then c.alive = false; return end
    c.filter = res
    if c.reboot_pending then
        c.alive = false
        self:boot(c)
    elseif c.shutdown_pending then
        c.alive = false
    end
end

function Sim:run_computers()
    local guard = 0
    repeat
        local progress = false
        for _, c in ipairs(self.computers) do
            -- c.busy_until: the computer is stuck behind other work (a busy server) and handles its
            -- queued events late.
            while c.alive and #c.queue > 0 and not (c.busy_until and self.now < c.busy_until) do
                local ev = table.remove(c.queue, 1)
                if c.filter == nil or c.filter == ev[1] or ev[1] == "terminate" then
                    self:resume(c, ev)
                end
                progress = true
                guard = guard + 1
                if guard > 200000 then error("event storm") end
            end
        end
    until not progress
end

function Sim:start()
    self.started = true
    for _, c in ipairs(self.computers) do
        if c.autostart ~= false then self:boot(c) end
    end
    self:run_computers()
end

function Sim:step()
    self.now = self.now + TICK
    local due = {}
    for id, t in pairs(self.timers) do
        if t.at <= self.now then due[#due + 1] = id end
    end
    table.sort(due)
    for _, id in ipairs(due) do
        local t = self.timers[id]
        self.timers[id] = nil
        self:queue(t.c, "timer", id)
    end
    -- A speaker with `early` set ticks before computers react to this tick's events, so audio queued
    -- from a timer goes out a tick later. On a real server, computers run on their own threads and
    -- race the server thread's block entity ticks; either order happens.
    for _, sp in ipairs(self.speakers) do if sp.early then sp.tick() end end
    self:run_computers()
    for _, d in ipairs(self.drives) do d.tick() end
    for _, sp in ipairs(self.speakers) do if not sp.early then sp.tick() end end
    self:run_computers()
    if self.on_tick then self.on_tick(self) end
end

--- The server thread stalls for `ms` (a lag spike): nothing ticks, so no timers fire and speakers
-- send no audio, while the wall clock (os.epoch) moves on. Timers count ticks, so they come due later.
function Sim:freeze(ms)
    self.now = self.now + ms
    for _, t in pairs(self.timers) do t.at = t.at + ms end
end

function Sim:run_for(ms)
    local stop = self.now + ms
    while self.now < stop do self:step() end
end

function Sim:run_until(fn, max_ms)
    local stop = self.now + (max_ms or 60000)
    while self.now < stop do
        if fn() then return true end
        self:step()
    end
    return fn()
end

---------------------------------------------------------------------------
-- What a player hears from one speaker, following CC:Tweaked's client (SpeakerInstance, DfpwmStream)
-- and Minecraft's sound engine:
--   * Audio reaches the player `latency` ms after the server sends it. A stop does too, and cuts the
--     sound and throws away anything buffered.
--   * With no sound playing, a new one starts as the audio arrives (plus `start_delay(t)` ms, e.g. a
--     client busy loading chunks) and plays it and anything already buffered.
--   * While the sound plays, new audio is queued right after what it has.
--   * Once the sound runs out it stops, but Minecraft only notices on its next client tick. Audio that
--     arrives in between is buffered without being played, and only plays when the next audio arrives
--     after that tick and starts a new sound.
-- Returns the segments the player hears: { at = ms, pcm = samples, cut = ms or nil }.
---------------------------------------------------------------------------
function Sim.client_playback(sp, opts)
    opts = opts or {}
    local latency, phase = opts.latency or 50, opts.tick_phase or 20
    local start_delay = opts.start_delay or function() return 0 end
    local segs, sound, parked = {}, nil, {}
    local function removal(play_end)
        return math.floor((play_end - phase) / TICK + 1) * TICK + phase
    end
    for _, e in ipairs(sp.timeline) do
        local r = (e.sent or e.stop) + latency
        if sound and r >= removal(sound.play_end) then sound = nil end
        if e.stop then
            for i = #segs, 1, -1 do
                local g = segs[i]
                if g.at + #g.pcm / 48 <= r then break end
                g.cut = math.max(g.at, math.min(g.cut or math.huge, r))
            end
            sound, parked = nil, {}
        elseif not sound then
            local at = r + start_delay(r)
            parked[#parked + 1] = e.pcm
            for _, pcm in ipairs(parked) do
                segs[#segs + 1] = { at = at, pcm = pcm }
                at = at + #pcm / 48
            end
            sound, parked = { play_end = at }, {}
        elseif r < sound.play_end then
            segs[#segs + 1] = { at = sound.play_end, pcm = e.pcm }
            sound.play_end = sound.play_end + #e.pcm / 48
        else
            parked[#parked + 1] = e.pcm
        end
    end
    return segs
end

Sim.MemFS = MemFS
Sim.serialize = serialize
Sim.json_decode = json_decode
Sim.norm = norm
return Sim
