-- Test suite. Run from the repository root:  lua5.2 tests/run.lua
-- (Rebuilds dist/ first.)
package.path = "src/?.lua;tests/?.lua;" .. package.path

local failures, passes = 0, 0
local function check(cond, name, detail)
    if cond then
        passes = passes + 1
        print("  ok   " .. name)
    else
        failures = failures + 1
        print("  FAIL " .. name .. (detail and ("  -- " .. tostring(detail)) or ""))
    end
end

local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

-- Build first (generic dist only).
arg = { "--no-secret" }
dofile("tools/build.lua")

---------------------------------------------------------------------------
print("\n[unit] sha256 / hmac")
local sha = dofile("src/shared/sha256.lua")
check(sha.hex(sha.sha256("abc")) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "sha256('abc')")
check(sha.hex(sha.sha256("")) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "sha256('')")
check(sha.hex(sha.sha256(("a"):rep(1000))) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3", "sha256(1000 x 'a')")
check(sha.hex(sha.hmac("Jefe", "what do ya want for nothing?")) ==
    "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843", "hmac rfc4231 #2")
check(sha.hex(sha.hmac(("\170"):rep(131), "Test Using Larger Than Block-Size Key - Hash Key First")) ==
    "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54", "hmac rfc4231 #6 (long key)")

---------------------------------------------------------------------------
print("\n[unit] protocol")
local real_require = require
_G.require = function(n)
    if n == "shared.sha256" then return sha end
    return real_require(n)
end
local proto = dofile("src/shared/proto.lua")
local ctx = proto.derive("SECRETKEY")
local bad = proto.derive("OTHERKEY")
local msg = proto.encode(ctx, { "A", "sess1", 5, 1000, 1, 0, 1700, 300 }, "payload")
local f = proto.parse(msg)
check(f and f[1] == "A" and f.seq == 5 and f.t == 1000, "parse header")
check(proto.verify(ctx, msg), "verify genuine")
check(not proto.verify(bad, msg), "reject wrong key")
local tampered = { msg[1], msg[2], "payloaX", msg[4] }
check(not proto.verify(ctx, tampered), "reject tampered payload")
local tampered2 = { msg[1], msg[2]:gsub("1700", "1701"), msg[3], msg[4] }
check(not proto.verify(ctx, tampered2), "reject tampered header")
local g = proto.new_guard()
check(proto.fresh(g, f, 1000), "fresh first message")
proto.commit(g, f)
check(not proto.fresh(g, f, 1000), "reject replay (same seq)")
check(not proto.fresh(g, proto.parse(proto.encode(ctx, { "A", "sess0", 99, 900 }, "")), 1000), "reject older session")
check(proto.fresh(g, proto.parse(proto.encode(ctx, { "A", "sess2", 1, 1001 }, "")), 1001), "accept newer session")
check(not proto.fresh(g, proto.parse(proto.encode(ctx, { "A", "sess1", 6, 1000 }, "")), 1000 + proto.MAX_SKEW + 1), "reject stale timestamp")
check(ctx.channel ~= bad.channel and ctx.channel >= 1000 and ctx.channel < 61000, "channel derived from key")

---------------------------------------------------------------------------
-- Reference DFPWM decoder (transcribed from CC:Tweaked's cc.audio.dfpwm algorithm).
local function ref_decoder()
    local floor = math.floor
    local charge, strength, previous_bit = 0, 0, false
    local function predictor(current_bit)
        local target = current_bit and 127 or -128
        local next_charge = charge + floor((strength * (target - charge) + 512) / 1024)
        if next_charge == charge and next_charge ~= target then next_charge = next_charge + (current_bit and 1 or -1) end
        local z = current_bit == previous_bit and 1023 or 0
        local next_strength = strength
        if next_strength ~= z then next_strength = next_strength + (current_bit == previous_bit and 1 or -1) end
        if next_strength < 8 then next_strength = 8 end
        charge, strength, previous_bit = next_charge, next_strength, current_bit
        return charge
    end
    local low_pass, prev_charge, prev_bit = 0, 0, false
    return function(input)
        local out = {}
        for i = 1, #input do
            local b = input:byte(i)
            for _ = 1, 8 do
                local bit = b % 2 == 1
                local c = predictor(bit)
                local aj = c
                if bit ~= prev_bit then aj = floor((c + prev_charge + 1) / 2) end
                prev_charge, prev_bit = c, bit
                low_pass = low_pass + floor(((aj - low_pass) * 140 + 128) / 256)
                out[#out + 1] = low_pass
                b = floor(b / 2)
            end
        end
        return out
    end
end

---------------------------------------------------------------------------
print("\n[unit] dfpwm decoder state")
do
    local D = dofile("src/shared/dfpwm.lua")
    math.randomseed(4242)
    local parts = {}
    for i = 1, 3000 do parts[i] = string.char(math.random(0, 255)) end
    local data = table.concat(parts)
    local whole = ref_decoder()(data)
    local dec, get_state = D.decoder()
    local mine = dec(data)
    local same = #mine == #whole
    for i = 1, #whole do if mine[i] ~= whole[i] then same = false; break end end
    check(same, "decoder output matches cc.audio.dfpwm")
    local st = D.advance(D.INITIAL, data)
    check(table.concat(st, ",") == table.concat(get_state(), ","), "advance() reaches the same state as decoding")
    -- Start decoding at any byte using the state there: identical to decoding from the start.
    local ok = true
    for _, cut in ipairs({ 1, 7, 500, 1999, 2999 }) do
        local seeded = D.decoder(D.decode_state(D.encode_state(D.advance(D.INITIAL, data:sub(1, cut)))))(data:sub(cut + 1))
        for i = 1, #seeded do if seeded[i] ~= whole[cut * 8 + i] then ok = false; break end end
    end
    check(ok, "a decoder seeded with the state mid-stream matches one that heard everything")
    check(D.decode_state("") == nil and D.decode_state("1:2:3:4") == nil and D.decode_state("999:0:0:0") == nil
        and D.decode_state("a:b:c:d") == nil, "malformed decoder state is rejected")
end

---------------------------------------------------------------------------
print("\n[unit] shuffle: artists spread out, every song once per deck, survives a reboot")
do
    -- Run master/shuffle.lua against a fake library and an in-memory disk.
    local disk = {}
    local U = { DIR = "/jukebox" }
    U.shuffle = function(t)
        for i = #t, 2, -1 do local j = math.random(1, i); t[i], t[j] = t[j], t[i] end
        return t
    end
    U.save_table = function(p, t) disk[p] = t end
    U.load_table = function(p) return disk[p] end
    U.write_file = function(p, d) disk[p] = d end
    U.read_file = function(p) return disk[p] end
    local Lib = { songs = {}, by_id = {}, version = 1 }
    local function add_song(id, artist)
        local s = { id = id, artist = artist }
        Lib.songs[#Lib.songs + 1] = s; Lib.by_id[id] = s; Lib.version = Lib.version + 1
    end
    for a = 1, 4 do for n = 1, 10 do add_song(("a%d-%d"):format(a, n), "Artist " .. a) end end
    for n = 1, 5 do add_song("solo" .. n, "") end -- unknown artist
    local function load_shuffle()
        package.loaded["master.util"], package.loaded["master.library"] = U, Lib
        package.loaded["master.shuffle"] = nil
        local S = require("master.shuffle")
        package.loaded["master.util"], package.loaded["master.library"] = nil, nil
        return S
    end
    local S = load_shuffle()
    math.randomseed(42)

    -- Same-artist neighbours: pure random averages ~6.9 for this library; spread should be near 0.
    local function clumps(list)
        local n = 0
        for i = 2, #list do
            if list[i].artist ~= "" and list[i].artist == list[i - 1].artist then n = n + 1 end
        end
        return n
    end
    local total, total_random = 0, 0
    for _ = 1, 50 do
        total = total + clumps(S.spread(Lib.songs, function(x) return x.artist end))
        local r = {}
        for i, x in ipairs(Lib.songs) do r[i] = x end
        total_random = total_random + clumps(U.shuffle(r))
    end
    check(total / 50 < 1.5 and total_random / 50 > 4, "same-artist songs are spread apart",
        ("spread %.2f vs random %.2f neighbours"):format(total / 50, total_random / 50))

    S.load()
    local seen, dups, order = {}, 0, {}
    for i = 1, 20 do
        local s = S.next()
        if seen[s.id] then dups = dups + 1 end
        seen[s.id] = true; order[i] = s.id
    end
    local nxt = S.peek().id
    -- "Reboot": a fresh module reading the saved deck carries on where it left off.
    S = load_shuffle(); S.load()
    check(S.peek().id == nxt, "the deck survives a reboot", nxt .. " vs " .. S.peek().id)
    add_song("new-song", "Newcomer")
    local got_new = false
    for _ = 21, #Lib.songs do
        local s = S.next()
        if seen[s.id] then dups = dups + 1 end
        seen[s.id] = true
        if s.id == "new-song" then got_new = true end
    end
    local all = 0
    for _ in pairs(seen) do all = all + 1 end
    check(dups == 0 and all == #Lib.songs, "every song plays once before any repeats", ("%d dups, %d/%d"):format(dups, all, #Lib.songs))
    check(got_new, "a song added mid-deck is dealt in this deck")
    local played, total_n = S.progress()
    check(played == total_n, "deck progress counts every song", played .. "/" .. total_n)
    local again = S.next()
    check(again and again.id ~= order[#order], "a new deck starts once the old one runs out")
    -- Skips the song that is playing right now.
    local p = S.peek()
    check(S.peek(p.id).id ~= p.id, "never deals the song that is already playing")
end

---------------------------------------------------------------------------
print("\n[unit] song file names: artist, title and duplicates")
do
    for _, m in ipairs({ "master.util", "master.library", "master.changer", "master.ingest" }) do package.loaded[m] = nil end
    local Lib = require("master.library")
    local Ing = require("master.ingest")
    local cases = {
        { "Daft Punk__One More Time.dfpwm", "Daft Punk", "One More Time" },
        { "Daft Punk__One More Time - Remix.dfpwm", "Daft Punk", "One More Time - Remix" },
        { "Simon - Garfunkel__The Boxer - Live.dfpwm", "Simon - Garfunkel", "The Boxer - Live" },
        { "Jay-Z__99 Problems.dfpwm", "Jay-Z", "99 Problems" },
        { "Daft Punk - One More Time - Remix.dfpwm", "Daft Punk", "One More Time - Remix" },
        { "a-ha - Take On Me.dfpwm", "a-ha", "Take On Me" },
        { "Take-Off.dfpwm", "", "Take-Off" },
        { "Just A Title.dfpwm", "", "Just A Title" },
        { "delta_track.dfpwm", "", "delta track" },
        { "Beyonc\233__Halo.DFPWM", "Beyonc\233", "Halo" },
    }
    for _, c in ipairs(cases) do
        local t, a = Lib.parse_filename(c[1])
        check(a == c[2] and t == c[3], "file name " .. c[1], ("artist %q, title %q"):format(a, t))
    end
    -- Names the converter writes (tools/convert/test.sh checks it produces exactly these).
    local written = {
        { "__Song - Part 2.dfpwm", "", "Song - Part 2" },
        { "Beyonc\233__Halo.dfpwm", "Beyonc\233", "Halo" },
        { "Weird Artist__Under score.dfpwm", "Weird Artist", "Under score" },
    }
    for _, c in ipairs(written) do
        local t, a = Lib.parse_filename(c[1])
        check(a == c[2] and t == c[3], "converter name " .. c[1], ("artist %q, title %q"):format(a, t))
    end
    check(Ing.safe_name('AC/DC: "Back" <In> Black?.dfpwm') == "ACDC Back In Black.dfpwm", "unsafe characters dropped",
        Ing.safe_name('AC/DC: "Back" <In> Black?.dfpwm'))
    check(Lib.song_key("Daft Punk", "One More Time") == Lib.song_key("daft punk", "One more time!"),
        "duplicate check ignores case and punctuation")
    check(Lib.song_key("Daft Punk", "One More Time") ~= Lib.song_key("Daft Punk", "One More Time (Live)"),
        "a live version is not a duplicate")
    for _, m in ipairs({ "master.util", "master.library", "master.changer", "master.ingest" }) do package.loaded[m] = nil end
end

local function rand_bytes(n, seed)
    math.randomseed(seed)
    local t = {}
    -- Smooth-ish random walk so the audio isn't pure noise (not that it matters).
    for i = 1, n do t[i] = string.char(math.random(0, 255)) end
    return table.concat(t)
end

---------------------------------------------------------------------------
print("\n[integration] simulated world")
local Sim = require("sim")
local sim = Sim.new()

local KEY = "TESTKEY23456789ABCDE"
local master_src = read("dist/jukebox.lua")
master_src = master_src:gsub('"@@MASTER_SECRET@@"', '"' .. KEY .. '"', 1)
local speaker_generic = read("dist/speaker.lua")
local speaker_baked = speaker_generic:gsub('"@@SECRET@@"', '"' .. KEY .. '"', 1)
local current_build = speaker_generic:match('local BUILD = "(%w+)"')
check(current_build and #current_build == 8, "speaker build id embedded", current_build)

-- Songs: the file name is the only metadata.
local songs = {
    { file = "Ann Artist__Alpha Song.dfpwm", bytes = 21000 },
    { file = "Bob Band__Bravo Tune.dfpwm", bytes = 31500 },
    { file = "Cy - Charlie Groove.dfpwm", bytes = 13203 },   -- named by hand
    { file = "delta_track.dfpwm", bytes = 24000 },           -- no artist
}
for i, s in ipairs(songs) do s.data = rand_bytes(s.bytes, 1000 + i) end

local disk1 = sim:new_disk("jb-001"); disk1.id = 101
disk1.fs.files[songs[1].file] = songs[1].data
disk1.fs.files[songs[2].file] = songs[2].data
local disk2 = sim:new_disk(nil); disk2.id = 102 -- unlabelled
disk2.fs.files[songs[3].file] = songs[3].data
local disk3 = sim:new_disk(nil); disk3.id = 103 -- unlabelled
disk3.fs.files[songs[4].file] = songs[4].data
local blank1, blank2 = sim:new_disk(nil), sim:new_disk(nil)
-- Small floppies so the upload test has to spread songs over several (the master keeps 64 KiB free).
disk1.fs.capacity, disk2.fs.capacity, disk3.fs.capacity = 140000, 85000, 120000

local chest = sim:make_chest("minecraft:chest_0", 27)
chest.slots[1], chest.slots[2], chest.slots[3], chest.slots[5], chest.slots[6] = disk1, disk2, disk3, blank1, blank2
local drive0 = sim:make_drive("drive_0")
local drive1 = sim:make_drive("drive_1")

local master = sim:add_computer({ id = 1, label = "master", pos = { 0, 64, 0 } })
sim:write_file(master, "/startup.lua", master_src)
sim:write_file(master, "/jukebox/config.lua", "{ autoplay = false }")
local master_modem = sim:make_modem("top")
sim:attach(master, "top", master_modem)
local mon = sim:make_monitor("monitor_0", 82, 40)
sim:attach(master, "monitor_0", mon)
sim:attach_wired(master)

local function add_speaker(id, nspk, src, autostart)
    local c = sim:add_computer({ id = id, label = "speaker-" .. id })
    sim:write_file(c, "/startup.lua", src)
    sim:attach(c, "back", sim:make_modem("back"))
    local sps = {}
    for i = 1, nspk do
        local sp = sim:make_speaker(i == 1 and "top" or "left")
        sim:attach(c, sp.name, sp)
        sps[i] = sp
    end
    c.autostart = autostart
    return c, sps
end

local spk1, sp1 = add_speaker(11, 1, speaker_baked)
spk1.pos, spk1.gps_pos = { 30, 64, -40 }, { 30, 64, -40 } -- has a GPS fix, 50 blocks from the master
local spk2, sp2 = add_speaker(12, 2, speaker_baked)
local spk3, sp3 = add_speaker(13, 1, speaker_baked, false)           -- boots late
local spk4, sp4 = add_speaker(14, 1, speaker_generic)                 -- uses a key file
sim:write_file(spk4, "/.jukebox/key", "test-key2-3456-789a-bcde")    -- normalised to KEY
local old = speaker_baked:gsub('local BUILD = "%w+"', 'local BUILD = "oldbuild"', 1)
local spk5, sp5 = add_speaker(15, 1, old)                              -- outdated build -> OTA update

local attacker = sim:add_computer({ id = 66, label = "griefer" })
local evil_modem = sim:make_modem("top")
sim:attach(attacker, "top", evil_modem)
attacker.program = function() while true do coroutine.yield() end end

local captured = {}
sim.on_transmit = function(owner, ch, reply, payload)
    if owner == master and type(payload) == "table" and payload[1] == "JBX1" then
        captured[#captured + 1] = { ch = ch, payload = payload, at = sim.now }
    end
end

sim.strict = false
sim:start()

local function mon_has(text) return Sim.find_text(mon, text) ~= nil end
local function touch_text(text, dx)
    sim:run_until(function() return Sim.find_text(mon, text) ~= nil end, 1000) -- e.g. a sheet sliding in
    local x, y = Sim.find_text(mon, text)
    assert(x, "text not on monitor: " .. text)
    sim:queue(master, "monitor_touch", "monitor_0", x + (dx or 0), y)
    sim:run_for(150) -- the UI shows the press for a moment, then acts
end
-- Number shown next to a sidebar entry ("Up Next   3"), or nil.
local function side_count(label)
    for y = 1, mon.h do
        local n = mon.rows[y]:match(label .. "%s+(%d+)")
        if n then return tonumber(n) end
    end
end
local PLAY, PAUSE = "    \16    ", "   ||   "

check(sim:run_until(function() return mon_has("4 songs on 3 floppies") end, 20000), "master scanned 3 floppies, 4 songs",
    master.crash or table.concat(mon.rows, "\n"):sub(1, 400))
check(disk2.label == "jb-002" and disk3.label == "jb-003", "unlabelled floppies get the next free labels",
    tostring(disk2.label) .. " " .. tostring(disk3.label))
check(mon_has("Charlie Groove") and mon_has("Cy"), "artist and title from the file name")
check(mon_has("delta track"), "underscores in a file name become spaces")

check(sim:run_until(function() return side_count("Speakers") == 4 end, 15000), "master discovered speakers automatically",
    side_count("Speakers"))

-- Queue up: play Alpha now, then queue Bravo, Charlie, delta.
touch_text("Alpha Song"); touch_text("Play Now")
local play_tapped = sim.now -- Play Now ran ~50 ms before this
touch_text("Bravo Tune"); touch_text("Add to Up Next")
touch_text("Charlie Groove"); touch_text("Add to Up Next")
touch_text("delta track"); touch_text("Add to Up Next")
check(side_count("Up Next") == 3, "queue has 3 songs via touch UI", side_count("Up Next"))

-- Late joiner boots ~6.6 seconds after Play Now. Any offset works (tests/late_join.lua sweeps them);
-- this one joins in the middle of a song.
sim:run_for(play_tapped + 6550 - sim.now)
sim:boot(spk3)

-- Attacks while playing
local forged_at, replay_at = sim.now + 1000, sim.now + 2000
sim.on_tick = function(s)
    if s.now == forged_at then
        local ch = captured[#captured].ch
        local hdr = ("A|evil|999999|%d|1|0|%d|300"):format(s:epoch(), s:epoch() + 200)
        evil_modem.methods.transmit(ch, ch, { "JBX1", hdr, rand_bytes(6000, 666), ("\0"):rep(16) })
        local real = captured[#captured].payload
        evil_modem.methods.transmit(ch, ch, { real[1], real[2], rand_bytes(#real[3], 667), real[4] })
    elseif s.now == replay_at then
        for i = #captured - 3, #captured do
            local c = captured[i]
            evil_modem.methods.transmit(c.ch, c.ch, c.payload)
        end
    end
end

local total_ms = 0
for _, s in ipairs(songs) do total_ms = total_ms + s.bytes / 6 end
check(sim:run_until(function() return mon_has("Not Playing") and sim.now > 30000 end, 60000), "played through the whole queue")
sim.on_tick = nil

-- Reference audio: each song decoded with a fresh decoder, back to back.
local reference = {}
for _, s in ipairs(songs) do
    local pcm = ref_decoder()(s.data)
    for i = 1, #pcm do reference[#reference + 1] = pcm[i] end
end

local function flatten(sp)
    local out, starts = {}, {}
    local first, prev_end
    local contiguous = true
    for _, e in ipairs(sp.timeline) do
        if e.start then
            first = first or e.start
            if prev_end and math.abs(e.start - prev_end) > 1e-6 then contiguous = false end
            prev_end = e.start + #e.pcm / 48
            starts[#starts + 1] = e.start
            for i = 1, #e.pcm do out[#out + 1] = e.pcm[i] end
        end
    end
    return out, first, contiguous, starts
end

local a1, start1, contig1, starts1 = flatten(sp1[1])
local same = #a1 == #reference
local first_diff
for i = 1, math.min(#a1, #reference) do if a1[i] ~= reference[i] then same = false; first_diff = i; break end end
check(same, "speaker 1 played every song bit-exact and in order", ("len %d vs %d, first diff at %s"):format(#a1, #reference, tostring(first_diff)))
check(contig1, "playback was gapless across songs and floppy swaps")
local first_audio
for _, e in ipairs(sp1[1].timeline) do if e.start then first_audio = e; break end end
check(first_audio and first_audio.vol == 3, "speakers play at max volume (3)", first_audio and first_audio.vol)

local a2, start2, _, starts2 = flatten(sp2[1])
local a2b, start2b = flatten(sp2[2])
local sync = start1 == start2 and start2 == start2b and #a2 == #a1 and #a2b == #a1
for i = 1, #starts1 do if starts1[i] ~= starts2[i] then sync = false end end
check(sync, "speakers on different computers start every chunk on the same tick", ("%s %s %s"):format(start1, start2, start2b))

-- Late joiner: compare against speaker 1 at the same absolute time.
local a3, start3 = flatten(sp3[1])
local offset = math.floor((start3 - start1) * 48 + 0.5)
local mism, cmp = 0, 0
for i = 1, #a3 do
    local j = i + offset
    if a1[j] then
        cmp = cmp + 1
        if a1[j] ~= a3[i] then mism = mism + 1 end
    end
end
check(start3 and start3 > start1 + 6000, "late speaker joined mid-song", start3 and (start3 - start1))
check(cmp > 48000 and mism == 0, "late speaker is sample-aligned with the others",
    ("compared %d samples, %d mismatched"):format(cmp, mism))

local a4 = flatten(sp4[1])
check(#a4 == #a1, "speaker with key file (generic build) plays too", #a4)
check(spk5.boots == 2, "outdated speaker received a signed OTA update and rebooted", spk5.boots)
local new_src = sim:read_file(spk5, "/startup.lua")
check(new_src:find('local BUILD = "' .. current_build .. '"', 1, true) ~= nil, "OTA installed the current build")
check(new_src:find('"' .. KEY .. '"', 1, true) ~= nil, "OTA update kept the speaker's own key")
local ota_leaked = false
for _, c in ipairs(captured) do if c.payload[3]:find(KEY, 1, true) then ota_leaked = true end end
check(not ota_leaked, "the key never went over the air")
local a5 = flatten(sp5[1])
check(#a5 > 48000 * 5, "updated speaker plays after reboot", #a5)
check(not a1.forged, "forged/replayed/tampered packets were ignored (audio stayed bit-exact)")

local audio_s = #a1 / 48000
print(("  info speaker CPU: %.1f ms per second of audio (host Lua); master %.1f ms/s"):format(
    spk1.cpu * 1000 / (sim.now / 1000), master.cpu * 1000 / (sim.now / 1000)))

-- Floppy swapping happened: all three disks went through a drive.
check(disk1.id and disk2.id and disk3.id, "every floppy was mounted at some point")

---------------------------------------------------------------------------
print("\n[integration] late joiners at many points in a song")
dofile("tests/late_join.lua")({ check = check, Sim = Sim, master_src = master_src, speaker_src = speaker_baked,
    ref_decoder = ref_decoder, rand_bytes = rand_bytes })

print("\n[integration] speakers stay on the master's timeline through lag spikes and tick races")
dofile("tests/server_timing.lua")({ check = check, Sim = Sim, master_src = master_src, speaker_src = speaker_baked,
    ref_decoder = ref_decoder, rand_bytes = rand_bytes })

print("\n[integration] speakers whose chunk just loaded sound in step to players")
dofile("tests/chunk_load.lua")({ check = check, Sim = Sim, master_src = master_src, speaker_src = speaker_baked,
    ref_decoder = ref_decoder, rand_bytes = rand_bytes })

---------------------------------------------------------------------------
print("\n[integration] uploads: drop .dfpwm files and the master files them away")
local function handle(name, data)
    local pos = 1
    return {
        getName = function() return name end,
        read = function(n) if pos > #data then return nil end local s = data:sub(pos, pos + n - 1); pos = pos + #s; return s end,
        readAll = function() local s = data:sub(pos); pos = #data + 1; return s end,
        seek = function(w, o) o = o or 0; if w == "set" then pos = o + 1 elseif w == "end" then pos = #data + o + 1 end; return pos - 1 end,
        close = function() end,
    }
end
local function drop(list)
    local files = {}
    for i, f in ipairs(list) do files[i] = handle(f[1], f[2]) end
    sim:queue(master, "file_transfer", { getFiles = function() return files end })
end
local function staged()
    local n = 0
    for k in pairs(master.root.files) do if k:match("^upload/") then n = n + 1 end end
    return n
end
local function holder(name)
    for _, d in ipairs({ disk1, disk2, disk3, blank1, blank2 }) do
        if d.fs.files[name] then return d end
    end
end
local echo = { title = "Echo Ending", data = rand_bytes(9000, 77) }
local foxtrot = rand_bytes(15000, 78)
local golf = rand_bytes(12000, 79)
local hotel = rand_bytes(6000, 80)
drop({
    { "Eve__Echo Ending.dfpwm", echo.data },                  -- what the converter writes
    { "Foo Fighters - Bar - Remix.dfpwm", foxtrot },          -- named by hand, hyphen in the title
    { "Simon - Garfunkel__Song - Live.dfpwm", golf },         -- hyphens in the artist and the title
    { "Hal__Hotel Room.dfpwm", hotel },
    { "Ann Artist__Alpha Song.dfpwm", rand_bytes(5000, 81) }, -- already in the library
    { "Eve - Echo Ending.dfpwm", rand_bytes(9000, 82) },      -- same song twice in one drop
})
check(sim:run_until(function() return mon_has("8 songs on 4 floppies") end, 30000), "four new songs filed, duplicates skipped",
    table.concat(mon.rows, "\n"):sub(1, 600))
local d_fox, d_golf, d_echo, d_hotel = holder("Foo Fighters - Bar - Remix.dfpwm"), holder("Simon - Garfunkel__Song - Live.dfpwm"),
    holder("Eve__Echo Ending.dfpwm"), holder("Hal__Hotel Room.dfpwm")
check(d_fox == disk1, "the biggest song went onto the fullest floppy with room", d_fox and d_fox.label)
check(d_golf == disk3 and d_echo == disk3, "the next songs went onto the next fullest floppy",
    (d_golf and d_golf.label or "-") .. " " .. (d_echo and d_echo.label or "-"))
check(d_hotel and d_hotel.label == "jb-004" and (d_hotel == blank1 or d_hotel == blank2),
    "a blank floppy from the chest became jb-004 when nothing else had room", d_hotel and d_hotel.label)
check(d_echo and d_echo.fs.files["Eve__Echo Ending.dfpwm"] == echo.data, "file written intact")
check(disk1.fs.files[songs[1].file] == songs[1].data and not holder("Eve - Echo Ending.dfpwm"), "duplicates were not written")
check(staged() == 0, "nothing left in /upload")
check(mon_has("Bar - Remix") and mon_has("Song - Live") and mon_has("Hotel Room"), "titles keep their hyphens")
check(mon_has("Simon - Garfunkel") and mon_has("Foo Fighters"), "artists parsed")

-- No room anywhere: the song waits in /upload until a blank floppy shows up.
local spare = blank1.label and blank2 or blank1
spare.fs.capacity = 20000 -- too small for anything
d_hotel.fs.capacity = 20000
local india = rand_bytes(30000, 83)
drop({ { "Ivy__Long Song.dfpwm", india } })
check(sim:run_until(function() return mon_has("1 song") and mon_has("waiting:") end, 20000), "a song that fits nowhere waits in /upload",
    table.concat(mon.rows, "\n"):sub(1, 600))
check(staged() == 1, "it is kept on the master meanwhile")
local fresh = sim:new_disk(nil)
chest.slots[20] = fresh
for ch in ("upload"):gmatch(".") do sim:queue(master, "char", ch) end
sim:queue(master, "key", 257)
check(sim:run_until(function() return fresh.fs.files["Ivy__Long Song.dfpwm"] == india end, 20000),
    "after adding a blank floppy, 'upload' files it", fresh.label)
check(staged() == 0 and sim:run_until(function() return mon_has("9 songs on") end, 5000), "and indexes it")

---------------------------------------------------------------------------
print("\n[integration] transport controls")
touch_text("Echo Ending"); touch_text("Play Now")
check(sim:run_until(function() return mon_has(PAUSE) end, 5000), "play from imported floppy")
sim:run_for(800)
local before = #sp1[1].timeline
touch_text(PAUSE, 3)
sim:run_for(2500)
local stopped = false
for i = before + 1, #sp1[1].timeline do if sp1[1].timeline[i].stop then stopped = true end end
check(stopped and mon_has(PLAY), "pause stops every speaker")
local n_paused = #sp1[1].timeline
sim:run_for(1500)
check(#sp1[1].timeline == n_paused, "no audio while paused")
touch_text(PLAY, 4)
check(sim:run_until(function() return #sp1[1].timeline > n_paused end, 3000), "resume restarts audio")

---------------------------------------------------------------------------
print("\n[integration] speaker details: GPS, distance, rename, typed location")
local function tap_key(ch)
    -- Keyboard keys are drawn as " c  " (label one cell in from the key's left edge).
    local x, y = Sim.find_text(mon, " " .. ch .. "  ")
    assert(x, "key not on monitor: " .. ch)
    sim:queue(master, "monitor_touch", "monitor_0", x + 1, y)
    sim:run_for(150)
end
touch_text("Speakers")
check(mon_has("30, 64, -40"), "speaker list shows the GPS position")
touch_text("speaker-11")
check(mon_has("30, 64, -40  (GPS)"), "detail screen shows the GPS position")
check(mon_has("50 blocks from the master"), "detail screen shows the distance to the master")
touch_text("Rename")
for _ = 1, 2 do touch_text("\27") end
tap_key("x"); tap_key("y")
touch_text("Save")
check(sim:run_until(function() return spk1.label == "speaker-xy" end, 3000), "rename on the monitor relabels the speaker computer", spk1.label)
check(sim:run_until(function() return mon_has("speaker-xy") end, 7000), "new name shows on the monitor")
touch_text("All Speakers")
touch_text("speaker-12")
check(mon_has("Unknown - tap to set"), "speaker without GPS has no position")
touch_text("Unknown - tap to set")
for _, k in ipairs({ "5", "space", "6", "space", "-", "7" }) do
    if k == "space" or k == "-" then touch_text(k == "space" and "space" or "   -   ") else tap_key(k) end
end
touch_text("Save")
check(mon_has("5, 6, -7  (set by hand)"), "typed location is saved and shown")

print("\n[integration] typed commands on the master's own screen")
do
    local function type_line(text)
        for ch in text:gmatch(".") do sim:queue(master, "char", ch) end
        sim:queue(master, "key", 257) -- enter
        sim:run_for(300)
    end
    local function said(text)
        for i = #master.output, math.max(1, #master.output - 400), -1 do
            if master.output[i]:find(text, 1, true) then return true end
        end
        return false
    end
    type_line("help")
    check(said("rename <spk> <name>"), "help lists the commands")
    type_line("speakers")
    check(said("#12  speaker-12") and said("5, 6, -7 (by hand)"), "speakers lists IDs and positions")
    type_line("rename 12 Back Porch")
    check(sim:run_until(function() return spk2.label == "Back Porch" end, 3000), "rename <id> <name> relabels the speaker", spk2.label)
    type_line('rename "back porch" Porch')
    check(sim:run_until(function() return spk2.label == "Porch" end, 3000), "speakers can be named by their (quoted) name", spk2.label)
    type_line("mute porch")
    check(said("Muted Porch"), "mute by part of a name")
    type_line("vol porch 50")
    check(said("Porch volume 50%"), "per-speaker volume")
    type_line("unmute all")
    check(said("Unmuted Porch") and said("Unmuted speaker-xy"), "unmute all")
    type_line("pos 13 1 2 3")
    check(said("speaker-13 is at 1, 2, 3"), "typed position")
    type_line("rename nobody X")
    check(said('No speaker called "nobody"'), "unknown speaker is reported")
    -- Tab completes command names.
    for ch in ("ren"):gmatch(".") do sim:queue(master, "char", ch) end
    sim:queue(master, "key", 258)
    sim:run_for(100)
    check(said("> rename "), "tab completes a command name")
    sim:queue(master, "key", 259); for _ = 1, 7 do sim:queue(master, "key", 259) end -- clear the line
    sim:run_for(100)
    type_line("find tune")
    check(said("1  Bravo Tune - Bob Band"), "find lists numbered matches")
    type_line("add 1")
    type_line("next charlie")
    type_line("queue")
    -- Adding to an empty queue while stopped starts playing it, so Bravo plays and Charlie waits.
    check(said("Up Next (1):") and said("1  Charlie Groove"), "add / next / queue")
    type_line("play 1")
    check(sim:run_until(function() return mon_has("Charlie Groove") and mon_has(PAUSE) end, 3000), "play <n> from the queue list")
    check(side_count("Up Next") == nil, "playing from the queue list takes it out of Up Next", side_count("Up Next"))
    type_line("vol 40")
    check(said("Volume 40%"), "master volume in percent")
    type_line("status")
    check(said("Playing: Charlie Groove - Cy"), "status shows what is playing")
    type_line("stop")
    type_line("frobnicate")
    check(said('Unknown command "frobnicate"'), "unknown command is reported")
    type_line("key set")
    check(said("Usage: key  |  key set <key>"), "key set without a key shows the usage")
    type_line("key set ZZZZ-YYYY-XXXX")
    check(said("has its key built in"), "a master with a built-in key refuses key set")
    check(sim:read_file(master, "/jukebox/secret") == KEY and master.boots == 1, "and keeps its key")
    check(master.alive and not master.crash, "master still running", master.crash)
end

print("\n[integration] speaker setup only keeps a key the master answers to")
do
    local function out_has(c, text)
        for _, l in ipairs(c.output) do if l:find(text, 1, true) then return true end end
        return false
    end
    local pretty = KEY:gsub("(%w%w%w%w%w)", "%1-"):gsub("%-$", ""):lower()
    local spk = add_speaker(21, 1, speaker_generic)
    spk.input = { "abc", "WRONGKEY99", "", pretty }
    sim:boot(spk)
    check(sim:run_until(function() return out_has(spk, "Too short") end, 1000), "a too-short key is refused")
    check(sim:run_until(function() return out_has(spk, "Didn't hear the master") end, 15000),
        "a wrong key is refused after listening for the master")
    check(sim:read_file(spk, "/.jukebox/key") == nil, "and not saved")
    check(sim:run_until(function() return out_has(spk, "Found the master") end, 40000), "the right key is heard")
    check(sim:read_file(spk, "/.jukebox/key") == KEY, "and saved", sim:read_file(spk, "/.jukebox/key"))
    check(sim:run_until(function()
        for _, l in ipairs(master.output) do if l:find("New speaker #21", 1, true) then return true end end
    end, 8000), "the new speaker checks in with the master")

    local lone = sim:add_computer({ id = 22, label = "no-modem" })
    sim:write_file(lone, "/startup.lua", speaker_generic)
    lone.input = { KEY }
    sim:boot(lone)
    check(sim:run_until(function() return out_has(lone, "can't be checked") end, 1000) and
        sim:read_file(lone, "/.jukebox/key") == KEY, "with no modem the key is saved unchecked")
end

print("\n[integration] 6x4 monitor (61x26): every screen reachable")
do
    local sim3 = Sim.new()
    local disk = sim3:new_disk("jb-001"); disk.id = 301
    local list = {}
    for i = 1, 20 do
        list[i] = ("Band %d__Song %02d.dfpwm"):format(i % 4, i)
        disk.fs.files[list[i]] = ("\170"):rep(60000)
    end
    local ch = sim3:make_chest("minecraft:chest_0", 27); ch.slots[1] = disk
    sim3:make_drive("drive_0")
    local m3 = sim3:add_computer({ id = 1 })
    sim3:write_file(m3, "/startup.lua", master_src)
    sim3:write_file(m3, "/jukebox/config.lua", "{ autoplay = false }")
    sim3:attach(m3, "top", sim3:make_modem("top"))
    local mon3 = sim3:make_monitor("monitor_0", 61, 26)
    sim3:attach(m3, "monitor_0", mon3)
    sim3:attach_wired(m3)
    local sp = sim3:add_computer({ id = 21, label = "porch" })
    sim3:write_file(sp, "/startup.lua", speaker_baked)
    sim3:attach(sp, "back", sim3:make_modem("back"))
    local spk = sim3:make_speaker("top"); sim3:attach(sp, "top", spk)
    sim3:start()
    local function has(t) return Sim.find_text(mon3, t) ~= nil end
    local function tap(t, dx)
        sim3:run_until(function() return has(t) end, 1000)
        local x, y = Sim.find_text(mon3, t)
        assert(x, "not on the 61x26 monitor: " .. t .. "\n" .. table.concat(mon3.rows, "\n"))
        sim3:queue(m3, "monitor_touch", "monitor_0", x + (dx or 0), y)
        sim3:run_for(150)
    end
    check(sim3:run_until(function() return has("20 songs on 1 floppies") end, 20000), "6x4: library loads",
        table.concat(mon3.rows, "\n"))
    check(has("1/3") and has("Song 01") and not has("Song 08"), "6x4: library shows 7 songs a page with a pager")
    tap("\31")
    check(has("2/3") and has("Song 08"), "6x4: page down")
    check(sim3:run_until(function() return has("Speakers 1") end, 15000), "6x4: Speakers tab in the sidebar")
    tap("Speakers 1")
    tap("porch")
    check(has("Back") and has("Rename") and has("Forget"), "6x4: speaker detail screen fits")
    tap("Rename")
    check(has("Save") and has("shift") and has("space"), "6x4: rename keyboard fits")
    tap("Cancel")
    tap("Search")
    check(has("All Songs") and has("Song 01"), "6x4: search shows results under the keyboard")
    tap("Library"); tap("Song 08"); tap("Play Now")
    check(sim3:run_until(function() return has("||") end, 3000), "6x4: play from the action sheet; bar shows pause")
    check(has("Shuffle") and has("Repeat") and has(" + "), "6x4: shuffle, repeat and volume in the bar")
    check(m3.alive and not m3.crash, "6x4: no crash", m3.crash)
end

print("\n[integration] deleting songs")
do
    local sim5 = Sim.new()
    local d1 = sim5:new_disk("jb-001"); d1.id = 501
    local d2 = sim5:new_disk("jb-002"); d2.id = 502
    local d3 = sim5:new_disk("jb-003"); d3.id = 503
    local function put(d, name, secs) d.fs.files[name] = ("\170"):rep(6000 * secs) end
    put(d1, "Ann__Alpha.dfpwm", 30); put(d1, "Bob__Bravo.dfpwm", 30); put(d1, "Cy__Charlie.dfpwm", 30)
    put(d1, "Dee__Delta.dfpwm", 30)
    put(d2, "Eve__Echo.dfpwm", 30)
    put(d3, "Fay__Foxtrot.dfpwm", 30)
    local ch = sim5:make_chest("minecraft:chest_0", 27); ch.slots[1], ch.slots[2], ch.slots[3] = d1, d2, d3
    sim5:make_drive("drive_0"); sim5:make_drive("drive_1")
    local m5 = sim5:add_computer({ id = 1 })
    sim5:write_file(m5, "/startup.lua", master_src)
    sim5:write_file(m5, "/jukebox/config.lua", "{ autoplay = false }")
    sim5:attach(m5, "top", sim5:make_modem("top"))
    local mon5 = sim5:make_monitor("monitor_0", 82, 40)
    sim5:attach(m5, "monitor_0", mon5)
    sim5:attach_wired(m5)
    local sp = sim5:add_computer({ id = 51 })
    sim5:write_file(sp, "/startup.lua", speaker_baked)
    sim5:attach(sp, "back", sim5:make_modem("back"))
    local spk = sim5:make_speaker("top"); sim5:attach(sp, "top", spk)
    sim5:start()
    local function has(t) return Sim.find_text(mon5, t) ~= nil end
    local function screen() return table.concat(mon5.rows, "\n") end
    local function tap(t, dx)
        sim5:run_until(function() return has(t) end, 1000)
        local x, y = Sim.find_text(mon5, t)
        assert(x, "not on the monitor: " .. t .. "\n" .. screen())
        sim5:queue(m5, "monitor_touch", "monitor_0", x + (dx or 0), y)
        sim5:run_for(150)
    end
    -- The now-playing bar is the bottom 8 rows.
    local function bar_has(t)
        for y = mon5.h - 7, mon5.h do if mon5.rows[y]:find(t, 1, true) then return true end end
        return false
    end
    local function out_has(t)
        for i = #m5.output, math.max(1, #m5.output - 60), -1 do
            if m5.output[i]:find(t, 1, true) then return true end
        end
        return false
    end
    local function type_line(text)
        for c in text:gmatch(".") do sim5:queue(m5, "char", c) end
        sim5:queue(m5, "key", 257)
        sim5:run_for(300)
    end
    check(sim5:run_until(function() return has("6 songs on 3 floppies") end, 20000), "delete: library loads", screen())

    -- A song nobody is listening to, on a floppy in the chest.
    tap("Echo"); tap("Delete Song")
    sim5:run_for(300) -- the dialog slides in
    check(has("Delete this song?") and has("floppy jb-002") and has("This can't be undone."),
        "delete: asks first, naming the floppy", screen())
    tap("Cancel")
    check(not has("Delete this song?") and has("Echo") and d2.fs.files["Eve__Echo.dfpwm"],
        "delete: Cancel keeps the song")
    tap("Echo"); tap("Delete Song"); tap("Delete  ")
    check(sim5:run_until(function() return has("5 songs on 3 floppies") end, 5000), "delete: the library drops it",
        screen())
    check(sim5:run_until(function() return d2.fs.files["Eve__Echo.dfpwm"] == nil end, 5000),
        "delete: the file is erased from its floppy")
    check(sim5:run_until(function() return has("Deleted Echo") end, 2000), "delete: says it's done", screen())

    -- The song that is playing: the music moves on to the next one.
    tap("Alpha"); tap("Play Now")
    check(sim5:run_until(function() return bar_has("Alpha") and has(PAUSE) end, 4000), "delete: Alpha playing")
    tap("Bravo"); tap("Add to Up Next")
    tap("Charlie"); tap("Add to Up Next")
    sim5:run_for(3000)
    tap("Alpha"); tap("Delete Song")
    sim5:run_for(300)
    check(has("It's playing now"), "delete: warns that the song is playing", screen())
    tap("Delete  ")
    check(sim5:run_until(function() return bar_has("Bravo") and has(PAUSE) end, 5000),
        "delete: playing song deleted, the next one plays", screen())
    check(sim5:run_until(function() return d1.fs.files["Ann__Alpha.dfpwm"] == nil end, 5000), "delete: and its file is gone")
    local n = #spk.timeline
    check(sim5:run_until(function() return #spk.timeline > n + 2 end, 5000), "delete: speakers keep playing")

    -- A queued song comes out of Up Next.
    tap("Charlie"); tap("Delete Song")
    sim5:run_for(300)
    check(has("of Up Next"), "delete: mentions Up Next for a queued song", screen())
    tap("Delete  ")
    check(sim5:run_until(function() return d1.fs.files["Cy__Charlie.dfpwm"] == nil end, 5000), "delete: queued song erased")
    check(sim5:run_until(function()
        for y = 1, mon5.h do if mon5.rows[y]:match("Up Next%s+%d") then return false end end
        return true
    end, 2000), "delete: and taken out of Up Next", screen())
    check(bar_has("Bravo"), "delete: the playing song carries on")

    -- Paused: deleting the current song stops.
    tap(PAUSE, 3)
    check(sim5:run_until(function() return has(PLAY) end, 2000), "delete: paused")
    tap("Bravo"); tap("Delete Song")
    sim5:run_for(300)
    check(has("playback stops"), "delete: says playback stops", screen())
    tap("Delete  ")
    check(sim5:run_until(function() return bar_has("Not Playing") end, 5000), "delete: paused song deleted, nothing playing",
        screen())

    -- The floppy is gone: the song stays.
    ch.slots[3] = nil
    tap("Foxtrot"); tap("Delete Song"); tap("Delete  ")
    check(sim5:run_until(function() return has("Couldn't delete Foxtrot") end, 5000), "delete: missing floppy is reported",
        screen())
    check(has("Foxtrot") and has("2 songs on 3 floppies"), "delete: and the song is put back", screen())
    ch.slots[3] = d3

    -- Typed: delete <song>, then yes.
    type_line("delete delta")
    check(out_has("Delete Delta - Dee from floppy jb-001?"), "delete: typed command asks first")
    type_line("status")
    check(out_has("Kept Delta") and d1.fs.files["Dee__Delta.dfpwm"], "delete: anything but yes keeps it")
    type_line("delete delta")
    type_line("yes")
    check(sim5:run_until(function() return d1.fs.files["Dee__Delta.dfpwm"] == nil end, 5000) and
        sim5:run_until(function() return out_has("Deleted Delta - Dee") end, 2000), "delete: yes deletes it")
    check(m5.alive and not m5.crash, "delete: no crash", m5.crash)
end

print("\n[integration] 6x4 monitor: delete confirmation fits")
do
    local sim6 = Sim.new()
    local disk = sim6:new_disk("jb-001"); disk.id = 601
    disk.fs.files["Kaito Mori__The Long Way Home Through the Bamboo Forest.dfpwm"] = ("\170"):rep(60000)
    disk.fs.files["Ann__Alpha.dfpwm"] = ("\170"):rep(60000)
    local ch = sim6:make_chest("minecraft:chest_0", 27); ch.slots[1] = disk
    sim6:make_drive("drive_0")
    local m6 = sim6:add_computer({ id = 1 })
    sim6:write_file(m6, "/startup.lua", master_src)
    sim6:write_file(m6, "/jukebox/config.lua", "{ autoplay = false }")
    sim6:attach(m6, "top", sim6:make_modem("top"))
    local mon6 = sim6:make_monitor("monitor_0", 61, 26)
    sim6:attach(m6, "monitor_0", mon6)
    sim6:attach_wired(m6)
    sim6:start()
    local function has(t) return Sim.find_text(mon6, t) ~= nil end
    local function tap(t)
        sim6:run_until(function() return has(t) end, 1000)
        local x, y = Sim.find_text(mon6, t)
        assert(x, "not on the 61x26 monitor: " .. t .. "\n" .. table.concat(mon6.rows, "\n"))
        sim6:queue(m6, "monitor_touch", "monitor_0", x, y)
        sim6:run_for(150)
    end
    check(sim6:run_until(function() return has("2 songs on 1 floppies") end, 20000), "6x4 delete: library loads")
    tap("The Long Way"); tap("Delete Song")
    sim6:run_for(300)
    check(has("Delete this song?") and has("Cancel") and has("Delete  ") and has("floppy jb-001"),
        "6x4 delete: the dialog fits", table.concat(mon6.rows, "\n"))
    tap("Delete  ")
    check(sim6:run_until(function() return has("1 songs on 1 floppies") end, 5000), "6x4 delete: deleted")
    check(m6.alive and not m6.crash, "6x4 delete: no crash", m6.crash)
end

print("\n[integration] master without a monitor (UI on its own screen)")
do
    local sim2 = Sim.new()
    local m2 = sim2:add_computer({ id = 2 })
    sim2:write_file(m2, "/startup.lua", master_src)
    sim2:attach(m2, "top", sim2:make_modem("top"))
    sim2:attach_wired(m2)
    sim2:start()
    sim2:run_for(3000)
    sim2:queue(m2, "mouse_click", 1, 3, 3)
    sim2:queue(m2, "char", "k")
    sim2:run_for(1000)
    check(m2.alive and not m2.crash, "runs on a 51x19 screen with no drives or chests", m2.crash)
end

print("\n[integration] key set on a master without a built-in key")
do
    local sim3 = Sim.new()
    local m3 = sim3:add_computer({ id = 3 })
    sim3:write_file(m3, "/startup.lua", read("dist/jukebox.lua"))
    sim3:attach(m3, "top", sim3:make_modem("top"))
    sim3:attach(m3, "monitor_0", sim3:make_monitor("monitor_0", 61, 26))
    sim3:attach_wired(m3)
    sim3:start()
    sim3:run_for(2000)
    local first = sim3:read_file(m3, "/jukebox/secret")
    check(first and #first == 20, "a keyless master makes its own key", first)
    local new = "NEWK3-Y2345-6789A-BCDEF"
    for ch in ("key set " .. new):gmatch(".") do sim3:queue(m3, "char", ch) end
    sim3:queue(m3, "key", 257)
    check(sim3:run_until(function() return m3.boots == 2 end, 5000), "key set restarts the master")
    check(sim3:read_file(m3, "/jukebox/secret") == "NEWK3Y23456789ABCDEF", "with the new key",
        sim3:read_file(m3, "/jukebox/secret"))
    local s3 = sim3:add_computer({ id = 31 })
    sim3:write_file(s3, "/startup.lua", speaker_generic)
    sim3:write_file(s3, "/.jukebox/key", new)
    sim3:attach(s3, "back", sim3:make_modem("back"))
    sim3:attach(s3, "top", sim3:make_speaker("top"))
    sim3:boot(s3)
    check(sim3:run_until(function()
        for _, l in ipairs(m3.output) do if l:find("New speaker #31", 1, true) then return true end end
    end, 8000), "a speaker with the new key is heard")
    check(m3.alive and not m3.crash, "master still running", m3.crash)
end

print("\n[integration] now-playing displays")
do
    local sim4 = Sim.new()
    local disk = sim4:new_disk("jb-001"); disk.id = 401
    local long_title = "The Long Way Home Through the Bamboo Forest"
    disk.fs.files["Ann Artist__Short One.dfpwm"] = ("\170"):rep(6000 * 20)
    disk.fs.files["Kaito Mori__" .. long_title .. ".dfpwm"] = ("\170"):rep(6000 * 30)
    local ch = sim4:make_chest("minecraft:chest_0", 27); ch.slots[1] = disk
    sim4:make_drive("drive_0")
    local m4 = sim4:add_computer({ id = 1 })
    sim4:write_file(m4, "/startup.lua", master_src)
    sim4:write_file(m4, "/jukebox/config.lua", "{ autoplay = false, title = \"Club Jukebox\" }")
    sim4:attach(m4, "top", sim4:make_modem("top"))
    local mmon = sim4:make_monitor("monitor_0", 82, 40)
    sim4:attach(m4, "monitor_0", mmon)
    sim4:attach_wired(m4)
    m4.autostart = false

    -- A display: ender modem and a 4x1 monitor strip, no speakers. Another one 2x1, with a key file.
    local d1 = sim4:add_computer({ id = 41, label = "lobby-sign" })
    sim4:write_file(d1, "/startup.lua", speaker_baked)
    sim4:attach(d1, "back", sim4:make_modem("back"))
    local mon41 = sim4:make_monitor("top", nil, nil, { 4, 1 })
    sim4:attach(d1, "top", mon41)
    local d2 = sim4:add_computer({ id = 42 })
    sim4:write_file(d2, "/startup.lua", speaker_generic)
    sim4:write_file(d2, "/.jukebox/key", KEY)
    sim4:attach(d2, "back", sim4:make_modem("back"))
    local mon21 = sim4:make_monitor("top", nil, nil, { 2, 1 })
    sim4:attach(d2, "top", mon21)

    local verifies = 0
    sim4:start()
    local function on(mon, t) return Sim.find_text(mon, t) ~= nil end
    local function screen(mon) return table.concat(mon.rows, "\n") end
    local function cmd(c, s)
        for chr in s:gmatch(".") do sim4:queue(c, "char", chr) end
        sim4:queue(c, "key", 257)
    end
    sim4:run_for(1500)
    check(mon41.scale == 1 and mon41.w == 39 and mon41.h == 5, "4x1 strip: text scale 1, 39x5 characters",
        ("%s %dx%d"):format(tostring(mon41.scale), mon41.w, mon41.h))
    check(on(mon41, "Waiting for the jukebox"), "4x1: waits for the master", screen(mon41))
    check(on(mon21, "Waiting..."), "2x1: shorter waiting text", screen(mon21))

    sim4:boot(m4)
    check(sim4:run_until(function() return on(mon41, "Nothing playing") end, 20000), "4x1: idle once the master is heard",
        screen(mon41))
    check(sim4:run_until(function() return on(mon21, "Club Jukebox") end, 1000), "2x1: idle shows the jukebox's name",
        screen(mon21))
    local function online_count()
        for yy = 1, mmon.h do
            local n = mmon.rows[yy]:match("Speakers%s+(%d+)")
            if n then return tonumber(n) end
        end
    end
    check(sim4:run_until(function() return online_count() == 2 end, 8000), "master lists the displays",
        screen(mmon))
    local x, y = Sim.find_text(mmon, "Speakers")
    sim4:queue(m4, "monitor_touch", "monitor_0", x, y)
    sim4:run_for(300)
    check(on(mmon, "lobby-sign") and on(mmon, "display"), "master's Speakers screen marks them as displays",
        screen(mmon))
    sim4:run_until(function() return on(mmon, "20 songs") or on(mmon, "2 songs") end, 15000)

    cmd(m4, "play short one")
    local started = sim4.now
    check(sim4:run_until(function() return on(mon41, "Ann Artist") end, 4000), "4x1: shows the song as it starts",
        screen(mon41))
    check(sim4.now - started < 2500, "4x1: song shown within a moment of starting", sim4.now - started)
    check(on(mon41, "0:20"), "4x1: song length", screen(mon41))
    check(on(mon21, "Short One") and on(mon21, "Ann Artist"), "2x1: plain-text title and artist", screen(mon21))
    sim4:run_for(5000)
    check(screen(mon41):find("0:0[3-6] ") ~= nil, "4x1: elapsed time follows the song", screen(mon41))

    cmd(m4, "pause")
    check(sim4:run_until(function() return on(mon41, "Paused") end, 2000), "4x1: shows Paused", screen(mon41))
    local frozen = mon41.rows[5]
    sim4:run_for(3000)
    check(mon41.rows[5] == frozen, "4x1: progress stops while paused")
    cmd(m4, "play")
    check(sim4:run_until(function() return not on(mon41, "Paused") end, 2000), "4x1: resumes")

    cmd(m4, "play long way")
    check(sim4:run_until(function() return on(mon41, "Kaito Mori") end, 4000), "4x1: next song shown", screen(mon41))
    check(on(mon21, "The Long Way"), "2x1: long title starts at its beginning", screen(mon21))
    local seen, title_rows, saw_bamboo = {}, 0, false
    for _ = 1, 60 do
        sim4:run_for(250)
        local k = mon41.rows[1] .. mon41.rows[2] .. mon41.rows[3]
        if not seen[k] then seen[k] = true; title_rows = title_rows + 1 end
        if on(mon21, "Bamboo") then saw_bamboo = true end
    end
    check(title_rows > 20, "4x1: long title scrolls", title_rows)
    check(saw_bamboo, "2x1: long title scrolls too")

    cmd(m4, "stop")
    check(sim4:run_until(function() return on(mon41, "Nothing playing") end, 3000), "4x1: idle after stop", screen(mon41))
    check(d1.alive and not d1.crash and d2.alive and not d2.crash, "displays: no crash", tostring(d1.crash or d2.crash))
    check(not (d1.output[#d1.output] or ""):find("error", 1, true), "displays: no error on the terminal")
    check(m4.alive and not m4.crash, "displays: master fine", m4.crash)
end

if os.getenv("DUMP") then
    print("\n--- monitor ---")
    for y = 1, mon.h do print("|" .. mon.rows[y] .. "|") end
    touch_text("Up Next")
    for y = 1, mon.h do print("|" .. mon.rows[y] .. "|") end
    touch_text("Speakers")
    for y = 1, mon.h do print("|" .. mon.rows[y] .. "|") end
    touch_text("Search")
    for y = 1, mon.h do print("|" .. mon.rows[y] .. "|") end
end
print(("\n%d passed, %d failed"):format(passes, failures))
for _, l in ipairs(sim.log) do print("sim: " .. l) end
if master.crash then print("master crash: " .. master.crash) end
os.exit(failures == 0 and 0 or 1)
