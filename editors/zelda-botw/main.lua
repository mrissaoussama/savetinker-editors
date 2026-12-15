-- Ported from Marc Robledo's Breath of the Wild save editor (MIT): https://github.com/marcrobledo/savegame-editors
-- Item names datamined by MrCheeze: https://github.com/MrCheeze/botw-tools
--
-- game_data.sav is a list of 8-byte records: a u32 hash, then a u32 value. Arrays repeat the hash; strings keep
-- 4 bytes of text in each record.
local MAX_ITEMS = 420
local VERSIONS = {
    { 0x24e2, "1.0" }, { 0x24ee, "1.1" }, { 0x2588, "1.2" }, { 0x29c0, "1.3" }, { 0x2a46, "1.3.1" },
    { 0x2f8e, "Kiosk" }, { 0x3ef8, "1.3.3" }, { 0x3ef9, "1.3.4" }, { 0x471a, "1.4" }, { 0x471b, "1.5" },
    { 0x471e, "1.6" }, { 0x0f423d, "1.6" }, { 0x0f423e, "1.6" }, { 0x0f423f, "1.6" }, { 0x4730, "1.8/1.9" },
}
local HASHES = {
    RUPEES = 0x23149bf8, MONS = 0xce7afed3, MAX_HEARTS = 0x2906f327, MAX_STAMINA = 0x3adff047,
    PLAYTIME = 0x73c29681, KOROKS = 0x8a94e07a, RELIC_GERUDO = 0x97f925c3, RELIC_GORON = 0xf1cf4807,
    RELIC_RITO = 0xfda0cde4, HINOX = 0x54679940, TALUS = 0x698266be, MOLDUGA = 0x441b7231,
    MOTORCYCLE = 0xc9328299, ITEMS = 0x5f283289, ITEMS_QUANTITY = 0x6a09fc59,
}
local CATEGORIES = {
    { "weapons", "Weapons" }, { "bows", "Bows and arrows" }, { "shields", "Shields" }, { "clothes", "Armor" },
    { "materials", "Materials" }, { "food", "Food" }, { "other", "Key items" },
}
local DYES = { "Default", "Blue", "Red", "Yellow", "White", "Black", "Purple", "Green", "Light blue", "Navy",
    "Orange", "Peach", "Crimson", "Light yellow", "Brown", "Gray" }

local names = st.json.decode(st.data("data/items.json"))
local categoryOf = {}
for id, items in pairs(names) do for item in pairs(items) do categoryOf[item] = id end end

local function slots(save)
    local list = {}
    for _, name in ipairs(save:files()) do
        if name:match("game_data%.sav$") then
            local file = save:file(name)
            local size = file:size()
            if size >= 896976 and size <= 1500000 and file:u32(4) == 0xffffffff then list[#list + 1] = name end
        end
    end
    table.sort(list)
    return list
end

-- Switch saves are little endian, Wii U saves big endian.
local function version(file)
    for _, endian in ipairs({ "little", "big" }) do
        local header = file:u32(0, endian)
        for _, v in ipairs(VERSIONS) do
            if v[1] == header then return v[2] .. (endian == "big" and " (Wii U)" or ""), endian end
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
    for _, name in ipairs(slots(save)) do
        if version(save:file(name)) then return true end
    end
    return false, "Expected a Switch game_data.sav."
end

function save_version(save)
    local list = slots(save)
    return list[1] and version(save:file(list[1])) or nil
end

-- Offset of the value of the first record with each wanted hash, per file name.
local offsetCache = {}
local function offsets(name, file)
    local cached = offsetCache[name]
    if cached and cached.size == file:size() then return cached.map end
    local wanted = {}
    for key, hash in pairs(HASHES) do wanted[hash] = key end
    local map, left = {}, 0
    for _ in pairs(HASHES) do left = left + 1 end
    local _, endian = version(file)
    local format = endian == "big" and ">I4" or "<I4"
    local data = file:content()
    for at = 0x0c, #data - 8, 8 do
        local hash = string.unpack(format, data, at + 1)
        local key = wanted[hash]
        if key then
            map[key] = at + 4
            wanted[hash] = nil
            left = left - 1
            if left == 0 then break end
        end
    end
    offsetCache[name] = { size = file:size(), map = map }
    return map
end

local function readString64(file, at)
    local parts = {}
    for i = 0, 15 do parts[#parts + 1] = file:bytes(at + i * 8, 4) end
    local text = table.concat(parts)
    local stop = text:find("\0", 1, true)
    return stop and text:sub(1, stop - 1) or text
end

local function maxQuantity(item, category)
    if item:match("Arrow$") or item:match("Arrow_A$") or category == "materials" or category == "food" then return 999 end
    if item == "Obj_DungeonClearSeal" then return 120 end
    if item == "Obj_KorokNuts" then return 900 end
    return 6553500
end

-- caption.sav sits next to game_data.sav and uses the same records; the load screen reads it.
local CAPTION = { TIME_LOW = 0x0ba7cf40, TIME_HIGH = 0x6b626bff, AUTO = 0x4acb5004, MASTER = 0x63ac9976,
    PLACE = 0xf26f1a02 }

local function folder(name) return name:match("^(.*/)") or "" end

local function dateText(seconds)
    -- Days to a calendar date (Howard Hinnant's civil_from_days); there is no os library.
    local days, rest = seconds // 86400, seconds % 86400
    local z = days + 719468
    local era = z // 146097
    local doe = z - era * 146097
    local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    local mp = (5 * doy + 2) // 153
    local day = doy - (153 * mp + 2) // 5 + 1
    local month = mp < 10 and mp + 3 or mp - 9
    local year = yoe + era * 400 + (month <= 2 and 1 or 0)
    return string.format("%04d-%02d-%02d %02d:%02d", year, month, day, rest // 3600, rest // 60 % 60)
end

local captionCache = {}
local function caption(save, name)
    local path = folder(name) .. "caption.sav"
    if captionCache[path] ~= nil then return captionCache[path] or nil end
    captionCache[path] = false
    if not save:has(path) then return nil end
    local file = save:file(path)
    local data = file:content()
    if #data < 0x14 or data:sub(5, 8) ~= "\xff\xff\xff\xff" then return nil end
    local format = data:sub(9, 12) == "\0\0\0\1" and ">I4I4" or "<I4I4"
    local values, place = {}, nil
    for at = 0x0c, #data - 8, 8 do
        local hash, value = string.unpack(format, data, at + 1)
        if hash == CAPTION.PLACE and not place then
            local parts = {}
            for i = 0, 63 do
                if at + i * 8 + 8 > #data then break end
                parts[#parts + 1] = data:sub(at + i * 8 + 5, at + i * 8 + 8)
            end
            place = table.concat(parts):match("^[^\0]*")
        elseif values[hash] == nil then
            values[hash] = value
        end
    end
    local info = { place = place }
    if values[CAPTION.TIME_LOW] then
        info.time = (values[CAPTION.TIME_HIGH] or 0) << 32 | values[CAPTION.TIME_LOW]
        if info.time > 0 then info.date = dateText(info.time) end
    end
    if values[CAPTION.AUTO] ~= nil then info.auto = values[CAPTION.AUTO] ~= 0 end
    if values[CAPTION.MASTER] ~= nil then info.master = values[CAPTION.MASTER] ~= 0 end
    captionCache[path] = info
    return info
end

local function slotLabel(save, name)
    local parts = { folder(name):sub(1, -2) }
    if parts[1] == "" then parts[1] = name end
    local info = caption(save, name)
    if info then
        if info.auto ~= nil then parts[#parts + 1] = info.auto and "Autosave" or "Manual" end
        if info.master then parts[#parts + 1] = "Master Mode" end
        if info.date then parts[#parts + 1] = info.date end
    end
    return table.concat(parts, "  \xC2\xB7  ")
end

local slot
local function pickFile(save, ui)
    local list = slots(save)
    -- Newest save first, as the game's load screen does.
    table.sort(list, function(a, b)
        local ta, tb = (caption(save, a) or {}).time or 0, (caption(save, b) or {}).time or 0
        if ta ~= tb then return ta > tb end
        return a < b
    end)
    slot = ui:state("slot", list[1])
    if #list > 1 then
        local options = {}
        for i, name in ipairs(list) do options[i] = { value = name, label = slotLabel(save, name) } end
        ui:dropdown{ label = "Save slot", bind = slot, options = options }
    end
    local name = save:has(slot:get()) and slot:get() or list[1]
    -- The picture the game shows on its load screen.
    local picture = folder(name) .. "caption.jpg"
    if save:has(picture) and save:file(picture):size() > 0 then ui:image{ data = save:file(picture):content() } end
    local info = caption(save, name)
    if info then
        if info.date then ui:label{ label = "Saved", value = info.date } end
        if info.auto ~= nil then ui:label{ label = "Type", value = info.auto and "Autosave" or "Manual save" } end
        if info.master ~= nil then ui:label{ label = "Mode", value = info.master and "Master Mode" or "Normal" } end
        if info.place and info.place ~= "" then ui:label{ label = "Place", value = info.place } end
    end
    local file = save:file(name)
    local _, endian = version(file)
    file:endian(endian or "little")
    return file, name
end

function build(ui, save)
    if #slots(save) == 0 then return unsupported(ui, save, "game_data.sav") end
    local file, name = pickFile(save, ui)
    local at = offsets(name, file)
    local function int(page, label, key, max, step)
        if at[key] then page:int{ label = label, key = key, bind = file:field(at[key], "u32"), max = max, step = step or 1 } end
    end

    ui:page("Player", function(page)
        page:label{ label = "Game version", value = version(file) or "?" }
        if at.RUPEES then
            page:int{ label = "Rupees", bind = file:field(at.RUPEES, "u32"), max = 999999, step = 100,
                actions = { { label = "Max", run = function() file:set(at.RUPEES, "u32", 999999) end } } }
        end
        int(page, "Mons", "MONS", 999999, 100)
        if at.MAX_HEARTS then
            local hearts = {}
            for i = 1, 30 do hearts[#hearts + 1] = { value = i * 4, label = i .. (i == 1 and " heart" or " hearts") } end
            page:dropdown{ label = "Max hearts", bind = file:field(at.MAX_HEARTS, "u32"), options = hearts }
        end
        if at.MAX_STAMINA then
            local wheels = {}
            for fifth = 5, 15 do
                local whole, part = fifth // 5, fifth % 5
                wheels[#wheels + 1] = { value = fifth * 200, label = whole .. (whole == 1 and " wheel" or " wheels")
                    .. (part > 0 and (" + " .. part .. "/5") or "") }
            end
            page:dropdown{ label = "Max stamina", options = wheels,
                bind = st.bind(function() return math.floor(file:f32(at.MAX_STAMINA) + 0.5) end,
                    function(v) file:set(at.MAX_STAMINA, "f32", v) end) }
        end
        if at.PLAYTIME then
            page:label{ label = "Play time", value = string.format("%d:%02d:%02d", file:u32(at.PLAYTIME) // 3600,
                file:u32(at.PLAYTIME) // 60 % 60, file:u32(at.PLAYTIME) % 60) }
        end
        if at.MOTORCYCLE then page:toggle{ label = "Master Cycle Zero", bind = file:field(at.MOTORCYCLE, "u32") } end
    end)

    ui:page("Champions and counters", function(page)
        int(page, "Urbosa's Fury uses", "RELIC_GERUDO", 99)
        int(page, "Daruk's Protection uses", "RELIC_GORON", 99)
        int(page, "Revali's Gale uses", "RELIC_RITO", 99)
        int(page, "Korok seeds found", "KOROKS", 900)
        int(page, "Hinox defeated", "HINOX", 999)
        int(page, "Talus defeated", "TALUS", 999)
        int(page, "Molduga defeated", "MOLDUGA", 999)
    end)

    if not (at.ITEMS and at.ITEMS_QUANTITY) then return end
    local groups = {}
    for i = 0, MAX_ITEMS - 1 do
        local item = readString64(file, at.ITEMS + i * 0x80)
        if item == "" then break end
        local category = categoryOf[item] or "other"
        groups[category] = groups[category] or {}
        table.insert(groups[category], { index = i, id = item })
    end
    ui:page("Inventory", function(page)
        for _, cat in ipairs(CATEGORIES) do
            local list = groups[cat[1]]
            if list then
                local actions = {}
                if cat[1] == "materials" or cat[1] == "food" or cat[1] == "bows" then
                    actions[1] = { label = "Set all to 999", run = function()
                        for _, entry in ipairs(list) do
                            local max = maxQuantity(entry.id, cat[1])
                            if max == 999 then file:set(at.ITEMS_QUANTITY + entry.index * 8, "u32", 999) end
                        end
                    end }
                end
                page:section({ title = cat[2] .. " (" .. #list .. ")", key = cat[1], collapsed = true, actions = actions },
                    function(section)
                        for _, entry in ipairs(list) do
                            local label = (names[cat[1]] and names[cat[1]][entry.id]) or entry.id
                            local bind = file:field(at.ITEMS_QUANTITY + entry.index * 8, "u32")
                            if cat[1] == "clothes" then
                                local options = {}
                                for v, dye in ipairs(DYES) do options[v] = { value = v - 1, label = dye } end
                                options[#options + 1] = { value = 0xffffffff, label = "Locked color" }
                                section:dropdown{ label = label, key = "i" .. entry.index, bind = bind, options = options }
                            elseif cat[1] == "weapons" or cat[1] == "shields" or (cat[1] == "bows" and entry.id:match("^Weapon_")) then
                                -- Stored as durability x100; 65535 is the most the game holds.
                                local at = at.ITEMS_QUANTITY + entry.index * 8
                                section:float{ label = label, key = "i" .. entry.index, min = 0, max = 65535, step = 1,
                                    help = "Durability. 65535 is the maximum.",
                                    bind = st.bind(function() return file:u32(at) / 100 end,
                                        function(v) file:set(at, "u32", math.floor(v * 100 + 0.5)) end) }
                            else
                                section:int{ label = label, key = "i" .. entry.index, bind = bind,
                                    max = maxQuantity(entry.id, cat[1]), step = 10 }
                            end
                        end
                    end)
            end
        end
    end)
end
