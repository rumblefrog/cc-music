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
