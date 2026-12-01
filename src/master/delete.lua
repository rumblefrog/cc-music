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
