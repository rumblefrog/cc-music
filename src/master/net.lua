-- Master networking: signed broadcasts to the speakers, speaker discovery and over-the-air updates.
local U = require("master.util")
local proto = require("shared.proto")

local N = {}
N.speakers = {}   -- computer id -> { id, label, build, state, nspk, nmon, seen, pos, manual_pos, dist }
-- nmon = monitors the computer shows the now-playing display on; a computer with nmon > 0 and no
-- speakers (nspk == 0) is a display.
-- pos / manual_pos = { x, y, z }: pos comes from the speaker's GPS fix, manual_pos is typed in on the monitor.
N.gains = {}      -- computer id -> gain multiplier (persisted)
N.modem_name = nil

local DB = U.DIR .. "/speakers.db"
local ONLINE_MS = 16000

local ctx, modem, cfg
local sess = proto.random_id(12)
local seq = 0
local guards = {}
local last_update = {}
local speaker_source, speaker_build
N.get_info = function() return {} end

function N.init(config, secret, src, build)
    cfg = config
    ctx = proto.derive(secret)
    speaker_source, speaker_build = src, build
    N.speaker_build = build
    N.channel = ctx.channel
    local saved = U.load_table(DB)
    if saved then N.gains = saved.gains or {}; N.speakers = saved.speakers or {} end
    for _, s in pairs(N.speakers) do s.seen = 0 end
    N.find_modem()
end

function N.find_modem()
    modem, N.modem_name = nil, nil
    local names = cfg.modem and { cfg.modem } or peripheral.getNames()
    for _, name in ipairs(names) do
        if peripheral.hasType(name, "modem") then
            local m = peripheral.wrap(name)
            if m.isWireless() then modem, N.modem_name = m, name; break end
        end
    end
    if modem then modem.open(ctx.channel) else U.log("No ender/wireless modem found!") end
end

local function save()
    local sp = {}
    for id, s in pairs(N.speakers) do
        sp[id] = { id = s.id, label = s.label, build = s.build, pos = s.pos, manual_pos = s.manual_pos, nmon = s.nmon }
    end
    U.save_table(DB, { gains = N.gains, speakers = sp })
end

local function send(fields, payload)
    if not modem then return end
    seq = seq + 1
    table.insert(fields, 2, sess)
    table.insert(fields, 3, seq)
    table.insert(fields, 4, U.epoch())
    modem.transmit(ctx.channel, ctx.channel, proto.encode(ctx, fields, payload))
end

function N.audio(stream, idx, play_at, vol, data, dec_state)
    -- play_at can fall mid-millisecond (a song chained after one whose length isn't a whole number
    -- of ms); keep enough digits for speakers to line up to the sample.
    if play_at ~= math.floor(play_at) then play_at = ("%.3f"):format(play_at) end
    send({ proto.AUDIO, stream, idx, play_at, math.floor(vol * 100 + 0.5), dec_state or "" }, data)
end

function N.stop(stream)
    send({ proto.STOP, stream or 0 }, "")
end

function N.info()
    local info = N.get_info()
    info.gains = N.gains
    info.name = cfg.title or "Jukebox"   -- shown on displays when nothing plays
    send({ proto.INFO, speaker_build }, textutils.serialize(info, { compact = true }))
end

--- Push the current speaker program to one speaker (id) or all ("*").
-- The program is sent WITHOUT the secret; each speaker re-inserts its own.
function N.update(target)
    send({ proto.UPDATE, target or "*", speaker_build }, speaker_source)
    U.log("Sent speaker update (build %s) to %s", speaker_build, tostring(target or "all"))
end

function N.online(s)
    return s.seen and U.epoch() - s.seen < ONLINE_MS
end

function N.online_count()
    local n = 0
    for _, s in pairs(N.speakers) do if N.online(s) then n = n + 1 end end
    return n
end

function N.set_gain(id, g)
    g = U.clamp(math.floor(g * 10 + 0.5) / 10, 0, 2)
    N.gains[id] = (g ~= 1) and g or nil
    save()
    N.info()
    U.changed("speakers")
end

--- Rename a speaker: it sets its own computer label.
function N.rename(id, label)
    local s = N.speakers[id]
    if s then s.label = label; save() end
    send({ proto.CMD, id, "rename" }, label)
    U.changed("speakers")
end

--- Set (or clear, with nil) a hand-entered position for a speaker without GPS.
function N.set_location(id, x, y, z)
    local s = N.speakers[id]
    if not s then return end
    s.manual_pos = x and { x, y, z } or nil
    save()
    U.changed("speakers")
end

--- Best known position: GPS first, then hand-entered. Returns pos, source ("gps" | "manual") or nil.
function N.position(s)
    if s.pos then return s.pos, "gps" end
    if s.manual_pos then return s.manual_pos, "manual" end
end

function N.forget(id)
    N.speakers[id] = nil
    N.gains[id] = nil
    save()
    U.changed("speakers")
end

local function on_hello(msg, f, distance)
    local id = tonumber(f[5])
    if not id then return end
    local g = guards[id]
    if not g then g = proto.new_guard(); guards[id] = g end
    if not proto.fresh(g, f, U.epoch()) then return end
    if not proto.verify(ctx, msg) then return end
    proto.commit(g, f)
    local s = N.speakers[id]
    local is_new = s == nil
    if not s then s = { id = id }; N.speakers[id] = s end
    local was_online = N.online(s)
    s.label = msg[3]:sub(1, 32)
    s.build, s.state, s.nspk, s.nmon = f[6], f[7], tonumber(f[8]) or 0, tonumber(f[10]) or 0
    s.seen = U.epoch()
    s.dist = tonumber(distance)
    local x, y, z = (f[9] or ""):match("^(%-?%d+),(%-?%d+),(%-?%d+)$")
    if x then
        local moved = not s.pos or s.pos[1] ~= tonumber(x) or s.pos[2] ~= tonumber(y) or s.pos[3] ~= tonumber(z)
        s.pos = { tonumber(x), tonumber(y), tonumber(z) }
        if moved then save() end
    end
    if is_new then U.log("New speaker #%d (%s)", id, s.label); save() end
    if not was_online then
        -- Just came online: tell it what's playing right away so it can join the stream.
        N.info()
    end
    if cfg.auto_update_speakers and s.build ~= speaker_build then
        if not last_update[id] or U.epoch() - last_update[id] > 60000 then
            last_update[id] = U.epoch()
            N.update(id)
        end
    end
    U.changed("speakers")
end

--- Is this computer a display only (a monitor, no speakers)?
function N.is_display(s)
    return (s.nmon or 0) > 0 and (s.nspk or 0) == 0
end

--- "2 speakers", "display", "1 speaker + display".
function N.kind(s)
    local n = s.nspk or 0
    local spk = ("%d speaker%s"):format(n, n == 1 and "" or "s")
    if (s.nmon or 0) == 0 then return spk end
    if n == 0 then return "display" end
    return spk .. " + display"
end

function N.task()
    local beacon = os.startTimer(1)
    local soon = nil
    while true do
        local ev, a, b, c, d, e = os.pullEvent()
        if ev == "modem_message" and b == ctx.channel then
            local f = proto.parse(d)
            if f and f[1] == proto.HELLO then on_hello(d, f, e) end
        elseif ev == "jb_changed" and a == "player" and not soon then
            -- The song, pause state or position changed: tell displays now rather than at the next
            -- beacon (coalescing a burst of changes into one message).
            soon = os.startTimer(0.2)
        elseif ev == "timer" and a == soon then
            soon = nil
            N.info()
        elseif ev == "timer" and a == beacon then
            N.info()
            beacon = os.startTimer(5)
            U.changed("speakers")
        elseif ev == "peripheral" or ev == "peripheral_detach" then
            if not modem or not peripheral.isPresent(N.modem_name or "") then N.find_modem() end
        end
    end
end

return N
