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
