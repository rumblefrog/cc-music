-- Jukebox master controller. Install as /startup.lua on an advanced computer with:
--   * an ender modem (broadcasts to speakers)
--   * a wired modem network with disk drives + storage chests full of song floppies
--   * an advanced monitor (designed for 6x4; larger ones work too)
local U = require("master.util")
local C = require("master.config")
local K = require("master.keys")
local L = require("master.library")
local Ch = require("master.changer")
local N = require("master.net")
local P = require("master.player")
local I = require("master.ingest")
local Del = require("master.delete")
local A = require("master.ui.app")
local Con = require("master.console")
local Inst = require("master.installer")
local SPEAKER = require("speaker_source")

local BAKED_SECRET = "@@MASTER_SECRET@@" -- filled in by tools/build.lua (build/ output only)

local function find_monitor(cfg)
    if cfg.monitor then
        if peripheral.isPresent(cfg.monitor) then return peripheral.wrap(cfg.monitor), cfg.monitor end
        U.log("Configured monitor %s not found", cfg.monitor)
    end
    local best, best_name, best_area
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.hasType(name, "monitor") then
            local m = peripheral.wrap(name)
            if m.isColour() then
                m.setTextScale(cfg.text_scale or 1)
                local w, h = m.getSize()
                if not best or w * h > best_area then best, best_name, best_area = m, name, w * h end
            end
        end
    end
    return best, best_name
end

local reboot_timer

local function run()
    math.randomseed(os.epoch("utc") + os.getComputerID() * 7919)
    -- Song floppies live in drives on our network; never boot from them.
    if settings.get("shell.allow_disk_startup") then
        settings.set("shell.allow_disk_startup", false)
        settings.save()
    end
    if not fs.exists(U.DIR) then fs.makeDir(U.DIR) end

    local cfg = C.load()
    local secret
    if BAKED_SECRET:sub(1, 2) ~= "@@" then
        secret = K.normalize(BAKED_SECRET)
        if U.read_file(U.DIR .. "/secret") ~= secret then U.write_file(U.DIR .. "/secret", secret) end
    else
        secret = K.load_or_create()
    end

    L.load()
    Ch.discover(cfg)
    Ch.refresh()
    N.init(cfg, secret, SPEAKER.source, SPEAKER.build)
    P.init(cfg)
    Con.init(secret)

    local actions = {
        rescan = function(full) Ch.request({ kind = "scan", full = full }) end,
        installer = function() return Inst.make(SPEAKER.source, secret) end,
        gps_disk = function() return Inst.make_gps() end,
        upload = function() I.kick() end,
        set_key = function(text)
            if BAKED_SECRET:sub(1, 2) ~= "@@" then
                return nil, "This master has its key built in (build/jukebox.lua). Put the key in secret.txt, rebuild, and upload the new jukebox.lua instead."
            end
            local new = K.normalize(text or "")
            if new == secret then return nil, "That is already the key." end
            local ok, err = K.set(new)
            if not ok then return nil, err end
            U.log("Key changed; restarting in 3 seconds")
            reboot_timer = os.startTimer(3)
            return true
        end,
    }
    A.actions, Con.actions = actions, actions

    local mon, mon_name = find_monitor(cfg)
    local tasks = { P.task, N.task, Ch.task, I.task, I.filer_task, Del.task }
    if mon then
        A.init(cfg, mon, mon_name)
        Con.monitor_name = mon_name
        tasks[#tasks + 1] = Con.task
    else
        U.log("No advanced monitor found; showing the jukebox on this screen")
        A.init(cfg, term, "term")
    end
    tasks[#tasks + 1] = A.task
    tasks[#tasks + 1] = function()
        -- A new key takes effect on a restart (it sets the channel and the signatures).
        while true do
            local _, id = os.pullEvent("timer")
            if id == reboot_timer then os.reboot() end
        end
    end
    tasks[#tasks + 1] = function()
        while true do
            local ev = os.pullEvent()
            if ev == "peripheral" or ev == "peripheral_detach" then
                sleep(0.5)
                Ch.discover(cfg)
                Ch.refresh()
            end
        end
    end

    U.log("Jukebox master started: %d songs, %d drives, %d chests, channel %d",
        #L.songs, #Ch.drive_list, #Ch.invs, N.channel)
    if #Ch.drive_list == 0 then U.log("No disk drives found on the network!") end
    Ch.request({ kind = "scan", full = false })
    parallel.waitForAny(table.unpack(tasks))
end

local ok, err = pcall(run)
if not ok then
    if err == "Terminated" then
        term.setBackgroundColor(colors.black)
        term.clear()
        term.setCursorPos(1, 1)
        print("Jukebox stopped. Run 'startup' to start it again.")
        return
    end
    pcall(function() U.write_file(U.DIR .. "/crash.txt", tostring(err)) end)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.red)
    term.clear()
    term.setCursorPos(1, 1)
    print("Jukebox crashed:")
    print(tostring(err))
    print("Restarting in 10 seconds (hold Ctrl+T to stop)...")
    sleep(10)
    os.reboot()
end
