-- Jukebox speaker client.
--
-- Install as /startup.lua on any computer with an ender (or wireless) modem and one or more speakers.
-- It listens for signed audio from the master, decodes it and plays it at the exact time the master
-- asked for, so every speaker on the network stays in sync, including ones that boot mid-song.
-- The master can push a new version of this file over the air (signed), so it rarely needs touching.

local proto = require("shared.proto")

local BUILD = "@@SPEAKER_BUILD@@"   -- replaced by the build script with a hash of this file
local SECRET = "@@SECRET@@"         -- baked in by the build script / installer floppy (never sent over the air)
local KEY_PATH = "/.jukebox/key"
local TOL_MS = 120                  -- allowed drift before a speaker re-aligns
local HELLO_EVERY = 5               -- seconds between presence announcements
local MASTER_TIMEOUT_MS = 15000

local epoch = function() return os.epoch("utc") end
local floor = math.floor

---------------------------------------------------------------------------
-- DFPWM decoder (identical output to cc.audio.dfpwm, inlined for speed)
---------------------------------------------------------------------------
local BITS = {}
for b = 0, 255 do
    local x = b
    for j = 1, 8 do BITS[b * 8 + j] = x % 2 == 1; x = (x - x % 2) / 2 end
end

local function make_decoder()
    local charge, strength, pbit = 0, 0, false
    local lpc, pcharge, pbit2 = 0, 0, false
    local byte = string.byte
    return function(input)
        local out, n = {}, 0
        for i = 1, #input do
            local base = byte(input, i) * 8
            for j = 1, 8 do
                local bit = BITS[base + j]
                local target = bit and 127 or -128
                local nc = charge + floor((strength * (target - charge) + 512) / 1024)
                if nc == charge and nc ~= target then nc = nc + (bit and 1 or -1) end
                if bit == pbit then
                    if strength ~= 1023 then strength = strength + 1 end
                elseif strength ~= 0 then
                    strength = strength - 1
                end
                if strength < 8 then strength = 8 end
                charge, pbit = nc, bit
                local aj = nc
                if bit ~= pbit2 then aj = floor((nc + pcharge + 1) / 2) end
                pcharge, pbit2 = nc, bit
                lpc = lpc + floor(((aj - lpc) * 140 + 128) / 256)
                n = n + 1
                out[n] = lpc
            end
        end
        return out
    end
end

---------------------------------------------------------------------------
-- Setup: key, modem, speakers
---------------------------------------------------------------------------
local function read_file(path)
    local h = fs.open(path, "rb")
    if not h then return nil end
    local s = h.readAll()
    h.close()
    return s
end

local function write_file(path, data)
    local dir = fs.getDir(path)
    if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
    local h = fs.open(path, "wb")
    h.write(data)
    h.close()
end

local secret
if SECRET:sub(1, 2) ~= "@@" then secret = SECRET else secret = read_file(KEY_PATH) end
if not secret or secret == "" then
    term.clear()
    term.setCursorPos(1, 1)
    print("Jukebox speaker setup")
    print("Type the jukebox key shown on the master")
    print("(master terminal: press K).")
    write("Key: ")
    secret = read():gsub("[^%w]", ""):upper()
    write_file(KEY_PATH, secret)
end
secret = secret:gsub("[^%w]", ""):upper()

local ctx = proto.derive(secret)
local my_id = os.getComputerID()
local my_sess = proto.random_id(12)
local my_seq = 0

local modem, modem_name
local speakers = {}     -- list of {name=, p=}

local function find_peripherals()
    modem, modem_name = nil, nil
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "modem") then
            local m = peripheral.wrap(name)
            if m.isWireless() then modem, modem_name = m, name end
        end
    end
    if modem then modem.open(ctx.channel) end
    speakers = {}
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "speaker") then speakers[#speakers + 1] = { name = name, p = peripheral.wrap(name) } end
    end
end

---------------------------------------------------------------------------
-- Playback state
---------------------------------------------------------------------------
local queue = {}            -- decoded chunks waiting to be pushed: {pcm, play_at, dur, stream, idx, vol, done={}}
local expected_end = nil    -- epoch ms at which the audio we've pushed so far finishes playing
local decoder, dec_stream, dec_idx = nil, nil, nil
local wait_timer = nil
local gain = 1
local info = {}
local master_seen = 0
local master_guard = proto.new_guard()
local last_error = nil
local dirty = true

local function stop_all()
    for _, s in ipairs(speakers) do pcall(s.p.stop) end
    queue = {}
    expected_end = nil
    decoder, dec_stream, dec_idx = nil, nil, nil
    dirty = true
end

local function status()
    return (expected_end and expected_end > epoch()) and "playing" or "idle"
end

local function trim(pcm, n)
    local out, len = {}, #pcm
    for i = n + 1, len do out[i - n] = pcm[i] end
    return out
end

local function schedule(at)
    local delay = (at - epoch()) / 1000
    if delay < 0 then delay = 0 end
    wait_timer = os.startTimer(delay)
end

-- Decide when/how the head chunk starts. Returns "ok", "drop" or "wait".
local function prepare(c, now)
    if expected_end == nil then
        -- Starting from silence: wait for the chunk's slot, then skip whatever we're late by.
        if c.play_at > now + 25 then schedule(c.play_at); return "wait" end
        local late = now - c.play_at
        if late >= c.dur - 20 then return "drop" end
        if late > 10 then
            local n = floor(late * proto.SAMPLES_PER_MS)
            c.pcm = trim(c.pcm, n); c.dur = c.dur - n / proto.SAMPLES_PER_MS
        end
        c.start_at = now
    else
        local drift = expected_end - c.play_at
        if drift > TOL_MS then
            -- We're behind the others: drop the audio we're late by.
            local n = floor(drift * proto.SAMPLES_PER_MS)
            if n >= #c.pcm then return "drop" end
            c.pcm = trim(c.pcm, n); c.dur = c.dur - n / proto.SAMPLES_PER_MS
        elseif drift < -TOL_MS then
            -- Gap in the stream: let the buffer drain, then start fresh on time.
            schedule(c.play_at - 40); return "wait"
        end
        c.start_at = math.max(expected_end, now)
    end
    return "ok"
end

-- Push as many queued chunks into the speakers as they will take, respecting play times.
local function pump()
    while queue[1] do
        local c = queue[1]
        local now = epoch()
        if expected_end and expected_end < now - 60 then expected_end = nil end -- speakers ran dry
        local action = "ok"
        if not c.started then
            action = prepare(c, now)
            if action == "wait" then return end
            c.started = action == "ok"
        end
        if action == "ok" then
            local vol = math.min(3, math.max(0, c.vol * gain))
            local all = true
            for _, s in ipairs(speakers) do
                if not c.done[s.name] then
                    local ok, res = pcall(s.p.playAudio, c.pcm, vol)
                    if ok and res then c.done[s.name] = true
                    elseif not ok then last_error = tostring(res); c.done[s.name] = true
                    else all = false end
                end
            end
            if not all then return end -- wait for speaker_audio_empty
            expected_end = c.start_at + c.dur
        end
        table.remove(queue, 1)
    end
end

---------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------
-- Where this computer is, from GPS. Computers can't read their own position, so this needs GPS hosts
-- (see "GPS disk" on the master). Located once at boot: computers don't move.
local my_pos = ""
local function locate()
    if not (gps and gps.locate and modem) then return end
    local ok, x, y, z = pcall(gps.locate, 2)
    if ok and x then my_pos = ("%d,%d,%d"):format(floor(x + 0.5), floor(y + 0.5), floor(z + 0.5)) end
    if modem then modem.open(ctx.channel) end
end

local function send_hello()
    if not modem then return end
    my_seq = my_seq + 1
    local label = os.getComputerLabel() or ("speaker-" .. my_id)
    modem.transmit(ctx.channel, ctx.channel, proto.encode(ctx,
        { proto.HELLO, my_sess, my_seq, epoch(), my_id, BUILD, status(), #speakers, my_pos }, label))
end

local function self_path()
    local p = shell and shell.getRunningProgram and shell.getRunningProgram() or "startup.lua"
    if p:sub(1, 1) ~= "/" then p = "/" .. p end
    -- Never overwrite a copy on a disk; always install to the computer itself.
    if p:match("^/disk%d*/") or p:match("^/rom/") then p = "/startup.lua" end
    return p
end

local function handle(msg)
    local f = proto.parse(msg)
    if not f then return end
    local kind = f[1]
    if kind == proto.HELLO then return end -- other speakers
    if not proto.fresh(master_guard, f, epoch()) then return end
    if (kind == proto.UPDATE or kind == proto.CMD) and f[5] ~= "*" and tonumber(f[5]) ~= my_id then return end
    if not proto.verify(ctx, msg) then return end
    proto.commit(master_guard, f)
    master_seen = epoch()

    if kind == proto.AUDIO then
        local stream, idx = tonumber(f[5]), tonumber(f[6])
        local play_at, vol = tonumber(f[7]), (tonumber(f[8]) or 100) / 100
        if dec_stream ~= stream or dec_idx ~= idx - 1 then decoder = make_decoder() end
        dec_stream, dec_idx = stream, idx
        local pcm = decoder(msg[3])
        if #pcm == 0 then return end
        queue[#queue + 1] = { pcm = pcm, play_at = play_at, dur = #pcm / proto.SAMPLES_PER_MS,
            stream = stream, idx = idx, vol = vol, done = {} }
        pump()
    elseif kind == proto.STOP then
        stop_all()
    elseif kind == proto.INFO then
        local ok, t = pcall(textutils.unserialize, msg[3])
        if ok and type(t) == "table" then
            info = t
            gain = (t.gains and t.gains[my_id]) or 1
            dirty = true
        end
    elseif kind == proto.CMD then
        if f[6] == "rename" then
            local label = msg[3]:gsub("[^%w%-_ '&%.]", ""):sub(1, 32)
            if label ~= "" then os.setComputerLabel(label) end
            dirty = true
            send_hello()
        end
    elseif kind == proto.UPDATE then
        local build, src = f[6], msg[3]
        if build == BUILD then return end
        local fn = load(src, "=speaker", "t", {})
        if not fn then last_error = "update failed to compile"; return end
        -- Updates arrive without the secret; put ours back so the new build keeps working.
        local token = '"@' .. '@SECRET@' .. '@"'
        local at = src:find(token, 1, true)
        if at then src = src:sub(1, at - 1) .. '"' .. secret .. '"' .. src:sub(at + #token) end
        local path = self_path()
        write_file(path .. ".new", src)
        if fs.exists(path) then fs.delete(path) end
        fs.move(path .. ".new", path)
        print("Updated to build " .. build .. ", rebooting...")
        sleep(0.5)
        os.reboot()
    end
end

---------------------------------------------------------------------------
-- Terminal status
---------------------------------------------------------------------------
local function draw()
    dirty = false
    term.setBackgroundColor(colors.black)
    term.clear()
    term.setCursorPos(1, 1)
    term.setTextColor(colors.yellow)
    print("Jukebox speaker  #" .. my_id .. "  build " .. BUILD)
    term.setTextColor(colors.white)
    print("Label:    " .. (os.getComputerLabel() or "-"))
    print("Position: " .. (my_pos ~= "" and my_pos:gsub(",", " ") or "unknown (no GPS)"))
    print("Modem:    " .. (modem_name or "MISSING (attach an ender modem)"))
    print("Speakers: " .. #speakers .. (#speakers == 0 and "  (attach a speaker)" or ""))
    print("Channel:  " .. ctx.channel)
    local online = master_seen > 0 and epoch() - master_seen < MASTER_TIMEOUT_MS
    print("Master:   " .. (online and "online" or "waiting..."))
    print("Status:   " .. status() .. (gain ~= 1 and ("  gain " .. floor(gain * 100) .. "%") or ""))
    print("")
    if info.title then
        term.setTextColor(colors.lightBlue)
        print("Now: " .. tostring(info.title))
        if info.artist and info.artist ~= "" then print("     " .. tostring(info.artist)) end
    end
    if last_error then
        term.setTextColor(colors.red)
        print("")
        print("Last error: " .. last_error)
    end
    term.setTextColor(colors.white)
end

---------------------------------------------------------------------------
-- Main loop
---------------------------------------------------------------------------
find_peripherals()
locate()
send_hello()
local hello_timer = os.startTimer(HELLO_EVERY + math.random())
local redraw_timer = os.startTimer(1)

while true do
    if dirty then draw() end
    local ev = { os.pullEventRaw() }
    local name = ev[1]
    if name == "modem_message" then
        if ev[3] == ctx.channel then
            local ok, err = pcall(handle, ev[5])
            if not ok then last_error = tostring(err); dirty = true end
        end
    elseif name == "speaker_audio_empty" then
        pump()
    elseif name == "timer" then
        if ev[2] == wait_timer then
            wait_timer = nil
            pump()
        elseif ev[2] == hello_timer then
            send_hello()
            hello_timer = os.startTimer(HELLO_EVERY + math.random())
        elseif ev[2] == redraw_timer then
            dirty = true
            redraw_timer = os.startTimer(2)
        end
    elseif name == "peripheral" or name == "peripheral_detach" then
        find_peripherals()
        stop_all()
        send_hello()
    elseif name == "terminate" then
        stop_all()
        term.setCursorPos(1, 1)
        term.clear()
        print("Jukebox speaker stopped.")
        return
    end
end
