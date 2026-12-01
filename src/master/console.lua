-- The master computer's own screen: status, log, a command line, and the drop target for new songs.
-- Typing never blocks anything: the line editor runs inside this task's event loop, so the status and
-- log keep updating while you type. Commands live in master/commands.lua.
local U = require("master.util")
local L = require("master.library")
local P = require("master.player")
local N = require("master.net")
local Ch = require("master.changer")
local I = require("master.ingest")
local K = require("master.keys")
local Cmd = require("master.commands")

local Con = {}
Con.actions = {}
local show_key_until = 0
local secret

local LOG_TOP = 7
local input, cursor = "", 0        -- the line being typed; cursor = characters before the caret
local history, hist_i = {}, nil
local scroll = 0                   -- log lines scrolled back from the bottom

function Con.init(s) secret = s end

local function line(y, text, fg, bg)
    local w = term.getSize()
    term.setCursorPos(1, y)
    term.setBackgroundColor(bg or colors.black)
    term.setTextColor(fg or colors.white)
    term.write(U.fit(text, w))
end

-- Command output, wrapped to the screen width.
local function out(text, colour)
    local w = term.getSize()
    w = math.max(10, w - 1)
    text = tostring(text)
    local indent = text:match("^%s*")
    repeat
        local piece = text
        if #text > w then
            local cut = text:sub(1, w):match("^.*()%s") or w + 1
            if cut <= #indent + 1 then cut = w + 1 end
            piece, text = text:sub(1, cut - 1), indent .. "  " .. text:sub(cut):gsub("^%s+", "")
        else
            text = ""
        end
        U.out(piece, colour)
    until text == ""
end

local function log_lines()
    local _, h = term.getSize()
    local n = h - LOG_TOP          -- the last row is the command line
    if I.busy then n = n - 1 end
    return n
end

function Con.draw()
    local w, h = term.getSize()
    line(1, " Jukebox master  #" .. os.getComputerID() .. "   build " .. tostring(N.speaker_build), colors.black, colors.cyan)
    local keytext = U.epoch() < show_key_until and K.pretty(secret) or "(type key to show)"
    line(2, " Key: " .. keytext, colors.yellow)
    line(3, (" Channel %d   modem %s   monitor %s"):format(N.channel or 0, N.modem_name or "NONE",
        Con.monitor_name or "none"), colors.lightGray)
    local nd = 0
    for _ in pairs(L.disks) do nd = nd + 1 end
    line(4, (" %d songs / %d floppies   drives %d   chests %d   changer: %s"):format(#L.songs, nd,
        #Ch.drive_list, #Ch.invs, Ch.status), colors.lightGray)
    line(5, (" Speakers online: %d   Now: %s [%s]"):format(N.online_count(),
        P.current and P.current.title or "-", P.state), colors.lightGray)
    if I.pending > 0 and not I.busy then
        line(6, (" %d song%s waiting in /upload: %s"):format(I.pending, I.pending == 1 and "" or "s",
            I.problem or "filing soon"), colors.black, colors.orange)
    else
        line(6, " Type help for commands. Drop .dfpwm song files here to add them.", colors.white, colors.gray)
    end

    local n = log_lines()
    scroll = U.clamp(scroll, 0, math.max(0, #U.logs - n))
    local start = math.max(1, #U.logs - n + 1 - scroll)
    for i = 0, n - 1 do
        local l = U.logs[start + i]
        if type(l) == "table" then line(LOG_TOP + i, " " .. l.text, l.colour or colors.white)
        else line(LOG_TOP + i, l and (" " .. l) or "", colors.lightGray) end
    end
    if I.busy then line(h - 1, " " .. (I.last or "Importing..."), colors.black, colors.yellow) end

    -- Command line, scrolled sideways if it's longer than the screen.
    local room = w - 3
    local first = math.max(0, cursor - room)
    line(h, (scroll > 0 and "^ " or "> ") .. input:sub(first + 1, first + room),
        colors.white, colors.black)
    term.setCursorPos(3 + cursor - first, h)
    term.setTextColor(colors.white)
    term.setCursorBlink(true)
end

local function submit()
    local text = input
    input, cursor, hist_i, scroll = "", 0, nil, 0
    if text:match("^%s*$") then return end
    if history[#history] ~= text then history[#history + 1] = text end
    if #history > 50 then table.remove(history, 1) end
    U.out("> " .. text, colors.cyan)
    Cmd.run(text)
end

local function insert(s)
    s = s:gsub("[%c]", "")
    input = input:sub(1, cursor) .. s .. input:sub(cursor + 1)
    cursor = cursor + #s
end

local function on_key(k)
    if k == keys.enter or k == keys.numPadEnter then submit()
    elseif k == keys.backspace then
        if cursor > 0 then input = input:sub(1, cursor - 1) .. input:sub(cursor + 1); cursor = cursor - 1 end
    elseif k == keys.delete then input = input:sub(1, cursor) .. input:sub(cursor + 2)
    elseif k == keys.left then cursor = math.max(0, cursor - 1)
    elseif k == keys.right then cursor = math.min(#input, cursor + 1)
    elseif k == keys.home then cursor = 0
    elseif k == keys["end"] then cursor = #input
    elseif k == keys.up then
        if #history > 0 then
            hist_i = math.max(1, (hist_i or #history + 1) - 1)
            input = history[hist_i]; cursor = #input
        end
    elseif k == keys.down then
        if hist_i then
            hist_i = hist_i + 1
            if hist_i > #history then hist_i, input = nil, "" else input = history[hist_i] end
            cursor = #input
        end
    elseif k == keys.tab then
        local done, options = Cmd.complete(input:sub(1, cursor))
        if done then input, cursor = done .. input:sub(cursor + 1), #done
        elseif options and #options > 1 then out(table.concat(options, "  "), colors.lightGray) end
    elseif k == keys.pageUp then scroll = scroll + math.max(1, log_lines() - 1)
    elseif k == keys.pageDown then scroll = math.max(0, scroll - math.max(1, log_lines() - 1))
    else return false end
    return true
end

function Con.task()
    Cmd.out = out
    Cmd.actions = setmetatable({ show_key = function() show_key_until = U.epoch() + 20000 end },
        { __index = Con.actions })
    Con.draw()
    local tick = os.startTimer(1)
    while true do
        local ev, a, b = os.pullEvent()
        if ev == "char" then
            insert(a); hist_i = nil
            Con.draw()
        elseif ev == "paste" then
            insert(a)
            Con.draw()
        elseif ev == "key" then
            if on_key(a) then Con.draw() end
        elseif ev == "mouse_scroll" then
            scroll = math.max(0, scroll - a * 3)
            Con.draw()
        elseif ev == "jb_log" or ev == "jb_changed" then
            Con.draw()
        elseif ev == "timer" and a == tick then
            Con.draw()
            tick = os.startTimer(1)
        elseif ev == "term_resize" then
            Con.draw()
        end
    end
end

return Con
