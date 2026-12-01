-- Speakers stay on the master's timeline when the server's own timing gets in the way.
--
-- On a real server two things can put a speaker behind the master's schedule without the speaker's
-- program noticing, and a speaker that joins afterwards then plays ahead of the ones that were there:
--   * Tick-order race. Computers run on their own threads. If a speaker block entity ticks before the
--     computer has queued its first chunk, the audio goes out a tick (50 ms) later than planned.
--   * Lag spikes. When the server stalls for longer than the half second of audio clients hold, every
--     speaker playing at the time falls behind by the stall.
-- Pausing and resuming used to be the only way to line everything back up. Speakers now watch when
-- the server actually sends their audio and drop what they are behind by.
--
-- The check is against the master's timeline, rebuilt from what it broadcast: each stream's audio,
-- decoded from its start, with its first sample at the play_at of its first chunk.
--
-- Called from tests/run.lua with { check, Sim, master_src, speaker_src, ref_decoder, rand_bytes }.
return function(t)
    local check, Sim = t.check, t.Sim
    local SPM = 48

    local sim = Sim.new()
    sim.strict = false

    local songs = {
        { id = "one", bytes = 30003, title = "One" },      -- 5000.5 ms
        { id = "two", bytes = 24000, title = "Two" },      -- 4000 ms, starts mid-tick
        { id = "three", bytes = 21001, title = "Three" },  -- 3500.17 ms, starts mid-tick
    }
    local disk = sim:new_disk("jb-001")
    for i, s in ipairs(songs) do
        s.data = t.rand_bytes(s.bytes, 700 + i)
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

    local id = 300
    local function add_speaker(name, early)
        local c = sim:add_computer({ id = id, label = name })
        id = id + 1
        sim:write_file(c, "/startup.lua", t.speaker_src)
        sim:attach(c, "back", sim:make_modem("back"))
        local sp = sim:make_speaker("top")
        sp.early = early
        sim:attach(c, "top", sp)
        c.autostart = false
        return { c = c, sp = sp, name = name }
    end

    sim:start()
    check(sim:run_until(function()
        local db = sim:read_file(master, "/jukebox/library.db") or ""
        return db:find('"three"', 1, true) ~= nil
    end, 20000), "server timing: master indexed the floppy")

    -- Every audio chunk the master broadcasts: streams[stream] = { at = play_at of chunk 0, parts = {} }.
    local streams, order = {}, {}
    sim.on_transmit = function(owner, ch, reply, payload)
        if owner == master and type(payload) == "table" and type(payload[2]) == "string" then
            local kind, stream, idx, at = payload[2]:match("^(%a)|[^|]*|[^|]*|[^|]*|(%d+)|(%d+)|([%d%.]+)|")
            if kind == "A" then
                local st = streams[stream]
                if not st then st = { parts = {} }; streams[stream] = st; order[#order + 1] = stream end
                idx = tonumber(idx)
                if idx == 0 then st.at = tonumber(at) - sim.base end
                st.parts[idx + 1] = payload[3]
            end
        end
    end

    local START_POS = 1000
    sim:write_file(master, "/jukebox/state.db", Sim.serialize({
        queue = { { id = "two" }, { id = "three" } }, history = {}, volume = 3, shuffle = false,
        repeat_mode = "off", autoplay = false, current = "one", pos = START_POS, was_playing = true,
    }))

    local on_time = add_speaker("on time", false)
    local late_tick = add_speaker("loses the tick race", true)
    sim:boot(on_time.c)
    sim:boot(late_tick.c)
    sim:boot(master)
    local t_play = sim.now

    -- A lag spike in the middle of the first song, longer than the half second clients buffer.
    sim:run_for(3500)
    local freeze_at = sim.now
    local FREEZE = 1800
    sim:freeze(FREEZE)
    local freeze_end = sim.now

    -- Speakers joining after the spike, some of them losing the tick race too.
    local joiners = {}
    for i, after in ipairs({ 300, 1100, 1900, 2650, 3400 }) do
        joiners[#joiners + 1] = { boot_at = freeze_end + after, early = i % 2 == 0 }
    end
    for _, j in ipairs(joiners) do
        local s = add_speaker(("joins at +%d ms%s"):format(j.boot_at - t_play, j.early and ", late tick" or ""), j.early)
        j.c, j.sp, j.name = s.c, s.sp, s.name
    end
    sim.on_tick = function(s)
        for _, j in ipairs(joiners) do if j.boot_at == s.now then sim:boot(j.c) end end
    end
    local total_ms = (songs[1].bytes + songs[2].bytes + songs[3].bytes) / 6 - START_POS
    sim:run_until(function() return #order == 3 and sim.now > t_play + total_ms + FREEZE + 2500 end, 40000)
    sim.on_tick, sim.on_transmit = nil, nil
    check(#order == 3 and streams[order[1]].at, "server timing: master streamed all three songs", #order)
    if not (#order == 3 and streams[order[1]].at) then return end

    -- The master's timeline, sample by sample: ideal[i] plays at t0 + (i - 1) / 48 ms.
    local t0 = streams[order[1]].at
    local ideal, ideal_end = {}, t0
    for _, k in ipairs(order) do
        local st = streams[k]
        local pcm = t.ref_decoder()(table.concat(st.parts))
        local base = math.floor((st.at - t0) * SPM + 0.5)
        for i = 1, #pcm do ideal[base + i] = pcm[i] end
        ideal_end = math.max(ideal_end, st.at + #pcm / SPM)
    end

    -- Over [from, to) (ms, sim time), does the speaker play exactly the ideal sample at every instant?
    local function verify(sp, from, to)
        local lo = math.floor((from - t0) * SPM + 0.5)
        local hi = math.floor((math.min(to, ideal_end) - t0) * SPM + 0.5)
        if hi <= lo then return nil end
        local want, covered, wrong = 0, 0, 0
        for i = lo + 1, hi do if ideal[i] then want = want + 1 end end
        for _, e in ipairs(sp.timeline) do
            if e.start then
                local pos = (e.start - t0) * SPM
                if math.abs(pos - math.floor(pos + 0.5)) > 1e-6 then return ("audio %.3f samples off the grid"):format(pos) end
                pos = math.floor(pos + 0.5)
                for i = math.max(1, lo - pos + 1), math.min(#e.pcm, hi - pos) do
                    if ideal[pos + i] then
                        covered = covered + 1
                        if e.pcm[i] ~= ideal[pos + i] then wrong = wrong + 1 end
                    end
                end
            end
        end
        if wrong > 0 or covered ~= want then
            return ("%d of %d samples missing, %d wrong"):format(want - covered, want, wrong)
        end
    end

    local problems = {}
    local function expect(s, from, to, what)
        local err = verify(s.sp, from, to)
        if err then problems[#problems + 1] = ("%s, %s: %s"):format(s.name, what, err) end
    end
    -- Before the spike: both lined up within a chunk or so of starting.
    expect(on_time, t0, freeze_at, "before the lag spike")
    expect(late_tick, t0 + 1500, freeze_at, "before the lag spike")
    -- After it: back on the timeline within a couple of chunks, through to the end.
    expect(on_time, freeze_end + 2000, ideal_end, "after the lag spike")
    expect(late_tick, freeze_end + 2000, ideal_end, "after the lag spike")
    local joined = 0
    for _, j in ipairs(joiners) do
        local first
        for _, e in ipairs(j.sp.timeline) do if e.start then first = e.start; break end end
        if first then
            joined = joined + 1
            expect(j, first + 1500, ideal_end, "after joining")
        end
    end
    check(joined >= 4, "server timing: speakers joined after the lag spike", ("%d of %d"):format(joined, #joiners))
    check(#problems == 0, "server timing: tick-race and lag-spike speakers get back on the master's timeline, and joiners match",
        table.concat(problems, "; "))
end
