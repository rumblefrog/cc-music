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
