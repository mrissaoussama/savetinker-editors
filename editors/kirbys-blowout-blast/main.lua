-- Ported from Marc Robledo's Kirby's Blowout Blast save editor (MIT):
-- https://github.com/marcrobledo/savegame-editors
local SAVE_SIZE = 1736
local STATUES = 0x07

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
    ui:page("Statues", function(page)
        local count = 0
        for i = 0, 4 do if file:u8(STATUES + i * 2) ~= 0 then count = count + 1 end end
        page:label{ label = "Unlocked statues", value = count .. " / 5" }
        page:button{ label = "Unlock all amiibo statues", run = function()
            for i = 0, 4 do file:set(STATUES + i * 2, "u8", 1) end
            file:set(STATUES + 1, "u8", 1)
        end }
    end)
end
