-- Speakers whose chunk just loaded must end up in step with the others for the player listening,
-- not only on the server.
--
-- tests/late_join.lua and tests/server_timing.lua check when the server sends each speaker's audio.
-- This checks what a player hears, using Sim.client_playback (a model of CC:Tweaked's client and
-- Minecraft's sound engine). Two ways a speaker that just loaded ends up behind for good:
--   * The player's client is busy loading the chunk when the speaker's first audio arrives, so the
--     sound starts late. The server can't see this.
--   * The server is busy too, so the speaker computer handles its first chunk late and starts with
--     only a sliver of it. The client plays the sliver, runs dry before the next audio, and (Minecraft
--     only notices on its next tick) holds that audio back until the one after: about half a second late.
-- The speakers line up again by themselves: a speaker that joined mid-song restarts its sound once,
-- a few seconds in, the way a pause and resume does for everyone.
--
-- Called from tests/run.lua with { check, Sim, master_src, speaker_src, ref_decoder, rand_bytes }.
return function(t)
    local check, Sim = t.check, t.Sim
    local SPM, LATENCY = 48, 50

    local sim = Sim.new()
    sim.strict = false

    local songs = {
        { id = "one", bytes = 60003, title = "One" },   -- 10000.5 ms
        { id = "two", bytes = 48000, title = "Two" },   -- 8000 ms, starts mid-tick
    }
    local disk = sim:new_disk("jb-001")
    for i, s in ipairs(songs) do
        s.data = t.rand_bytes(s.bytes, 900 + i)
        disk.fs.files[s.id .. ".dfpwm"] = s.data
    end
    local chest = sim:make_chest("minecraft:chest_0", 27)
    chest.slots[1] = disk
    sim:make_drive("drive_0")

    local master = sim:add_computer({ id = 1, label = "master" })
    sim:write_file(master, "/startup.lua", t.master_src)
    sim:write_file(master, "/jukebox/config.lua", "{ autoplay = false, auto_update_speakers = false }")
    sim:attach(master, "top", sim:make_modem("top"))
    sim:attach_wired(master)

    local id = 400
    local function add_speaker(name)
        local c = sim:add_computer({ id = id, label = name })
        id = id + 1
        sim:write_file(c, "/startup.lua", t.speaker_src)
        sim:attach(c, "back", sim:make_modem("back"))
        local sp = sim:make_speaker("top")
        sim:attach(c, "top", sp)
        c.autostart = false
        return { c = c, sp = sp, name = name }
    end

    sim:start()
    check(sim:run_until(function()
        local db = sim:read_file(master, "/jukebox/library.db") or ""
        return db:find('"two"', 1, true) ~= nil
    end, 20000), "chunk load: master indexed the floppy")

    -- Everything the master broadcasts, to rebuild its timeline.
    local streams, order = {}, {}
    local on_audio = nil
    sim.on_transmit = function(owner, ch, reply, payload)
        if owner == master and type(payload) == "table" and type(payload[2]) == "string" then
            local kind, stream, idx, at = payload[2]:match("^(%a)|[^|]*|[^|]*|[^|]*|(%d+)|(%d+)|([%d%.]+)|")
            if kind == "A" then
                local st = streams[stream]
                if not st then st = { parts = {} }; streams[stream] = st; order[#order + 1] = stream end
                idx = tonumber(idx)
                if idx == 0 then st.at = tonumber(at) - sim.base end
                st.parts[idx + 1] = payload[3]
                if on_audio then on_audio(tonumber(at) - sim.base) end
            end
        end
    end

    sim:write_file(master, "/jukebox/state.db", Sim.serialize({
        queue = { { id = "two" } }, history = {}, volume = 3, shuffle = false,
        repeat_mode = "off", autoplay = false, current = "one", pos = 0, was_playing = true,
    }))

    local ref = add_speaker("reference")
    local hitch = add_speaker("player's client busy when it loads")
    local busy = add_speaker("server busy when it loads")
    sim:boot(ref.c)
    sim:run_for(3000)   -- on and listening before the music starts
    sim:boot(master)
    local t_play = sim.now

    local HITCH_AT, BUSY_AT = t_play + 2000, t_play + 3000
    local hitch_first
    hitch.client = { start_delay = function(r)
        -- The first 3 s after its audio first reaches the player, a new sound starts 350 ms late.
        hitch_first = hitch_first or r
        return r < hitch_first + 3000 and 350 or 0
    end }
    sim.on_tick = function(s)
        if s.now == HITCH_AT then
            hitch.boot_at = s.now
            sim:boot(hitch.c)
        elseif s.now == BUSY_AT then
            busy.boot_at = s.now
            sim:boot(busy.c)
            -- The first chunk it hears is handled 950 ms after it was due to play (on the tick after
            -- 940 ms), leaving a 50 ms sliver of it.
            on_audio = function(play_at)
                busy.c.busy_until = play_at + 940
                on_audio = nil
            end
        end
    end
    local total_ms = (songs[1].bytes + songs[2].bytes) / 6
    sim:run_until(function() return #order == 2 and sim.now > t_play + total_ms + 3000 end, 60000)
    sim.on_tick, sim.on_transmit = nil, nil
    check(#order == 2 and streams[order[1]].at ~= nil, "chunk load: master streamed both songs", #order)
    if not (#order == 2 and streams[order[1]].at) then return end

    -- The master's timeline, sample by sample: ideal[i] is due at t0 + (i - 1) / 48 ms.
    local t0 = streams[order[1]].at
    local ideal, ideal_end = {}, t0
    for _, k in ipairs(order) do
        local st = streams[k]
        local pcm = t.ref_decoder()(table.concat(st.parts))
        local base = math.floor((st.at - t0) * SPM + 0.5)
        for i = 1, #pcm do ideal[base + i] = pcm[i] end
        ideal_end = math.max(ideal_end, st.at + #pcm / SPM)
    end

    -- Does the player hear exactly the master's timeline (shifted by the network latency) from `from`
    -- (server time) to the end?
    local function hears_in_step(s, from)
        local segs = Sim.client_playback(s.sp, { latency = LATENCY, start_delay = s.client and s.client.start_delay })
        local lo = math.floor((from - t0) * SPM + 0.5)
        local hi = math.floor((ideal_end - t0) * SPM + 0.5)
        local want, covered, wrong = 0, 0, 0
        for i = lo + 1, hi do if ideal[i] then want = want + 1 end end
        for _, g in ipairs(segs) do
            local pos = (g.at - LATENCY - t0) * SPM
            if math.abs(pos - math.floor(pos + 0.5)) > 1e-6 then return ("audio %.3f samples off the grid"):format(pos) end
            pos = math.floor(pos + 0.5)
            local n = g.cut and math.floor((g.cut - g.at) * SPM + 0.5) or #g.pcm
            for i = math.max(1, lo - pos + 1), math.min(n, hi - pos) do
                if ideal[pos + i] then
                    covered = covered + 1
                    if g.pcm[i] ~= ideal[pos + i] then wrong = wrong + 1 end
                end
            end
        end
        if want == 0 then return "nothing to check" end
        if wrong > 0 or covered ~= want then
            -- How far off is it? Find the shift that matches best around the middle of the window.
            return ("%d of %d samples missing, %d wrong"):format(want - covered, want, wrong)
        end
    end

    local problems = {}
    local function expect(s, from, what)
        local err = hears_in_step(s, from)
        if err then problems[#problems + 1] = ("%s, %s: %s"):format(s.name, what, err) end
    end
    expect(ref, t0, "from the start")
    -- Each lines up within a few seconds and stays in step through to the end.
    expect(hitch, HITCH_AT + 9000, "after loading")
    expect(busy, BUSY_AT + 9000, "after loading")
    check(#problems == 0, "chunk load: players hear speakers that just loaded in step with the rest",
        table.concat(problems, "; "))

    -- The restart is a one-off for speakers that joined mid-song: the others never cut out.
    local function stops(s)
        local n, playing = 0, false
        for _, e in ipairs(s.sp.timeline) do
            if e.start then playing = true elseif playing then n = n + 1 end
        end
        return n
    end
    check(stops(ref) == 0 and stops(hitch) == 1 and stops(busy) == 1,
        "chunk load: only speakers that joined mid-song restart, and only once",
        ("reference %d, client busy %d, server busy %d"):format(stops(ref), stops(hitch), stops(busy)))
end
