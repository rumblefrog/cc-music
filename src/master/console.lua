-- The master computer's own screen: status, log, admin keys, and the drop target for new songs.
local U = require("master.util")
local L = require("master.library")
local P = require("master.player")
local N = require("master.net")
local Ch = require("master.changer")
local I = require("master.ingest")
local K = require("master.keys")

local Con = {}
Con.actions = {}
local show_key_until = 0
local secret

function Con.init(s) secret = s end

local function line(y, text, fg, bg)
    local w = term.getSize()
    term.setCursorPos(1, y)
    term.setBackgroundColor(bg or colors.black)
    term.setTextColor(fg or colors.white)
    term.write(U.fit(text, w))
end

function Con.draw()
    local w, h = term.getSize()
    line(1, " Jukebox master  #" .. os.getComputerID() .. "   build " .. tostring(N.speaker_build), colors.black, colors.cyan)
    local keytext = U.epoch() < show_key_until and K.pretty(secret) or "(press K to show)"
    line(2, " Key: " .. keytext, colors.yellow)
    line(3, (" Channel %d   modem %s   monitor %s"):format(N.channel or 0, N.modem_name or "NONE",
        Con.monitor_name or "none"), colors.lightGray)
    local nd = 0
    for _ in pairs(L.disks) do nd = nd + 1 end
    line(4, (" %d songs / %d floppies   drives %d   chests %d   changer: %s"):format(#L.songs, nd,
        #Ch.drive_list, #Ch.invs, Ch.status), colors.lightGray)
    line(5, (" Speakers online: %d   Now: %s [%s]"):format(N.online_count(),
        P.current and P.current.title or "-", P.state), colors.lightGray)
    line(6, " Drop .dfpwm + manifest .json files here to add songs.", colors.lime)
    line(7, " [S]can new  [F]ull scan  [I]nstaller disk  [U]pdate speakers  [K]ey", colors.white, colors.gray)
    local log_top = 8
    local n = h - log_top + 1
    local start = math.max(1, #U.logs - n + 1)
    for i = 0, n - 1 do
        local l = U.logs[start + i]
        line(log_top + i, l and (" " .. l) or "", colors.white)
    end
    if I.busy then line(h, " " .. (I.last or "Importing..."), colors.black, colors.yellow) end
end

function Con.task()
    Con.draw()
    local tick = os.startTimer(1)
    while true do
        local ev, a = os.pullEvent()
        if ev == "char" then
            local c = a:lower()
            if c == "k" then show_key_until = U.epoch() + 20000
            elseif c == "s" then Con.actions.rescan(false)
            elseif c == "f" then Con.actions.rescan(true)
            elseif c == "i" then local _, msg = Con.actions.installer(); U.log(msg)
            elseif c == "u" then N.update("*")
            end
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
