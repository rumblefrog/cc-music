-- Late joiners: speakers that boot (new install) or come back (their chunk reloads) at many different
-- moments of playback must play exactly what the speakers that were there all along are playing.
--
-- One simulated world, one master, one reference speaker that is on from the start, and a speaker
-- booting every 350 ms from just before playback until the end. 350 ms steps land on every 50 ms tick
-- phase of the 1-second chunks. The songs have lengths that are not whole milliseconds, so the later
-- ones start mid-tick, and playback starts 1 s into the first song (a mid-song stream, as after a seek
-- or a master reboot). Every sample each late speaker plays is compared with what the reference
-- speaker plays at that same instant.
--
-- Called from tests/run.lua with { check, Sim, master_src, speaker_src, ref_decoder, rand_bytes }.
return function(t)
    local check, Sim = t.check, t.Sim
    local SPM = 48              -- samples per ms
    local LEAD_SLACK = 3700     -- a speaker hears its first chunk within lead (2.5 s) + one chunk + a tick or so

    local sim = Sim.new()
    sim.strict = false

    local songs = {
        { id = "one", bytes = 18003, title = "One" },      -- 3000.5 ms
        { id = "two", bytes = 21000, title = "Two" },      -- 3500 ms, starts mid-tick
        { id = "three", bytes = 16001, title = "Three" },  -- 2666.83 ms, starts mid-tick
    }
    local disk = sim:new_disk("jb-001")
    local man = {}
    for i, s in ipairs(songs) do
        s.data = t.rand_bytes(s.bytes, 500 + i)
        disk.fs.files[s.id .. ".dfpwm"] = s.data
        man[#man + 1] = ('{"id":"%s","file":"%s.dfpwm","title":"%s","artist":"","album":"","bytes":%d,"disk":1}')
            :format(s.id, s.id, s.title, s.bytes)
    end
    disk.fs.files["songs.json"] = "[" .. table.concat(man, ",") .. "]"
    local chest = sim:make_chest("minecraft:chest_0", 27)
    chest.slots[1] = disk
    sim:make_drive("drive_0")

    local master = sim:add_computer({ id = 1, label = "master" })
    sim:write_file(master, "/startup.lua", t.master_src)
    sim:write_file(master, "/jukebox/config.lua", "{ autoplay = false, auto_update_speakers = false }")
    sim:attach(master, "top", sim:make_modem("top"))
    sim:attach_wired(master)

    local function add_speaker(id, autostart)
        local c = sim:add_computer({ id = id, label = "speaker-" .. id })
        sim:write_file(c, "/startup.lua", t.speaker_src)
        sim:attach(c, "back", sim:make_modem("back"))
        local sp = sim:make_speaker("top")
        sim:attach(c, "top", sp)
        c.autostart = autostart
        return c, sp
    end

    local _, ref = add_speaker(100, true)

    sim:start()
    check(sim:run_until(function()
        local db = sim:read_file(master, "/jukebox/library.db") or ""
        return db:find('"three"', 1, true) ~= nil
    end, 20000), "late-join world: master indexed the floppy")

    -- Start playback without the touch UI: the master resumes what it was playing when it reboots.
    local START_POS = 1000
    sim:write_file(master, "/jukebox/state.db", Sim.serialize({
        queue = { { id = "two" }, { id = "three" } }, history = {}, volume = 3, shuffle = false,
        repeat_mode = "off", autoplay = false, current = "one", pos = START_POS, was_playing = true,
    }))
    sim:boot(master)
    local t_play = sim.now
    local total_ms = (songs[1].bytes + songs[2].bytes + songs[3].bytes) / 6 - START_POS

    -- Late speakers: a fresh boot every 350 ms, from before the first chunk plays until past the end.
    local late = {}
    local id = 200
    for at = t_play + 100, t_play + 900 + total_ms, 350 do
        local c, sp = add_speaker(id, false)
        late[#late + 1] = { c = c, sp = sp, boot_at = at - at % 50, kind = "boot" }
        id = id + 1
    end
    -- Speakers that were playing when their chunk unloaded, then load again a moment later.
    local reloads = {}
    for _, at in ipairs({ 1450, 2800, 3900, 5600, 7250 }) do
        local c, sp = add_speaker(id, true)
        sim:boot(c)
        reloads[#reloads + 1] = { c = c, sp = sp, unload_at = t_play + at, boot_at = t_play + at + 650, kind = "reload" }
        id = id + 1
    end
    for _, r in ipairs(reloads) do late[#late + 1] = r end

    sim.on_tick = function(s)
        for _, l in ipairs(late) do
            if l.unload_at == s.now then
                -- Chunk unloads: the computer stops and the speaker goes quiet.
                l.c.alive = false
                l.sp.should_stop = true
                l.unloaded_after = #l.sp.timeline
            elseif l.boot_at == s.now then
                sim:boot(l.c)
            end
        end
    end
    sim:run_for(900 + total_ms + 1500)
    sim.on_tick = nil

    -- Reference: gapless from its first sample, and exactly the expected songs.
    local refpcm, ref_start, ref_end = {}, nil, nil
    local gapless = true
    for _, e in ipairs(ref.timeline) do
        if e.start then
            if ref_end and math.abs(e.start - ref_end) > 1e-6 then gapless = false end
            ref_start = ref_start or e.start
            ref_end = e.start + #e.pcm / SPM
            for i = 1, #e.pcm do refpcm[#refpcm + 1] = e.pcm[i] end
        end
    end
    local expect = {}
    local skip = START_POS * 6
    for i, s in ipairs(songs) do
        local pcm = t.ref_decoder()(i == 1 and s.data:sub(skip + 1) or s.data)
        for j = 1, #pcm do expect[#expect + 1] = pcm[j] end
    end
    local exact = #refpcm == #expect
    for i = 1, #expect do if refpcm[i] ~= expect[i] then exact = false; break end end
    check(gapless and exact, "late-join world: reference speaker played the queue gapless and bit-exact",
        ("%d samples, expected %d"):format(#refpcm, #expect))

    -- Compare every late speaker against the reference, sample by sample, at the same instant.
    local failures, joined, heard_nothing = {}, 0, 0
    for _, l in ipairs(late) do
        local first_audio, last_index, bad, mism = nil, nil, nil, 0
        local entries = {}
        for k, e in ipairs(l.sp.timeline) do
            if e.start and (not l.unloaded_after or k > l.unloaded_after) then entries[#entries + 1] = e end
        end
        for n, e in ipairs(entries) do
            local pos = (e.start - ref_start) * SPM
            if math.abs(pos - math.floor(pos + 0.5)) > 1e-6 then bad = ("chunk starts %.4f samples off the grid"):format(pos); break end
            pos = math.floor(pos + 0.5)
            -- A speaker starting from silence may lead with up to 25 ms of silence to land mid-tick.
            local lead = 0
            if n == 1 then
                while lead < #e.pcm and lead < 25 * SPM and e.pcm[lead + 1] == 0 do lead = lead + 1 end
                first_audio = e.start + lead / SPM
            end
            for i = lead + 1, #e.pcm do
                if refpcm[pos + i] ~= e.pcm[i] then mism = mism + 1 end
            end
            last_index = pos + #e.pcm
        end
        if not bad and mism > 0 then bad = ("%d samples differ from the reference"):format(mism) end
        if not bad then
            if first_audio then
                joined = joined + 1
                if first_audio > math.max(l.boot_at, ref_start) + LEAD_SLACK then
                    bad = ("started %.1f ms after booting"):format(first_audio - l.boot_at)
                elseif last_index ~= #refpcm then
                    bad = ("stopped at sample %d of %d"):format(last_index, #refpcm)
                end
            elseif l.boot_at + LEAD_SLACK < ref_end then
                bad = "never played"
            else
                heard_nothing = heard_nothing + 1
            end
        end
        if bad then
            failures[#failures + 1] = ("%s at %+.0f ms: %s"):format(l.kind, l.boot_at - ref_start, bad)
        end
    end
    check(#late >= 30 and joined >= 18, "late-join world: speakers joined at many points", ("%d of %d joined"):format(joined, #late))
    check(#failures == 0, "late-join world: every late speaker plays in step, sample-exact, through to the end",
        table.concat(failures, "; "))
end
