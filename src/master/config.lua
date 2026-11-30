-- Master configuration. Defaults work with auto-detection; override in /jukebox/config.lua,
-- a Lua table such as:  { monitor = "monitor_3", text_scale = 0.5, inventories = { "minecraft:chest_0" } }
local U = require("master.util")

local C = {}

C.defaults = {
    title = "Jukebox",
    monitor = nil,          -- peripheral name; default = largest attached advanced monitor
    text_scale = 1,         -- monitor text scale (0.5 .. 5)
    modem = nil,            -- wireless/ender modem name; default = first wireless modem found
    inventories = nil,      -- list of chest names that hold song floppies; default = every inventory on the network
    drives = nil,           -- list of disk drive names to use; default = every drive found
    start_delay_ms = 700,   -- head start given to speakers before a new stream begins
    lead_ms = 2500,         -- how far ahead of real time audio is sent
    autoplay = true,        -- when the queue runs out, keep playing random songs
    auto_update_speakers = true,
    volume = 3.0,           -- initial volume (0 .. 3); 3 is the speaker maximum
}

function C.load()
    local cfg = {}
    for k, v in pairs(C.defaults) do cfg[k] = v end
    local path = U.DIR .. "/config.lua"
    local user = U.load_table(path)
    if user then
        for k, v in pairs(user) do cfg[k] = v end
    elseif not fs.exists(path) then
        U.write_file(path, "-- Jukebox master settings. Uncomment and edit, then reboot.\n{\n" ..
            "  -- monitor = \"monitor_0\",\n" ..
            "  -- text_scale = 1,\n" ..
            "  -- inventories = { \"minecraft:chest_0\" },\n" ..
            "  -- drives = { \"drive_0\", \"drive_1\" },\n" ..
            "  -- autoplay = true,\n" ..
            "  -- title = \"Jukebox\",\n" ..
            "}\n")
    end
    return cfg
end

return C
