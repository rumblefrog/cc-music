-- Jukebox speaker
-- Built from https://github.com/rumblefrog/cc-music by tools/build.lua. Do not edit; edit src/ instead.
local __base_require = require
local __modules, __loaded = {}, {}
local function require(name)
    local v = __loaded[name]
    if v ~= nil then return v end
    local f = __modules[name]
    if not f then return __base_require(name) end
    v = f(name)
    if v == nil then v = true end
    __loaded[name] = v
    return v
end
__modules["shared.sha256"] = function(...)
-- SHA-256 and HMAC-SHA256 in pure Lua (bit32), compatible with CC:Tweaked.
-- Strings are treated as raw bytes. Digests are returned as 32-byte binary strings.

local band, bxor, bnot, rrotate, rshift = bit32.band, bit32.bxor, bit32.bnot, bit32.rrotate, bit32.rshift
local byte, char, rep, floor, concat = string.byte, string.char, string.rep, math.floor, table.concat

local K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}
local INIT = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
local M32 = 4294967296

local w = {}

-- Process every complete 64-byte block of `s` into state H (in place).
local function compress(H, s)
    local h0, h1, h2, h3, h4, h5, h6, h7 = H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8]
    for blk = 1, #s - 63, 64 do
        for i = 0, 15 do
            local a, b, c, d = byte(s, blk + i * 4, blk + i * 4 + 3)
            w[i] = ((a * 256 + b) * 256 + c) * 256 + d
        end
        for i = 16, 63 do
            local x, y = w[i - 15], w[i - 2]
            local s0 = bxor(rrotate(x, 7), rrotate(x, 18), rshift(x, 3))
            local s1 = bxor(rrotate(y, 17), rrotate(y, 19), rshift(y, 10))
            w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % M32
        end
        local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
        for i = 0, 63 do
            local S1 = bxor(rrotate(e, 6), rrotate(e, 11), rrotate(e, 25))
            local ch = bxor(band(e, f), band(bnot(e), g))
            local t1 = h + S1 + ch + K[i + 1] + w[i]
            local S0 = bxor(rrotate(a, 2), rrotate(a, 13), rrotate(a, 22))
            local maj = bxor(band(a, b), band(a, c), band(b, c))
            h, g, f, e, d, c, b, a = g, f, e, (d + t1) % M32, c, b, a, (t1 + S0 + maj) % M32
        end
        h0, h1, h2, h3 = (h0 + a) % M32, (h1 + b) % M32, (h2 + c) % M32, (h3 + d) % M32
        h4, h5, h6, h7 = (h4 + e) % M32, (h5 + f) % M32, (h6 + g) % M32, (h7 + h) % M32
    end
    H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8] = h0, h1, h2, h3, h4, h5, h6, h7
end

local function u32be(x)
    return char(floor(x / 16777216) % 256, floor(x / 65536) % 256, floor(x / 256) % 256, x % 256)
end

-- Finish hashing `msg`, given state H which already absorbed `prefix_len` bytes (a multiple of 64).
local function finish(H, msg, prefix_len)
    local len = #msg
    local total_bits = (prefix_len + len) * 8
    local tail = msg .. "\128" .. rep("\0", (55 - len) % 64)
        .. u32be(floor(total_bits / M32)) .. u32be(total_bits % M32)
    compress(H, tail)
    local out = {}
    for i = 1, 8 do out[i] = u32be(H[i]) end
    return concat(out)
end

local function copy(H) return { H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8] } end

local function sha256(msg)
    return finish(copy(INIT), msg, 0)
end

local function xor_pad(key, v)
    local out = {}
    for i = 1, 64 do out[i] = char(bxor(byte(key, i) or 0, v)) end
    return concat(out)
end

--- Build an HMAC-SHA256 function for a fixed key. The inner/outer pads are
-- pre-absorbed so each call only hashes the message plus one extra block.
local function hmac_for(key)
    if #key > 64 then key = sha256(key) end
    local Hi, Ho = copy(INIT), copy(INIT)
    compress(Hi, xor_pad(key, 0x36))
    compress(Ho, xor_pad(key, 0x5c))
    return function(msg)
        local inner = finish(copy(Hi), msg, 64)
        return finish(copy(Ho), inner, 64)
    end
end

local function hmac(key, msg) return hmac_for(key)(msg) end

local function hex(s)
    return (s:gsub(".", function(c) return ("%02x"):format(byte(c)) end))
end

return { sha256 = sha256, hmac = hmac, hmac_for = hmac_for, hex = hex }

end
__modules["shared.proto"] = function(...)
-- Wire protocol shared by the master and the speakers.
--
-- Every message is a 4-element table sent with modem.transmit:
--   { "JBX1", header, payload, tag }
-- header  = "|"-joined fields: kind, sender session, sequence number, epoch ms, kind-specific fields...
-- payload = raw string (DFPWM audio, serialized table, or Lua source)
-- tag     = first 16 bytes of HMAC-SHA256(mac_key, header .. "\n" .. payload)
--
-- Messages from the master (kind A/X/I/U) are only accepted by speakers when the tag is valid and
-- the (session, sequence, time) triple is fresh, so nobody without the secret can make speakers play,
-- and recorded traffic cannot be replayed later.

local sha = require("shared.sha256")

local P = {}

P.MAGIC = "JBX1"
P.RATE = 6000           -- DFPWM bytes per second (48 kHz, 1 bit per sample)
P.CHUNK = 6000          -- bytes per audio message (1 second)
P.SAMPLES_PER_MS = 48
P.MAX_SKEW = 15000      -- messages older/newer than this (ms) are rejected

-- Message kinds
P.AUDIO = "A"      -- master -> speakers: A|sess|seq|t|stream|idx|play_at|vol100|dec     payload = dfpwm
                   --   dec = DFPWM decoder state at the start of the chunk (see shared.dfpwm)
P.STOP = "X"       -- master -> speakers: X|sess|seq|t|stream                            payload = ""
P.INFO = "I"       -- master -> speakers: I|sess|seq|t|build                             payload = serialized info
P.UPDATE = "U"     -- master -> speakers: U|sess|seq|t|target|build                      payload = speaker source
P.CMD = "C"        -- master -> speakers: C|sess|seq|t|target|action                     payload = argument
                   --   actions: "rename" (payload = new label)
P.HELLO = "H"      -- speaker -> master:  H|sess|seq|t|computer_id|build|state|nspk|pos  payload = label
                   --   pos = "x,y,z" from GPS (located once at boot), or "" when there is no GPS

--- Derive the MAC function and the modem channel from the shared secret.
function P.derive(secret)
    local mac_key = sha.sha256("jukebox-mac:" .. secret)
    local ch = sha.sha256("jukebox-channel:" .. secret)
    local channel = 1000 + (ch:byte(1) * 256 + ch:byte(2)) % 60000
    return { mac = sha.hmac_for(mac_key), channel = channel }
end

local function fmt(v)
    if type(v) == "number" then
        if v == math.floor(v) then return ("%d"):format(v) end
        return tostring(v)
    end
    return tostring(v)
end

function P.encode(ctx, fields, payload)
    payload = payload or ""
    local parts = {}
    for i = 1, #fields do parts[i] = fmt(fields[i]) end
    local header = table.concat(parts, "|")
    local tag = ctx.mac(header .. "\n" .. payload):sub(1, 16)
    return { P.MAGIC, header, payload, tag }
end

--- Cheap structural check. Returns the header fields (strings) or nil.
function P.parse(msg)
    if type(msg) ~= "table" or msg[1] ~= P.MAGIC then return nil end
    local header, payload, tag = msg[2], msg[3], msg[4]
    if type(header) ~= "string" or type(payload) ~= "string" or type(tag) ~= "string" then return nil end
    if #header > 512 or #tag ~= 16 then return nil end
    local f = {}
    for part in (header .. "|"):gmatch("([^|]*)|") do f[#f + 1] = part end
    if #f < 4 then return nil end
    f.seq = tonumber(f[3])
    f.t = tonumber(f[4])
    if not f.seq or not f.t then return nil end
    return f
end

--- Expensive check: recompute the HMAC.
function P.verify(ctx, msg)
    return ctx.mac(msg[2] .. "\n" .. msg[3]):sub(1, 16) == msg[4]
end

--- Replay guard (one per remote sender).
function P.new_guard() return { sess = nil, seq = -1, t = -1 } end

function P.fresh(guard, f, now)
    local t = f.t
    if math.abs(t - now) > P.MAX_SKEW then return false end
    if f[2] == guard.sess then return f.seq > guard.seq end
    return t > guard.t
end

function P.commit(guard, f)
    guard.sess, guard.seq = f[2], f.seq
    if f.t > guard.t then guard.t = f.t end
end

--- Random hex string (not cryptographic; used for session ids).
function P.random_id(n)
    local out = {}
    for i = 1, n or 8 do out[i] = ("%x"):format(math.random(0, 15)) end
    return table.concat(out)
end

P.hex = sha.hex
P.sha256 = sha.sha256

return P

end
__modules["shared.dfpwm"] = function(...)
-- DFPWM decoder shared by the master and the speakers (identical output to cc.audio.dfpwm).
--
-- The decoder carries state from one sample to the next (the predictor's charge and strength, the
-- previous bit, and the low-pass filter), so the output for a chunk depends on every bit before it.
-- A speaker that joins mid-song has not seen those bits. The master therefore runs the same state
-- machine over the stream (without producing samples) and sends the state at the start of every
-- chunk, so a late speaker decodes exactly what the others are playing.
--
-- State is four integers: charge (-128..127), strength (0..1023), previous bit (0/1), low-pass
-- (-128..127). A fresh decoder starts at 0, 0, 0, 0.

local D = {}

local floor = math.floor

-- BITS[b * 8 + j] is bit j (1 = least significant) of byte b.
local BITS = {}
for b = 0, 255 do
    local x = b
    for j = 1, 8 do BITS[b * 8 + j] = x % 2 == 1; x = (x - x % 2) / 2 end
end

D.INITIAL = { 0, 0, 0, 0 }

--- A decoder function `decode(input) -> pcm`, starting from `state` (default: fresh). `get_state()`
--- returns the state after everything decoded so far.
function D.decoder(state)
    state = state or D.INITIAL
    local charge, strength, pbit, lpc = state[1], state[2], state[3] == 1, state[4]
    local byte = string.byte
    local function decode(input)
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
                -- The antijerk filter averages with the previous charge when the bit flips.
                local aj = nc
                if bit ~= pbit then aj = floor((nc + charge + 1) / 2) end
                charge, pbit = nc, bit
                lpc = lpc + floor(((aj - lpc) * 140 + 128) / 256)
                n = n + 1
                out[n] = lpc
            end
        end
        return out
    end
    local function get_state() return { charge, strength, pbit and 1 or 0, lpc } end
    return decode, get_state
end

--- The state after decoding `input` from `state`, without producing samples (used by the master).
function D.advance(state, input)
    local charge, strength, pbit, lpc = state[1], state[2], state[3] == 1, state[4]
    local byte = string.byte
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
            local aj = nc
            if bit ~= pbit then aj = floor((nc + charge + 1) / 2) end
            charge, pbit = nc, bit
            lpc = lpc + floor(((aj - lpc) * 140 + 128) / 256)
        end
    end
    return { charge, strength, pbit and 1 or 0, lpc }
end

--- State <-> header field, e.g. "-12:340:1:-5".
function D.encode_state(s)
    return ("%d:%d:%d:%d"):format(s[1], s[2], s[3], s[4])
end

function D.decode_state(str)
    if type(str) ~= "string" then return nil end
    local c, s, b, l = str:match("^(%-?%d+):(%d+):([01]):(%-?%d+)$")
    if not c then return nil end
    c, s, b, l = tonumber(c), tonumber(s), tonumber(b), tonumber(l)
    if c < -128 or c > 127 or s > 1023 or l < -128 or l > 127 then return nil end
    return { c, s, b, l }
end

return D

end
-- entry point
-- Jukebox speaker client.
--
-- Install as /startup.lua on any computer with an ender (or wireless) modem and one or more speakers.
-- It listens for signed audio from the master, decodes it and plays it at the exact time the master
-- asked for, so every speaker on the network stays in sync, including ones that boot mid-song.
-- The master can push a new version of this file over the air (signed), so it rarely needs touching.

local proto = require("shared.proto")
local dfpwm = require("shared.dfpwm")

local BUILD = "345fd64c"   -- replaced by the build script with a hash of this file
local SECRET = "@@SECRET@@"         -- baked in by the build script / installer floppy (never sent over the air)
local KEY_PATH = "/.jukebox/key"
local TOL_MS = 120                  -- allowed drift before a speaker re-aligns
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
local function prepare(c, now)
    if expected_end == nil then
        -- Starting from silence: wait for the chunk's slot, then skip whatever we're late by.
        if c.play_at > now + 25 then schedule(c.play_at); return "wait" end
        local late = now - c.play_at
        if late >= c.dur - 20 then return "drop" end
        -- Line up to the sample: trim what we're late by, or lead with a moment of silence when the
        -- slot is a little ahead (a song chained after another can start mid-tick).
        local n = floor(late * proto.SAMPLES_PER_MS + 0.5)
        if n > 0 then c.pcm = trim(c.pcm, n) elseif n < 0 then c.pcm = pad(c.pcm, -n) end
        c.dur = #c.pcm / proto.SAMPLES_PER_MS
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
        -- The master sends the decoder state at the start of each chunk. Seeding from it means a
        -- speaker that joins mid-song (or missed a chunk) decodes exactly what the others play.
        local state = dfpwm.decode_state(f[9])
        if state then decoder = dfpwm.decoder(state)
        elseif not decoder or dec_stream ~= stream or dec_idx ~= idx - 1 then decoder = dfpwm.decoder() end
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
