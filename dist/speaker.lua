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
