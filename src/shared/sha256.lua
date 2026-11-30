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
