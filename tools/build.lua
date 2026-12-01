-- Bundles the jukebox into single files you can drag onto a CC:Tweaked computer.
--
-- Usage (from the repository root, any Lua 5.1-5.4 or LuaJIT):
--   lua tools/build.lua
--
-- Outputs:
--   dist/jukebox.lua, dist/speaker.lua   generic builds without a key (committed to git)
--   build/jukebox.lua, build/speaker.lua your builds with the key from secret.txt baked in
--                                        (secret.txt is created on first run; both are git-ignored)
--
-- The master (jukebox.lua) embeds the speaker program, so it can write installer floppies and push
-- speaker updates over the air.

-- bit32 polyfill for Lua 5.3+/5.4 (the sha256 module needs it).
if not bit32 then
    bit32 = assert(load([[
        local M = 0xFFFFFFFF
        local function norm(x) return math.tointeger(x) or math.floor(x) end
        return {
            band = function(a, b, c) local r = norm(a) & norm(b); if c then r = r & norm(c) end; return r & M end,
            bor = function(a, b, c) local r = norm(a) | norm(b); if c then r = r | norm(c) end; return r & M end,
            bxor = function(a, b, c) local r = norm(a) ~ norm(b); if c then r = r ~ norm(c) end; return r & M end,
            bnot = function(a) return (~norm(a)) & M end,
            rshift = function(a, n) return (norm(a) & M) >> n end,
            lshift = function(a, n) return (norm(a) << n) & M end,
            arshift = function(a, n) a = norm(a) & M; if a >= 0x80000000 then a = a - 0x100000000 end; return (a >> n | (a < 0 and ~(M >> n) or 0)) & M end,
            rrotate = function(a, n) a = norm(a) & M; n = n % 32; return ((a >> n) | (a << (32 - n))) & M end,
        }
    ]]))()
end

local function read(path)
    local f = assert(io.open(path, "rb"), "cannot read " .. path)
    local s = f:read("*a")
    f:close()
    return s
end

local function write(path, data)
    local f = assert(io.open(path, "wb"), "cannot write " .. path .. " (does the folder exist?)")
    f:write(data)
    f:close()
end

local function mkdir(path)
    local sep = package.config:sub(1, 1)
    if sep == "\\" then os.execute('mkdir "' .. path .. '" 2>nul') else os.execute('mkdir -p "' .. path .. '"') end
end

package.path = "src/?.lua;" .. package.path
local sha = dofile("src/shared/sha256.lua")

local function long_string(s)
    local n = 0
    while s:find("]" .. ("="):rep(n) .. "]", 1, true) do n = n + 1 end
    local eq = ("="):rep(n)
    return "[" .. eq .. "[\n" .. s .. "]" .. eq .. "]"
end

local function replace_once(s, token, value)
    local at = s:find(token, 1, true)
    assert(at, "token " .. token .. " not found")
    return s:sub(1, at - 1) .. value .. s:sub(at + #token)
end

-- modules: list of { name, source }
local function bundle(title, modules, entry)
    local out = {
        "-- " .. title .. "\n",
        "-- Built from https://github.com/rumblefrog/cc-music by tools/build.lua. Do not edit; edit src/ instead.\n",
        "local __base_require = require\n",
        "local __modules, __loaded = {}, {}\n",
        "local function require(name)\n",
        "    local v = __loaded[name]\n",
        "    if v ~= nil then return v end\n",
        "    local f = __modules[name]\n",
        "    if not f then return __base_require(name) end\n",
        "    v = f(name)\n",
        "    if v == nil then v = true end\n",
        "    __loaded[name] = v\n",
        "    return v\n",
        "end\n",
    }
    for _, m in ipairs(modules) do
        out[#out + 1] = ("__modules[%q] = function(...)\n"):format(m[1])
        out[#out + 1] = m[2]
        out[#out + 1] = "\nend\n"
    end
    out[#out + 1] = "-- entry point\n"
    out[#out + 1] = entry
    return table.concat(out)
end

local function mod(name)
    return { name, read("src/" .. name:gsub("%.", "/") .. ".lua") }
end

local shared = { mod("shared.sha256"), mod("shared.proto"), mod("shared.dfpwm") }

-- Speaker -------------------------------------------------------------------
-- The speaker also drives now-playing displays (speaker.display), which use the big font.
local speaker_modules = {}
for _, m in ipairs(shared) do speaker_modules[#speaker_modules + 1] = m end
speaker_modules[#speaker_modules + 1] = mod("shared.bigfont")
speaker_modules[#speaker_modules + 1] = mod("speaker.display")
local speaker = bundle("Jukebox speaker", speaker_modules, read("src/speaker/main.lua"))
local build_id = sha.hex(sha.sha256(speaker)):sub(1, 8)
speaker = replace_once(speaker, "@@SPEAKER_BUILD@@", build_id)

-- Master --------------------------------------------------------------------
local master_modules = {}
for _, m in ipairs(shared) do master_modules[#master_modules + 1] = m end
for _, name in ipairs({
    "master.util", "master.config", "master.keys", "master.library", "master.changer", "master.net",
    "master.shuffle", "master.player", "master.ingest", "master.delete", "master.installer", "master.commands", "master.console",
    "master.ui.canvas", "shared.bigfont", "master.ui.app",
}) do master_modules[#master_modules + 1] = mod(name) end
master_modules[#master_modules + 1] = { "speaker_source",
    "return { build = " .. ("%q"):format(build_id) .. ", source = " .. long_string(speaker) .. " }" }
local master = bundle("Jukebox master", master_modules, read("src/master/main.lua"))

-- Sanity check: both bundles must compile.
local loader = loadstring or load
assert(loader(speaker, "=speaker"))
assert(loader(master, "=jukebox"))

mkdir("dist")
write("dist/speaker.lua", speaker)
write("dist/jukebox.lua", master)
print(("dist/speaker.lua  %6d bytes  (build %s)"):format(#speaker, build_id))
print(("dist/jukebox.lua  %6d bytes"):format(#master))

-- Baked builds ----------------------------------------------------------------
if arg and arg[1] == "--no-secret" then return end
local ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
local secret
local f = io.open("secret.txt", "rb")
if f then
    secret = f:read("*a"):gsub("[^%w]", ""):upper()
    f:close()
end
if not secret or #secret < 8 then
    local rnd = io.open("/dev/urandom", "rb")
    local bytes = rnd and rnd:read(20)
    if rnd then rnd:close() end
    if not bytes or #bytes < 20 then
        math.randomseed(os.time() + math.floor(os.clock() * 1e6))
        local t = {}
        for i = 1, 20 do t[i] = string.char(math.random(0, 255)) end
        bytes = table.concat(t)
        print("warning: /dev/urandom not available; key generated with math.random")
    end
    local t = {}
    for i = 1, 20 do
        local v = bytes:byte(i) % 32 + 1
        t[i] = ALPHABET:sub(v, v)
    end
    secret = table.concat(t)
    write("secret.txt", secret .. "\n")
    print("Generated a new key in secret.txt (keep it private; it is git-ignored)")
end
mkdir("build")
write("build/speaker.lua", replace_once(speaker, '"@@SECRET@@"', '"' .. secret .. '"'))
write("build/jukebox.lua", replace_once(master, '"@@MASTER_SECRET@@"', '"' .. secret .. '"'))
print("build/speaker.lua and build/jukebox.lua have your key baked in. Upload these.")
