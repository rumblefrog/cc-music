-- Jukebox master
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
P.HELLO = "H"      -- speaker -> master:  H|sess|seq|t|computer_id|build|state|nspk|pos|nmon  payload = label
                   --   pos = "x,y,z" from GPS (located once at boot), or "" when there is no GPS
                   --   nmon = monitors showing the now-playing display (missing from older speakers)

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
__modules["master.util"] = function(...)
-- Small helpers shared by the master modules.
local U = {}

U.DIR = "/jukebox"

function U.epoch() return os.epoch("utc") end

function U.read_file(path)
    local h = fs.open(path, "rb")
    if not h then return nil end
    local s = h.readAll()
    h.close()
    return s
end

function U.write_file(path, data)
    local dir = fs.getDir(path)
    if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
    local tmp = path .. ".tmp"
    local h = assert(fs.open(tmp, "wb"))
    h.write(data)
    h.close()
    if fs.exists(path) then fs.delete(path) end
    fs.move(tmp, path)
end

function U.load_table(path)
    local s = U.read_file(path)
    if not s then return nil end
    local ok, t = pcall(textutils.unserialize, s)
    if ok and type(t) == "table" then return t end
    return nil
end

function U.save_table(path, t)
    U.write_file(path, textutils.serialize(t, { compact = true }))
end

function U.fmt_time(ms)
    if not ms or ms < 0 then ms = 0 end
    local s = math.floor(ms / 1000)
    local h = math.floor(s / 3600)
    if h > 0 then return ("%d:%02d:%02d"):format(h, math.floor(s / 60) % 60, s % 60) end
    return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end

function U.clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
end

-- Pad or cut a string to exactly n characters.
function U.fit(s, n)
    s = tostring(s or "")
    if n <= 0 then return "" end
    if #s > n then
        if n <= 1 then return s:sub(1, n) end
        return s:sub(1, n - 1) .. "\187" -- »
    end
    return s .. (" "):rep(n - #s)
end

function U.shuffle(t)
    for i = #t, 2, -1 do
        local j = math.random(1, i)
        t[i], t[j] = t[j], t[i]
    end
    return t
end

-- Ring-buffer log, shown on the master's terminal.
U.logs = {}
function U.log(fmt, ...)
    local msg = select("#", ...) > 0 and fmt:format(...) or fmt
    local line = os.date and (os.date("%H:%M:%S ") .. msg) or msg
    table.insert(U.logs, line)
    if #U.logs > 200 then table.remove(U.logs, 1) end
    os.queueEvent("jb_log")
end

-- Command output on the master's screen: a log line without a timestamp, in a colour.
function U.out(text, colour)
    table.insert(U.logs, { text = tostring(text), colour = colour })
    if #U.logs > 200 then table.remove(U.logs, 1) end
    os.queueEvent("jb_log")
end

-- Wake every task that waits on state changes.
function U.changed(what)
    os.queueEvent("jb_changed", what or "")
end

return U

end
__modules["master.config"] = function(...)
-- Master configuration. Defaults work with auto-detection; override in /jukebox/config.lua,
-- a Lua table such as:  { monitor = "monitor_3", text_scale = 0.5, inventories = { "minecraft:chest_0" } }
local U = require("master.util")

local C = {}

C.defaults = {
    title = "Jukebox",
    monitor = nil,          -- peripheral name; default = largest attached advanced monitor
    text_scale = 1,         -- monitor text scale (0.5 .. 5)
    modem = nil,            -- wireless/ender modem name; default = first wireless modem found
    inventories = nil,      -- list of chest names that hold song floppies; default = every inventory on the network
    drives = nil,           -- list of disk drive names to use; default = every drive found
    start_delay_ms = 700,   -- head start given to speakers before a new stream begins
    lead_ms = 2500,         -- how far ahead of real time audio is sent
    autoplay = true,        -- when the queue runs out, keep playing random songs
    auto_update_speakers = true,
    volume = 3.0,           -- initial volume (0 .. 3); 3 is the speaker maximum
}

function C.load()
    local cfg = {}
    for k, v in pairs(C.defaults) do cfg[k] = v end
    local path = U.DIR .. "/config.lua"
    local user = U.load_table(path)
    if user then
        for k, v in pairs(user) do cfg[k] = v end
    elseif not fs.exists(path) then
        U.write_file(path, "-- Jukebox master settings. Uncomment and edit, then reboot.\n{\n" ..
            "  -- monitor = \"monitor_0\",\n" ..
            "  -- text_scale = 1,\n" ..
            "  -- inventories = { \"minecraft:chest_0\" },\n" ..
            "  -- drives = { \"drive_0\", \"drive_1\" },\n" ..
            "  -- autoplay = true,\n" ..
            "  -- title = \"Jukebox\",\n" ..
            "}\n")
    end
    return cfg
end

return C

end
__modules["master.keys"] = function(...)
-- Shared secret management. The secret never leaves the master except on the installer floppy
-- and when shown on the master's own terminal.
local U = require("master.util")
local sha = require("shared.sha256")

local K = {}
local PATH = U.DIR .. "/secret"
local ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" -- 32 symbols, no 0/O/1/I

local function gather_entropy()
    local parts = { tostring(os.epoch("utc")), tostring(os.clock()), tostring(os.getComputerID()),
        tostring(os.time()), tostring(math.random()), tostring({}) }
    -- Timing jitter: count loop iterations between millisecond ticks.
    for _ = 1, 24 do
        local start, n = os.epoch("utc"), 0
        while os.epoch("utc") == start and n < 200000 do n = n + 1 end
        parts[#parts + 1] = tostring(n)
    end
    return sha.sha256(table.concat(parts, ":"))
end

local function encode(bytes, n)
    local out = {}
    for i = 1, n do
        local b = bytes:byte(i)
        local v = b % 32 + 1
        out[i] = ALPHABET:sub(v, v)
    end
    return table.concat(out)
end

function K.normalize(s)
    return (s:gsub("[^%w]", ""):upper())
end

function K.load_or_create()
    local s = U.read_file(PATH)
    if s and K.normalize(s) ~= "" then return K.normalize(s) end
    s = encode(gather_entropy(), 20) -- 100 bits
    U.write_file(PATH, s)
    U.log("Generated a new jukebox key")
    return s
end

function K.set(s)
    s = K.normalize(s)
    if #s < 8 then return nil, "key too short (min 8 letters/digits)" end
    U.write_file(PATH, s)
    return s
end

--- "ABCDE-FGHIJ-..." for display.
function K.pretty(s)
    return (s:gsub("(%w%w%w%w%w)", "%1-"):gsub("%-$", ""))
end

return K

end
__modules["master.library"] = function(...)
-- Song library: an index of every song on every floppy, cached on the master.
--
-- Each floppy holds "Artist__Title.dfpwm" files at its root (see L.parse_filename); the file name is
-- the only metadata. Floppies are labelled "jb-NNN".
local U = require("master.util")
local proto = require("shared.proto")

local L = {}
local DB = U.DIR .. "/library.db"

L.songs = {}       -- array of song records
L.by_id = {}
L.disks = {}       -- label -> { label=, songs=n, free=, capacity=, scanned=epoch }
L.nbt = {}         -- inventory item nbt hash -> label | "blank"
L.version = 0      -- bumped on every change (views use it to invalidate caches)

local sorted_cache = {}

local function touch()
    L.version = L.version + 1
    sorted_cache = {}
    U.changed("library")
end

function L.label_for(n) return ("jb-%03d"):format(n) end
function L.disk_number(label)
    local n = label and label:match("^jb%-(%d+)$")
    return n and tonumber(n)
end

function L.duration_ms(song) return math.floor((song.bytes or 0) / proto.RATE * 1000) end

function L.load()
    local t = U.load_table(DB)
    if t then
        L.songs = t.songs or {}
        L.disks = t.disks or {}
        L.nbt = t.nbt or {}
    end
    L.by_id = {}
    for _, s in ipairs(L.songs) do L.by_id[s.id] = s end
    touch()
end

function L.save()
    local songs = {}
    for i, s in ipairs(L.songs) do
        songs[i] = { id = s.id, file = s.file, title = s.title, artist = s.artist, bytes = s.bytes, disk = s.disk }
    end
    U.save_table(DB, { songs = songs, disks = L.disks, nbt = L.nbt })
end

--- Artist and title from a song's file name:
--   "Artist__Title.dfpwm"   what the converter writes; hyphens anywhere stay as they are
--   "Artist - Title.dfpwm"  for files named by hand; split on the first " - "
--   "Title.dfpwm"           no artist
-- Underscores become spaces.
function L.parse_filename(name)
    local base = name:gsub("%.[dD][fF][pP][wW][mM]$", "")
    local artist, title = base:match("^(.-)__(.+)$")
    if not artist then artist, title = base:match("^(.-)%s+%-%s+(.+)$") end
    local function clean(s)
        return ((s or ""):gsub("_", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
    end
    title, artist = clean(title or base), clean(artist)
    if title == "" then title = clean(base) end
    return title, artist
end

--- Key used to spot the same song twice: artist and title, lowercased, without spaces or punctuation.
function L.song_key(artist, title)
    local function n(s) return ((s or ""):lower():gsub("[%s%p]", "")) end
    return n(artist) .. "\0" .. n(title)
end

--- Set of the keys of every song in the library.
function L.key_set()
    local set = {}
    for _, s in ipairs(L.songs) do set[L.song_key(s.artist, s.title)] = s end
    return set
end

--- Every song at a mounted floppy's root. Returns songs (without .disk set).
function L.read_disk(mount)
    local files = fs.list(mount)
    table.sort(files)
    local songs = {}
    for _, name in ipairs(files) do
        local path = fs.combine(mount, name)
        if name:lower():match("%.dfpwm$") and not fs.isDir(path) then
            local title, artist = L.parse_filename(name)
            songs[#songs + 1] = {
                id = (name:gsub("%.[dD][fF][pP][wW][mM]$", "")),
                file = name,
                title = title,
                artist = artist,
                bytes = fs.getSize(path),
            }
        end
    end
    return songs
end

--- Replace everything we know about one disk.
function L.set_disk(label, songs, free, capacity)
    local keep = {}
    for _, s in ipairs(L.songs) do
        if s.disk ~= label then keep[#keep + 1] = s end
    end
    for _, s in ipairs(songs) do
        s.disk = label
        if L.by_id[s.id] and L.by_id[s.id].disk ~= label then
            -- Same id on two disks: keep both, disambiguate the newcomer.
            s.id = s.id .. "@" .. label
        end
        keep[#keep + 1] = s
    end
    L.songs = keep
    L.by_id = {}
    for _, s in ipairs(L.songs) do L.by_id[s.id] = s end
    L.disks[label] = { label = label, songs = #songs, free = free, capacity = capacity, scanned = U.epoch() }
    touch()
    L.save()
end

--- Take a song out of the index: every record of `file` on floppy `label` (a rescan may have made a
-- new record for it). The other songs keep their records. `free` updates the floppy's free space.
function L.remove_file(label, file, free)
    local keep, n = {}, 0
    for _, s in ipairs(L.songs) do
        if s.disk == label and s.file == file then
            n = n + 1
            if L.by_id[s.id] == s then L.by_id[s.id] = nil end
        else
            keep[#keep + 1] = s
        end
    end
    L.songs = keep
    local d = L.disks[label]
    if d then
        d.songs = math.max(0, (d.songs or n) - n)
        if free then d.free = free end
    end
    touch()
    L.save()
    return n
end

--- Put a song record back (a delete that failed).
function L.restore(song)
    for _, s in ipairs(L.songs) do
        if s.disk == song.disk and s.file == song.file then return end
    end
    L.songs[#L.songs + 1] = song
    L.by_id[song.id] = song
    local d = L.disks[song.disk]
    if d then d.songs = (d.songs or 0) + 1 end
    touch()
    L.save()
end

function L.forget_disk(label)
    L.set_disk(label, {}, nil, nil)
    L.disks[label] = nil
    L.save()
end

local function lower(s) return (s or ""):lower() end
local function strip_article(s)
    return (s:gsub("^the%s+", ""))
end

--- Songs sorted by "title" or "artist". Cached until the library changes.
function L.sorted(mode)
    local c = sorted_cache[mode]
    if c then return c end
    c = {}
    for i, s in ipairs(L.songs) do c[i] = s end
    -- Keys are kept per mode: the cached lists for both modes share the same song records.
    local field = mode == "artist" and "_ka" or "_kt"
    if mode == "artist" then
        for _, s in ipairs(c) do s._ka = strip_article(lower(s.artist)) .. "\0" .. lower(s.title) end
    else
        for _, s in ipairs(c) do s._kt = strip_article(lower(s.title)) end
    end
    table.sort(c, function(a, b) return a[field] < b[field] end)
    c.key = field
    sorted_cache[mode] = c
    return c
end

--- Index of the first song whose sort key starts with `ch` (a letter, or "#" for anything else).
function L.jump_index(list, ch)
    ch = ch:lower()
    for i, s in ipairs(list) do
        local first = (s[list.key or "_kt"] or ""):sub(1, 1)
        if ch == "#" then
            if not first:match("%a") then return i end
        elseif first >= ch then
            return i
        end
    end
    return #list
end

function L.search(query)
    query = lower(query)
    if query == "" then return L.sorted("title") end
    local words = {}
    for w in query:gmatch("%S+") do words[#words + 1] = w end
    local out = {}
    for _, s in ipairs(L.sorted("title")) do
        local hay = s._hay
        if not hay then
            hay = lower(s.title .. " " .. s.artist)
            s._hay = hay
        end
        local ok = true
        for _, w in ipairs(words) do
            if not hay:find(w, 1, true) then ok = false; break end
        end
        if ok then out[#out + 1] = s end
    end
    return out
end

function L.random()
    if #L.songs == 0 then return nil end
    return L.songs[math.random(1, #L.songs)]
end

return L

end
__modules["master.changer"] = function(...)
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
    local songs = L.read_disk(d.mount)
    local label = d.label
    if not L.disk_number(label) then
        if #songs == 0 then return nil end -- blank or foreign disk, leave it alone
        label = Ch.next_free_label()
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

end
__modules["master.net"] = function(...)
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

end
__modules["master.shuffle"] = function(...)
-- Shuffle the way people expect it (and the way Spotify does it):
--   * spread(): songs by the same artist are spaced out instead of landing in clumps, which pure random
--     order does surprisingly often.
--   * The autoplay "deck": a spread-out order of the whole library that autoplay deals from, so every
--     song plays once before any song repeats. The order and the position in it are saved, so a reboot
--     carries on through the same deck. New songs are slotted into the part not yet played.
local U = require("master.util")
local L = require("master.library")

local S = {}
local ORDER_PATH = U.DIR .. "/shuffle.db"
local POS_PATH = U.DIR .. "/shuffle.pos"

local deck = { order = {}, pos = 1, set = {}, version = -1 }

local function artist_key(a)
    a = (a or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    return a
end

--- A spread-out random order of `items`. artist_of(item) gives the artist ("" = unknown; those are
-- treated as all different). Each artist's songs are spaced evenly across the list, starting at a
-- random offset and nudged a little, then everything is merged by position.
function S.spread(items, artist_of)
    local groups, keys = {}, {}
    for i, it in ipairs(items) do
        local k = artist_key(artist_of(it))
        if k == "" then k = "\0" .. i end
        if not groups[k] then groups[k] = {}; keys[#keys + 1] = k end
        local g = groups[k]
        g[#g + 1] = it
    end
    local placed = {}
    for _, k in ipairs(keys) do
        local g = U.shuffle(groups[k])
        local n = #g
        local offset = math.random() / n
        for i, it in ipairs(g) do
            local jitter = (math.random() - 0.5) * 0.2 / n
            placed[#placed + 1] = { at = (i - 1) / n + offset + jitter, item = it }
        end
    end
    table.sort(placed, function(a, b) return a.at < b.at end)
    local out = {}
    for i, p in ipairs(placed) do out[i] = p.item end
    return out
end

local function song_artist(s) return s.artist end
local function id_artist(id) local s = L.by_id[id]; return s and s.artist or "" end

local function save_order()
    U.save_table(ORDER_PATH, { order = deck.order })
    U.write_file(POS_PATH, tostring(deck.pos))
end
local function save_pos() U.write_file(POS_PATH, tostring(deck.pos)) end

-- Deal a fresh deck. `after` is the song that just played: the new deck won't start with that artist
-- when it can help it.
local function new_deck(after)
    local order = {}
    for i, s in ipairs(S.spread(L.songs, song_artist)) do order[i] = s.id end
    local prev = after and artist_key(id_artist(after)) or ""
    if prev ~= "" and order[1] and artist_key(id_artist(order[1])) == prev then
        for j = 2, #order do
            if artist_key(id_artist(order[j])) ~= prev then
                order[1], order[j] = order[j], order[1]
                break
            end
        end
    end
    deck.order, deck.pos, deck.set = order, 1, {}
    for _, id in ipairs(order) do deck.set[id] = true end
    deck.version = L.version
    save_order()
end

-- Bring the deck in line with the library: slot new songs into the part not yet played.
local function sync()
    if deck.version == L.version then return end
    deck.version = L.version
    local added = false
    for _, s in ipairs(L.songs) do
        if not deck.set[s.id] then
            table.insert(deck.order, math.random(deck.pos, #deck.order + 1), s.id)
            deck.set[s.id] = true
            added = true
        end
    end
    if added then save_order() end
end

function S.load()
    local t = U.load_table(ORDER_PATH)
    deck.order = (t and t.order) or {}
    deck.pos = tonumber(U.read_file(POS_PATH) or "") or 1
    deck.set = {}
    for _, id in ipairs(deck.order) do deck.set[id] = true end
    deck.version = -1
end

--- The song autoplay will play next, without dealing it. Skips songs no longer in the library and
-- `avoid` (the song playing now), and deals a new deck when this one is used up.
function S.peek(avoid)
    if #L.songs == 0 then return nil end
    sync()
    for _ = 1, 2 do
        local last
        while deck.pos <= #deck.order do
            local id = deck.order[deck.pos]
            local s = L.by_id[id]
            if s and id ~= avoid then return s end
            last = id
            deck.pos = deck.pos + 1
        end
        new_deck(avoid or last)
    end
    return L.by_id[deck.order[1]]
end

--- Mark the song at the top of the deck as played.
function S.advance(id)
    if deck.order[deck.pos] == id then
        deck.pos = deck.pos + 1
        save_pos()
    end
end

--- Deal the next song (peek + advance).
function S.next(avoid)
    local s = S.peek(avoid)
    if s then S.advance(s.id) end
    return s
end

--- How far through the deck autoplay is: played, total.
function S.progress()
    sync()
    return math.min(deck.pos - 1, #deck.order), #deck.order
end

--- Shuffle the queue in place with artists spread out.
function S.queue(q)
    local out = S.spread(q, function(e) return id_artist(e.id) end)
    for i = 1, #out do q[i] = out[i] end
    return q
end

return S

end
__modules["master.player"] = function(...)
-- Playback engine: queue, transport controls and the timed audio stream.
--
-- Audio is read from the floppy in 1-second chunks and broadcast ahead of time. Every chunk carries the
-- wall-clock time (os.epoch "utc") at which it must start playing, so every speaker, including ones
-- that join late, plays the same sample at the same moment. Songs are chained gaplessly: the next song's
-- first chunk is scheduled for the exact millisecond the previous one ends.
local U = require("master.util")
local L = require("master.library")
local Ch = require("master.changer")
local N = require("master.net")
local proto = require("shared.proto")
local dfpwm = require("shared.dfpwm")
local Shuf = require("master.shuffle")

local P = {}
P.queue = {}            -- { {id=song_id, auto=bool}, ... }
P.history = {}          -- song ids, most recent last
P.state = "stopped"     -- stopped | loading | playing | paused
P.current = nil         -- song record that is audible now (or paused)
P.paused_pos = 0        -- ms, when paused
P.volume = 3
P.shuffle = false
P.repeat_mode = "off"   -- off | all | one
P.autoplay = true
P.error = nil

local STATE_PATH = U.DIR .. "/state.db"
local BPMS = proto.RATE / 1000   -- bytes per millisecond (6)

local cfg
local cmds = {}
local segs = {}         -- active streams, oldest first: { song, stream, drive, handle, base_off, t0, off, done, end_at }
local stream_counter = math.floor(os.epoch("utc") / 1000) % 100000

local function wake() os.queueEvent("jb_player") end
local function changed() U.changed("player") end

function P.save()
    local q = {}
    for i, e in ipairs(P.queue) do q[i] = { id = e.id, auto = e.auto } end
    U.save_table(STATE_PATH, {
        queue = q, history = P.history, volume = P.volume, shuffle = P.shuffle, repeat_mode = P.repeat_mode,
        autoplay = P.autoplay, current = P.current and P.current.id,
        pos = P.position(), was_playing = P.state == "playing" or P.state == "loading",
    })
end

function P.init(config)
    cfg = config
    Shuf.load()
    P.volume = cfg.volume
    P.autoplay = cfg.autoplay
    local st = U.load_table(STATE_PATH)
    if st then
        for _, e in ipairs(st.queue or {}) do
            if L.by_id[e.id] then P.queue[#P.queue + 1] = e end
        end
        P.history = st.history or {}
        P.volume = st.volume or P.volume
        P.shuffle = st.shuffle or false
        P.repeat_mode = st.repeat_mode or "off"
        if st.autoplay ~= nil then P.autoplay = st.autoplay end
        if st.current and L.by_id[st.current] then
            P.current = L.by_id[st.current]
            P.paused_pos = st.pos or 0
            P.state = "paused"
            if st.was_playing then P.cmd("resume") end
        end
    end
end

---------------------------------------------------------------------------
-- Position / info
---------------------------------------------------------------------------
function P.duration(song)
    song = song or P.current
    return song and L.duration_ms(song) or 0
end

local function current_seg()
    local now = U.epoch()
    for _, s in ipairs(segs) do
        if now < s.end_at or not s.done then return s end
    end
    return segs[#segs]
end

function P.position()
    if P.state == "paused" or P.state == "stopped" then return P.paused_pos end
    local s = current_seg()
    if not s then return P.paused_pos end
    local pos = s.base_off / BPMS + (U.epoch() - s.t0)
    return U.clamp(pos, 0, P.duration(s.song))
end

function P.up_next()
    if #segs >= 2 then return segs[#segs].song end
    if P.repeat_mode == "one" and P.current then return P.current end
    local e = P.queue[1]
    return e and L.by_id[e.id]
end

N.get_info = function()
    local s = P.current
    return {
        title = s and s.title or nil, artist = s and s.artist or nil,
        state = P.state, pos = P.position(), dur = P.duration(),
    }
end

---------------------------------------------------------------------------
-- Stream handling
---------------------------------------------------------------------------
local function close_seg(s)
    if s.handle then pcall(s.handle.close); s.handle = nil end
    if s.drive then Ch.unlock(s.drive); s.drive = nil end
end

local function drop_all()
    for i, s in ipairs(segs) do
        close_seg(s)
        -- An upcoming song that was taken from the queue but never became audible goes back to the front.
        if i > 1 and s.from_queue and U.epoch() < s.t0 then table.insert(P.queue, 1, { id = s.song.id }) end
    end
    segs = {}
    N.stop()
end

-- Open a song and create a stream for it starting at byte `off`, audible at time t0.
local function open_seg(song, off, t0)
    if #segs == 0 then P.state = "loading"; changed() end
    local d, err = Ch.ensure(song.disk, { lock = true })
    if not d then return nil, err end
    local path = fs.combine(d.mount, song.file)
    local h = fs.open(path, "rb")
    if not h then Ch.unlock(d); return nil, "missing file " .. path end
    off = math.max(0, math.floor(off))
    if off > 0 then h.seek("set", off) end
    stream_counter = stream_counter + 1
    -- The drive took time to load: never schedule in the past.
    t0 = math.max(t0, U.epoch() + cfg.start_delay_ms)
    local s = { song = song, stream = stream_counter, drive = d, handle = h,
        base_off = off, off = off, t0 = t0, idx = 0, done = false, end_at = t0, dec = dfpwm.INITIAL }
    segs[#segs + 1] = s
    return s
end

-- Choose and pop the song that follows. Returns song, from_queue.
local function take_next()
    if P.repeat_mode == "one" and P.current then return P.current, false end
    while #P.queue > 0 do
        local e = table.remove(P.queue, 1)
        local song = L.by_id[e.id]
        if e.auto then Shuf.advance(e.id) end
        if song then
            if P.repeat_mode == "all" then P.queue[#P.queue + 1] = { id = e.id } end
            return song, true
        end
    end
    if P.autoplay then return Shuf.next(P.current and P.current.id), false end
    return nil
end

-- Make sure the queue shows what autoplay will pick next, and preload its floppy.
local function plan_ahead()
    if P.autoplay and #P.queue == 0 and P.repeat_mode ~= "one" then
        local r = Shuf.peek(P.current and P.current.id)
        if r then P.queue[1] = { id = r.id, auto = true } end
    end
    local nxt = P.up_next()
    if nxt then Ch.prefetch(nxt.disk) end
end

local function start_song(song, off, t0, from_queue)
    if P.current and P.current ~= song and (#P.history == 0 or P.history[#P.history] ~= P.current.id) then
        P.history[#P.history + 1] = P.current.id
        if #P.history > 100 then table.remove(P.history, 1) end
    end
    local s, err = open_seg(song, off or 0, t0 or (U.epoch() + cfg.start_delay_ms))
    if not s then
        U.log("Can't play %s: %s", song.title, tostring(err))
        P.error = song.title .. ": " .. tostring(err)
        P.state = "stopped"
        P.paused_pos = 0
        changed()
        return false
    end
    s.from_queue = from_queue
    P.error = nil
    P.current = song
    P.state = "playing"
    plan_ahead()
    P.save()
    changed()
    return true
end

-- Send audio that is due; chain the next song when the current file runs out.
local function pump()
    local now = U.epoch()
    local s = segs[#segs]
    if s and not s.done then
        while s.end_at - now <= cfg.lead_ms do
            local data = s.handle.read(proto.CHUNK)
            if not data or #data == 0 then
                s.done = true
                close_seg(s)
                break
            end
            local play_at = s.t0 + (s.off - s.base_off) / BPMS
            -- Send the decoder state with the chunk so a speaker that joins here decodes in step.
            N.audio(s.stream, s.idx, play_at, P.volume, data, dfpwm.encode_state(s.dec))
            s.dec = dfpwm.advance(s.dec, data)
            s.idx = s.idx + 1
            s.off = s.off + #data
            s.end_at = s.t0 + (s.off - s.base_off) / BPMS
        end
    end

    -- Retire streams that have finished playing; the next one becomes "current".
    while #segs > 1 and segs[1].done and segs[1].end_at <= now do
        table.remove(segs, 1)
        local cur = segs[1]
        if P.current and P.current ~= cur.song then
            P.history[#P.history + 1] = P.current.id
            if #P.history > 100 then table.remove(P.history, 1) end
        end
        P.current = cur.song
        plan_ahead()
        P.save()
        changed()
    end

    s = segs[#segs]
    if s and s.done and #segs == 1 then
        -- Current file fully sent: line up the next one, starting exactly when this one ends.
        if s.end_at - now <= cfg.lead_ms then
            local song, from_queue = take_next()
            if song then
                local nseg, err = open_seg(song, 0, s.end_at)
                P.state = "playing"
                if nseg then
                    nseg.from_queue = from_queue
                    changed()
                else
                    U.log("Can't play %s: %s", song.title, tostring(err))
                end
            elseif now >= s.end_at then
                segs = {}
                P.state = "stopped"
                P.paused_pos = 0
                P.current = nil
                P.save()
                changed()
            end
        end
    end
end

local function next_wake()
    if P.state ~= "playing" then return nil end
    local s = segs[#segs]
    if not s then return nil end
    local t = s.end_at - cfg.lead_ms
    if segs[1] ~= s then t = math.min(t, segs[1].end_at) end
    if s.done then t = math.min(t, s.end_at) end
    return t
end

---------------------------------------------------------------------------
-- Commands (run on the player task so they never interleave with streaming)
---------------------------------------------------------------------------
local handlers = {}

function handlers.play(song, from_queue)
    drop_all()
    start_song(song, 0, nil, from_queue)
end

function handlers.play_queue_index(i)
    local e = table.remove(P.queue, i)
    if e and L.by_id[e.id] then handlers.play(L.by_id[e.id], true) end
end

function handlers.pause()
    if P.state ~= "playing" and P.state ~= "loading" then return end
    P.paused_pos = P.position()
    drop_all()
    P.state = "paused"
    P.save()
end

function handlers.resume()
    if P.state == "playing" then return end
    if not P.current then
        local song, fq = take_next()
        if song then start_song(song, 0, nil, fq) end
        return
    end
    drop_all()
    start_song(P.current, P.paused_pos * BPMS)
end

function handlers.toggle()
    if P.state == "playing" or P.state == "loading" then handlers.pause() else handlers.resume() end
end

function handlers.seek(ms)
    if not P.current then return end
    ms = U.clamp(ms, 0, math.max(0, P.duration() - 500))
    if P.state == "paused" or P.state == "stopped" then
        P.paused_pos = ms
        P.state = "paused"
        return
    end
    drop_all()
    -- Keep the current song out of history (it is still current).
    local cur = P.current
    P.current = nil
    start_song(cur, ms * BPMS)
end

function handlers.skip(delta) handlers.seek(P.position() + delta) end

function handlers.next()
    local upcoming = #segs >= 2 and segs[#segs] or nil
    local song, fq
    if upcoming then song, fq = upcoming.song, upcoming.from_queue
        upcoming.from_queue = false
    else song, fq = take_next() end
    drop_all()
    if song then start_song(song, 0, nil, fq)
    else P.state = "stopped"; P.current = nil; P.paused_pos = 0 end
end

function handlers.prev()
    if P.position() > 4000 or #P.history == 0 then return handlers.seek(0) end
    local id = table.remove(P.history)
    local song = L.by_id[id]
    if not song then return end
    if P.current then table.insert(P.queue, 1, { id = P.current.id }) end
    drop_all()
    P.current = nil
    start_song(song, 0)
end

function handlers.stop()
    drop_all()
    P.state = "stopped"
    P.paused_pos = 0
    P.current = nil
    P.save()
end

function handlers.resync()
    if P.state == "playing" then handlers.seek(P.position()) end
end

-- A song is being deleted (it is already out of the library). If it is playing, or its audio is
-- already being sent because it is up next, let go of it: its file must be closed before it can be
-- deleted. Playing, the music moves on to the next song; paused, it stops.
function handlers.release(id)
    local streaming = false
    for _, s in ipairs(segs) do
        if s.song.id == id then streaming = true; s.from_queue = false end -- never back into Up Next
    end
    if P.current and P.current.id == id then
        local playing = P.state == "playing" or P.state == "loading"
        local up = #segs >= 2 and segs[#segs] or nil
        local song, fq
        if playing and up and up.song.id ~= id then
            song, fq = up.song, up.from_queue
            up.from_queue = false
        end
        drop_all()
        -- Not current any more: it stays out of history, and Repeat One can't pick it again.
        P.current = nil
        P.paused_pos = 0
        P.state = "stopped"
        if playing then
            if not song then song, fq = take_next() end
            if song then start_song(song, 0, nil, fq) end
        end
        P.save()
    elseif streaming then
        -- It was lined up after the current song: take it back and carry on with the current one.
        handlers.seek(P.position())
    end
end

function P.cmd(name, ...)
    cmds[#cmds + 1] = { name, table.pack(...) }
    wake()
end

---------------------------------------------------------------------------
-- Queue editing (instant; safe to call from the UI)
---------------------------------------------------------------------------
function P.enqueue(song, front)
    local e = { id = song.id }
    -- Replace a placeholder autoplay pick.
    if P.queue[1] and P.queue[1].auto then table.remove(P.queue, 1) end
    if front then
        table.insert(P.queue, 1, e)
    elseif P.shuffle and #P.queue > 0 then
        table.insert(P.queue, math.random(1, #P.queue + 1), e)
    else
        P.queue[#P.queue + 1] = e
    end
    if P.state == "stopped" then P.cmd("resume") end
    plan_ahead()
    P.save()
    changed()
end

function P.remove(i)
    table.remove(P.queue, i)
    plan_ahead()
    P.save()
    changed()
end

function P.move(i, to)
    local e = table.remove(P.queue, i)
    if not e then return end
    table.insert(P.queue, U.clamp(to, 1, #P.queue + 1), e)
    plan_ahead()
    P.save()
    changed()
end

function P.clear_queue()
    P.queue = {}
    plan_ahead()
    P.save()
    changed()
end

function P.shuffle_queue()
    Shuf.queue(P.queue)
    plan_ahead()
    P.save()
    changed()
end

--- Is the song playing, paused, or in Up Next? Returns "current", "queued" or nil.
function P.uses(id)
    if P.current and P.current.id == id then return "current" end
    for _, e in ipairs(P.queue) do if e.id == id then return "queued" end end
    return nil
end

--- Let go of a song that is being deleted: out of Up Next and history now, and off the speakers
-- on the player task. Queues "jb_released" with the id once its file is closed.
function P.release(id)
    local q = {}
    for _, e in ipairs(P.queue) do if e.id ~= id then q[#q + 1] = e end end
    P.queue = q
    local h = {}
    for _, x in ipairs(P.history) do if x ~= id then h[#h + 1] = x end end
    P.history = h
    plan_ahead()
    P.save()
    changed()
    P.cmd("release", id)
end

function P.set_volume(v)
    P.volume = U.clamp(math.floor(v * 10 + 0.5) / 10, 0, 3)
    P.save()
    changed()
end

function P.toggle_shuffle()
    P.shuffle = not P.shuffle
    if P.shuffle then Shuf.queue(P.queue) end
    plan_ahead()
    P.save()
    changed()
end

function P.cycle_repeat()
    P.repeat_mode = ({ off = "all", all = "one", one = "off" })[P.repeat_mode]
    P.save()
    changed()
end

function P.toggle_autoplay()
    P.autoplay = not P.autoplay
    if not P.autoplay and P.queue[1] and P.queue[1].auto then table.remove(P.queue, 1) end
    plan_ahead()
    P.save()
    changed()
end

---------------------------------------------------------------------------
-- Task
---------------------------------------------------------------------------
function P.task()
    local timer
    local last_save = U.epoch()
    while true do
        while #cmds > 0 do
            local c = table.remove(cmds, 1)
            local ok, err = pcall(handlers[c[1]], table.unpack(c[2], 1, c[2].n))
            if not ok then U.log("Player error (%s): %s", c[1], tostring(err)) end
            if c[1] == "release" then os.queueEvent("jb_released", c[2][1]) end
            changed()
        end
        if P.state == "playing" then
            local ok, err = pcall(pump)
            if not ok then U.log("Stream error: %s", tostring(err)); handlers.stop(); changed() end
        end
        if U.epoch() - last_save > 10000 and P.state == "playing" then P.save(); last_save = U.epoch() end
        local at = next_wake()
        if at then timer = os.startTimer(math.max(0.05, (at - U.epoch()) / 1000)) else timer = nil end
        while true do
            local ev, id = os.pullEvent()
            if ev == "jb_player" or (ev == "timer" and id == timer) then break end
        end
    end
end

return P

end
__modules["master.ingest"] = function(...)
-- Song uploads. Drop .dfpwm files onto the master computer's screen (or put them in /upload by any
-- other means) and the master files them away by itself:
--
--   1. The drop is staged in /upload on the master's own drive, skipping songs already in the
--      library (same artist and title) and songs already waiting in /upload.
--   2. A background filer moves every staged song onto the fullest floppy that still has room,
--      loading floppies from the chest as needed and labelling blank ones as new "jb-NNN" floppies.
--      Songs that don't fit anywhere wait in /upload and are retried every minute, after every drop
--      and after every scan (add blank floppies to the chest to make room).
--
-- The artist and title come from the file name ("Artist__Title.dfpwm" or "Artist - Title.dfpwm").
-- Dropping a new jukebox.lua updates the master itself.
local U = require("master.util")
local L = require("master.library")
local Ch = require("master.changer")

local I = {}
I.DIR = "/upload"
I.busy = false     -- true while the filer is writing to floppies
I.last = nil       -- summary of the last upload, shown in the UI
I.pending = 0      -- songs waiting in /upload
I.problem = nil    -- why songs are still waiting, if they are

local RESERVE = 65536        -- left free on every floppy
local PER_FILE = 4096        -- filesystem slack allowed per file
local MASTER_RESERVE = 262144 -- left free on the master's own drive when staging
local RETRY_MS = 60000

local function size_of(h)
    local ok, size = pcall(h.seek, "end")
    pcall(h.seek, "set", 0)
    return ok and size or 0
end

local function read_all(h)
    local parts = {}
    while true do
        local chunk = h.read(65536)
        if not chunk or #chunk == 0 then break end
        parts[#parts + 1] = chunk
    end
    return table.concat(parts)
end

-- Copy from an open read handle to path. Returns true, or false and an error (and removes the
-- partial file).
local function copy_handle(h, path)
    pcall(h.seek, "set", 0)
    local out, err = fs.open(path, "wb")
    if not out then return false, err end
    local ok, e = pcall(function()
        while true do
            local chunk = h.read(65536)
            if not chunk or #chunk == 0 then break end
            out.write(chunk)
        end
    end)
    pcall(out.close)
    if not ok then pcall(fs.delete, path); return false, e end
    return true
end

local function copy_file(src, dst)
    local h, err = fs.open(src, "rb")
    if not h then return false, err end
    local ok, e = copy_handle(h, dst)
    h.close()
    if ok and fs.getSize(dst) ~= fs.getSize(src) then
        pcall(fs.delete, dst)
        return false, "short write"
    end
    return ok, e
end

--- A file name CC can store: no control characters or "*:<>?|/\.
function I.safe_name(name)
    name = name:gsub('[%c"%*:<>%?|/\\]', ""):gsub("%s+", " "):gsub("^[%s%.]+", ""):gsub("%s+$", "")
    return name
end

local function key_of(name)
    local title, artist = L.parse_filename(name)
    return L.song_key(artist, title), artist, title
end

local function label_of(name)
    local title, artist = L.parse_filename(name)
    return artist ~= "" and (artist .. " - " .. title) or title
end

local function list_staged()
    if not fs.isDir(I.DIR) then return {} end
    local out = {}
    for _, name in ipairs(fs.list(I.DIR)) do
        local path = fs.combine(I.DIR, name)
        if name:lower():match("%.dfpwm$") and not fs.isDir(path) then
            out[#out + 1] = { name = name, path = path, size = fs.getSize(path) }
        end
    end
    return out
end

local function count_staged()
    I.pending = #list_staged()
    return I.pending
end

local function names_list(list, max)
    local out = {}
    for i = 1, math.min(#list, max) do out[i] = list[i] end
    local s = table.concat(out, ", ")
    if #list > max then s = s .. (", and %d more"):format(#list - max) end
    return s
end

---------------------------------------------------------------------------
-- Receiving a drop (never waits, so a second drop is never missed)
---------------------------------------------------------------------------
function I.handle(transfer)
    U.changed("ingest")
    local ok, err = pcall(function()
        local files = transfer.getFiles()
        local audio, self_update = {}, nil

        for _, h in ipairs(files) do
            local name = h.getName():match("[^/\\]+$") or h.getName()
            local lname = name:lower()
            if lname:match("%.dfpwm$") then
                audio[#audio + 1] = { name = name, h = h, size = size_of(h) }
            elseif lname == "jukebox.lua" or lname == "startup.lua" then
                self_update = read_all(h)
            else
                U.log("Ignoring %s (not a .dfpwm file)", name)
            end
        end

        if self_update then
            local fn, e = load(self_update, "=jukebox", "t", {})
            if not fn then
                U.log("New jukebox.lua does not compile: %s", tostring(e))
            else
                U.write_file("/startup.lua", self_update)
                U.log("Master updated; rebooting in 2 seconds")
                I.last = "Master updated, rebooting"
                U.changed("ingest")
                sleep(2)
                os.reboot()
            end
        end
        if #audio == 0 then return end

        if not fs.isDir(I.DIR) then fs.makeDir(I.DIR) end
        local have = L.key_set()
        for _, f in ipairs(list_staged()) do have[(key_of(f.name))] = true end

        local free = fs.getFreeSpace(I.DIR) - MASTER_RESERVE
        local staged, dups, full = 0, {}, {}
        for _, a in ipairs(audio) do
            local name = I.safe_name(a.name)
            if not name:lower():match("%.dfpwm$") or #name <= 6 then name = "Untitled " .. U.epoch() .. ".dfpwm" end
            local key = key_of(name)
            if have[key] then
                dups[#dups + 1] = label_of(name)
            elseif a.size + PER_FILE > free then
                full[#full + 1] = label_of(name)
            else
                local okc, e = copy_handle(a.h, fs.combine(I.DIR, name))
                if okc then
                    staged = staged + 1
                    have[key] = true
                    free = free - a.size - PER_FILE
                else
                    U.log("Could not store %s: %s", name, tostring(e))
                    full[#full + 1] = label_of(name)
                end
            end
        end

        local msg = ("Received %d song%s"):format(staged, staged == 1 and "" or "s")
        if #dups > 0 then msg = msg .. (", skipped %d already in the library"):format(#dups) end
        if #full > 0 then msg = msg .. (", %d didn't fit on the master (drop them again later)"):format(#full) end
        I.last = msg
        U.log(msg)
        if #dups > 0 then U.log("Already have: %s", names_list(dups, 8)) end
        if #full > 0 then U.log("Not stored: %s", names_list(full, 8)) end
        count_staged()
        os.queueEvent("jb_upload")
    end)
    if transfer and transfer.getFiles then
        local okf, files = pcall(transfer.getFiles)
        for _, h in ipairs(okf and files or {}) do pcall(h.close) end
    end
    if not ok then
        I.last = "Upload failed: " .. tostring(err)
        U.log(I.last)
    end
    U.changed("ingest")
end

---------------------------------------------------------------------------
-- Filing staged songs onto floppies
---------------------------------------------------------------------------

-- Fullest known floppy that is in a chest or drive and has room for `bytes`, skipping `tried`.
local function fullest_with_room(bytes, tried)
    local best
    for label, info in pairs(L.disks) do
        if not tried[label] and info.free and info.free - RESERVE >= bytes + PER_FILE and Ch.where(label) then
            if not best or info.free < L.disks[best].free then best = label end
        end
    end
    return best
end

--- Move everything in /upload onto floppies. Returns the number of songs filed.
function I.file_pending()
    local staged = list_staged()
    I.pending = #staged
    if #staged == 0 then I.problem = nil; return 0 end
    -- Wait until every floppy has been read once, so duplicates and free space are known.
    if not Ch.scanned then I.problem = "waiting for the floppy scan"; return 0 end
    I.busy = true
    U.changed("ingest")

    -- Songs put in /upload by hand haven't been checked against the library yet.
    local have = L.key_set()
    local todo, dups = {}, {}
    for _, f in ipairs(staged) do
        local key = key_of(f.name)
        if have[key] then
            dups[#dups + 1] = label_of(f.name)
            fs.delete(f.path)
        else
            have[key] = true
            todo[#todo + 1] = f
        end
    end
    table.sort(todo, function(a, b) return a.size > b.size end)

    local filed, labels, problem = 0, {}, nil
    local tried = {}
    for _ = 1, 64 do
        if #todo == 0 then break end
        local smallest = todo[#todo].size
        local label = fullest_with_room(smallest, tried)
        local d, e, fresh
        if label then
            I.last = ("Filing %d song%s onto %s..."):format(#todo, #todo == 1 and "" or "s", label)
            U.changed("ingest")
            d, e = Ch.ensure(label, { lock = true })
        else
            label = Ch.next_free_label()
            I.last = ("Filing %d song%s onto a new floppy..."):format(#todo, #todo == 1 and "" or "s")
            U.changed("ingest")
            d, e = Ch.new_disk(label)
            fresh = true
            if d then U.log("Started new floppy %s in %s", label, d.name) end
        end
        if not d then
            if fresh then problem = tostring(e); break end
            U.log("Could not load %s: %s", label, tostring(e))
            tried[label] = true
        else
            local written, rest = {}, {}
            local okw, ew = pcall(function()
                for _, f in ipairs(todo) do
                    local dst = fs.combine(d.mount, f.name)
                    if fs.getFreeSpace(d.mount) - RESERVE < f.size + PER_FILE then
                        rest[#rest + 1] = f
                    elseif fs.exists(dst) and fs.getSize(dst) == f.size then
                        written[#written + 1] = f   -- already there (an earlier run stopped part way)
                    else
                        local okc, ec = copy_file(f.path, dst)
                        if okc then
                            written[#written + 1] = f
                        else
                            U.log("Could not write %s to %s: %s", f.name, label, tostring(ec))
                            rest[#rest + 1] = f
                        end
                    end
                end
            end)
            if not okw then U.log("Writing to %s failed: %s", label, tostring(ew)) end
            pcall(Ch.reindex, d)
            Ch.unlock(d)
            -- Only now that the floppy is indexed, so the songs are never in neither place.
            local done = {}
            for _, f in ipairs(written) do
                done[f] = true
                pcall(fs.delete, f.path)
            end
            local left = {}
            for _, f in ipairs(todo) do if not done[f] then left[#left + 1] = f end end
            todo = left
            filed = filed + #written
            if #written > 0 then labels[#labels + 1] = label end
            if #written == 0 then
                tried[label] = true
                if fresh then problem = "a new floppy had no room for these songs"; break end
            end
        end
    end
    if #todo > 0 and not problem then problem = "no floppy has room" end

    local msg
    if filed > 0 then
        msg = ("Added %d song%s to %s"):format(filed, filed == 1 and "" or "s", table.concat(labels, ", "))
    else
        msg = "Added no songs"
    end
    if #dups > 0 then msg = msg .. (", skipped %d already in the library"):format(#dups) end
    if #todo > 0 then msg = msg .. ("; %d waiting in /upload: %s"):format(#todo, problem) end
    if filed > 0 or #dups > 0 or problem ~= I.problem then U.log(msg) end
    if #dups > 0 then U.log("Already have: %s", names_list(dups, 8)) end
    I.last = msg
    I.problem = #todo > 0 and problem or nil
    I.pending = #todo
    I.busy = false
    U.changed("ingest")
    return filed
end

--- Receives drops.
function I.task()
    while true do
        local _, transfer = os.pullEvent("file_transfer")
        I.handle(transfer)
    end
end

--- Files staged songs: on boot (after the first scan), after every drop and scan, and every
-- minute while songs are waiting.
function I.filer_task()
    while true do
        local ok, err = pcall(I.file_pending)
        if not ok then
            I.busy = false
            I.last = "Upload failed: " .. tostring(err)
            U.log(I.last)
            U.changed("ingest")
        end
        local t = I.pending > 0 and os.startTimer(RETRY_MS / 1000) or nil
        while true do
            local ev, id = os.pullEvent()
            if ev == "jb_upload" or ev == "jb_scanned" or (ev == "timer" and id == t) then break end
        end
    end
end

--- Ask the filer to look at /upload now.
function I.kick()
    os.queueEvent("jb_upload")
end

return I

end
__modules["master.delete"] = function(...)
-- Deleting songs. A song is a file on a floppy, so deleting one means loading that floppy and
-- deleting the file. In order:
--   1. The song leaves the library index at once, so nothing new picks it (search, autoplay).
--   2. The player lets go of it: out of Up Next and history, and if it is playing or lined up next
--      the stream is closed (the music moves on to the next song).
--   3. The floppy is loaded from its chest (or found in a drive) and the file deleted.
-- If the floppy can't be reached or the file won't go, the song is put back in the library.
local U = require("master.util")
local L = require("master.library")
local Ch = require("master.changer")
local P = require("master.player")

local D = {}
local jobs = {}
D.current = nil   -- song being deleted now

--- Delete `song` in the background. done(ok, err) is called when it has finished.
function D.request(song, done)
    if D.current == song then return end
    for _, j in ipairs(jobs) do if j.song == song then return end end
    jobs[#jobs + 1] = { song = song, done = done }
    os.queueEvent("jb_delete")
end

-- Wait until the player has closed the song's file (or give up after a while).
local function wait_released(id)
    local t = os.startTimer(10)
    while true do
        local ev, a = os.pullEvent()
        if ev == "jb_released" and a == id then return true end
        if ev == "timer" and a == t then return false end
    end
end

local function delete(song)
    local label, file = song.disk, song.file
    L.remove_file(label, file)
    P.release(song.id)
    if not wait_released(song.id) then U.log("Delete: the player did not answer; deleting anyway") end

    local d, err = Ch.ensure(label, { lock = true })
    if not d then return false, err end
    local path = fs.combine(d.mount, file)
    local ok, e = pcall(function() if fs.exists(path) then fs.delete(path) end end)
    local gone = not fs.exists(path)
    local okf, free = pcall(fs.getFreeSpace, d.mount)
    Ch.unlock(d)
    if not ok or not gone then return false, e or "the file is still there" end
    -- Again: a scan may have read the floppy in the meantime. Also records the space freed.
    L.remove_file(label, file, okf and free or nil)
    U.log("Deleted %s from %s", file, label)
    return true
end

function D.task()
    while true do
        while #jobs > 0 do
            local job = table.remove(jobs, 1)
            D.current = job.song
            local ok, res, err = pcall(delete, job.song)
            D.current = nil
            if not ok then res, err = false, res end
            if not res then
                L.restore(job.song)
                U.log("Couldn't delete %s: %s", job.song.file, tostring(err))
            end
            if job.done then pcall(job.done, res, err) end
            U.changed("library")
        end
        os.pullEvent("jb_delete")
    end
end

return D

end
__modules["master.installer"] = function(...)
-- Speaker installer floppy. Put the floppy in a disk drive next to a new speaker computer and turn it
-- on: the computer installs the speaker program (with the key baked in) and starts playing. The same
-- floppy sets up now-playing displays (a computer with a monitor and no speaker).
local U = require("master.util")
local L = require("master.library")
local Ch = require("master.changer")

local Inst = {}

local LOADER = [=[
-- Jukebox speaker installer (runs from the floppy at boot).
local dir = fs.getDir(shell.getRunningProgram())
if fs.exists("/jukebox/secret") then
    -- This is the master (its disk drives are on the network): never install a speaker here.
    if fs.exists("/startup.lua") then shell.run("/startup.lua") end
    return
end
local h = fs.open(fs.combine(dir, "jukebox-speaker.lua"), "rb")
local code = h.readAll()
h.close()
local cur
if fs.exists("/startup.lua") then
    local c = fs.open("/startup.lua", "rb"); cur = c.readAll(); c.close()
end
if cur ~= code then
    local o = fs.open("/startup.lua", "wb"); o.write(code); o.close()
    print("Jukebox speaker installed.")
end
if not os.getComputerLabel() then
    -- A monitor and no speaker: this computer is a now-playing display.
    local display = peripheral.find("monitor") and not peripheral.find("speaker")
    os.setComputerLabel((display and "display-" or "speaker-") .. os.getComputerID())
end
print("You can take the floppy out now.")
sleep(1)
shell.run("/startup.lua")
]=]

function Inst.speaker_with_secret(template, secret)
    local token = '"@' .. '@SECRET@' .. '@"'
    local at = template:find(token, 1, true)
    if not at then return template end
    return template:sub(1, at - 1) .. '"' .. secret .. '"' .. template:sub(at + #token)
end

-- GPS host setup floppy. CC computers can't read their own position, so speakers find theirs with GPS:
-- four or more computers with ender modems at known spots answer "where am I?" pings. This floppy turns
-- the computer it boots in into one of those hosts after asking once for its coordinates.
local GPS_LOADER = [=[
-- Jukebox GPS host setup (runs from the floppy at boot).
if fs.exists("/jukebox/secret") or fs.exists("/.jukebox/key") then
    -- A jukebox master or speaker: leave it alone.
    if fs.exists("/startup.lua") then shell.run("/startup.lua") end
    return
end
local modem
for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "modem") and peripheral.call(n, "isWireless") then modem = n end
end
term.clear(); term.setCursorPos(1, 1)
print("Jukebox GPS host setup")
print("")
if not modem then
    printError("Attach an ender modem to this computer first, then reboot it.")
    return
end
print("Press F3 and look at this computer to read")
print("its block position (Targeted Block).")
print("")
local x, y, z
while not x do
    write("x y z: ")
    x, y, z = read():match("^%s*(%-?%d+)[%s,]+(%-?%d+)[%s,]+(%-?%d+)%s*$")
    if not x then print("Type three whole numbers, like: 120 64 -340") end
end
local h = fs.open("/startup.lua", "w")
h.write(("-- Jukebox GPS host\nshell.run(\"gps\", \"host\", %s, %s, %s)\n"):format(x, y, z))
h.close()
if not os.getComputerLabel() then os.setComputerLabel("gps-host-" .. os.getComputerID()) end
print("")
print("Done. This computer is a GPS host at " .. x .. " " .. y .. " " .. z .. ".")
print("Take the floppy out; it starts by itself from now on.")
sleep(2)
shell.run("/startup.lua")
]=]

local function write_floppy(label, files)
    local target
    for _, d in ipairs(Ch.drive_list) do
        if d.mount and d.locks == 0 and not L.disk_number(d.label) then target = d; break end
    end
    local locked = false
    if not target then
        local d, err = Ch.new_disk(label)
        if not d then return false, "Put an empty floppy in a disk drive or chest first (" .. tostring(err) .. ")" end
        target, locked = d, true
    end
    local ok, err = pcall(function()
        for name, data in pairs(files) do U.write_file(fs.combine(target.mount, name), data) end
        peripheral.call(target.name, "setDiskLabel", label)
        target.label = label
    end)
    if locked then Ch.unlock(target) end
    if not ok then return false, "Writing the floppy failed: " .. tostring(err) end
    U.log("%s floppy written in %s", label, target.name)
    return true, target.name
end

--- Write a GPS host setup floppy. Returns ok, message.
function Inst.make_gps()
    local ok, where = write_floppy("jukebox-gps", { ["startup.lua"] = GPS_LOADER })
    if not ok then return false, where end
    return true, "GPS floppy ready in " .. where .. ". Boot 4+ computers with ender modems from it."
end

--- Write an installer to a floppy. Uses a non-song floppy already in a drive, or a blank one from
-- the storage chests. Returns ok, message.
function Inst.make(template, secret)
    local target
    for _, d in ipairs(Ch.drive_list) do
        if d.mount and d.locks == 0 and not L.disk_number(d.label) then target = d; break end
    end
    local locked = false
    if not target then
        local d, err = Ch.new_disk("jukebox-installer")
        if not d then return false, "Put an empty floppy in a disk drive or chest first (" .. tostring(err) .. ")" end
        target, locked = d, true
    end
    local ok, err = pcall(function()
        U.write_file(fs.combine(target.mount, "jukebox-speaker.lua"), Inst.speaker_with_secret(template, secret))
        U.write_file(fs.combine(target.mount, "startup.lua"), LOADER)
        peripheral.call(target.name, "setDiskLabel", "jukebox-installer")
        target.label = "jukebox-installer"
    end)
    if locked then Ch.unlock(target) end
    if not ok then return false, "Installer failed: " .. tostring(err) end
    U.log("Installer floppy written in %s", target.name)
    return true, "Installer floppy ready in " .. target.name .. ". KEEP IT PRIVATE: it contains the key."
end

return Inst

end
__modules["master.commands"] = function(...)
-- Typed commands for the master's own screen: everything the monitor does, without the on-screen
-- keyboard. Cmd.run(line) runs one command line and writes its output through Cmd.out.
local U = require("master.util")
local L = require("master.library")
local P = require("master.player")
local N = require("master.net")
local I = require("master.ingest")
local Del = require("master.delete")

local Cmd = {}
Cmd.actions = {}                         -- rescan / installer / gps_disk / show_key (set by main and console)
Cmd.out = function(text, colour) end     -- set by the console
local results = {}                       -- songs listed by the last find / queue, for "play 3"
local results_are_queue = false          -- true when results came from "queue" (numbers = queue slots)
local to_delete = nil                    -- song "delete" asked about; "yes" deletes it

local function say(fmt, ...)
    Cmd.out(select("#", ...) > 0 and fmt:format(...) or fmt)
end
local function warn(fmt, ...)
    Cmd.out(select("#", ...) > 0 and fmt:format(...) or fmt, colors.orange)
end

--- Split a line into words. "Double quotes" keep spaces together.
function Cmd.split(line)
    local words, i = {}, 1
    while true do
        local s = line:find("%S", i)
        if not s then break end
        if line:sub(s, s) == '"' then
            local e = line:find('"', s + 1, true)
            words[#words + 1] = line:sub(s + 1, (e or #line + 1) - 1)
            i = (e or #line) + 1
        else
            local e = line:find("%s", s) or #line + 1
            words[#words + 1] = line:sub(s, e - 1)
            i = e
        end
    end
    return words
end

---------------------------------------------------------------------------
-- Lookups
---------------------------------------------------------------------------
local function speaker_list()
    local list = {}
    for _, s in pairs(N.speakers) do list[#list + 1] = s end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

local function speaker_name(s) return s.label or ("speaker #" .. s.id) end

--- Find a speaker by computer ID, exact name, or a unique part of its name.
-- Returns the speaker, or nil and an error message.
function Cmd.find_speaker(ref)
    if not ref or ref == "" then return nil, "Which speaker? Give its ID or name (see: speakers)" end
    local id = tonumber((ref:gsub("^#", "")))
    if id and N.speakers[id] then return N.speakers[id] end
    local want = ref:lower()
    local partial = {}
    for _, s in ipairs(speaker_list()) do
        local name = (s.label or ""):lower()
        if name == want then return s end
        if name:find(want, 1, true) then partial[#partial + 1] = s end
    end
    if #partial == 1 then return partial[1] end
    if #partial > 1 then
        local names = {}
        for i, s in ipairs(partial) do names[i] = ("%s (#%d)"):format(speaker_name(s), s.id) end
        return nil, "\"" .. ref .. "\" matches " .. table.concat(names, ", ") .. ". Use the ID."
    end
    return nil, "No speaker called \"" .. ref .. "\" (see: speakers)"
end

local function song_line(i, s)
    return ("%3d  %s - %s  %s"):format(i, s.title or "?", (s.artist and s.artist ~= "") and s.artist or "Unknown Artist",
        U.fmt_time(L.duration_ms(s)))
end

local function list_songs(songs, limit)
    results, results_are_queue = {}, false
    for i, s in ipairs(songs) do
        results[i] = s
        if i <= limit then say(song_line(i, s)) end
    end
    if #songs > limit then say("     ... and %d more. Add words to narrow it down.", #songs - limit) end
end

--- A song from a number (from the last list) or search words.
-- Returns song, queue slot (when the number came from "queue"), or nil, error.
local function find_song(args)
    if #args == 0 then return nil, "Which song? Give a number from the last list, or some words to search for." end
    local n = #args == 1 and tonumber(args[1])
    if n and results[n] then
        if results_are_queue then
            local e = P.queue[n]
            if not (e and e.id == results[n].id) then return nil, "Up Next has changed; type queue again" end
            return results[n], n
        end
        return results[n]
    end
    local songs = L.search(table.concat(args, " "))
    if #songs == 0 then return nil, "No songs match \"" .. table.concat(args, " ") .. "\"" end
    if #songs > 1 then
        results, results_are_queue = songs, false
        say("%d songs match; using the first. Pick another with its number:", #songs)
        for i = 1, math.min(5, #songs) do say(song_line(i, songs[i])) end
    end
    return songs[1]
end

local function on_off(arg, current)
    if arg == nil then return not current end
    arg = arg:lower()
    if arg == "on" or arg == "yes" or arg == "1" then return true end
    if arg == "off" or arg == "no" or arg == "0" then return false end
end

local function pct(arg)
    local n = tonumber((tostring(arg or ""):gsub("%%$", ""):gsub("^%+", "")))
    return n
end

local function fmt_pos(p) return p and ("%d, %d, %d"):format(p[1], p[2], p[3]) or "unknown" end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
-- Each: { usage, help, fn(args, rest) }. rest is the text after the command word.
local C = {}
Cmd.commands = C
local order = {}
local function def(name, usage, help, fn)
    C[name] = { usage = usage, help = help, fn = fn }
    order[#order + 1] = name
end
local alias = { ["?"] = "help", search = "find", ls = "find", np = "status", now = "status",
    volume = "vol", spk = "speakers", up = "queue", q = "queue", rm = "remove", label = "rename",
    location = "pos", loc = "pos", back = "prev", resume = "play" }
Cmd.alias = alias

def("help", "help [command]", "List commands, or explain one.", function(args)
    local name = args[1] and (alias[args[1]:lower()] or args[1]:lower())
    if name and C[name] then
        say(C[name].usage)
        say("  " .. C[name].help)
        return
    end
    say("Playback:  play [song], pause, skip, prev, stop, seek m:ss, vol 0-100")
    say("Songs:     find <words>, add <song>, next <song>, queue, remove <n>, clear, delete <song>")
    say("Modes:     shuffle, repeat [off|all|one], autoplay [on|off]")
    say("Speakers:  speakers, rename <spk> <name>, vol <spk> <0-200>, mute/unmute <spk|all>")
    say("           pos <spk> <x> <y> <z>|clear, forget <spk>, update [spk], resync")
    say("Other:     status, scan [full], upload, installer, gpsdisk, key, key set <key>")
    say("<song> is words to search for, or a number from the last list. <spk> is an ID or name.")
    say("Up/Down recall earlier commands; Tab completes. 'help <command>' for more.")
end)

def("status", "status", "What's playing, the modes, and how many speakers are online.", function()
    local s = P.current
    if s then
        say("%s: %s - %s  %s / %s", P.state == "playing" and "Playing" or (P.state:gsub("^%l", string.upper)),
            s.title, s.artist ~= "" and s.artist or "Unknown Artist", U.fmt_time(P.position()), U.fmt_time(P.duration()))
    else
        say("Not playing")
    end
    local nxt = P.up_next()
    if nxt then say("Up next: %s - %s  (%d queued)", nxt.title, nxt.artist, #P.queue) end
    say("Volume %d%%   shuffle %s   repeat %s   autoplay %s   speakers online %d",
        math.floor(P.volume / 3 * 100 + 0.5), P.shuffle and "on" or "off", P.repeat_mode,
        P.autoplay and "on" or "off", N.online_count())
end)

---------------------------------------------------------------------------
def("play", "play [song]", "Play a song now. With no song, resume (or start the queue).", function(args)
    if #args == 0 then P.cmd("resume"); say("Resuming"); return end
    local s, slot = find_song(args)
    if not s then return warn(slot) end
    if type(slot) == "number" then P.cmd("play_queue_index", slot) else P.cmd("play", s) end
    say("Playing %s - %s", s.title, s.artist)
end)

def("pause", "pause", "Pause playback.", function() P.cmd("pause"); say("Paused") end)
def("skip", "skip", "Skip to the next song.", function() P.cmd("next"); say("Skipping") end)
def("prev", "prev", "Restart this song, or go back one if it just started.", function() P.cmd("prev") end)
def("stop", "stop", "Stop playback.", function() P.cmd("stop"); say("Stopped") end)

def("seek", "seek <m:ss | seconds>", "Jump to a point in the current song.", function(args)
    local a = args[1] or ""
    local m, s = a:match("^(%d+):(%d%d?)$")
    local secs = m and (tonumber(m) * 60 + tonumber(s)) or tonumber(a)
    if not secs then return warn("Usage: seek 1:30") end
    if not P.current then return warn("Nothing is playing") end
    P.cmd("seek", secs * 1000)
end)

def("vol", "vol <0-100>  |  vol <spk> <0-200>",
    "Master volume in percent (100 is the speakers' maximum), or one speaker's own volume.", function(args)
    if #args == 0 then
        return say("Volume %d%%", math.floor(P.volume / 3 * 100 + 0.5))
    end
    if #args == 1 then
        local a = args[1]
        local cur = P.volume / 3 * 100
        local n = pct(a)
        if not n then return warn("Usage: vol 60  (or vol +10, vol -10, vol <speaker> 50)") end
        if a:match("^[+-]") then n = cur + n end
        P.set_volume(U.clamp(n, 0, 100) / 100 * 3)
        return say("Volume %d%%", math.floor(P.volume / 3 * 100 + 0.5))
    end
    local s, err = Cmd.find_speaker(table.concat(args, " ", 1, #args - 1))
    if not s then return warn(err) end
    local n = pct(args[#args])
    if not n then return warn("Usage: vol <speaker> 50") end
    N.set_gain(s.id, U.clamp(n, 0, 200) / 100)
    say("%s volume %d%%", speaker_name(s), math.floor((N.gains[s.id] or 1) * 100 + 0.5))
end)

---------------------------------------------------------------------------
def("find", "find <words>", "Search titles and artists. Then: play 3, add 3, next 3.", function(args)
    if #args == 0 then return warn("Usage: find <words>") end
    local songs = L.search(table.concat(args, " "))
    if #songs == 0 then return warn("No songs match \"%s\"", table.concat(args, " ")) end
    list_songs(songs, 10)
end)

def("add", "add <song>", "Add a song to the end of Up Next.", function(args)
    local s, err = find_song(args)
    if not s then return warn(err) end
    P.enqueue(s, false)
    say("Added %s - %s", s.title, s.artist)
end)

def("next", "next [song]", "Play a song after the current one. With no song, skip to the next one.", function(args)
    if #args == 0 then P.cmd("next"); return say("Skipping") end
    local s, err = find_song(args)
    if not s then return warn(err) end
    P.enqueue(s, true)
    say("Playing next: %s - %s", s.title, s.artist)
end)

def("queue", "queue", "List Up Next. Then: play 2, remove 2.", function()
    local songs = {}
    for _, e in ipairs(P.queue) do
        if L.by_id[e.id] and not e.auto then songs[#songs + 1] = L.by_id[e.id] end
    end
    if #songs == 0 then
        say(P.autoplay and "Up Next is empty; autoplay picks random songs." or "Up Next is empty.")
        results = {}
        return
    end
    say("Up Next (%d):", #songs)
    list_songs(songs, 15)
    results_are_queue = true
end)

def("delete", "delete <song>", "Delete a song from its floppy for good. Asks first: type yes to go ahead.", function(args)
    local s, err = find_song(args)
    if not s then return warn(err) end
    say("Delete %s - %s from floppy %s? This can't be undone.", s.title,
        s.artist ~= "" and s.artist or "Unknown Artist", tostring(s.disk))
    local use = P.uses(s.id)
    if use == "current" then say("It's the current song: the music moves on (or stops, if paused).")
    elseif use == "queued" then say("It also comes out of Up Next.") end
    say("Type yes to delete it, anything else to keep it.")
    to_delete = s
end)

def("remove", "remove <n>", "Remove song n from Up Next (numbers from: queue).", function(args)
    local n = tonumber(args[1] or "")
    if not n or not P.queue[n] or P.queue[n].auto then return warn("Usage: remove <n>, with n from: queue") end
    local s = L.by_id[P.queue[n].id]
    P.remove(n)
    say("Removed %s", s and s.title or "song")
    results, results_are_queue = {}, false
end)

def("clear", "clear", "Empty Up Next.", function() P.clear_queue(); say("Up Next cleared") end)

def("shuffle", "shuffle [on|off]", "Turn shuffle on or off (no word: switch it).", function(args)
    local v = on_off(args[1], P.shuffle)
    if v == nil then return warn("Usage: shuffle on|off") end
    if v ~= P.shuffle then P.toggle_shuffle() end
    say("Shuffle %s", P.shuffle and "on" or "off")
end)

def("repeat", "repeat [off|all|one]", "Set repeat (no word: go to the next mode).", function(args)
    local want = args[1] and args[1]:lower()
    if want and want ~= "off" and want ~= "all" and want ~= "one" then return warn("Usage: repeat off|all|one") end
    if not want then P.cycle_repeat()
    else for _ = 1, 3 do if P.repeat_mode == want then break end; P.cycle_repeat() end end
    say("Repeat %s", P.repeat_mode)
end)

def("autoplay", "autoplay [on|off]", "Play random songs when Up Next runs out.", function(args)
    local v = on_off(args[1], P.autoplay)
    if v == nil then return warn("Usage: autoplay on|off") end
    if v ~= P.autoplay then P.toggle_autoplay() end
    say("Autoplay %s", P.autoplay and "on" or "off")
end)

---------------------------------------------------------------------------
def("speakers", "speakers", "Every speaker and display: ID, name, online (on/off), volume, position.", function()
    local list = speaker_list()
    if #list == 0 then return say("No speakers have checked in yet") end
    for _, s in ipairs(list) do
        local g = N.gains[s.id] or 1
        local pos, src = N.position(s)
        say("#%-3d %-14s %-3s %-5s %s%s%s", s.id, speaker_name(s):sub(1, 14), N.online(s) and "on" or "off",
            g == 0 and "muted" or (math.floor(g * 100 + 0.5) .. "%"), fmt_pos(pos), src == "manual" and " (by hand)" or "",
            N.is_display(s) and "  display" or ((s.nmon or 0) > 0 and "  + display" or ""))
    end
end)

def("rename", "rename <spk> <new name>", "Rename a speaker (sets its computer label).", function(args)
    if #args < 2 then return warn("Usage: rename <speaker> <new name>") end
    local s, err = Cmd.find_speaker(args[1])
    if not s then return warn(err) end
    local name = table.concat(args, " ", 2):gsub("[^%w%-_ '&%.]", ""):sub(1, 32)
    if name == "" then return warn("That name has no usable characters") end
    local old = speaker_name(s)
    N.rename(s.id, name)
    say("Renamed %s to %s%s", old, name, N.online(s) and "" or " (applies when it comes back online)")
end)

local function each_target(ref, fn)
    if ref and ref:lower() == "all" then
        for _, s in ipairs(speaker_list()) do fn(s) end
        return true
    end
    local s, err = Cmd.find_speaker(ref)
    if not s then warn(err); return false end
    fn(s)
    return true
end

def("mute", "mute <spk|all>", "Silence a speaker. It stays in sync, so unmute is instant.", function(args, rest)
    if rest == "" then return warn("Usage: mute <speaker|all>") end
    each_target(rest, function(s) N.set_gain(s.id, 0); say("Muted %s", speaker_name(s)) end)
end)

def("unmute", "unmute <spk|all>", "Undo mute (back to 100%).", function(args, rest)
    if rest == "" then return warn("Usage: unmute <speaker|all>") end
    each_target(rest, function(s) N.set_gain(s.id, 1); say("Unmuted %s", speaker_name(s)) end)
end)

def("pos", "pos <spk> <x> <y> <z>  |  pos <spk> clear",
    "Type a speaker's position by hand (for speakers without GPS).", function(args)
    local s, err = Cmd.find_speaker(args[1])
    if not s then return warn(err) end
    if args[2] and args[2]:lower() == "clear" then
        N.set_location(s.id, nil)
        return say("Cleared %s's typed position", speaker_name(s))
    end
    local x, y, z = tonumber(args[2] or ""), tonumber(args[3] or ""), tonumber(args[4] or "")
    if not (x and y and z) then return warn("Usage: pos <speaker> <x> <y> <z>") end
    N.set_location(s.id, math.floor(x), math.floor(y), math.floor(z))
    say("%s is at %s%s", speaker_name(s), fmt_pos({ math.floor(x), math.floor(y), math.floor(z) }), s.pos and " (its GPS position still wins)" or "")
end)

def("forget", "forget <spk>", "Remove a speaker from the list (it reappears if it checks in again).", function(args, rest)
    local s, err = Cmd.find_speaker(rest)
    if not s then return warn(err) end
    N.forget(s.id)
    say("Forgot %s", speaker_name(s))
end)

def("update", "update [spk]", "Send the latest speaker program to every speaker, or one.", function(args, rest)
    if rest == "" then return N.update("*") end
    local s, err = Cmd.find_speaker(rest)
    if not s then return warn(err) end
    N.update(s.id)
end)

def("resync", "resync", "Restart the stream so every speaker lines up again.", function()
    P.cmd("resync"); say("Re-syncing all speakers")
end)

---------------------------------------------------------------------------
def("scan", "scan [full]", "Read new floppies; 'full' re-reads every floppy.", function(args)
    local full = args[1] and args[1]:lower() == "full"
    Cmd.actions.rescan(full)
    say(full and "Re-reading every floppy..." or "Scanning for new floppies...")
end)

def("upload", "upload", "Show songs waiting in /upload and try to file them onto floppies now.", function()
    if I.pending == 0 then
        say("Nothing waiting. Drop .dfpwm files on this screen to add songs.")
    else
        say("%d song%s waiting in /upload%s. Trying again now...", I.pending, I.pending == 1 and "" or "s",
            I.problem and (": " .. I.problem) or "")
    end
    Cmd.actions.upload()
end)

def("installer", "installer", "Write a speaker installer floppy.", function()
    local _, msg = Cmd.actions.installer(); say(msg)
end)

def("gpsdisk", "gpsdisk", "Write a GPS host floppy.", function()
    local _, msg = Cmd.actions.gps_disk(); say(msg)
end)

def("key", "key  |  key set <key>",
    "Show the network key for 20 seconds, or replace it (e.g. a new master taking over old speakers).",
    function(args, rest)
        local sub = args[1] and args[1]:lower()
        if not sub then
            Cmd.actions.show_key(); say("Key shown at the top for 20 seconds")
            return
        end
        if sub ~= "set" or not args[2] then return warn("Usage: key  |  key set <key>") end
        local ok, err = Cmd.actions.set_key((rest:gsub("^%S+%s*", "")))
        if not ok then return warn(err) end
        say("Key changed. Restarting in 3 seconds to use it.")
        say("Speakers set up with the old key won't hear this master: make a new installer floppy, or on each speaker run rm /.jukebox/key and reboot.")
    end)

Cmd.order = order

---------------------------------------------------------------------------
function Cmd.run(line)
    local words = Cmd.split(line)
    local pending = to_delete
    to_delete = nil
    if pending and #words == 1 and (words[1]:lower() == "yes" or words[1]:lower() == "y") then
        if not L.by_id[pending.id] then return warn("%s is no longer in the library", pending.title) end
        say("Deleting %s...", pending.title)
        Del.request(pending, function(ok, err)
            if ok then say("Deleted %s - %s", pending.title, pending.artist)
            else warn("Couldn't delete %s: %s", pending.title, tostring(err)) end
        end)
        return
    end
    if pending then say("Kept %s", pending.title) end
    if #words == 0 then return end
    local name = words[1]:lower()
    name = alias[name] or name
    local c = C[name]
    if not c then return warn("Unknown command \"%s\". Type help for the list.", words[1]) end
    table.remove(words, 1)
    local rest = line:gsub("^%s*%S+%s*", ""):gsub("%s+$", ""):gsub('^"(.*)"$', "%1")
    local ok, err = pcall(c.fn, words, rest)
    if not ok then warn("Error: %s", tostring(err)) end
end

--- Tab completion: the completed line, or nil and a list of options to show.
function Cmd.complete(line)
    local words = Cmd.split(line)
    local trailing = line:match("%s$") ~= nil
    if #words == 0 or (#words == 1 and not trailing) then
        local part = (words[1] or ""):lower()
        local hits = {}
        for _, n in ipairs(order) do if n:sub(1, #part) == part then hits[#hits + 1] = n end end
        if #hits == 1 then return hits[1] .. " " end
        return nil, hits
    end
    -- Second word of a speaker command: complete speaker names.
    local name = alias[words[1]:lower()] or words[1]:lower()
    local spk_cmds = { rename = true, mute = true, unmute = true, pos = true, forget = true, update = true, vol = true }
    if spk_cmds[name] and ((#words == 2 and not trailing) or (#words == 1 and trailing)) then
        local part = (words[2] or ""):lower()
        local hits = {}
        for _, s in ipairs(speaker_list()) do
            if s.label and s.label:lower():sub(1, #part) == part then hits[#hits + 1] = s.label end
        end
        if #hits == 1 then
            local label = hits[1]:find(" ") and ('"' .. hits[1] .. '"') or hits[1]
            return words[1] .. " " .. label .. " "
        end
        return nil, hits
    end
    return nil, {}
end

return Cmd

end
__modules["master.console"] = function(...)
-- The master computer's own screen: status, log, a command line, and the drop target for new songs.
-- Typing never blocks anything: the line editor runs inside this task's event loop, so the status and
-- log keep updating while you type. Commands live in master/commands.lua.
local U = require("master.util")
local L = require("master.library")
local P = require("master.player")
local N = require("master.net")
local Ch = require("master.changer")
local I = require("master.ingest")
local K = require("master.keys")
local Cmd = require("master.commands")

local Con = {}
Con.actions = {}
local show_key_until = 0
local secret

local LOG_TOP = 7
local input, cursor = "", 0        -- the line being typed; cursor = characters before the caret
local history, hist_i = {}, nil
local scroll = 0                   -- log lines scrolled back from the bottom

function Con.init(s) secret = s end

local function line(y, text, fg, bg)
    local w = term.getSize()
    term.setCursorPos(1, y)
    term.setBackgroundColor(bg or colors.black)
    term.setTextColor(fg or colors.white)
    term.write(U.fit(text, w))
end

-- Command output, wrapped to the screen width.
local function out(text, colour)
    local w = term.getSize()
    w = math.max(10, w - 1)
    text = tostring(text)
    local indent = text:match("^%s*")
    repeat
        local piece = text
        if #text > w then
            local cut = text:sub(1, w):match("^.*()%s") or w + 1
            if cut <= #indent + 1 then cut = w + 1 end
            piece, text = text:sub(1, cut - 1), indent .. "  " .. text:sub(cut):gsub("^%s+", "")
        else
            text = ""
        end
        U.out(piece, colour)
    until text == ""
end

local function log_lines()
    local _, h = term.getSize()
    local n = h - LOG_TOP          -- the last row is the command line
    if I.busy then n = n - 1 end
    return n
end

function Con.draw()
    local w, h = term.getSize()
    line(1, " Jukebox master  #" .. os.getComputerID() .. "   build " .. tostring(N.speaker_build), colors.black, colors.cyan)
    local keytext = U.epoch() < show_key_until and K.pretty(secret) or "(type key to show)"
    line(2, " Key: " .. keytext, colors.yellow)
    line(3, (" Channel %d   modem %s   monitor %s"):format(N.channel or 0, N.modem_name or "NONE",
        Con.monitor_name or "none"), colors.lightGray)
    local nd = 0
    for _ in pairs(L.disks) do nd = nd + 1 end
    line(4, (" %d songs / %d floppies   drives %d   chests %d   changer: %s"):format(#L.songs, nd,
        #Ch.drive_list, #Ch.invs, Ch.status), colors.lightGray)
    line(5, (" Speakers online: %d   Now: %s [%s]"):format(N.online_count(),
        P.current and P.current.title or "-", P.state), colors.lightGray)
    if I.pending > 0 and not I.busy then
        line(6, (" %d song%s waiting in /upload: %s"):format(I.pending, I.pending == 1 and "" or "s",
            I.problem or "filing soon"), colors.black, colors.orange)
    else
        line(6, " Type help for commands. Drop .dfpwm song files here to add them.", colors.white, colors.gray)
    end

    local n = log_lines()
    scroll = U.clamp(scroll, 0, math.max(0, #U.logs - n))
    local start = math.max(1, #U.logs - n + 1 - scroll)
    for i = 0, n - 1 do
        local l = U.logs[start + i]
        if type(l) == "table" then line(LOG_TOP + i, " " .. l.text, l.colour or colors.white)
        else line(LOG_TOP + i, l and (" " .. l) or "", colors.lightGray) end
    end
    if I.busy then line(h - 1, " " .. (I.last or "Importing..."), colors.black, colors.yellow) end

    -- Command line, scrolled sideways if it's longer than the screen.
    local room = w - 3
    local first = math.max(0, cursor - room)
    line(h, (scroll > 0 and "^ " or "> ") .. input:sub(first + 1, first + room),
        colors.white, colors.black)
    term.setCursorPos(3 + cursor - first, h)
    term.setTextColor(colors.white)
    term.setCursorBlink(true)
end

local function submit()
    local text = input
    input, cursor, hist_i, scroll = "", 0, nil, 0
    if text:match("^%s*$") then return end
    if history[#history] ~= text then history[#history + 1] = text end
    if #history > 50 then table.remove(history, 1) end
    U.out("> " .. text, colors.cyan)
    Cmd.run(text)
end

local function insert(s)
    s = s:gsub("[%c]", "")
    input = input:sub(1, cursor) .. s .. input:sub(cursor + 1)
    cursor = cursor + #s
end

local function on_key(k)
    if k == keys.enter or k == keys.numPadEnter then submit()
    elseif k == keys.backspace then
        if cursor > 0 then input = input:sub(1, cursor - 1) .. input:sub(cursor + 1); cursor = cursor - 1 end
    elseif k == keys.delete then input = input:sub(1, cursor) .. input:sub(cursor + 2)
    elseif k == keys.left then cursor = math.max(0, cursor - 1)
    elseif k == keys.right then cursor = math.min(#input, cursor + 1)
    elseif k == keys.home then cursor = 0
    elseif k == keys["end"] then cursor = #input
    elseif k == keys.up then
        if #history > 0 then
            hist_i = math.max(1, (hist_i or #history + 1) - 1)
            input = history[hist_i]; cursor = #input
        end
    elseif k == keys.down then
        if hist_i then
            hist_i = hist_i + 1
            if hist_i > #history then hist_i, input = nil, "" else input = history[hist_i] end
            cursor = #input
        end
    elseif k == keys.tab then
        local done, options = Cmd.complete(input:sub(1, cursor))
        if done then input, cursor = done .. input:sub(cursor + 1), #done
        elseif options and #options > 1 then out(table.concat(options, "  "), colors.lightGray) end
    elseif k == keys.pageUp then scroll = scroll + math.max(1, log_lines() - 1)
    elseif k == keys.pageDown then scroll = math.max(0, scroll - math.max(1, log_lines() - 1))
    else return false end
    return true
end

function Con.task()
    Cmd.out = out
    Cmd.actions = setmetatable({ show_key = function() show_key_until = U.epoch() + 20000 end },
        { __index = Con.actions })
    Con.draw()
    local tick = os.startTimer(1)
    while true do
        local ev, a, b = os.pullEvent()
        if ev == "char" then
            insert(a); hist_i = nil
            Con.draw()
        elseif ev == "paste" then
            insert(a)
            Con.draw()
        elseif ev == "key" then
            if on_key(a) then Con.draw() end
        elseif ev == "mouse_scroll" then
            scroll = math.max(0, scroll - a * 3)
            Con.draw()
        elseif ev == "jb_log" or ev == "jb_changed" then
            Con.draw()
        elseif ev == "timer" and a == tick then
            Con.draw()
            tick = os.startTimer(1)
        elseif ev == "term_resize" then
            Con.draw()
        end
    end
end

return Con

end
__modules["master.ui.canvas"] = function(...)
-- Minimal double-buffered canvas with touch regions. Only rows that changed since the last frame are
-- sent to the monitor, which keeps network traffic and flicker down on big monitors.
local Canvas = {}
Canvas.__index = Canvas

local HEX = {}
for i = 0, 15 do HEX[2 ^ i] = ("0123456789abcdef"):sub(i + 1, i + 1) end

function Canvas.new(target)
    local self = setmetatable({ target = target, last = {} }, Canvas)
    self:resize()
    return self
end

function Canvas:resize()
    self.w, self.h = self.target.getSize()
    self.last = {}
    self:clear()
end

function Canvas:clear(bg)
    local b = HEX[bg or colors.black]
    self.ch, self.fg, self.bg = {}, {}, {}
    for y = 1, self.h do
        local c, f, g = {}, {}, {}
        for x = 1, self.w do c[x] = " "; f[x] = "0"; g[x] = b end
        self.ch[y], self.fg[y], self.bg[y] = c, f, g
    end
    self.regions = {}
end

function Canvas:fill(x, y, w, h, bg)
    local b = HEX[bg]
    for yy = math.max(1, y), math.min(self.h, y + h - 1) do
        local c, g = self.ch[yy], self.bg[yy]
        for xx = math.max(1, x), math.min(self.w, x + w - 1) do c[xx] = " "; g[xx] = b end
    end
end

--- Draw text; bg = nil keeps the existing background.
function Canvas:text(x, y, s, fg, bg)
    if y < 1 or y > self.h then return end
    s = tostring(s)
    local c, f, g = self.ch[y], self.fg[y], self.bg[y]
    local fh, bh = HEX[fg or colors.white], bg and HEX[bg]
    for i = 1, #s do
        local xx = x + i - 1
        if xx >= 1 and xx <= self.w then
            c[xx] = s:sub(i, i)
            f[xx] = fh
            if bh then g[xx] = bh end
        end
    end
end

function Canvas:center(x, y, w, s, fg, bg)
    s = tostring(s)
    if #s > w then s = s:sub(1, w) end
    self:text(x + math.floor((w - #s) / 2), y, s, fg, bg)
end

--- Register a touch region (later registrations win).
function Canvas:region(x, y, w, h, fn)
    self.regions[#self.regions + 1] = { x, y, x + w - 1, y + h - 1, fn }
end

--- A filled button with a centred label.
function Canvas:button(x, y, w, h, label, fg, bg, fn)
    self:fill(x, y, w, h, bg)
    self:center(x, y + math.floor((h - 1) / 2), w, label, fg, bg)
    if fn then self:region(x, y, w, h, fn) end
end

--- Set one cell to an exact character (a one-byte string) and colours.
function Canvas:cell(x, y, ch, fg, bg)
    if x < 1 or x > self.w or y < 1 or y > self.h then return end
    self.ch[y][x] = ch
    self.fg[y][x] = HEX[fg]
    self.bg[y][x] = HEX[bg]
end

--- A 2x3 "teletext" cell: bits 1 TL, 2 TR, 4 ML, 8 MR, 16 BL, 32 BR are drawn in `on`, the rest in `off`.
function Canvas:sub(x, y, bits, on, off)
    if bits >= 32 then bits, on, off = 63 - bits, off, on end
    self:cell(x, y, string.char(128 + bits), on, off)
end

--- A filled rectangle with its corner sub-pixels cut away, which reads as rounded on a monitor.
-- `under` is the colour behind the shape.
function Canvas:pill(x, y, w, h, bg, under)
    self:fill(x, y, w, h, bg)
    if w < 2 then return end
    if h == 1 then
        return -- one-row shapes are too thin to round without looking jagged
    else
        self:sub(x, y, 63 - 1, bg, under)
        self:sub(x + w - 1, y, 63 - 2, bg, under)
        self:sub(x, y + h - 1, 63 - 16, bg, under)
        self:sub(x + w - 1, y + h - 1, 63 - 32, bg, under)
    end
end

--- A rounded two-row tile whose bottom sub-pixel row is left empty, so tiles in consecutive rows
-- stay apart.
function Canvas:tile2(x, y, w, bg, under)
    self:fill(x, y, w, 1, bg)
    for xx = x, x + w - 1 do self:sub(xx, y + 1, 15, bg, under) end
    if w < 2 then return end
    self:sub(x, y, 63 - 1, bg, under)
    self:sub(x + w - 1, y, 63 - 2, bg, under)
    self:sub(x, y + 1, 15 - 4, bg, under)
    self:sub(x + w - 1, y + 1, 15 - 8, bg, under)
end

--- A thin horizontal line through the middle of a row (one sub-pixel high).
function Canvas:hline(x, y, w, fg, bg, bits)
    for xx = x, x + w - 1 do self:sub(xx, y, bits or 12, fg, bg) end
end

--- Large text: each font pixel becomes one sub-pixel, so glyphs are 3 rows tall. Returns the width in cells.
--- Width in characters of s drawn with Canvas:big.
function Canvas.big_width(s, font)
    local first, rows, data = font.first, font.rows, font.data
    local n = 0
    for i = 1, #s do
        local c = s:byte(i)
        if c == 32 then n = n + 3
        else
            local base = (c - first) * rows
            local lo, hi = 7, -1
            for r = 1, rows do
                local m = data:byte(base + r) - 48
                for b = 0, 5 do
                    if math.floor(m / 2 ^ b) % 2 == 1 then
                        if b < lo then lo = b end
                        if b > hi then hi = b end
                    end
                end
            end
            n = n + (hi >= lo and (hi - lo + 1) or 0) + 1
        end
    end
    return math.ceil(n / 2)
end

function Canvas:big(x, y, s, fg, bg, font)
    local first, rows, data = font.first, font.rows, font.data
    -- Lay the string out as a sub-pixel bitmap with proportional spacing.
    local cols = {}
    for i = 1, #s do
        local c = s:byte(i)
        if c == 32 then
            cols[#cols + 1] = 0; cols[#cols + 1] = 0; cols[#cols + 1] = 0
        else
            local base = (c - first) * rows
            local masks, lo, hi = {}, 7, -1
            for r = 1, rows do
                local m = data:byte(base + r) - 48
                masks[r] = m
                for b = 0, 5 do
                    if math.floor(m / 2 ^ b) % 2 == 1 then
                        if b < lo then lo = b end
                        if b > hi then hi = b end
                    end
                end
            end
            for b = lo, hi do
                local col = 0
                for r = 1, rows do
                    if math.floor(masks[r] / 2 ^ b) % 2 == 1 then col = col + 2 ^ (r - 1) end
                end
                cols[#cols + 1] = col
            end
            cols[#cols + 1] = 0
        end
    end
    local cw = math.ceil(#cols / 2)
    local function px(cx, r) local col = cols[cx]; return col and math.floor(col / 2 ^ r) % 2 == 1 end
    for cy = 0, math.ceil(rows / 3) - 1 do
        for cx = 0, cw - 1 do
            local bits = 0
            local l, rgt = cx * 2 + 1, cx * 2 + 2
            for k = 0, 2 do
                local r = cy * 3 + k
                if px(l, r) then bits = bits + 2 ^ (k * 2) end
                if px(rgt, r) then bits = bits + 2 ^ (k * 2 + 1) end
            end
            self:sub(x + cx, y + cy, bits, fg, bg)
        end
    end
    return cw
end

--- Recolour the cells inside a rectangle (x1, y1)..(x2, y2).
function Canvas:recolour_rect(x1, y1, x2, y2, fg_map, bg_map)
    local f2, b2 = {}, {}
    for k, v in pairs(fg_map) do f2[HEX[k]] = HEX[v] end
    for k, v in pairs(bg_map) do b2[HEX[k]] = HEX[v] end
    for y = math.max(1, y1), math.min(self.h, y2) do
        local f, g = self.fg[y], self.bg[y]
        for x = math.max(1, x1), math.min(self.w, x2) do
            f[x] = f2[f[x]] or f[x]
            g[x] = b2[g[x]] or g[x]
        end
    end
end

--- Recolour everything drawn so far (used to dim the screen behind a sheet). map: colour -> colour.
function Canvas:recolour(fg_map, bg_map)
    local f2, b2 = {}, {}
    for k, v in pairs(fg_map) do f2[HEX[k]] = HEX[v] end
    for k, v in pairs(bg_map) do b2[HEX[k]] = HEX[v] end
    for y = 1, self.h do
        local f, g = self.fg[y], self.bg[y]
        for x = 1, self.w do
            f[x] = f2[f[x]] or f[x]
            g[x] = b2[g[x]] or g[x]
        end
    end
end

function Canvas:hit(x, y)
    for i = #self.regions, 1, -1 do
        local r = self.regions[i]
        if x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] then return r[5], x - r[1] + 1, y - r[2] + 1, r end
    end
end

function Canvas:flush()
    local t = self.target
    for y = 1, self.h do
        local a, b, c = table.concat(self.ch[y]), table.concat(self.fg[y]), table.concat(self.bg[y])
        local key = a .. b .. c
        if self.last[y] ~= key then
            t.setCursorPos(1, y)
            t.blit(a, b, c)
            self.last[y] = key
        end
    end
end

return Canvas

end
__modules["shared.bigfont"] = function(...)
-- Glyph bitmaps for large titles, taken from CC:Tweaked's own terminal font so large text matches the
-- regular text. Characters 32..126, 8 rows each; each row is one byte: 48 + a 6-bit mask, bit 0 = left.
-- Large text is drawn with the 2x3 "teletext" characters (128..159), one font pixel per sub-pixel.
return { first = 32, rows = 8, data = [==[0000000044444040DD:00000::O:O::04N1>@?40A9842BA04:4F=9F088400000H42224H068@@@86000B<B000044O440000000444000O000000000440@8842210>AIECA>0464444O0>A@<2AO0>A@<@A>0HDBAO@@0O1?@@A>0<21?AA>0OA@84440>AA>AA>0>AAN@8600440044004400444@84248@000O00O00248@8420>A@84040NQ]]m1N0>AOAAAA0?A?AAA?0>A111A>0?AAAAA?0O17111O0O1711110N1IAAA>0AAOAAAA0>44444>0@@@@@A>0A979AAA0111111O0AKEAAAA0ACEIAAA0>AAAAA>0?A?11110>AAAA9F0?A?AAAA0N1>@@A>0O4444440AAAAAA>0AAAA::40AAAAEKA0A:4:AAA0A:444440O@8421O0>22222>0122488@0>88888>04:A000000000000O4480000000>@NAN011=CAA?000>A1A>0@@FIAAN000>AO1N0H4N4444000NAAN@?11=CAAA040444440@0@@@AA>22B:6:B04444448000;EEAA000?AAAA000>AAA>000=CA?1100FIAN@@00=C111000N1>@?044>4448000AAAAN000AAA:4000AAEEN000A:4:A000AAAN@?00O842O0H44244H044444440688@8860VI000000]==] }

end
__modules["master.ui.app"] = function(...)
-- Touch UI for the master's advanced monitor (also works on the computer's own screen with a mouse).
--
-- Design notes: a calm neutral palette (greys, one soft blue for things you can tap), rounded shapes,
-- generous spacing and one job per screen region: a sidebar to move around, a large title, roomy
-- two-line rows, and a now-playing bar. Every tap answers immediately: the touched control lights up
-- before it acts, sheets slide up, the sidebar selection glides, screens fade in and notices pop up
-- as a small capsule. Monitors from 56x20 characters up (a 6x4 advanced monitor is 61x26) get this
-- layout; below 72x34 it is drawn tighter (two-line rows, a slimmer sidebar and bar). Smaller screens
-- get a compact one-line layout.
local U = require("master.util")
local L = require("master.library")
local P = require("master.player")
local N = require("master.net")
local Ch = require("master.changer")
local I = require("master.ingest")
local Del = require("master.delete")
local Canvas = require("master.ui.canvas")
local BIG = require("shared.bigfont")

local A = {}
A.tab = "library"
A.sort = "title"
A.query = ""
A.scroll = { library = 1, queue = 1, search = 1, speakers = 1 }
A.popup = nil
A.toast, A.toast_until = nil, 0
A.actions = {}      -- callbacks provided by main: rescan(full), installer()

local cv, target, target_name, cfg
local C = colors

-- Colour roles. The 16 palette slots are repurposed, so the names below don't match the slot names.
local T = {
    bg = C.black,        -- window background
    side = C.gray,       -- sidebar and now-playing bar
    raised = C.brown,    -- selected rows, segmented controls, keys, sheets
    sep = C.cyan,        -- hairlines
    faint = C.blue,      -- tertiary text, empty track
    text = C.white,
    dim = C.lightGray,   -- secondary text
    accent = C.red,      -- soft blue: links and the song that is playing
    good = C.green,
    warn = C.orange,
    danger = C.purple,
}
-- Muted artwork tones, so the list has some life without getting loud.
local ART = { C.pink, C.magenta, C.lightBlue, C.yellow, C.lime }

local PALETTE = {
    [C.black] = 0x161618, [C.gray] = 0x1f1f22, [C.brown] = 0x2d2d31, [C.cyan] = 0x262629,
    [C.blue] = 0x57575d, [C.white] = 0xf2f2f4, [C.lightGray] = 0x9a9aa1, [C.red] = 0x4da3ff,
    [C.green] = 0x4cc477, [C.orange] = 0xe8a33d, [C.purple] = 0xff5a52,
    [C.pink] = 0xb98a95, [C.magenta] = 0x998bb8, [C.lightBlue] = 0x7f9fb8, [C.yellow] = 0xb8a77f,
    [C.lime] = 0x86a890,
}

-- Animation state (times are os.epoch milliseconds).
local anim = {
    until_t = 0,        -- keep redrawing quickly until this time
    press = nil,        -- { rect, t }: the control that was just touched
    pending = nil,      -- action to run once the press has shown
    tab_t = 0,          -- when the current tab was opened (content fades in)
    nav_from = nil,     -- sidebar highlight glides from this row
    toast_t = 0,        -- when the current toast appeared
}
local PRESS_MS, ACT_DELAY, SHEET_MS, NAV_MS, FADE_MS, TOAST_IN = 260, 0.09, 240, 180, 160, 160

local function animate(ms) anim.until_t = math.max(anim.until_t, U.epoch() + ms) end
local function ease(t) t = U.clamp(t, 0, 1); return 1 - (1 - t) * (1 - t) end

local function apply_palette(t)
    if not t.setPaletteColour then return end
    for c, rgb in pairs(PALETTE) do t.setPaletteColour(c, rgb) end
end

function A.init(config, tgt, name)
    cfg, target, target_name = config, tgt, name
    if target.setTextScale then target.setTextScale(cfg.text_scale or 1) end
    apply_palette(target)
    target.setBackgroundColor(C.black)
    target.clear()
    cv = Canvas.new(target)
end

function A.notify(msg, secs)
    A.toast, A.toast_until = msg, U.epoch() + (secs or 3) * 1000
    anim.toast_t = U.epoch()
    animate(TOAST_IN + 50)
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function cut(s, n)
    s = tostring(s or "")
    if n <= 0 then return "" end
    if #s > n then return n <= 1 and s:sub(1, n) or s:sub(1, n - 1) .. "\187" end
    return s
end

local function art_colour(s)
    local key = (s.artist ~= "" and s.artist) or s.title or ""
    local h = 0
    for i = 1, #key do h = (h * 31 + key:byte(i)) % 65536 end
    return ART[h % #ART + 1]
end

local function artist_of(s) return (s.artist and s.artist ~= "") and s.artist or "Unknown Artist" end

local function status_text(with_toast)
    if I.busy then return I.last or "Importing...", false end
    if with_toast and A.toast and U.epoch() < A.toast_until then return A.toast, false end
    if P.error then return P.error, true end
    if I.pending > 0 and I.problem then
        return ("%d song%s waiting: %s"):format(I.pending, I.pending == 1 and "" or "s", I.problem), true
    end
    if Ch.status ~= "idle" then return Ch.status, false end
    return nil
end

local function layout()
    local w, h = cv.w, cv.h
    if w >= 56 and h >= 20 and (w < 72 or h < 34) then
        -- Tight: 6x4 monitors and similar. Same look, denser.
        local bar_h = 6
        local side = 15
        return {
            wide = true, tight = true, w = w, h = h, side = side,
            x0 = side + 3, x1 = w - 4, index_x = w - 1,
            bar = h - bar_h + 1, bottom = h - bar_h,
            list_top = 7, row_h = 2,
        }
    end
    if w >= 70 and h >= 30 then
        local side = U.clamp(math.floor(w * 0.22), 16, 30)
        local bar_h = 8
        return {
            wide = true, w = w, h = h, side = side,
            x0 = side + 3, x1 = w - 4, index_x = w - 1,
            bar = h - bar_h + 1, bottom = h - bar_h,
            list_top = 7, row_h = 3,
        }
    end
    return {
        wide = false, w = w, h = h, side = 0, x0 = 2, x1 = w - 4, index_x = w - 1,
        bar = h - 2, bottom = h - 4, list_top = 3, row_h = 1,
    }
end

-- Rows and paging for a list that starts at y0.
local function pager(lay, key, y0, total, rh)
    local rows = math.max(1, math.floor((lay.bottom - y0 + 1) / (rh or lay.row_h)))
    local first = U.clamp(A.scroll[key] or 1, 1, math.max(1, total - rows + 1))
    A.scroll[key] = first
    return rows, first
end

local function scroll_to(key, i) A.scroll[key] = math.max(1, i) end

-- Page buttons ("^ 1 of 3 v") right-aligned on row y.
local function draw_pager(lay, key, y, total, rows, first)
    local pages = math.max(1, math.ceil(total / rows))
    local page = math.floor((first - 1) / rows) + 1
    if pages <= 1 then return end
    if lay.tight then
        -- "^ 1/3 v": small enough to share the row with a subtitle or links.
        local label = ("%d/%d"):format(page, pages)
        local x = lay.x1 - 3
        cv:pill(x, y, 4, 1, T.raised, T.bg)
        cv:center(x, y, 4, "\31", page < pages and T.text or T.faint, T.raised)
        cv:region(x, y, 4, 1, function() scroll_to(key, math.min(first + rows, math.max(1, total - rows + 1))) end)
        x = x - #label - 2
        cv:text(x + 1, y, label, T.dim, T.bg)
        x = x - 4
        cv:pill(x, y, 4, 1, T.raised, T.bg)
        cv:center(x, y, 4, "\30", page > 1 and T.text or T.faint, T.raised)
        cv:region(x, y, 4, 1, function() scroll_to(key, first - rows) end)
        return x
    end
    local label = ("%d of %d"):format(page, pages)
    local x = lay.x1 - 5
    cv:pill(x, y, 6, 1, T.raised, T.bg)
    cv:center(x, y, 6, "\31", page < pages and T.text or T.faint, T.raised)
    cv:region(x, y, 6, 1, function() scroll_to(key, math.min(first + rows, math.max(1, total - rows + 1))) end)
    x = x - #label - 2
    cv:text(x + 1, y, label, T.dim, T.bg)
    x = x - 6
    cv:pill(x, y, 6, 1, T.raised, T.bg)
    cv:center(x, y, 6, "\30", page > 1 and T.text or T.faint, T.raised)
    cv:region(x, y, 6, 1, function() scroll_to(key, first - rows) end)
    return x
end

-- Two-row tile for dense lists (a gap under it keeps stacked rows apart).
local function tile2(x, y, w, colour, under, glyph)
    cv:tile2(x, y, w, colour, under)
    if glyph then cv:center(x, y, w, glyph, T.bg, colour) end
end

local function tile(x, y, w, h, colour, under, glyph)
    cv:pill(x, y, w, h, colour, under)
    if glyph then cv:center(x, y + math.floor((h - 1) / 2), w, glyph, T.bg, colour) end
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
-- A song row: artwork tile, title, artist, duration, hairline. Returns nothing; registers the tap.
local function song_row(lay, s, x, y, w, on_tap, lead, rh)
    local playing = P.current == s
    rh = rh or lay.row_h
    if lay.wide and rh == 2 then
        -- Two lines, no hairline: title and duration, then the artist; a small artwork tile.
        local tx = x
        if lead then
            cv:text(x, y, lead, T.dim, T.bg)
            tx = x + #lead + 1
        end
        tile2(tx, y, 3, playing and T.text or art_colour(s), T.bg, playing and "\14" or nil)
        local dur = U.fmt_time(L.duration_ms(s))
        local text_x = tx + 5
        local tw = x + w - text_x - #dur - 2
        cv:text(text_x, y, cut(s.title, tw), playing and T.accent or T.text, T.bg)
        cv:text(text_x, y + 1, cut(artist_of(s), tw), T.dim, T.bg)
        cv:text(x + w - #dur, y, dur, T.dim, T.bg)
        cv:region(x, y, w, 2, on_tap)
    elseif lay.wide and rh == 3 then
        local tx = x
        if lead then
            cv:text(x, y, lead, T.dim, T.bg)
            tx = x + #lead + 1
        end
        tile(tx, y, 3, 2, playing and T.text or art_colour(s), T.bg, playing and "\14" or nil)
        local dur = U.fmt_time(L.duration_ms(s))
        local text_x = tx + 5
        local tw = x + w - text_x - #dur - 2
        cv:text(text_x, y, cut(s.title, tw), playing and T.accent or T.text, T.bg)
        cv:text(text_x, y + 1, cut(artist_of(s), tw), T.dim, T.bg)
        cv:text(x + w - #dur, y, dur, T.dim, T.bg)
        cv:hline(text_x, y + 2, x + w - text_x, T.sep, T.bg)
        cv:region(x, y, w, 3, on_tap)
    else
        local dur = U.fmt_time(L.duration_ms(s))
        local aw = math.floor(w * (lay.wide and 0.38 or 0.35))
        local tw = w - aw - #dur - 2
        cv:text(x, y, cut((lead and (lead .. " ") or "") .. s.title, tw), playing and T.accent or T.text, T.bg)
        cv:text(x + tw + 1, y, cut(artist_of(s), aw), T.dim, T.bg)
        cv:text(x + w - #dur, y, dur, T.dim, T.bg)
        cv:region(x, y, w, 1, on_tap)
    end
end

local function open_sheet(song, qi)
    A.popup = { song = song, qi = qi, t0 = U.epoch() }
    animate(SHEET_MS + 50)
end

-- A list of songs from y0 down to the bottom of the content area.
local function song_list(lay, key, y0, list, lead_fn, on_tap, rh)
    rh = rh or lay.row_h
    local rows, first = pager(lay, key, y0, #list, rh)
    for r = 0, rows - 1 do
        local i = first + r
        local s = list[i]
        if not s then break end
        local song, entry = s, nil
        if type(s) == "table" and s.song then song, entry = s.song, s end
        song_row(lay, song, lay.x0, y0 + r * rh, lay.x1 - lay.x0 + 1,
            function() on_tap(song, i, entry) end, lead_fn and lead_fn(i, entry), rh)
    end
    return rows, first
end

---------------------------------------------------------------------------
-- Header (large title + subtitle row)
---------------------------------------------------------------------------
local function header(lay, title, subtitle)
    if lay.wide then
        cv:big(lay.x0, 2, title, T.text, T.bg, BIG)
        if subtitle then cv:text(lay.x0, 5, subtitle, T.dim, T.bg) end
        return 5
    end
    if subtitle then cv:text(2, 2, cut(subtitle, lay.w - 2), T.dim, T.bg) end
    return 2
end

-- Text links in the accent colour, laid out left to right from x on row y. Returns the next free x.
local function links(x, y, items, bg)
    for _, it in ipairs(items) do
        cv:text(x, y, it[1], it.colour or T.accent, bg or T.bg)
        cv:region(x - 1, y, #it[1] + 2, 1, it[2])
        x = x + #it[1] + 3
    end
    return x
end

-- Segmented control, right-aligned so that it ends at x1.
local function segmented(x1, y, items, selected, under)
    local w = 0
    for _, it in ipairs(items) do w = w + #it[1] + 4 end
    local x = x1 - w + 1
    cv:pill(x, y, w, 1, T.raised, under)
    for _, it in ipairs(items) do
        local iw = #it[1] + 4
        if it[2] == selected then cv:pill(x, y, iw, 1, T.faint, T.raised) end
        cv:center(x, y, iw, it[1], T.text, it[2] == selected and T.faint or T.raised)
        cv:region(x, y, iw, 1, it[3])
        x = x + iw
    end
end

---------------------------------------------------------------------------
-- Views
---------------------------------------------------------------------------
local function view_library(lay)
    local list = L.sorted(A.sort)
    local nd = 0
    for _ in pairs(L.disks) do nd = nd + 1 end
    local y = header(lay, "Library", ("%d songs on %d floppies"):format(#L.songs, nd))
    local function set_sort(m) return function() A.sort = m; A.scroll.library = 1 end end
    local scan_new = function() A.notify("Scanning for new floppies..."); A.actions.rescan(false) end
    local scan_all = function() A.notify("Re-reading every floppy..."); A.actions.rescan(true) end
    if lay.wide then
        segmented(lay.x1, 3, { { "Title", "title", set_sort("title") }, { "Artist", "artist", set_sort("artist") } },
            A.sort, T.bg)
    else
        links(lay.w - 20, 2, { { "Scan", scan_new }, { "Full", scan_all } })
    end
    if #list == 0 then
        local cy = math.floor((lay.list_top + lay.bottom) / 2) - 1
        local cx, cw = lay.x0, lay.x1 - lay.x0 + 1
        cv:center(cx, cy, cw, "No Songs Yet", T.text)
        cv:center(cx, cy + 2, cw, "Put song floppies in the storage chests", T.dim)
        cv:center(cx, cy + 3, cw, "and tap Scan new, or drop .dfpwm files", T.dim)
        cv:center(cx, cy + 4, cw, "onto the master computer's screen.", T.dim)
        return
    end
    local rows, first = song_list(lay, "library", lay.list_top, list, nil, function(s) open_sheet(s) end)
    if lay.wide then
        draw_pager(lay, "library", y, #list, rows, first)
        -- A-Z index down the right edge, like the side index in Apple's lists.
        local letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        local avail = lay.bottom - lay.list_top + 1
        local step = avail >= #letters and 1 or 2
        local n = 0
        for i = 1, #letters, step do
            local ch = letters:sub(i, i)
            local yy = lay.list_top + n
            if yy > lay.bottom then break end
            cv:text(lay.index_x, yy, ch, T.dim, T.bg)
            cv:region(lay.index_x - 1, yy, 3, 1, function() A.scroll.library = L.jump_index(list, ch) end)
            n = n + 1
        end
    else
        local _, _ = rows, first
    end
end

local KEYS = { "1234567890", "QWERTYUIOP", "ASDFGHJKL'", "ZXCVBNM-&." }

-- On-screen keyboard from row ky0. on_key gets a character, " " for space or "\8" for delete.
-- opts.numeric: digits, minus, space and delete. opts.shift: a Shift key (opts.caps = it's on), and the
-- letter keys show the case they type. Returns the last row used.
local function keyboard(lay, x0, fw, ky0, on_key, opts)
    opts = opts or {}
    local kh, gap = 1, (lay.wide and not lay.tight) and 1 or 0
    local kw = U.clamp(math.floor((fw - 3) / 10) - 1, 2, 7)
    local function key(x, yy, w, label, fn, fg, bg)
        bg = bg or T.raised
        cv:pill(x, yy, w, kh, bg, T.bg)
        cv:center(x, yy, w, label, fg or T.text, bg)
        cv:region(x, yy, w, kh, fn)
    end
    local rows = opts.numeric and { KEYS[1] } or KEYS
    local last_y = ky0
    for r, row in ipairs(rows) do
        local ky = ky0 + (r - 1) * (kh + gap)
        local kx = x0 + (r - 1)
        for i = 1, #row do
            local ch = row:sub(i, i)
            local out = opts.caps and ch or ch:lower()
            key(kx + (i - 1) * (kw + 1), ky, kw, opts.shift and out or ch, function() on_key(out) end)
        end
        last_y = ky
    end
    local ky = last_y + kh + gap
    local sw = (kw + 1) * 5 - 1
    local sx = x0 + 3 + (kw + 1) * 2
    local lw = kw * 2 + 1
    if opts.numeric then
        key(sx - lw - 1, ky, lw, "-", function() on_key("-") end)
    elseif opts.shift then
        key(sx - lw - 1, ky, lw, "shift", function() on_key("\14") end, opts.caps and T.bg or T.dim,
            opts.caps and T.text or T.raised)
    end
    key(sx, ky, sw, "space", function() on_key(" ") end, T.dim)
    key(sx + sw + 1, ky, lw, "\27", function() on_key("\8") end)
    return ky
end

-- A one-row text field with a cursor.
local function field(x, y, w, text, placeholder)
    cv:pill(x, y, w, 1, T.raised, T.bg)
    if text == "" and placeholder then cv:text(x + 2, y, cut(placeholder, w - 4), T.dim, T.raised)
    else cv:text(x + 2, y, cut(text, w - 5) .. "_", T.text, T.raised) end
end

local function view_search(lay)
    local results = L.search(A.query)
    header(lay, "Search", nil)
    local x0, x1 = lay.x0, lay.x1
    local fy = lay.wide and 6 or 2
    local fw = x1 - x0 + 1
    field(x0, fy, fw, A.query, "Songs and artists")
    if A.query ~= "" then
        cv:text(x1 - 9, fy, "\215 Clear", T.dim, T.raised)
        cv:region(x1 - 10, fy, 11, 1, function() A.query = ""; A.scroll.search = 1 end)
    end
    local last_y = keyboard(lay, x0, fw, fy + 2, function(ch)
        if ch == "\8" then A.query = A.query:sub(1, -2) else A.query = A.query .. ch end
        A.scroll.search = 1
    end)
    local list_top = last_y + 2
    if lay.tight then
        -- One-line results so a useful number fit under the keyboard.
        cv:text(x0, list_top, A.query == "" and "All Songs" or ("%d results"):format(#results), T.text, T.bg)
        list_top = list_top + 1
        if list_top > lay.bottom then return end
        local rows, first = song_list(lay, "search", list_top, results, nil, function(s) open_sheet(s) end, 1)
        draw_pager(lay, "search", list_top - 1, #results, rows, first)
        return
    elseif lay.wide then
        cv:text(x0, list_top, A.query == "" and "All Songs" or ("%d results"):format(#results), T.text, T.bg)
        list_top = list_top + 2
    else
        cv:text(x0, list_top - 1, ("%d results"):format(#results), T.dim, T.bg)
    end
    if list_top > lay.bottom then return end
    local rows, first = song_list(lay, "search", list_top, results, nil, function(s) open_sheet(s) end)
    if lay.wide then draw_pager(lay, "search", list_top - 2, #results, rows, first) end
end

local function view_queue(lay)
    local sub = #P.queue == 1 and "1 song" or ("%d songs"):format(#P.queue)
    local y = header(lay, "Up Next", sub)
    if lay.wide then
        local on = P.autoplay
        local label = on and "Autoplay On" or "Autoplay Off"
        local w = #label + 4
        local ax = lay.x1 - w + 1
        cv:pill(ax, 3, w, 1, on and T.text or T.raised, T.bg)
        cv:center(ax, 3, w, label, on and T.bg or T.dim, on and T.text or T.raised)
        cv:region(ax, 3, w, 1, P.toggle_autoplay)
        links(lay.x0 + #sub + 3, y, { { "Shuffle", P.shuffle_queue }, { "Clear", P.clear_queue } })
    else
        links(lay.w - 24, 2, { { "Shuffle", P.shuffle_queue }, { "Clear", P.clear_queue } })
    end
    if #P.queue == 0 then
        local cy = math.floor((lay.list_top + lay.bottom) / 2) - 1
        local cx, cw = lay.x0, lay.x1 - lay.x0 + 1
        cv:center(cx, cy, cw, "Nothing Up Next", T.text)
        cv:center(cx, cy + 2, cw, P.autoplay and "Autoplay will keep the music going." or
            "Pick songs in Library or Search.", T.dim)
        return
    end
    local items = {}
    for i, e in ipairs(P.queue) do
        local s = L.by_id[e.id]
        items[#items + 1] = { song = s or { title = "?", artist = "", bytes = 0 }, auto = e.auto, qi = i }
    end
    local rows, first = song_list(lay, "queue", lay.list_top, items,
        function(i) return ("%2d"):format(i) end,
        function(s, i) if L.by_id[s.id or ""] then open_sheet(s, i) end end)
    if lay.wide then draw_pager(lay, "queue", y, #items, rows, first) end
end

---------------------------------------------------------------------------
-- Speakers: list, detail screen, rename / location editor
---------------------------------------------------------------------------
local function open_page(fn)
    return function()
        fn()
        anim.tab_t = U.epoch()
        animate(FADE_MS + 50)
    end
end

local function ago(t)
    if not t or t <= 0 then return "not since the master started" end
    local s = math.floor((U.epoch() - t) / 1000)
    if s < 10 then return "just now" end
    if s < 60 then return s .. " s ago" end
    if s < 3600 then return math.floor(s / 60) .. " min ago" end
    return math.floor(s / 3600) .. " h ago"
end

local function fmt_pos(p) return ("%d, %d, %d"):format(p[1], p[2], p[3]) end

local function draw_editor(lay)
    local e = A.edit
    local s = N.speakers[e.id]
    if not s then A.edit = nil; return end
    local x0, x1 = lay.x0, lay.x1
    local fw = x1 - x0 + 1
    local rename = e.kind == "rename"
    local sub
    if rename then sub = "New name for " .. (s.label or ("#" .. s.id))
    else
        local p, src = N.position(s)
        sub = (p and src == "gps") and ("GPS says " .. fmt_pos(p) .. ". A typed position is used only without GPS.")
            or "Block position of the speaker computer (F3), e.g. 120 64 -340"
    end
    header(lay, rename and "Rename" or "Location", cut(sub, fw))
    local fy = lay.wide and 7 or 3
    field(x0, fy, fw, e.text, rename and "Name" or "x y z")
    local last_y = keyboard(lay, x0, fw, fy + 2, function(ch)
        if ch == "\8" then e.text = e.text:sub(1, -2)
        elseif ch == "\14" then e.caps = not e.caps
        elseif #e.text < (rename and 32 or 24) then e.text = e.text .. ch end
    end, { numeric = not rename, shift = rename, caps = e.caps })
    -- Cancel / (Clear) / Save
    local by = last_y + 2
    local bh = lay.wide and 3 or 1
    local buttons = { { "Cancel", function() A.edit = nil end } }
    if not rename and s.manual_pos then
        buttons[#buttons + 1] = { "Clear", function() N.set_location(s.id, nil); A.edit = nil; A.notify("Location cleared") end }
    end
    buttons[#buttons + 1] = { "Save", function()
        if rename then
            local name = e.text:gsub("^%s+", ""):gsub("%s+$", "")
            if name == "" then A.notify("Type a name first"); return end
            N.rename(s.id, name)
            A.notify("Renamed to " .. name)
        else
            local x, y, z = e.text:match("^%s*(%-?%d+)[%s,]+(%-?%d+)[%s,]+(%-?%d+)%s*$")
            if not x then A.notify("Type three numbers: x y z"); return end
            N.set_location(s.id, tonumber(x), tonumber(y), tonumber(z))
            A.notify("Location saved")
        end
        A.edit = nil
    end, true }
    local bw = math.min(16, math.floor((fw - (#buttons - 1)) / #buttons))
    local bx = x1 - (#buttons * (bw + 1) - 1) + 1
    for _, b in ipairs(buttons) do
        local primary = b[3]
        cv:pill(bx, by, bw, bh, primary and T.text or T.raised, T.bg)
        cv:center(bx, by + math.floor((bh - 1) / 2), bw, b[1], primary and T.bg or T.text, primary and T.text or T.raised)
        cv:region(bx, by, bw, bh, b[2])
        bx = bx + bw + 1
    end
end

local function view_speaker_detail(lay, s)
    local on = N.online(s)
    local gain = N.gains[s.id] or 1
    local muted = gain <= 0
    local x0, x1 = lay.x0, lay.x1
    local w = x1 - x0 + 1
    local state = on and ((s.state == "playing") and "Playing" or "Idle") or "Offline"
    local name = s.label or ("speaker-" .. s.id)
    if lay.wide then
        local back = lay.tight and "\171 Back" or "\171 All Speakers"
        local bw = #back + 4
        local big_name = name
        local room = w - bw - 1
        if Canvas.big_width(big_name, BIG) > room then
            while #big_name > 1 and Canvas.big_width(big_name .. "..", BIG) > room do big_name = big_name:sub(1, -2) end
            big_name = big_name .. ".."
        end
        cv:big(x0, 2, big_name, T.text, T.bg, BIG)
        cv:pill(x1 - bw + 1, 3, bw, 1, T.raised, T.bg)
        cv:center(x1 - bw + 1, 3, bw, back, T.text, T.raised)
        cv:region(x1 - bw + 1, 2, bw, 3, open_page(function() A.detail = nil end))
        cv:text(x0, 5, ("Computer #%d  \183  "):format(s.id), T.dim, T.bg)
        cv:text(x0 + #("Computer #%d  \183  "):format(s.id), 5, state, on and T.good or T.dim, T.bg)
    else
        cv:text(2, 2, cut(name .. "  #" .. s.id .. "  " .. state, lay.w - 14), T.text, T.bg)
        links(lay.w - 8, 2, { { "Back", function() A.detail = nil end } })
    end

    local p, src = N.position(s)
    local loc = p and (fmt_pos(p) .. (src == "gps" and "  (GPS)" or "  (set by hand)")) or "Unknown - tap to set"
    local dist = (on and s.dist) and (("%d blocks from the master"):format(math.floor(s.dist + 0.5))) or "Unknown"
    local build = "Build " .. tostring(s.build or "?") .. (s.build == N.speaker_build and "  \183  up to date" or "  \183  update pending")
    if lay.tight then
        dist = (on and s.dist) and (("%d blocks away"):format(math.floor(s.dist + 0.5))) or "Unknown"
        build = tostring(s.build or "?") .. (s.build == N.speaker_build and "  \183  current" or "  \183  pending")
    end
    local rows = {
        { "Location", loc, open_page(function() A.edit = { kind = "loc", id = s.id, text = p and (("%d %d %d"):format(p[1], p[2], p[3])) or "" } end), not p },
        { "Distance", dist },
        { "Attached", N.kind(s) },
        { "Last seen", on and "just now" or ago(s.seen) },
        { "Software", build },
        { "Volume", nil },
    }
    local top = lay.wide and 7 or 3
    local pitch = (lay.wide and not lay.tight) and 2 or 1
    local card_h = #rows * pitch + (lay.wide and (lay.tight and 2 or 1) or 0)
    if lay.wide then cv:pill(x0, top, w, card_h, T.side, T.bg) end
    local cbg = lay.wide and T.side or T.bg
    for i, r in ipairs(rows) do
        local y = top + (lay.wide and 1 or 0) + (i - 1) * pitch
        cv:text(x0 + 2, y, r[1], T.text, cbg)
        if r[2] then
            local v = cut(r[2], w - 18)
            cv:text(x1 - 2 - #v - (r[3] and 2 or 0), y, v, r[4] and T.accent or T.dim, cbg)
        end
        if r[3] then
            cv:text(x1 - 2, y, "\16", T.faint, cbg)
            cv:region(x0, y, w, 1, r[3])
        end
        if r[1] == "Volume" then
            local vx = x1 - 15
            cv:text(vx, y, "-", T.text, cbg)
            cv:center(vx + 2, y, 9, muted and "Muted" or ("%d%%"):format(math.floor(gain * 100 + 0.5)), T.dim, cbg)
            cv:text(vx + 12, y, "+", T.text, cbg)
            cv:region(vx - 2, y, 4, 1, function() N.set_gain(s.id, gain - 0.1) end)
            cv:region(vx + 10, y, 5, 1, function() N.set_gain(s.id, gain + 0.1) end)
        end
        if pitch == 2 and i < #rows then cv:hline(x0 + 2, y + 1, w - 3, T.raised, cbg) end
    end

    -- Actions
    local by = top + card_h + (lay.wide and (lay.tight and 1 or 2) or 1)
    local bh = lay.wide and 3 or 1
    local acts = {
        { "Rename", open_page(function() A.edit = { kind = "rename", id = s.id, text = s.label or "" } end) },
        { muted and "Unmute" or "Mute", function() N.set_gain(s.id, muted and 1 or 0) end },
        { "Update", function() N.update(s.id); A.notify("Sent the latest speaker program") end },
        { "Forget", function() N.forget(s.id); A.detail = nil; A.notify("Forgot " .. name) end, true },
    }
    local bw = math.floor((w - (#acts - 1)) / #acts)
    for i, a in ipairs(acts) do
        local bx = x0 + (i - 1) * (bw + 1)
        cv:pill(bx, by, bw, bh, T.raised, T.bg)
        cv:center(bx, by + math.floor((bh - 1) / 2), bw, a[1], a[3] and T.danger or T.text, T.raised)
        cv:region(bx, by, bw, bh, a[2])
    end
    if not p and lay.wide and lay.tight and by + bh + 1 <= lay.bottom then
        cv:text(x0, by + bh + 1, cut("No GPS fix: tap Location to type it, or set up", w), T.faint, T.bg)
        if by + bh + 2 <= lay.bottom then
            cv:text(x0, by + bh + 2, cut("GPS hosts (Speakers \16 GPS disk).", w), T.faint, T.bg)
        end
    elseif not p and lay.wide and by + bh + 1 <= lay.bottom then
        cv:text(x0, by + bh + 1, cut("No GPS fix. Boot 4+ computers from a GPS disk to locate speakers", w), T.faint, T.bg)
        cv:text(x0, by + bh + 2, cut("automatically, or tap Location to type the position.", w), T.faint, T.bg)
    end
end

local function view_speakers(lay)
    if A.edit then return draw_editor(lay) end
    if A.detail then
        local s = N.speakers[A.detail]
        if s then return view_speaker_detail(lay, s) end
        A.detail = nil
    end
    local list = {}
    for _, s in pairs(N.speakers) do list[#list + 1] = s end
    table.sort(list, function(a, b)
        local oa, ob = N.online(a), N.online(b)
        if oa ~= ob then return oa end
        return a.id < b.id
    end)
    local sub = ("%d of %d online"):format(N.online_count(), #list)
    local y = header(lay, "Speakers", not lay.tight and sub or nil)
    local acts = {
        { "Resync", function() P.cmd("resync"); A.notify("Re-syncing all speakers") end },
        { "Update", function() N.update("*"); A.notify("Sent speaker update to everyone") end },
        { "Installer", function() local _, msg = A.actions.installer(); A.notify(msg, 6) end },
        { "GPS disk", function() local _, msg = A.actions.gps_disk(); A.notify(msg, 6) end },
    }
    if lay.tight then
        -- No room for the subtitle beside four links: it moves up next to the title (drawn below).
        links(lay.x0, y, acts)
    elseif lay.wide then links(lay.x0 + #sub + 3, y, acts) else links(lay.w - 30, 2, { acts[1], acts[3] }) end
    if #list == 0 then
        local cy = math.floor((lay.list_top + lay.bottom) / 2) - 1
        local cx, cw = lay.x0, lay.x1 - lay.x0 + 1
        cv:center(cx, cy, cw, "No Speakers Yet", T.text)
        cv:center(cx, cy + 2, cw, "Speaker computers announce themselves every 5 seconds.", T.dim)
        cv:center(cx, cy + 3, cw, "Make sure they have an ender modem and the same key.", T.dim)
        return
    end
    local rows, first = pager(lay, "speakers", lay.list_top, #list)
    local x, w = lay.x0, lay.x1 - lay.x0 + 1
    for r = 0, rows - 1 do
        local s = list[first + r]
        if not s then break end
        local yy = lay.list_top + r * lay.row_h
        local on = N.online(s)
        local gain = N.gains[s.id] or 1
        local muted = gain <= 0
        local detail = ("%s  \183  %s"):format(on and (s.state or "?") or "offline", N.kind(s))
        local p = N.position(s)
        if p then detail = detail .. "  \183  " .. fmt_pos(p) end
        if s.build ~= N.speaker_build then detail = detail .. "  \183  update pending" end
        local bx = x + w - 26
        local open = open_page(function() A.detail = s.id end)
        if lay.tight then
            -- Two lines: name, volume and a Mute chip; then state and position. +/- live on its screen.
            detail = on and (s.state or "?") or "offline"
            if (s.nmon or 0) > 0 then detail = detail .. "  \183  " .. (N.is_display(s) and "display" or "+ display") end
            if p then detail = detail .. "  \183  " .. fmt_pos(p) end
            if s.build ~= N.speaker_build then detail = detail .. "  \183  update pending" end
            local gain_txt = muted and "Muted" or ("%d%%"):format(math.floor(gain * 100 + 0.5))
            local mw = 8
            local mx = x + w - mw
            tile2(x, yy, 3, on and T.good or T.raised, T.bg)
            local name_w = mx - x - 5 - #gain_txt - 3
            local name = cut(s.label or "?", name_w - #tostring(s.id) - 2)
            cv:text(x + 5, yy, name, on and T.text or T.dim, T.bg)
            cv:text(x + 6 + #name, yy, "#" .. s.id, T.faint, T.bg)
            cv:text(mx - 2 - #gain_txt, yy, gain_txt, muted and T.warn or T.dim, T.bg)
            cv:text(x + 5, yy + 1, cut(detail, w - 7), T.dim, T.bg)
            cv:text(x + w - 1, yy + 1, "\16", T.faint, T.bg)
            cv:region(x, yy, mx - x - 1, 2, open)
            cv:region(x + w - 2, yy + 1, 2, 1, open)
            local label = on and (muted and "Unmute" or "Mute") or "Forget"
            cv:pill(mx, yy, mw, 1, muted and T.text or T.raised, T.bg)
            cv:center(mx, yy, mw, label, muted and T.bg or T.text, muted and T.text or T.raised)
            cv:region(mx, yy, mw, 1, function()
                if on then N.set_gain(s.id, gain > 0 and 0 or 1) else N.forget(s.id) end
            end)
        else
        if lay.wide then
            tile(x, yy, 3, 2, on and T.good or T.raised, T.bg)
            local name = cut(s.label or "?", bx - x - 14)
            cv:text(x + 5, yy, name, on and T.text or T.dim, T.bg)
            cv:text(x + 7 + #name, yy, "#" .. s.id, T.faint, T.bg)
            cv:text(x + 5, yy + 1, cut(detail, w - 8), T.dim, T.bg)
            cv:text(x + w - 1, yy + 1, "\16", T.faint, T.bg)
            cv:hline(x + 5, yy + 2, w - 5, T.sep, T.bg)
            cv:region(x, yy, w, 3, open)
        else
            cv:text(x, yy, "\7", on and T.good or T.faint, T.bg)
            cv:text(x + 2, yy, cut((s.label or "?") .. "  " .. detail, bx - x - 3), on and T.text or T.dim, T.bg)
            cv:region(x, yy, bx - x - 1, 1, open)
        end
        -- Volume stepper and mute / forget
        cv:pill(bx, yy, 13, 1, T.raised, T.bg)
        cv:text(bx + 1, yy, "-", T.text, T.raised)
        cv:center(bx + 3, yy, 7, ("%d%%"):format(math.floor(gain * 100 + 0.5)), muted and T.dim or T.text, T.raised)
        cv:text(bx + 11, yy, "+", T.text, T.raised)
        cv:region(bx, yy, 4, 1, function() N.set_gain(s.id, gain - 0.1) end)
        cv:region(bx + 9, yy, 4, 1, function() N.set_gain(s.id, gain + 0.1) end)
        local label = on and (muted and "Unmute" or "Mute") or "Forget"
        local mx = bx + 15
        cv:pill(mx, yy, 10, 1, muted and T.text or T.raised, T.bg)
        cv:center(mx, yy, 10, label, muted and T.bg or T.text, muted and T.text or T.raised)
        cv:region(mx, yy, 10, 1, function()
            if on then N.set_gain(s.id, gain > 0 and 0 or 1) else N.forget(s.id) end
        end)
        end
    end
    if lay.tight then
        if not draw_pager(lay, "speakers", 3, #list, rows, first) then
            cv:text(lay.x1 - #sub + 1, 3, sub, T.dim, T.bg)
        end
    elseif lay.wide then draw_pager(lay, "speakers", y, #list, rows, first) end
end

---------------------------------------------------------------------------
-- Action sheet
---------------------------------------------------------------------------
-- Dim everything behind a sheet or dialog. Tapping outside it closes it.
local function dim_behind(lay)
    local fg_dim = { [T.text] = T.faint, [T.accent] = T.faint, [T.good] = T.faint, [T.warn] = T.faint,
        [T.danger] = T.faint, [T.dim] = T.raised, [T.faint] = T.raised, [T.sep] = T.side, [T.bg] = T.bg,
        [T.side] = T.bg, [T.raised] = T.side }
    local bg_dim = { [T.side] = T.bg, [T.raised] = T.side, [T.text] = T.faint, [T.accent] = T.raised,
        [T.good] = T.raised, [T.faint] = T.raised }
    for _, c in ipairs(ART) do fg_dim[c] = T.raised; bg_dim[c] = T.raised end
    cv:recolour(fg_dim, bg_dim)
    cv:region(1, 1, lay.w, lay.h, function() A.popup = nil end)
end

-- Words of s in lines of at most n characters.
local function wrap(s, n)
    local lines, line = {}, ""
    for word in s:gmatch("%S+") do
        if line == "" then line = word
        elseif #line + 1 + #word <= n then line = line .. " " .. word
        else lines[#lines + 1] = line; line = word end
    end
    if line ~= "" then lines[#lines + 1] = line end
    for i, l in ipairs(lines) do lines[i] = cut(l, n) end
    return lines
end

-- What deleting the song will do besides erasing it: one sentence, or nil.
local function delete_note(s)
    local use = P.uses(s.id)
    if use == "current" then
        if P.state == "playing" or P.state == "loading" then return "It's playing now: the music skips to the next song." end
        return "It's paused now: playback stops."
    elseif use == "queued" then
        return "It also comes out of Up Next."
    end
end

local function confirm_delete(s)
    A.popup = nil
    A.notify("Deleting " .. s.title .. "...")
    Del.request(s, function(ok, err)
        if ok then A.notify("Deleted " .. s.title)
        else A.notify("Couldn't delete " .. s.title .. ": " .. tostring(err), 8) end
    end)
end

-- "Delete this song?" Asked before a song's file is erased from its floppy.
local function draw_confirm(lay)
    local p = A.popup
    local s = p.song
    dim_behind(lay)
    local note = delete_note(s)
    local where = "floppy " .. tostring(s.disk)
    if not lay.wide then
        local lines = { { "Delete " .. s.title .. "?", T.text } }
        local function add(text, colour)
            for _, l in ipairs(wrap(text, lay.w - 2)) do lines[#lines + 1] = { l, colour } end
        end
        add("Erases it from " .. where .. ". This can't be undone.", T.dim)
        if note then add(note, T.warn) end
        local h = #lines + 2
        local y = math.max(1, lay.h - h)
        y = y + math.floor((h + 1) * (1 - ease((U.epoch() - (p.t0 or 0)) / SHEET_MS)) + 0.5)
        cv:fill(1, y, lay.w, h + 1, T.raised)
        cv:region(1, y, lay.w, h + 1, function() end)
        for i, l in ipairs(lines) do cv:text(2, y + i - 1, cut(l[1], lay.w - 2), l[2], T.raised) end
        local by = y + #lines
        cv:text(3, by, "Delete", T.danger, T.raised)
        cv:region(1, by, lay.w, 1, function() confirm_delete(s) end)
        cv:text(3, by + 1, "Cancel", T.accent, T.raised)
        cv:region(1, by + 1, lay.w, 1, function() A.popup = nil end)
        return
    end

    local w = U.clamp(math.floor(lay.w * 0.5), 34, 48)
    local msg = wrap("Erases it from " .. where .. ".", w - 4)
    for _, l in ipairs(wrap("This can't be undone.", w - 4)) do msg[#msg + 1] = l end
    local warn = note and wrap(note, w - 4) or {}
    local k = #msg + #warn
    local h = 10 + k
    local x = math.floor((lay.w - w) / 2) + 1
    local y = math.max(2, math.floor((lay.bar - h) / 2) + 1)
    y = y + math.floor((lay.h - y + 1) * (1 - ease((U.epoch() - (p.t0 or 0)) / SHEET_MS)) + 0.5)
    cv:pill(x, y, w, h, T.raised, T.bg)
    cv:region(x, y, w, h, function() end)
    cv:center(x, y + 1, w, "Delete this song?", T.text, T.raised)
    -- The song, as in the action sheet.
    tile(x + 2, y + 3, 3, 2, art_colour(s), T.raised)
    cv:text(x + 7, y + 3, cut(s.title, w - 9), T.text, T.raised)
    cv:text(x + 7, y + 4, cut(artist_of(s) .. "  \183  " .. U.fmt_time(L.duration_ms(s)), w - 9), T.dim, T.raised)
    local ly = y + 6
    for _, l in ipairs(msg) do cv:center(x, ly, w, l, T.dim, T.raised); ly = ly + 1 end
    for _, l in ipairs(warn) do cv:center(x, ly, w, l, T.warn, T.raised); ly = ly + 1 end
    -- Cancel | Delete, split by hairlines.
    local by = y + h - 3
    cv:hline(x, by - 1, w, T.faint, T.raised, 48)
    local half = math.floor(w / 2)
    for r = 0, 2 do cv:sub(x + half, by + r, 1 + 4 + 16, T.faint, T.raised) end
    cv:center(x, by + 1, half, "Cancel", T.accent, T.raised)
    cv:region(x, by, half, 3, function() A.popup = nil end)
    cv:center(x + half + 1, by + 1, w - half - 1, "Delete", T.danger, T.raised)
    cv:region(x + half + 1, by, w - half - 1, 3, function() confirm_delete(s) end)
end

local function draw_sheet(lay)
    local p = A.popup
    if p.confirm then return draw_confirm(lay) end
    local s = p.song
    local acts
    if p.qi then
        acts = {
            { "Play Now", function() P.cmd("play_queue_index", p.qi) end },
            { "Move to Top", function() P.move(p.qi, 1) end },
            { "Remove from Up Next", function() P.remove(p.qi) end, true },
        }
    else
        acts = {
            { "Play Now", function() P.cmd("play", s) end },
            { "Play Next", function() P.enqueue(s, true); A.notify("Playing next: " .. s.title) end },
            { "Add to Up Next", function() P.enqueue(s); A.notify("Added to Up Next: " .. s.title) end },
            { "Delete Song", function() A.popup = { song = s, confirm = true, t0 = U.epoch() }; animate(SHEET_MS + 50) end, true },
        }
    end
    dim_behind(lay)

    local function act(fn) return function() A.popup = nil; fn() end end
    if not lay.wide then
        local h = #acts + 3
        local y = math.max(1, lay.h - h)
        y = y + math.floor((h + 1) * (1 - ease((U.epoch() - (p.t0 or 0)) / SHEET_MS)) + 0.5)
        cv:fill(1, y, lay.w, h, T.raised)
        cv:text(2, y, cut(s.title .. "  -  " .. artist_of(s), lay.w - 2), T.text, T.raised)
        for i, a in ipairs(acts) do
            cv:text(3, y + i, a[1], a[3] and T.danger or T.text, T.raised)
            cv:region(1, y + i, lay.w, 1, act(a[2]))
        end
        cv:text(3, y + #acts + 1, "Cancel", T.text, T.raised)
        cv:region(1, y + #acts + 1, lay.w, 1, function() A.popup = nil end)
        return
    end

    local w = U.clamp(math.floor(lay.w * 0.45), 30, 46)
    local h = 4 + #acts * 3
    local total = h + 1 + 3
    local x = math.floor((lay.w - w) / 2) + 1
    local y = math.max(2, math.floor((lay.h - total) / 2) + 1)
    -- Slide up from the bottom edge when it opens.
    y = y + math.floor((lay.h - y + 1) * (1 - ease((U.epoch() - (p.t0 or 0)) / SHEET_MS)) + 0.5)
    cv:pill(x, y, w, h, T.raised, T.bg)
    cv:region(x, y, w, h, function() end)
    -- Song header
    tile(x + 2, y + 1, 3, 2, art_colour(s), T.raised)
    cv:text(x + 7, y + 1, cut(s.title, w - 9), T.text, T.raised)
    local meta = artist_of(s) .. "  \183  " .. U.fmt_time(L.duration_ms(s))
    cv:text(x + 7, y + 2, cut(meta, w - 9), T.dim, T.raised)
    for i, a in ipairs(acts) do
        local ay = y + 4 + (i - 1) * 3
        cv:hline(x, ay - 1, w, T.faint, T.raised, 48)
        cv:center(x, ay + 1, w, a[1], a[3] and T.danger or T.text, T.raised)
        cv:region(x, ay, w, 3, act(a[2]))
    end
    local cy = y + h + 1
    cv:pill(x, cy, w, 3, T.raised, T.bg)
    cv:center(x, cy + 1, w, "Cancel", T.accent, T.raised)
    cv:region(x, cy, w, 3, function() A.popup = nil end)
end

---------------------------------------------------------------------------
-- Now-playing bar
---------------------------------------------------------------------------
-- The play / pause button: a pill with its glyph, in a slot w cells wide and h tall (w even).
-- A glyph can only sit on a cell, so its centre is where the font puts it: the one-cell play
-- triangle centres on the middle of a cell, the two-cell "||" on the line between two cells. The
-- pill follows the glyph. Paused, it is the w - 1 cells from the slot's left edge, centred on the
-- triangle. Playing, it is w - 1 cells wide again but starts and ends half a cell in (teletext
-- half-cells), so it is centred on "||" and on the slot. `under` is the colour behind the slot.
local function transport_button(x, y, w, h, playing, fg, bg, under)
    local gy = y + math.floor((h - 1) / 2)
    if playing then
        cv:fill(x + 1, y, w - 2, h, bg)
        for i = 0, h - 1 do
            local top, bottom = h > 1 and i == 0, h > 1 and i == h - 1
            -- the right column of the first cell and the left column of the last, rounded at the
            -- corners like Canvas:pill
            cv:sub(x, y + i, 2 + 8 + 32 - (top and 2 or 0) - (bottom and 32 or 0), bg, under)
            cv:sub(x + w - 1, y + i, 1 + 4 + 16 - (top and 1 or 0) - (bottom and 16 or 0), bg, under)
        end
        cv:text(x + math.floor(w / 2) - 1, gy, "||", fg, bg)
    else
        cv:fill(x + w - 1, y, 1, h, under)
        cv:pill(x, y, w - 1, h, bg, under)
        cv:text(x + math.floor(w / 2) - 1, gy, "\16", fg, bg)
    end
end

local function draw_bar(lay)
    local y = lay.bar
    local w = lay.w
    cv:fill(1, y, w, lay.h - y + 1, T.side)
    local s = P.current
    local pos, dur = P.position(), P.duration()
    local state = P.state
    local playing = state == "playing" or state == "loading"

    local title = s and s.title or "Not Playing"
    local sub = s and artist_of(s) or ""
    if state == "loading" then sub = "Loading..." end

    local seek = function(rx, bw) if dur > 0 then P.cmd("seek", (rx - 1) / bw * dur) end end
    local function track(x, yy, bw, frac, fg, rest, fn)
        local filled = math.floor(bw * frac + 0.5)
        cv:hline(x, yy, bw, rest, T.side)
        if filled > 0 then cv:hline(x, yy, filled, fg, T.side) end
        if fn then cv:region(x, yy, bw, 1, function(rx) fn(rx, bw) end) end
    end

    if not lay.wide then
        cv:text(2, y, cut(title .. (sub ~= "" and ("  -  " .. sub) or ""), w - 3), s and T.text or T.dim, T.side)
        local tl, tr = U.fmt_time(pos), "-" .. U.fmt_time(math.max(0, dur - pos))
        cv:text(2, y + 1, tl, T.dim, T.side)
        cv:text(w - #tr, y + 1, tr, T.dim, T.side)
        local bx, bw = #tl + 3, w - #tl - #tr - 4
        track(bx, y + 1, bw, dur > 0 and pos / dur or 0, T.text, T.faint, seek)
        local btn = {
            { "\17\17", function() P.cmd("prev") end },
            { "", function() P.cmd("toggle") end, true, 4 }, -- play / pause, drawn below
            { "\16\16", function() P.cmd("next") end },
            { "Shuffle", P.toggle_shuffle, P.shuffle },
            { ({ off = "Repeat", all = "Rep all", one = "Rep one" })[P.repeat_mode], P.cycle_repeat, P.repeat_mode ~= "off" },
            { "-", function() P.set_volume(P.volume - 0.25) end },
            { "+", function() P.set_volume(P.volume + 0.25) end },
        }
        local x = 2
        for _, b in ipairs(btn) do
            local bw2 = b[4] or (#b[1] + 2)
            local hot = b[3]
            if b[4] then
                transport_button(x, y + 2, bw2, 1, playing, T.bg, T.text, T.side)
                cv:region(x, y + 2, bw2, 1, b[2])
            else
                cv:button(x, y + 2, bw2, 1, b[1], hot and T.bg or T.text, hot and T.text or T.raised, b[2])
            end
            x = x + bw2 + 1
        end
        return
    end

    if lay.tight then
        -- Row y is padding. y+1..y+3: artwork, title and artist, the transport, then shuffle and
        -- repeat stacked on the right. y+4: times and progress, then volume. y+5: padding.
        local rx = w - 1
        local tw2 = 12
        local tgx = rx - tw2 + 1
        local function chip(yy, label, on, fn)
            cv:pill(tgx, yy, tw2, 1, on and T.text or T.raised, T.side)
            cv:center(tgx, yy, tw2, label, on and T.bg or T.dim, on and T.text or T.raised)
            cv:region(tgx, yy, tw2, 1, fn)
        end
        chip(y + 1, "Shuffle", P.shuffle, P.toggle_shuffle)
        chip(y + 3, ({ off = "Repeat", all = "Repeat All", one = "Repeat One" })[P.repeat_mode],
            P.repeat_mode ~= "off", P.cycle_repeat)

        local pw = 8
        local nx = tgx - 2 - 5             -- next button (5 wide)
        local px = nx - 1 - pw             -- play / pause pill
        local vx0 = px - 1 - 5             -- previous button
        transport_button(px, y + 1, pw, 3, playing, T.bg, T.text, T.side)
        cv:region(px, y + 1, pw, 3, function() P.cmd("toggle") end)
        cv:center(vx0, y + 2, 5, "\17\17", T.text, T.side)
        cv:region(vx0, y + 1, 5, 3, function() P.cmd("prev") end)
        cv:center(nx, y + 2, 5, "\16\16", T.text, T.side)
        cv:region(nx, y + 1, 5, 3, function() P.cmd("next") end)

        tile(3, y + 1, 5, 3, s and art_colour(s) or T.raised, T.side, "\14")
        local tx = 9
        local tw = vx0 - tx - 2
        cv:text(tx, y + 1, cut(title, tw), s and T.text or T.dim, T.side)
        cv:text(tx, y + 2, cut(sub, tw), T.dim, T.side)

        local py = y + 4
        local tl, tr = U.fmt_time(pos), "-" .. U.fmt_time(math.max(0, dur - pos))
        local vw = 8
        local vx = rx - vw - 1
        cv:text(vx - 2, py, "-", T.dim, T.side)
        cv:region(vx - 3, py, 3, 1, function() P.set_volume(P.volume - 0.25) end)
        track(vx, py, vw, P.volume / 3, T.dim, T.faint, function(r, bw2) P.set_volume(3 * r / bw2) end)
        cv:text(vx + vw + 1, py, "+", T.dim, T.side)
        cv:region(vx + vw, py, 3, 1, function() P.set_volume(P.volume + 0.25) end)
        cv:text(3, py, tl, T.dim, T.side)
        local bx = 3 + #tl + 1
        local bw = vx - 5 - #tr - bx
        cv:text(bx + bw + 1, py, tr, T.dim, T.side)
        track(bx, py, bw, dur > 0 and U.clamp(pos / dur, 0, 1) or 0, T.text, T.faint, seek)
        return
    end

    -- Artwork + title
    local art_x = 3
    tile(art_x, y + 1, 6, 4, s and art_colour(s) or T.raised, T.side, "\14")
    local cx = math.floor(w / 2) + 1
    local prev_x = cx - 5 - 9
    local tx = art_x + 8
    local tw = prev_x - tx - 2
    cv:text(tx, y + 2, cut(title, tw), s and T.text or T.dim, T.side)
    cv:text(tx, y + 3, cut(sub, tw), T.dim, T.side)

    -- Transport: previous, play/pause, next
    local pw = 10
    local px = cx - math.floor(pw / 2)
    transport_button(px, y + 1, pw, 3, playing, T.bg, T.text, T.side)
    cv:region(px, y + 1, pw, 3, function() P.cmd("toggle") end)
    cv:center(px - 9, y + 2, 7, "\17\17", T.text, T.side)
    cv:region(px - 9, y + 1, 7, 3, function() P.cmd("prev") end)
    cv:center(px + pw + 2, y + 2, 7, "\16\16", T.text, T.side)
    cv:region(px + pw + 2, y + 1, 7, 3, function() P.cmd("next") end)

    -- Progress under the transport
    local tl, tr = U.fmt_time(pos), "-" .. U.fmt_time(math.max(0, dur - pos))
    local bw = 2 * math.floor(w * 0.18)
    local bx = cx - math.floor(bw / 2)
    local py = y + 5
    cv:text(bx - #tl - 1, py, tl, T.dim, T.side)
    cv:text(bx + bw + 1, py, tr, T.dim, T.side)
    track(bx, py, bw, dur > 0 and U.clamp(pos / dur, 0, 1) or 0, T.text, T.faint, seek)

    -- Shuffle / repeat toggles and volume on the right
    local rx = w - 1
    local rep = ({ off = "Repeat", all = "Repeat All", one = "Repeat One" })[P.repeat_mode]
    local function toggle(x, label, on, fn, bw2)
        cv:pill(x, y + 2, bw2, 1, on and T.text or T.raised, T.side)
        cv:center(x, y + 2, bw2, label, on and T.bg or T.dim, on and T.text or T.raised)
        cv:region(x, y + 1, bw2, 3, fn)
    end
    local rep_w = 12
    toggle(rx - rep_w + 1, rep, P.repeat_mode ~= "off", P.cycle_repeat, rep_w)
    toggle(rx - rep_w - 10, "Shuffle", P.shuffle, P.toggle_shuffle, 9)
    local vw = 12
    local vx = rx - vw - 1
    cv:text(vx - 2, py, "-", T.dim, T.side)
    cv:region(vx - 3, py, 3, 1, function() P.set_volume(P.volume - 0.25) end)
    track(vx, py, vw, P.volume / 3, T.dim, T.faint, function(r, bw2) P.set_volume(3 * r / bw2) end)
    cv:text(vx + vw + 1, py, "+", T.dim, T.side)
    cv:region(vx + vw, py, 3, 1, function() P.set_volume(P.volume + 0.25) end)
end

---------------------------------------------------------------------------
-- Sidebar (wide) / tab strip (compact)
---------------------------------------------------------------------------
local TABS = {
    { "library", "Library" },
    { "search", "Search" },
    { "queue", "Up Next" },
    { "speakers", "Speakers" },
}

local function tab_count(id)
    if id == "queue" then return #P.queue > 0 and tostring(#P.queue) or nil end
    if id == "speakers" then return tostring(N.online_count()) end
end

local function select_tab(id)
    return function()
        if A.tab ~= id then
            for i, t in ipairs(TABS) do if t[1] == A.tab then anim.nav_from = 3 + (i - 1) * 3 + 1 end end
            A.tab = id
            anim.tab_t = U.epoch()
            animate(math.max(NAV_MS, FADE_MS) + 50)
        end
        A.popup = nil
        A.detail, A.edit = nil, nil
    end
end

local function draw_nav(lay)
    if not lay.wide then
        cv:fill(1, 1, lay.w, 1, T.side)
        local x = 2
        for _, t in ipairs(TABS) do
            local n = tab_count(t[1])
            local label = t[2] .. (n and (" " .. n) or "")
            local active = A.tab == t[1]
            cv:text(x, 1, label, active and T.accent or T.dim, T.side)
            cv:region(x - 1, 1, #label + 2, 1, select_tab(t[1]))
            x = x + #label + 3
        end
        local st, bad = status_text(true)
        if st and lay.w - x > 4 then
            local str = cut(st, lay.w - x - 1)
            cv:text(lay.w - #str, 1, str, bad and T.warn or T.dim, T.side)
        end
        return
    end
    local sw = lay.side
    cv:fill(1, 1, sw, lay.bar - 1, T.side)
    cv:text(3, 2, "\14", T.dim, T.side)
    cv:text(5, 2, cut(cfg.title or "Jukebox", sw - 6), T.text, T.side)
    -- Selection highlight, gliding from the previous tab when it changes.
    local function item_y(i) return 3 + (i - 1) * 3 + 1 end
    local sel_i = 1
    for i, t in ipairs(TABS) do if t[1] == A.tab then sel_i = i end end
    local hy = item_y(sel_i)
    if anim.nav_from then
        local k = ease((U.epoch() - anim.tab_t) / NAV_MS)
        hy = math.floor(anim.nav_from + (hy - anim.nav_from) * k + 0.5)
        if k >= 1 then anim.nav_from = nil end
    end
    cv:pill(2, hy, sw - 2, 3, T.raised, T.side)
    for i, t in ipairs(TABS) do
        local y = item_y(i)
        local active = A.tab == t[1]
        local bg = T.side
        for r = 0, 2 do if y + r >= hy and y + r <= hy + 2 then bg = T.raised end end
        cv:text(4, y + 1, t[2], active and T.text or T.dim, bg)
        local n = tab_count(t[1])
        if n then cv:text(sw - 1 - #n, y + 1, n, T.dim, bg) end
        cv:region(1, y, sw, 3, select_tab(t[1]))
    end
    -- Library maintenance
    local fy = 3 + #TABS * 3 + (lay.tight and 2 or 3)
    if lay.tight then
        local function side_link(yy, label, fn)
            cv:text(4, yy, label, T.accent, T.side)
            cv:region(1, yy, sw, 1, fn)
        end
        side_link(fy, "Scan new", function() A.notify("Scanning for new floppies..."); A.actions.rescan(false) end)
        side_link(fy + 1, "Full scan", function() A.notify("Re-reading every floppy..."); A.actions.rescan(true) end)
        local st, bad = status_text()
        local y = lay.bar - 1
        if y > fy + 2 then
            if st then cv:text(3, y, cut(st, sw - 3), bad and T.warn or T.dim, T.side)
            elseif os.date then cv:text(3, y, os.date("%H:%M"), T.faint, T.side) end
        end
        return
    end
    cv:text(3, fy, "Floppies", T.dim, T.side)
    local function side_link(yy, label, fn)
        cv:text(4, yy, label, T.accent, T.side)
        cv:region(1, yy, sw, 1, fn)
    end
    side_link(fy + 2, "Scan new", function() A.notify("Scanning for new floppies..."); A.actions.rescan(false) end)
    side_link(fy + 4, "Full scan", function() A.notify("Re-reading every floppy..."); A.actions.rescan(true) end)
    -- Status at the bottom of the sidebar
    local st, bad = status_text()
    local y = lay.bar - 3
    if st then
        local a, b = st:sub(1, sw - 4), st:sub(sw - 3)
        if #b > 0 then
            local cutat = a:match("^.*() ")
            if cutat and cutat > 4 then a, b = st:sub(1, cutat - 1), st:sub(cutat + 1) end
        end
        cv:text(3, y, cut(a, sw - 4), bad and T.warn or T.dim, T.side)
        cv:text(3, y + 1, cut(b, sw - 4), bad and T.warn or T.dim, T.side)
    elseif os.date then
        cv:text(3, y + 1, os.date("%H:%M"), T.faint, T.side)
    end
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
-- Notices pop up as a capsule just above the now-playing bar, rising out from behind it.
local function draw_toast(lay)
    if not lay.wide or not A.toast then return end
    local now = U.epoch()
    if now >= A.toast_until then return end
    local msg = cut(A.toast, lay.x1 - lay.x0 - 6)
    local w = #msg + 6
    local x = lay.x0 + math.floor((lay.x1 - lay.x0 + 1 - w) / 2)
    local rise = ease((now - anim.toast_t) / TOAST_IN)
    local y = lay.bar - math.floor(3 * rise + 0.5)
    local fading = A.toast_until - now < 400
    cv:pill(x, y, w, 3, fading and T.side or T.raised, T.bg)
    cv:center(x, y + 1, w, msg, fading and T.dim or T.text, fading and T.side or T.raised)
end

-- Touch feedback: the touched control lights up, then settles back over PRESS_MS.
local LIGHT1 = { [T.bg] = T.raised, [T.side] = T.raised, [T.raised] = T.faint, [T.text] = T.dim }
local LIGHT2 = { [T.bg] = T.side, [T.side] = T.raised, [T.raised] = T.faint }
local function draw_press()
    local p = anim.press
    if not p then return end
    local age = U.epoch() - p.t
    if age >= PRESS_MS then anim.press = nil; return end
    local r = p.rect
    cv:recolour_rect(r[1], r[2], r[3], r[4], {}, age < PRESS_MS / 2 and LIGHT1 or LIGHT2)
end

-- New screens fade in: for the first moment everything in the content area is drawn dimmer.
local FADE = { [T.text] = T.dim, [T.dim] = T.faint, [T.accent] = T.faint }
for _, c in ipairs(ART) do FADE[c] = T.raised end

function A.draw()
    if not cv then return end
    cv:clear(T.bg)
    local lay = layout()
    if A.tab == "library" then view_library(lay)
    elseif A.tab == "search" then view_search(lay)
    elseif A.tab == "queue" then view_queue(lay)
    elseif A.tab == "speakers" then view_speakers(lay) end
    if U.epoch() - anim.tab_t < FADE_MS then
        local bgmap = {}
        for _, c in ipairs(ART) do bgmap[c] = T.raised end
        cv:recolour_rect(lay.side + 1, 1, lay.w, lay.bottom, FADE, bgmap)
    end
    draw_toast(lay)
    draw_nav(lay)
    draw_bar(lay)
    if A.popup then draw_sheet(lay) end
    draw_press()
    cv:flush()
end

local function run(fn, rx, ry)
    local ok, err = pcall(fn, rx, ry)
    if not ok then U.log("UI error: %s", tostring(err)) end
end

-- Run the action of the last touch. If it opened a sheet or another screen, the press highlight is done.
local function run_pending()
    local p = anim.pending
    if not p then return end
    anim.pending = nil
    local popup, tab = A.popup, A.tab
    run(p[1], p[2], p[3])
    if A.popup ~= popup or A.tab ~= tab then anim.press = nil end
end

local act_timer
--- A touch lights up the control at once; its action runs a moment later so the press is visible.
function A.touch(x, y)
    run_pending()
    local fn, rx, ry, r = cv:hit(x, y)
    if fn then
        anim.press = { rect = r, t = U.epoch() }
        anim.pending = { fn, rx, ry }
        animate(PRESS_MS + 50)
        act_timer = os.startTimer(ACT_DELAY)
    end
    A.draw()
end

function A.task()
    A.draw()
    local tick = os.startTimer(0.5)
    local fast = false
    local pending = false
    while true do
        -- Redraw every 50 ms while something is animating, otherwise twice a second.
        local want_fast = U.epoch() < anim.until_t
        if want_fast and not fast then tick = os.startTimer(0.05) end
        fast = want_fast
        local ev, a, b, c = os.pullEvent()
        if ev == "timer" and a == act_timer then
            act_timer = nil
            run_pending()
            A.draw()
        elseif ev == "monitor_touch" and a == target_name then
            A.touch(b, c)
        elseif ev == "mouse_click" and target_name == "term" then
            A.touch(b, c)
        elseif ev == "mouse_scroll" and target_name == "term" then
            local k = A.tab
            A.scroll[k] = math.max(1, (A.scroll[k] or 1) + a * 3)
            A.draw()
        elseif ev == "monitor_resize" and a == target_name then
            cv:resize()
            A.draw()
        elseif ev == "jb_changed" then
            if not pending then pending = true; os.queueEvent("jb_redraw") end
        elseif ev == "jb_redraw" then
            pending = false
            A.draw()
        elseif ev == "timer" and a == tick then
            A.draw()
            tick = os.startTimer(U.epoch() < anim.until_t and 0.05 or 0.5)
        end
    end
end

return A

end
__modules["speaker_source"] = function(...)
return { build = "8c528a5d", source = [=[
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
P.HELLO = "H"      -- speaker -> master:  H|sess|seq|t|computer_id|build|state|nspk|pos|nmon  payload = label
                   --   pos = "x,y,z" from GPS (located once at boot), or "" when there is no GPS
                   --   nmon = monitors showing the now-playing display (missing from older speakers)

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
__modules["shared.bigfont"] = function(...)
-- Glyph bitmaps for large titles, taken from CC:Tweaked's own terminal font so large text matches the
-- regular text. Characters 32..126, 8 rows each; each row is one byte: 48 + a 6-bit mask, bit 0 = left.
-- Large text is drawn with the 2x3 "teletext" characters (128..159), one font pixel per sub-pixel.
return { first = 32, rows = 8, data = [==[0000000044444040DD:00000::O:O::04N1>@?40A9842BA04:4F=9F088400000H42224H068@@@86000B<B000044O440000000444000O000000000440@8842210>AIECA>0464444O0>A@<2AO0>A@<@A>0HDBAO@@0O1?@@A>0<21?AA>0OA@84440>AA>AA>0>AAN@8600440044004400444@84248@000O00O00248@8420>A@84040NQ]]m1N0>AOAAAA0?A?AAA?0>A111A>0?AAAAA?0O17111O0O1711110N1IAAA>0AAOAAAA0>44444>0@@@@@A>0A979AAA0111111O0AKEAAAA0ACEIAAA0>AAAAA>0?A?11110>AAAA9F0?A?AAAA0N1>@@A>0O4444440AAAAAA>0AAAA::40AAAAEKA0A:4:AAA0A:444440O@8421O0>22222>0122488@0>88888>04:A000000000000O4480000000>@NAN011=CAA?000>A1A>0@@FIAAN000>AO1N0H4N4444000NAAN@?11=CAAA040444440@0@@@AA>22B:6:B04444448000;EEAA000?AAAA000>AAA>000=CA?1100FIAN@@00=C111000N1>@?044>4448000AAAAN000AAA:4000AAEEN000A:4:A000AAAN@?00O842O0H44244H044444440688@8860VI000000]==] }

end
__modules["speaker.display"] = function(...)
-- Now-playing display: the song title and a progress bar on every monitor attached to the computer.
--
-- Built for a short strip of advanced monitors (any width x 1 tall) used as signage. There are no
-- controls. A computer with an ender modem and a monitor but no speakers is a display only; a speaker
-- computer with a monitor attached shows it too.
--
-- The layout is picked per monitor from its size:
--   big      title in large blocky letters (3 rows), artist and state, then time and progress bar.
--            On a 5-row monitor (any 1-tall strip) the artist line goes above the title instead.
--            Used at the largest text scale that gives 5+ rows and 24+ columns (a 3x1 strip or wider).
--   compact  title, artist and progress bar in plain text, for narrow monitors.
-- Titles that don't fit scroll as a marquee. Every display scrolls in step with the others, because
-- the scroll is timed from when the song started on the master.
local BIG = require("shared.bigfont")

local D = {}
D.monitors = {}   -- list of { name, m, w, h, scale, big, last = {} }

local floor, max, min = math.floor, math.max, math.min

-- Colours (blit hex digits) and the palette set on each monitor: dark, like the master's monitor.
local BG, TEXT, DIM, TRACK, ACCENT, WARN = "f", "0", "8", "7", "b", "1"
local PALETTE = {
    [colors.black] = 0x161618, [colors.white] = 0xf2f2f4, [colors.lightGray] = 0x9a9aa1,
    [colors.gray] = 0x3a3a3f, [colors.blue] = 0x4da3ff, [colors.orange] = 0xe8a33d,
}

local HOLD_MS = 2500        -- a long title rests at its start this long before (and between) scrolls
local BIG_STEP_MS = 90      -- big title: one half-cell per step
local SMALL_STEP_MS = 220   -- plain text: one cell per step
local GAP = "     "         -- between the end of a scrolling title and its next start

---------------------------------------------------------------------------
-- Song state, from the master's INFO broadcasts
---------------------------------------------------------------------------
local info = {}         -- title, artist, state, pos, dur, name
local info_t = 0        -- master's clock when it sent info (pos was measured then)
local anchor = 0        -- epoch ms the current title started scrolling from
local master_ok = false

--- New song info from the master. sent_at is the message's timestamp.
function D.set_info(t, sent_at)
    local key = tostring(t.title) .. "\0" .. tostring(t.artist)
    local old = tostring(info.title) .. "\0" .. tostring(info.artist)
    info, info_t = t, sent_at
    if key ~= old then anchor = sent_at - (tonumber(t.pos) or 0) end
end

function D.set_online(ok) master_ok = ok end

local function position(now)
    local dur = tonumber(info.dur) or 0
    local p = tonumber(info.pos) or 0
    if info.state == "playing" then p = p + (now - info_t) end
    return max(0, min(p, dur)), dur
end

local function fmt_time(ms)
    local s = floor(ms / 1000)
    return ("%d:%02d"):format(floor(s / 60), s % 60)
end

---------------------------------------------------------------------------
-- Monitors
---------------------------------------------------------------------------
--- Character size of a monitor bx x by blocks at a text scale (CC:Tweaked's own formula).
local function size_at(bx, by, scale)
    return max(1, floor((bx * 64 - 20) / (6 * scale) + 0.5)), max(1, floor((by * 64 - 20) / (9 * scale) + 0.5))
end

--- Pick the text scale and layout for a monitor.
local function fit(mon)
    local m = mon.m
    m.setTextScale(0.5)
    local w, h = m.getSize()
    -- Work out the monitor's size in blocks from its size at scale 0.5.
    local bx, by = max(1, floor((w * 3 + 20) / 64 + 0.5)), max(1, floor((h * 4.5 + 20) / 64 + 0.5))
    local scale, big
    for s = 5, 1, -0.5 do
        local cw, ch = size_at(bx, by, s)
        if ch >= 5 and cw >= 24 then scale, big = s, true; break end
    end
    if not scale then
        for s = 5, 0.5, -0.5 do
            local cw, ch = size_at(bx, by, s)
            if ch >= 3 and cw >= 16 then scale = s; break end
        end
    end
    scale = scale or 0.5
    if scale ~= 0.5 then m.setTextScale(scale) end
    mon.scale, mon.big = scale, big or false
    mon.w, mon.h = m.getSize()
    mon.blocks = bx .. "x" .. by
    mon.last = {}
    if m.setPaletteColour then
        for c, rgb in pairs(PALETTE) do m.setPaletteColour(c, rgb) end
    end
    m.setBackgroundColour(colors.black)
    m.clear()
end

--- Find every monitor attached (directly or over wired modems) and set it up.
function D.attach()
    local list = {}
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "monitor") then
            local mon = { name = name, m = peripheral.wrap(name) }
            local ok = pcall(fit, mon)
            if ok then list[#list + 1] = mon end
        end
    end
    D.monitors = list
    return #list
end

--- A monitor was resized (blocks added or removed). Ignores the resizes our own text scale changes cause.
function D.resized(name)
    for _, mon in ipairs(D.monitors) do
        if mon.name == name then
            local w, h = mon.m.getSize()
            if w ~= mon.w or h ~= mon.h then pcall(fit, mon) end
        end
    end
end

function D.describe()
    local out = {}
    for _, mon in ipairs(D.monitors) do
        out[#out + 1] = ("%s (%s blocks, %dx%d at scale %s)"):format(mon.name, mon.blocks or "?", mon.w, mon.h, mon.scale)
    end
    return out
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local Buf = {}
Buf.__index = Buf

local function new_buf(w, h)
    local b = setmetatable({ w = w, h = h, ch = {}, fg = {}, bg = {} }, Buf)
    for y = 1, h do
        local c, f, g = {}, {}, {}
        for x = 1, w do c[x] = " "; f[x] = TEXT; g[x] = BG end
        b.ch[y], b.fg[y], b.bg[y] = c, f, g
    end
    return b
end

function Buf:put(x, y, ch, fg, bg)
    if y < 1 or y > self.h or x < 1 or x > self.w then return end
    self.ch[y][x] = ch
    self.fg[y][x] = fg
    if bg then self.bg[y][x] = bg end
end

function Buf:text(x, y, s, fg, bg, limit)
    s = tostring(s)
    if limit and #s > limit then s = s:sub(1, max(0, limit)) end
    for i = 1, #s do self:put(x + i - 1, y, s:sub(i, i), fg, bg) end
end

--- A 2x3 "teletext" cell: bits 1 TL, 2 TR, 4 ML, 8 MR, 16 BL, 32 BR.
function Buf:sub(x, y, bits, on, off)
    if bits >= 32 then bits, on, off = 63 - bits, off, on end
    self:put(x, y, string.char(128 + bits), on, off)
end

function Buf:flush(mon)
    local m, last = mon.m, mon.last
    for y = 1, self.h do
        local a, b, c = table.concat(self.ch[y]), table.concat(self.fg[y]), table.concat(self.bg[y])
        local key = a .. b .. c
        if last[y] ~= key then
            m.setCursorPos(1, y)
            m.blit(a, b, c)
            last[y] = key
        end
    end
end

-- Big-text column bitmaps (each column a mask of font rows, bit 0 = top), with proportional spacing.
local col_cache = { s = nil, cols = nil }
local function big_cols(s)
    if col_cache.s == s then return col_cache.cols end
    local first, rows, data = BIG.first, BIG.rows, BIG.data
    local cols = {}
    for i = 1, #s do
        local c = s:byte(i)
        if c < first or c > 126 then c = 63 end -- "?" for anything the font lacks
        if c == 32 then
            cols[#cols + 1] = 0; cols[#cols + 1] = 0; cols[#cols + 1] = 0
        else
            local base = (c - first) * rows
            local masks, lo, hi = {}, 7, -1
            for r = 1, rows do
                local m = data:byte(base + r) - 48
                masks[r] = m
                for b = 0, 5 do
                    if floor(m / 2 ^ b) % 2 == 1 then
                        if b < lo then lo = b end
                        if b > hi then hi = b end
                    end
                end
            end
            for b = lo, hi do
                local col = 0
                for r = 1, rows do
                    if floor(masks[r] / 2 ^ b) % 2 == 1 then col = col + 2 ^ (r - 1) end
                end
                cols[#cols + 1] = col
            end
            cols[#cols + 1] = 0
        end
    end
    if cols[#cols] == 0 then cols[#cols] = nil end -- no trailing gap
    col_cache.s, col_cache.cols = s, cols
    return cols
end

--- Scroll offset (in steps) for a strip `len` steps long shown `room` steps wide, or 0 when it fits.
-- Returns the offset and whether it is moving.
local function marquee(len, room, gap, step_ms, now)
    if len <= room then return 0, false end
    local period = len + gap
    local cycle = HOLD_MS + period * step_ms
    local t = (now - anchor) % cycle
    if t < HOLD_MS then return 0, false end
    return floor((t - HOLD_MS) / step_ms) % period, true
end

--- Draw s in big letters in cells x..x+w-1, rows y..y+2. Returns true while it is scrolling.
local function big_title(b, x, y, w, s, fg, now)
    local cols = big_cols(s)
    local room = w * 2
    local gap = 10
    local off, moving = marquee(#cols, room, gap, BIG_STEP_MS, now)
    local period = #cols + gap
    local looping = #cols > room
    local function px(i, r)
        if looping then i = (i - 1) % period + 1 end
        local col = cols[i]
        return r >= 0 and col and floor(col / 2 ^ r) % 2 == 1
    end
    for cy = 0, 2 do
        for cx = 0, w - 1 do
            local l, rt = off + cx * 2 + 1, off + cx * 2 + 2
            local bits = 0
            for k = 0, 2 do
                local r = cy * 3 + k - 1 -- one sub-pixel row of padding above the letters
                if px(l, r) then bits = bits + 2 ^ (k * 2) end
                if px(rt, r) then bits = bits + 2 ^ (k * 2 + 1) end
            end
            b:sub(x + cx, y + cy, bits, fg, BG)
        end
    end
    return looping
end

--- Draw s in plain text in cells x..x+w-1 of row y, scrolling it when too long.
local function small_title(b, x, y, w, s, fg, now)
    if #s <= w then b:text(x, y, s, fg, BG); return false end
    local strip = s .. GAP
    local off = marquee(#s, w, #GAP, SMALL_STEP_MS, now)
    local shown = (strip .. strip):sub(off + 1, off + w)
    b:text(x, y, shown, fg, BG)
    return true
end

local function cut(s, w)
    if #s <= w then return s end
    if w <= 2 then return s:sub(1, w) end
    return s:sub(1, w - 2) .. ".."
end

--- A thin progress bar in cells x..x+w-1 of row y, filled to frac (0..1), with half-cell precision.
local function bar(b, x, y, w, frac, fill)
    local halves = floor(frac * w * 2 + 0.5)
    for i = 0, w - 1 do
        local done = halves - i * 2
        if done >= 2 then b:sub(x + i, y, 12, fill, BG)
        elseif done == 1 then b:sub(x + i, y, 4, fill, BG)
        else b:sub(x + i, y, 12, TRACK, BG) end
    end
end

local function progress_row(b, x, y, w, now, playing)
    local pos, dur = position(now)
    local l, r = fmt_time(pos), fmt_time(dur)
    if not playing or w < #l + #r + 6 then
        bar(b, x, y, w, playing and dur > 0 and pos / dur or 0, playing and ACCENT or TRACK)
        return
    end
    local fill = info.state == "paused" and DIM or ACCENT
    b:text(x, y, l, DIM, BG)
    b:text(x + w - #r, y, r, DIM, BG)
    bar(b, x + #l + 1, y, w - #l - #r - 2, dur > 0 and pos / dur or 0, fill)
end

--- What to show: the title line, the line under it and its colour, and whether a song is up.
local function content()
    local title = info.title and tostring(info.title) or nil
    local playing = master_ok and title ~= nil and info.state ~= "stopped"
    if not playing then
        local name = tostring(info.name or "Jukebox")
        if not master_ok then return name, "Waiting for the jukebox...", WARN, false, "Waiting..." end
        return name, "Nothing playing", DIM, false
    end
    local artist = info.artist and tostring(info.artist) or ""
    if artist == "" then artist = "Unknown Artist" end
    return title, artist, DIM, true
end

local function state_label()
    if info.state == "paused" then return "Paused", WARN end
    if info.state == "loading" then return "Loading", DIM end
end

local function draw_big(b, now)
    local title, sub, sub_fg, playing = content()
    local w, h = b.w, b.h
    local pad = 2   -- cells of padding left and right
    local x, cw = 1 + pad, w - 2 * pad
    -- 5 rows: title (3), the line under it, progress. Spare rows go above, between and below.
    -- The title never sits on the monitor's top row. CC:Tweaked paints the margin above the top row in
    -- each cell's background colour, and a teletext cell with its bottom-right sub-pixel lit is drawn
    -- inverted (background = the text colour), so tall letters there left lit dashes along the top
    -- edge. With exactly 5 rows the line under the title moves above it instead.
    local extra = h - 5
    local top, y, py
    if extra == 0 then
        y, top, py = 1, 2, 5
    else
        local gap = extra >= 2 and 1 or 0
        top = 2 + floor((extra - 1 - gap) / 2)
        y = top + 3 + gap
        py = y + 1
    end
    local moving = big_title(b, x, top, cw, title, playing and TEXT or DIM, now)
    local label, label_fg = state_label()
    local room = cw
    if playing and label then
        room = cw - #label - 2
        b:text(x + cw - #label, y, label, label_fg, BG)
    end
    if playing then
        b:text(x, y, "\14", ACCENT, BG)
        b:text(x + 2, y, cut(sub, room - 2), sub_fg, BG)
    else
        b:text(x, y, cut(sub, room), sub_fg, BG)
    end
    progress_row(b, x, py, cw, now, playing)
    return moving
end

local function draw_compact(b, now)
    local title, sub, sub_fg, playing, short = content()
    local w, h = b.w, b.h
    local x, cw = w >= 12 and 2 or 1, w >= 12 and w - 2 or w
    if short and #sub > cw then sub = short end
    local lines = min(h, 3)
    local y = 1 + floor((h - lines) / 2)
    local moving = small_title(b, x, y, cw, title, playing and TEXT or DIM, now)
    if lines >= 3 then
        local label, label_fg = state_label()
        local room = cw
        if playing and label and cw >= #label + 8 then
            room = cw - #label - 1
            b:text(x + cw - #label, y + 1, label, label_fg, BG)
        end
        b:text(x, y + 1, cut(sub, room), sub_fg, BG)
    end
    if lines >= 2 then progress_row(b, x, y + lines - 1, cw, now, playing) end
    return moving
end

--- Redraw every monitor. Returns the seconds until the next redraw is due, or nil with no monitors.
function D.draw(now)
    if #D.monitors == 0 then return nil end
    local moving = false
    for _, mon in ipairs(D.monitors) do
        local b = new_buf(mon.w, mon.h)
        local ok, res = pcall(mon.big and draw_big or draw_compact, b, now)
        if ok then
            if res then moving = true end
            pcall(b.flush, b, mon)
        end
    end
    if moving then return 0.1 end
    if master_ok and info.state == "playing" then
        return max(0.05, (1000 - floor(position(now)) % 1000) / 1000)
    end
    return 1
end

return D

end
-- entry point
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

local BUILD = "8c528a5d"   -- replaced by the build script with a hash of this file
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
]=] }
end
-- entry point
-- Jukebox master controller. Install as /startup.lua on an advanced computer with:
--   * an ender modem (broadcasts to speakers)
--   * a wired modem network with disk drives + storage chests full of song floppies
--   * an advanced monitor (designed for 6x4; larger ones work too)
local U = require("master.util")
local C = require("master.config")
local K = require("master.keys")
local L = require("master.library")
local Ch = require("master.changer")
local N = require("master.net")
local P = require("master.player")
local I = require("master.ingest")
local Del = require("master.delete")
local A = require("master.ui.app")
local Con = require("master.console")
local Inst = require("master.installer")
local SPEAKER = require("speaker_source")

local BAKED_SECRET = "@@MASTER_SECRET@@" -- filled in by tools/build.lua (build/ output only)

local function find_monitor(cfg)
    if cfg.monitor then
        if peripheral.isPresent(cfg.monitor) then return peripheral.wrap(cfg.monitor), cfg.monitor end
        U.log("Configured monitor %s not found", cfg.monitor)
    end
    local best, best_name, best_area
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "monitor") then
            local m = peripheral.wrap(name)
            if m.isColour() then
                m.setTextScale(cfg.text_scale or 1)
                local w, h = m.getSize()
                if not best or w * h > best_area then best, best_name, best_area = m, name, w * h end
            end
        end
    end
    return best, best_name
end

local reboot_timer

local function run()
    math.randomseed(os.epoch("utc") + os.getComputerID() * 7919)
    -- Song floppies live in drives on our network; never boot from them.
    if settings.get("shell.allow_disk_startup") then
        settings.set("shell.allow_disk_startup", false)
        settings.save()
    end
    if not fs.exists(U.DIR) then fs.makeDir(U.DIR) end

    local cfg = C.load()
    local secret
    if BAKED_SECRET:sub(1, 2) ~= "@@" then
        secret = K.normalize(BAKED_SECRET)
        if U.read_file(U.DIR .. "/secret") ~= secret then U.write_file(U.DIR .. "/secret", secret) end
    else
        secret = K.load_or_create()
    end

    L.load()
    Ch.discover(cfg)
    Ch.refresh()
    N.init(cfg, secret, SPEAKER.source, SPEAKER.build)
    P.init(cfg)
    Con.init(secret)

    local actions = {
        rescan = function(full) Ch.request({ kind = "scan", full = full }) end,
        installer = function() return Inst.make(SPEAKER.source, secret) end,
        gps_disk = function() return Inst.make_gps() end,
        upload = function() I.kick() end,
        set_key = function(text)
            if BAKED_SECRET:sub(1, 2) ~= "@@" then
                return nil, "This master has its key built in (build/jukebox.lua). Put the key in secret.txt, rebuild, and upload the new jukebox.lua instead."
            end
            local new = K.normalize(text or "")
            if new == secret then return nil, "That is already the key." end
            local ok, err = K.set(new)
            if not ok then return nil, err end
            U.log("Key changed; restarting in 3 seconds")
            reboot_timer = os.startTimer(3)
            return true
        end,
    }
    A.actions, Con.actions = actions, actions

    local mon, mon_name = find_monitor(cfg)
    local tasks = { P.task, N.task, Ch.task, I.task, I.filer_task, Del.task }
    if mon then
        A.init(cfg, mon, mon_name)
        Con.monitor_name = mon_name
        tasks[#tasks + 1] = Con.task
    else
        U.log("No advanced monitor found; showing the jukebox on this screen")
        A.init(cfg, term, "term")
    end
    tasks[#tasks + 1] = A.task
    tasks[#tasks + 1] = function()
        -- A new key takes effect on a restart (it sets the channel and the signatures).
        while true do
            local _, id = os.pullEvent("timer")
            if id == reboot_timer then os.reboot() end
        end
    end
    tasks[#tasks + 1] = function()
        while true do
            local ev = os.pullEvent()
            if ev == "peripheral" or ev == "peripheral_detach" then
                sleep(0.5)
                Ch.discover(cfg)
                Ch.refresh()
            end
        end
    end

    U.log("Jukebox master started: %d songs, %d drives, %d chests, channel %d",
        #L.songs, #Ch.drive_list, #Ch.invs, N.channel)
    if #Ch.drive_list == 0 then U.log("No disk drives found on the network!") end
    Ch.request({ kind = "scan", full = false })
    parallel.waitForAny(table.unpack(tasks))
end

local ok, err = pcall(run)
if not ok then
    if err == "Terminated" then
        term.setBackgroundColor(colors.black)
        term.clear()
        term.setCursorPos(1, 1)
        print("Jukebox stopped. Run 'startup' to start it again.")
        return
    end
    pcall(function() U.write_file(U.DIR .. "/crash.txt", tostring(err)) end)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.red)
    term.clear()
    term.setCursorPos(1, 1)
    print("Jukebox crashed:")
    print(tostring(err))
    print("Restarting in 10 seconds (hold Ctrl+T to stop)...")
    sleep(10)
    os.reboot()
end
