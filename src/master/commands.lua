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
