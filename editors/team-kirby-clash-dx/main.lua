-- Ported from Marc Robledo's Team Kirby Clash Deluxe save editor (MIT):
-- https://github.com/marcrobledo/savegame-editors
local SAVE_SIZE = 8464

local function saveFile(save)
    if save:has("savedata.dat") and save:file("savedata.dat"):size() == SAVE_SIZE then return save:file("savedata.dat") end
end

-- The app runs build even when detect fails, after showing its warning; show what was found instead of fields.
local function unsupported(ui, save, expected)
    ui:page("Save", function(page)
        page:warning("This save is not in the format this editor knows (" .. expected .. ").")
        for _, name in ipairs(save:files()) do
            page:label{ label = name, value = save:file(name):size() .. " bytes" }
        end
    end)
end

function detect(save)
    return saveFile(save) ~= nil, "Expected savedata.dat of " .. SAVE_SIZE .. " bytes."
end

function build(ui, save)
    local file = saveFile(save)
    if not file then return unsupported(ui, save, "savedata.dat, " .. SAVE_SIZE .. " bytes") end

    ui:page("Gem apples", function(page)
        page:int{ label = "Gem apples", bind = file:field(0x199c, "u16"), step = 100,
            actions = { { label = "Max", run = function() file:set(0x199c, "u16", 65535) end } } }
        page:int{ label = "Bought gem apples", bind = file:field(0x19b8, "u16"), max = 3000, step = 100 }
    end)

    ui:page("Crystal shards", function(page)
        for _, shard in ipairs({ { "Fire", 0x19bc }, { "Water", 0x19c0 }, { "Light", 0x19c4 }, { "Rare", 0x19c8 } }) do
            page:int{ label = shard[1] .. " shards", bind = file:field(shard[2], "u16"), max = 999, step = 10,
                actions = { { label = "Max", run = function() file:set(shard[2], "u16", 999) end } } }
        end
    end)

    ui:page("Profile", function(page)
        page:text{ label = "Message", bind = file:text(0x1bb4, 16, "utf16le") }
        page:int{ label = "Played time", bind = file:field(0x1b74, "u32") }
        page:int{ label = "Completed missions", bind = file:field(0x1b90, "u32") }
        page:int{ label = "Encounters", bind = file:field(0x1b64, "u32") }
        page:int{ label = "Multiplayer battles", bind = file:field(0x1b94, "u32") }
    end)
end
