-- Ported from Marc Robledo's Super Smash Bros. Ultimate save editor (MIT):
-- https://github.com/marcrobledo/savegame-editors
local SAVE_SIZE = 5982968

local items = {
    { "Shuffle all", 0x4831c0 }, { "All primaries", 0x4831c1 }, { "All supports", 0x4831c2 },
    { "Filler", 0x4831c3 }, { "Rematch", 0x4831c4 }, { "50% damage", 0x4831c6 },
    { "Slow FS charging", 0x4831c7 }, { "Weaken minions", 0x4831c8 }, { "Health drain", 0x4831c9 },
    { "Disable items", 0x4831ca }, { "Shield spacer", 0x4831cb }, { "Sluggish shield", 0x4831cc },
}

-- The console save keeps it in save_data/; copies made elsewhere may have it at the top.
local function saveFile(save)
    for _, name in ipairs(save:files()) do
        if (name == "system_data.bin" or name:match("/system_data%.bin$")) and save:file(name):size() == SAVE_SIZE then
            return save:file(name)
        end
    end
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
    return saveFile(save) ~= nil, "Expected system_data.bin of " .. SAVE_SIZE .. " bytes."
end

local function maxAction(file, offset, kind, value)
    return { { label = "Max", run = function() file:set(offset, kind, value) end } }
end

function build(ui, save)
    local file = saveFile(save)
    if not file then return unsupported(ui, save, "system_data.bin, " .. SAVE_SIZE .. " bytes") end

    ui:page("Currency", function(page)
        page:int{ label = "Gold", bind = file:field(0x5506dc, "u32"), max = 999999, step = 1000,
            actions = maxAction(file, 0x5506dc, "u32", 999999) }
        page:int{ label = "Spirit Points", bind = file:field(0x4831e4, "u32"), max = 999999, step = 1000,
            actions = maxAction(file, 0x4831e4, "u32", 999999) }
        page:int{ label = "Tickets", bind = file:field(0x5506cc, "u8"), max = 99 }
        page:int{ label = "Hammers", bind = file:field(0x555e5c, "u8"), max = 9 }
    end)

    ui:page("Snacks", function(page)
        for _, snack in ipairs({ { "Snacks (S)", 0x4831ce }, { "Snacks (M)", 0x4831d0 }, { "Snacks (L)", 0x4831d2 } }) do
            page:int{ label = snack[1], bind = file:field(snack[2], "u16"), max = 999, step = 10,
                actions = maxAction(file, snack[2], "u16", 999) }
        end
    end)

    ui:page("Spirit Board items", function(page)
        page:button{ label = "Set all to 99", run = function()
            for _, item in ipairs(items) do file:set(item[2], "u8", 99) end
        end }
        for _, item in ipairs(items) do
            page:int{ label = item[1], bind = file:field(item[2], "u8"), max = 99 }
        end
    end)
end
