-- Speaker installer floppy. Put the floppy in a disk drive next to a new speaker computer and turn it
-- on: the computer installs the speaker program (with the key baked in) and starts playing. The same
-- floppy sets up now-playing displays (a computer with a monitor and no speaker).
local U = require("master.util")
local L = require("master.library")
local Ch = require("master.changer")

local Inst = {}

local LOADER = [=[
-- Jukebox speaker installer (runs from the floppy at boot).
local dir = fs.getDir(shell.getRunningProgram())
if fs.exists("/jukebox/secret") then
    -- This is the master (its disk drives are on the network): never install a speaker here.
    if fs.exists("/startup.lua") then shell.run("/startup.lua") end
    return
end
local h = fs.open(fs.combine(dir, "jukebox-speaker.lua"), "rb")
local code = h.readAll()
h.close()
local cur
if fs.exists("/startup.lua") then
    local c = fs.open("/startup.lua", "rb"); cur = c.readAll(); c.close()
end
if cur ~= code then
    local o = fs.open("/startup.lua", "wb"); o.write(code); o.close()
    print("Jukebox speaker installed.")
end
if not os.getComputerLabel() then
    -- A monitor and no speaker: this computer is a now-playing display.
    local display = peripheral.find("monitor") and not peripheral.find("speaker")
    os.setComputerLabel((display and "display-" or "speaker-") .. os.getComputerID())
end
print("You can take the floppy out now.")
sleep(1)
shell.run("/startup.lua")
]=]

function Inst.speaker_with_secret(template, secret)
    local token = '"@' .. '@SECRET@' .. '@"'
    local at = template:find(token, 1, true)
    if not at then return template end
    return template:sub(1, at - 1) .. '"' .. secret .. '"' .. template:sub(at + #token)
end

-- GPS host setup floppy. CC computers can't read their own position, so speakers find theirs with GPS:
-- four or more computers with ender modems at known spots answer "where am I?" pings. This floppy turns
-- the computer it boots in into one of those hosts after asking once for its coordinates.
local GPS_LOADER = [=[
-- Jukebox GPS host setup (runs from the floppy at boot).
if fs.exists("/jukebox/secret") or fs.exists("/.jukebox/key") then
    -- A jukebox master or speaker: leave it alone.
    if fs.exists("/startup.lua") then shell.run("/startup.lua") end
    return
end
local modem
for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "modem") and peripheral.call(n, "isWireless") then modem = n end
end
term.clear(); term.setCursorPos(1, 1)
print("Jukebox GPS host setup")
print("")
if not modem then
    printError("Attach an ender modem to this computer first, then reboot it.")
    return
end
print("Press F3 and look at this computer to read")
print("its block position (Targeted Block).")
print("")
local x, y, z
while not x do
    write("x y z: ")
    x, y, z = read():match("^%s*(%-?%d+)[%s,]+(%-?%d+)[%s,]+(%-?%d+)%s*$")
    if not x then print("Type three whole numbers, like: 120 64 -340") end
end
local h = fs.open("/startup.lua", "w")
h.write(("-- Jukebox GPS host\nshell.run(\"gps\", \"host\", %s, %s, %s)\n"):format(x, y, z))
h.close()
if not os.getComputerLabel() then os.setComputerLabel("gps-host-" .. os.getComputerID()) end
print("")
print("Done. This computer is a GPS host at " .. x .. " " .. y .. " " .. z .. ".")
print("Take the floppy out; it starts by itself from now on.")
sleep(2)
shell.run("/startup.lua")
]=]

local function write_floppy(label, files)
    local target
    for _, d in ipairs(Ch.drive_list) do
        if d.mount and d.locks == 0 and not L.disk_number(d.label) then target = d; break end
    end
    local locked = false
    if not target then
        local d, err = Ch.new_disk(label)
        if not d then return false, "Put an empty floppy in a disk drive or chest first (" .. tostring(err) .. ")" end
        target, locked = d, true
    end
    local ok, err = pcall(function()
        for name, data in pairs(files) do U.write_file(fs.combine(target.mount, name), data) end
        peripheral.call(target.name, "setDiskLabel", label)
        target.label = label
    end)
    if locked then Ch.unlock(target) end
    if not ok then return false, "Writing the floppy failed: " .. tostring(err) end
    U.log("%s floppy written in %s", label, target.name)
    return true, target.name
end

--- Write a GPS host setup floppy. Returns ok, message.
function Inst.make_gps()
    local ok, where = write_floppy("jukebox-gps", { ["startup.lua"] = GPS_LOADER })
    if not ok then return false, where end
    return true, "GPS floppy ready in " .. where .. ". Boot 4+ computers with ender modems from it."
end

--- Write an installer to a floppy. Uses a non-song floppy already in a drive, or a blank one from
-- the storage chests. Returns ok, message.
function Inst.make(template, secret)
    local target
    for _, d in ipairs(Ch.drive_list) do
        if d.mount and d.locks == 0 and not L.disk_number(d.label) then target = d; break end
    end
    local locked = false
    if not target then
        local d, err = Ch.new_disk("jukebox-installer")
        if not d then return false, "Put an empty floppy in a disk drive or chest first (" .. tostring(err) .. ")" end
        target, locked = d, true
    end
    local ok, err = pcall(function()
        U.write_file(fs.combine(target.mount, "jukebox-speaker.lua"), Inst.speaker_with_secret(template, secret))
        U.write_file(fs.combine(target.mount, "startup.lua"), LOADER)
        peripheral.call(target.name, "setDiskLabel", "jukebox-installer")
        target.label = "jukebox-installer"
    end)
    if locked then Ch.unlock(target) end
    if not ok then return false, "Installer failed: " .. tostring(err) end
    U.log("Installer floppy written in %s", target.name)
    return true, "Installer floppy ready in " .. target.name .. ". KEEP IT PRIVATE: it contains the key."
end

return Inst
