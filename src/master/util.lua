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
