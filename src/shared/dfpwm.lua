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
