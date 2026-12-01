-- Jukebox speaker client, which is also the now-playing display.
--
-- Install as /startup.lua on any computer with an ender (or wireless) modem and one or more speakers.
-- It listens for signed audio from the master, decodes it and plays it at the exact time the master
-- asked for, so every speaker on the network stays in sync, including ones that boot mid-song.
-- Any monitors attached show the song that is playing and a progress bar (see speaker/display.lua),
-- so a computer with a monitor and no speakers is a display.
-- The master can push a new version of this file over the air (signed), so it rarely needs touching.

local proto = require("shared.proto")
local dfpwm = require("shared.dfpwm")
local display = require("speaker.display")

local BUILD = "@@SPEAKER_BUILD@@"   -- replaced by the build script with a hash of this file
local SECRET = "@@SECRET@@"         -- baked in by the build script / installer floppy (never sent over the air)
local KEY_PATH = "/.jukebox/key"
local TOL_MS = 120                  -- allowed drift before a speaker re-aligns
local LAG_TOL_MS = 20               -- how far one speaker's audio may sit off the master's timeline
local MIN_START_MS = 300            -- shortest audio a speaker starts a sound with (see prepare)
local REANCHOR_MS = 5000            -- a speaker that joined mid-song restarts its sound this long after
local QUIET_MS = 100                -- time a speaker stop needs to reach the server before audio follows
local HELLO_EVERY = 5               -- seconds between presence announcements
local MASTER_TIMEOUT_MS = 15000

local epoch = function() return os.epoch("utc") end
local floor = math.floor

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

--- Listen for up to `ms` for a message signed with `key`. The master sends a signed status beacon
-- every 5 seconds, so hearing one proves the key is right. Returns true or false, or nil when there
-- is no wireless modem to listen with.
local function hears_master(key, ms)
    local m
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "modem") and peripheral.call(name, "isWireless") then m = peripheral.wrap(name) end
    end
    if not m then return nil end
    local c = proto.derive(key)
    local was_open = m.isOpen(c.channel)
    m.open(c.channel)
    local timer = os.startTimer(ms / 1000)
    local heard = false
    while true do
        local ev, a, ch, _, msg = os.pullEvent()
        if ev == "timer" and a == timer then break end
        if ev == "modem_message" and ch == c.channel then
            local f = proto.parse(msg)
            if f and f[1] ~= proto.HELLO and math.abs(f.t - epoch()) <= proto.MAX_SKEW and proto.verify(c, msg) then
                heard = true
                break
            end
        end
    end
    if not was_open then m.close(c.channel) end
    return heard
end

--- First boot without a key: ask for it, and only keep it once the master is heard with it.
local function ask_key()
    term.clear()
    term.setCursorPos(1, 1)
    print("Jukebox speaker setup")
    print("Type the key shown on the master")
    print("(type key on the master's screen).")
    local key
    while true do
        write("Key: ")
        local typed = read():gsub("[^%w]", ""):upper()
        if typed ~= "" then key = typed end   -- just Enter: listen again with the same key
        if key and #key < 8 then
            print("Too short. The key is the letters and digits")
            print("the master shows (dashes optional).")
            key = nil
        elseif key then
            print("Listening for the master...")
            local heard = hears_master(key, 12000)
            if heard == nil then
                print("No ender modem, so the key can't be checked.")
                print("Saved it anyway.")
                return key
            elseif heard then
                print("Found the master. Key saved.")
                return key
            end
            print("Didn't hear the master with that key.")
            print("Check the key, and that the master is on.")
            print("Type the key again, or press Enter to")
            print("listen again.")
        end
    end
end

local secret
if SECRET:sub(1, 2) ~= "@@" then secret = SECRET else secret = read_file(KEY_PATH) end
if not secret or secret:gsub("[^%w]", "") == "" then
    secret = ask_key()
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
        if peripheral.hasType(name, "speaker") then speakers[#speakers + 1] = { name = name, p = peripheral.wrap(name), handed = {} } end
    end
    display.attach()
end

---------------------------------------------------------------------------
-- Playback state
---------------------------------------------------------------------------
local queue = {}            -- decoded chunks waiting to be pushed: {pcm, play_at, dur, ends, stream, idx, vol, done={}}
                            -- ends = when the chunk's last sample is due on the master's timeline
local expected_end = nil    -- epoch ms at which the audio we've pushed so far finishes playing
local decoder, dec_stream, dec_idx = nil, nil, nil
local wait_timer = nil
local started_once = false  -- has this computer started playing since it booted?
local reanchor_at = nil     -- when to restart the sound once, after joining mid-song (epoch ms)
local quiet_until = 0       -- no new sound before this (a stop is on its way to the server)
local gain = 1
local info = {}
local master_seen = 0
local master_guard = proto.new_guard()
local last_error = nil
local dirty = true
local redraw_display = true

-- Each speaker peripheral also tracks where its audio really is (see heard_sent below):
--   s.sent_end  when the clients will have played everything the server has sent (epoch ms), mirroring
--               CC:Tweaked's own bookkeeping for the speaker
--   s.handed    { dur } of each chunk handed to playAudio, oldest first, until the server sends it
--               (each send fires one speaker_audio_empty; the next chunk can be handed over before that
--               event is handled, so this is a queue)
local function reset_tracking(s) s.sent_end, s.handed, s.blocked_since = nil, {}, nil end

local function stop_all()
    for _, s in ipairs(speakers) do pcall(s.p.stop); reset_tracking(s) end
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

local function pad(pcm, n)
    local out = {}
    for i = 1, n do out[i] = 0 end
    for i = 1, #pcm do out[n + i] = pcm[i] end
    return out
end

local function schedule(at)
    local delay = (at - epoch()) / 1000
    if delay < 0 then delay = 0 end
    wait_timer = os.startTimer(delay)
end

-- Decide when/how the head chunk starts. Returns "ok", "drop" or "wait".
local prepare
function prepare(c, now)
    if expected_end == nil then
        -- Starting from silence: wait for the chunk's slot, then skip whatever we're late by.
        if now < quiet_until then schedule(quiet_until); return "wait" end
        if c.play_at > now + 25 then schedule(c.play_at); return "wait" end
        local late = now - c.play_at
        -- Line up to the sample: trim what we're late by, or lead with a moment of silence when the
        -- slot is a little ahead (a song chained after another can start mid-tick).
        local n = floor(late * proto.SAMPLES_PER_MS + 0.5)
        -- Never start a sound with a sliver of audio: the tail of a song, or a chunk this computer
        -- handled late because the server was busy. The server only sends the next chunk on its next
        -- tick, and the players' clients would play the sliver and run dry before it reaches them;
        -- Minecraft holds audio that arrives just after a sound ends until the audio after it, half a
        -- second late, for good. Wait for the next chunk instead.
        if #c.pcm - n < MIN_START_MS * proto.SAMPLES_PER_MS then return "drop" end
        if n > 0 then c.pcm = trim(c.pcm, n) elseif n < 0 then c.pcm = pad(c.pcm, -n) end
        c.dur = #c.pcm / proto.SAMPLES_PER_MS
        c.start_at = now
        -- A speaker that joins mid-song (just installed, or its chunk just loaded) starts playing while
        -- the player nearby may still be loading that chunk. Their client then starts the sound late
        -- and keeps playing it that far behind, which the server can't see. Restart the sound once, a
        -- few seconds in, the way a pause and resume does for everyone.
        if not started_once then
            started_once = true
            if c.idx and c.idx > 0 then reanchor_at = now + REANCHOR_MS end
        end
    elseif reanchor_at and c.play_at >= reanchor_at then
        -- Time to restart (see above): at this chunk's slot, when everything before it has been sent,
        -- stop the speakers and start again from silence once the stop has gone through.
        if now < c.play_at then schedule(c.play_at); return "wait" end
        reanchor_at = nil
        for _, s in ipairs(speakers) do pcall(s.p.stop); reset_tracking(s) end
        expected_end = nil
        quiet_until = now + QUIET_MS
        return prepare(c, now)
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

-- The server just sent speaker `s` the chunk it was holding (it fires speaker_audio_empty right after).
-- Clients play what they are sent back to back, so it ends at the later of now and the end of what they
-- already had, plus its length. That is how CC:Tweaked schedules it, and watching it is the only way to
-- see audio that went out late: a speaker block that ticked before this computer had queued its first
-- chunk sends it a tick later, and a server stall longer than the clients' half second of audio leaves
-- a gap. Either would leave this speaker behind the others for good; audio_for catches it up.
local function heard_sent(s)
    local w = table.remove(s.handed, 1)
    if not w then return end
    local now = epoch()
    s.sent_end = math.max(now, s.sent_end or now) + w.dur
end

-- The audio for speaker `s` from chunk `c`. Handed over now, it would end when everything already
-- sent and handed to this speaker has played (or, if it has run dry, from now), plus its own length.
-- If that is later than the master's timeline says, drop the difference from the front of the chunk;
-- if earlier, lead with silence. Returns nil when the whole chunk should be skipped.
local function audio_for(s, c, now)
    local at = math.max(s.sent_end or now, now)
    for _, w in ipairs(s.handed) do at = at + w.dur end
    local lag = at + c.dur - c.ends
    if lag <= LAG_TOL_MS and lag >= -LAG_TOL_MS then return c.pcm end
    local n = floor(lag * proto.SAMPLES_PER_MS + 0.5)
    if n >= #c.pcm then return nil end
    if n > 0 then return trim(c.pcm, n) end
    return pad(c.pcm, -n)
end

-- Hand chunk `c` to speaker `s`. Returns true once it is dealt with, false to try again after the
-- next speaker_audio_empty.
local function feed(s, c, vol, now)
    if #s.handed > 0 and s.sent_end and s.sent_end < now then
        -- The clients ran dry while the server still holds our last chunk (a stall). CC:Tweaked would
        -- throw that chunk away if we handed it another now, so wait for it to be sent. It goes out
        -- within a tick or two; if we have been waiting for seconds, the event was lost.
        s.blocked_since = s.blocked_since or now
        if now - s.blocked_since < 3000 then return false end
        reset_tracking(s)
    end
    s.blocked_since = nil
    local pcm = audio_for(s, c, now)
    if not pcm then return true end   -- behind by more than this whole chunk: skip it
    local ok, res = pcall(s.p.playAudio, pcm, vol)
    if not ok then last_error = tostring(res); return true end
    if not res then return false end  -- still holding the previous chunk
    s.handed[#s.handed + 1] = { dur = #pcm / proto.SAMPLES_PER_MS }
    return true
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
                    if feed(s, c, vol, now) then c.done[s.name] = true else all = false end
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
        { proto.HELLO, my_sess, my_seq, epoch(), my_id, BUILD, status(), #speakers, my_pos, #display.monitors }, label))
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
    -- A display with no speakers has no use for audio: skip the signature check it would cost.
    if kind == proto.AUDIO and #speakers == 0 then return end
    if not proto.fresh(master_guard, f, epoch()) then return end
    if (kind == proto.UPDATE or kind == proto.CMD) and f[5] ~= "*" and tonumber(f[5]) ~= my_id then return end
    if not proto.verify(ctx, msg) then return end
    proto.commit(master_guard, f)
    master_seen = epoch()

    if kind == proto.AUDIO then
        local stream, idx = tonumber(f[5]), tonumber(f[6])
        local play_at, vol = tonumber(f[7]), (tonumber(f[8]) or 100) / 100
        -- The master sends the decoder state at the start of each chunk. Seeding from it means a
        -- speaker that joins mid-song (or missed a chunk) decodes exactly what the others play.
        local state = dfpwm.decode_state(f[9])
        if state then decoder = dfpwm.decoder(state)
        elseif not decoder or dec_stream ~= stream or dec_idx ~= idx - 1 then decoder = dfpwm.decoder() end
        dec_stream, dec_idx = stream, idx
        local pcm = decoder(msg[3])
        if #pcm == 0 then return end
        local dur = #pcm / proto.SAMPLES_PER_MS
        queue[#queue + 1] = { pcm = pcm, play_at = play_at, dur = dur, ends = play_at + dur,
            stream = stream, idx = idx, vol = vol, done = {} }
        pump()
    elseif kind == proto.STOP then
        stop_all()
    elseif kind == proto.INFO then
        local ok, t = pcall(textutils.unserialize, msg[3])
        if ok and type(t) == "table" then
            info = t
            gain = (t.gains and t.gains[my_id]) or 1
            display.set_info(t, f.t)
            display.set_online(true)
            redraw_display = true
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
    local nmon = #display.monitors
    print("Speakers: " .. #speakers .. ((#speakers == 0 and nmon == 0) and "  (attach a speaker)" or ""))
    if nmon > 0 then
        print("Display:  " .. nmon .. " monitor" .. (nmon == 1 and "" or "s") .. (#speakers == 0 and " (display only)" or ""))
    end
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
local display_timer = nil

local function draw_display()
    redraw_display = false
    local now = epoch()
    display.set_online(master_seen > 0 and now - master_seen < MASTER_TIMEOUT_MS)
    local ok, wait = pcall(display.draw, now)
    if not ok then last_error = tostring(wait); dirty = true; wait = 1 end
    display_timer = wait and os.startTimer(wait) or nil
end

while true do
    if dirty then draw() end
    if redraw_display then draw_display() end
    local ev = { os.pullEventRaw() }
    local name = ev[1]
    if name == "modem_message" then
        if ev[3] == ctx.channel then
            local ok, err = pcall(handle, ev[5])
            if not ok then last_error = tostring(err); dirty = true end
        end
    elseif name == "speaker_audio_empty" then
        for _, s in ipairs(speakers) do if s.name == ev[2] then heard_sent(s) end end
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
        elseif ev[2] == display_timer then
            display_timer = nil
            redraw_display = true
        end
    elseif name == "peripheral" or name == "peripheral_detach" then
        find_peripherals()
        stop_all()
        send_hello()
        redraw_display = true
    elseif name == "monitor_resize" then
        display.resized(ev[2])
        redraw_display = true
    elseif name == "terminate" then
        stop_all()
        term.setCursorPos(1, 1)
        term.clear()
        print("Jukebox speaker stopped.")
        return
    end
end
