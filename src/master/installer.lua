-- Speaker installer floppy. Put the floppy in a disk drive next to a new speaker computer and turn it
-- on: the computer installs the speaker program (with the key baked in) and starts playing.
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
if not os.getComputerLabel() then os.setComputerLabel("speaker-" .. os.getComputerID()) end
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
