-- FINAL FANTASY TACTICS - The Ivalice Chronicles (Enhanced) save editor.
--
-- Ported from sam-derby's Ivalice Companion (GPL-3.0):
--   https://github.com/sam-derby/Ivalice-Companion
-- which adapts Nelveska's TICSaveEditor (GPL-3.0):
--   https://github.com/Nelveska/TICSaveEditor
-- The UMIF container and data/CompressDict.bin come from Nenkai's FF16Tools (MIT, data/Nenkai-MIT.txt):
--   https://github.com/Nenkai/FF16Tools
-- Names in data/tables.json come from Ivalice Companion's bundled catalogues.
--
-- On Steam the save is a PNG (enhanced.png) with an ffTo chunk holding a UMIF archive: XOR-masked,
-- then raw deflate against a 32 KB preset dictionary. The payload is a 16-byte header and 50 manual
-- slots of 0x9CE4 bytes; the header's CRC32 covers everything after it. The Switch keeps the payload
-- uncompressed in ENHANCED/fftsave.bin.
local memfile = require("st.memfile")

local tables = st.json.decode(st.data("data/tables.json"))
local DICTIONARY = st.data("data/CompressDict.bin")
local DICTIONARY_ID = st.hash.adler32(DICTIONARY)

local XOR_KEY = string.char(0xF3, 0xC4, 0x1F, 0x5F, 0xFE, 0x80, 0x3F, 0x0F)
local UMIF_MAGIC = 0x464D4955
local PAYLOAD_SIZE = 2008216
local PAYLOAD_VERSION = 16
local PAYLOAD_KIND = 14

local SLOT_COUNT = 50
local SLOT_SIZE = 0x9CE4
local HEADER = 0x10

-- Offsets inside a slot (TICSaveEditor SaveWorkLayout.cs).
local INFO = 0x100
local BATTLE = 0x518
local UNIT_SIZE = 600
local UNIT_COUNT = 54
local COUNTS = BATTLE + UNIT_COUNT * UNIT_SIZE -- party item counts, by item id
local EVENT_VARIABLES = COUNTS + 0x105 + 0x105 + 0x80 + 2
local GIL = EVENT_VARIABLES + 4 * 0x2C
local MONTH = EVENT_VARIABLES + 4 * 0x2E
local DAY = EVENT_VARIABLES + 4 * 0x2F
local USER = 0x9460
local ACHIEVEMENTS = 0x978E
local DIFFICULTY = 0x983A

local DAYS_IN_MONTH = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
local JOB_LEVEL_JP = { 0, 100, 200, 400, 700, 1100, 1600, 2200, 3000 }
local EMPTY_ITEM = 255
local STAT_SCALE = 1638400

------------------------------------------------------------------------------------------------
-- Container

-- UmifContainer.cs restarts the key for the 4-, 2- and 1-byte tail words.
local function crypt(data)
    local whole = #data - #data % 8
    local out = { st.crypto.xor(data:sub(1, whole), XOR_KEY) }
    local at = whole
    for _, width in ipairs({ 4, 2, 1 }) do
        if #data - at >= width then
            out[#out + 1] = st.crypto.xor(data:sub(at + 1, at + width), XOR_KEY:sub(1, width))
            at = at + width
        end
    end
    return table.concat(out)
end

-- Byte range of the ffTo chunk's data in a PNG, or nil when the data is not a PNG.
local function fftoRange(raw)
    if raw:sub(1, 8) ~= "\137PNG\r\n\26\n" then return nil end
    local at = 9
    while at + 8 <= #raw do
        local length, kind = string.unpack(">I4c4", raw, at)
        if kind == "ffTo" then return at + 8, at + 7 + length end
        if kind == "IEND" then break end
        at = at + 12 + length
    end
    return nil, "the PNG has no ffTo chunk"
end

local function umifOf(raw)
    local first, last = fftoRange(raw)
    if first then return raw:sub(first, last) end
    if last then return nil, last end
    return raw
end

-- The Switch stores the payload as is (ENHANCED/fftsave.bin), with no PNG, UMIF or compression.
local function isPayload(raw)
    if #raw < 16 then return false end
    local version, _, kind = string.unpack("<I4I4I8", raw)
    return version == PAYLOAD_VERSION and kind == PAYLOAD_KIND
end

local function unpack(raw)
    if isPayload(raw) then
        if #raw ~= PAYLOAD_SIZE then return nil, "unsupported save size " .. #raw end
        return raw
    end
    local umif, reason = umifOf(raw)
    if not umif then return nil, reason end
    if #umif < 0x30 then return nil, "not an Ivalice Chronicles save" end
    local tableSize, _, magic, count, _, storedLength, _, decodedLength, dataOffset =
        string.unpack("<I4I4I4I4I4I4i8i8i8", umif)
    if tableSize ~= 0x30 or magic ~= UMIF_MAGIC or count ~= 1 then return nil, "not a UMIF archive" end
    if decodedLength ~= PAYLOAD_SIZE then return nil, "unsupported save size " .. decodedLength end
    if dataOffset + storedLength > #umif then return nil, "the archive is truncated" end
    local stored = crypt(umif:sub(dataOffset + 1, dataOffset + storedLength))
    if string.unpack(">I4", stored) ~= DICTIONARY_ID then return nil, "the save uses another compression dictionary" end
    local payload = st.deflate.decompress(stored:sub(5, -5), { dictionary = DICTIONARY })
    if #payload ~= PAYLOAD_SIZE then return nil, "the save did not unpack to its declared size" end
    local version, _, kind = string.unpack("<I4I4I8", payload)
    if version ~= PAYLOAD_VERSION or kind ~= PAYLOAD_KIND then
        return nil, string.format("unsupported save version %d/%d", version, kind)
    end
    return payload
end

local function pack(payload, raw)
    payload = payload:sub(1, 4) .. string.pack("<I4", st.hash.crc32(payload:sub(HEADER + 1))) .. payload:sub(9)
    if isPayload(raw) then return payload end
    local stored = string.pack(">I4", DICTIONARY_ID) .. st.deflate.compress(payload, 9)
        .. string.pack(">I4", st.hash.adler32(payload))
    local umif = assert(umifOf(raw))
    local dataOffset = string.unpack("<i8", umif, 0x29)
    local header = umif:sub(1, 0x14) .. string.pack("<I4", #stored) .. umif:sub(0x19, dataOffset)
    local body = crypt(stored)
    umif = header .. body .. string.rep("\0", (4 - (#header + #body) % 4) % 4)
    local first, last = fftoRange(raw)
    if not first then return umif end
    local chunk = string.pack(">I4", #umif) .. "ffTo" .. umif .. string.pack(">I4", st.hash.crc32("ffTo" .. umif))
    return raw:sub(1, first - 9) .. chunk .. raw:sub(last + 5)
end

local function candidates(save)
    local names = {}
    for _, name in ipairs(save:files()) do names[#names + 1] = name end
    table.sort(names, function(a, b)
        local ea, eb = a:lower():match("enhanced") ~= nil, b:lower():match("enhanced") ~= nil
        if ea ~= eb then return ea end
        return a < b
    end)
    return names
end

-- Cheap header check, so detect does not inflate every file.
local function looksLikeSave(file)
    if file:size() < 0x40 then return false end
    local head = file:bytes(0, math.min(file:size(), 4096))
    if isPayload(head) then return file:size() == PAYLOAD_SIZE end
    if head:sub(1, 8) == "\137PNG\r\n\26\n" then return head:find("ffTo", 1, true) ~= nil end
    return string.unpack("<I4", head) == 0x30 and string.unpack("<I4", head, 9) == UMIF_MAGIC
end

local function saveFiles(save)
    local found = {}
    for _, name in ipairs(candidates(save)) do
        if looksLikeSave(save:file(name)) then found[#found + 1] = name end
    end
    return found
end

function detect(save)
    if #saveFiles(save) == 0 then return false, "No Ivalice Chronicles save (enhanced.png or fftsave.bin) found." end
    return true
end

------------------------------------------------------------------------------------------------
-- Helpers

-- Writes several byte ranges as one repack and one undo step.
local function patch(view, edits)
    if #edits == 0 then return end
    table.sort(edits, function(a, b) return a[1] < b[1] end)
    local data = view:content()
    local parts, at = {}, 0
    for _, edit in ipairs(edits) do
        local offset, bytes = edit[1], edit[2]
        if offset < at then error("overlapping edits", 0) end
        parts[#parts + 1] = data:sub(at + 1, offset)
        parts[#parts + 1] = bytes
        at = offset + #bytes
    end
    parts[#parts + 1] = data:sub(at + 1)
    view:setContent(table.concat(parts))
end

local function u24(view, at)
    return st.bind(function() return view:u16(at) | view:u8(at + 2) << 16 end, function(value)
        view:setBytes(at, string.pack("<I3", math.max(0, math.min(0xFFFFFF, value))))
    end)
end

local function nibble(view, at, high)
    return st.bind(function()
        local byte = view:u8(at)
        return high and byte >> 4 or byte & 0x0F
    end, function(value)
        local byte = view:u8(at)
        value = math.max(0, math.min(15, value))
        view:set(at, "u8", high and (byte & 0x0F | value << 4) or (byte & 0xF0 | value))
    end)
end

local function name(list, id, fallback)
    return list[tostring(id)] or fallback or ("#" .. id)
end

local function sortedOptions(list, extra, filter)
    local options = {}
    for key, label in pairs(list) do
        local id = tonumber(key)
        if not filter or filter(id) then options[#options + 1] = { value = id, label = label } end
    end
    table.sort(options, function(a, b)
        if a.label ~= b.label then return a.label < b.label end
        return a.value < b.value
    end)
    for i = #(extra or {}), 1, -1 do table.insert(options, 1, extra[i]) end
    return options
end

local ITEM_OPTIONS = sortedOptions(tables.items, { { value = EMPTY_ITEM, label = "(empty)" }, { value = 0, label = "(empty, 0)" } },
    function(id) return id ~= 0 and id ~= 254 and id ~= EMPTY_ITEM end)
local JOB_OPTIONS = sortedOptions(tables.jobs)
local COMMAND_OPTIONS = sortedOptions(tables.commands, { { value = 0, label = "(none)" } }, function(id) return id ~= 0 end)
local function abilityOptions(kind)
    return sortedOptions(tables.abilities, { { value = 0, label = "(none)" } },
        function(id) return tables.ability_kinds[tostring(id)] == kind end)
end
local REACTION_OPTIONS = abilityOptions("reaction")
local SUPPORT_OPTIONS = abilityOptions("support")
local MOVEMENT_OPTIONS = abilityOptions("movement")

-- Shift-JIS full-width letters, digits and the few signs save titles use, as ASCII.
local FULL_WIDTH = { [0x8140] = " ", [0x8146] = ":", [0x8144] = ".", [0x815E] = "/", [0x817C] = "-" }

local function ascii(text)
    text = text:gsub("%z.*$", "")
    local out, i = {}, 1
    while i <= #text do
        local lead = text:byte(i)
        if lead >= 0x81 and lead <= 0x9F or lead >= 0xE0 and lead <= 0xFC then
            local code = lead * 256 + (text:byte(i + 1) or 0)
            local char = FULL_WIDTH[code]
            if not char and code >= 0x824F and code <= 0x8258 then char = string.char(code - 0x824F + 48) end
            if not char and code >= 0x8260 and code <= 0x8279 then char = string.char(code - 0x8260 + 65) end
            if not char and code >= 0x8281 and code <= 0x829A then char = string.char(code - 0x8281 + 97) end
            out[#out + 1] = char or "?"
            i = i + 2
        else
            out[#out + 1] = (lead >= 32 and lead <= 126) and string.char(lead) or "?"
            i = i + 1
        end
    end
    return (table.concat(out):gsub("%s+$", ""))
end

local function chapterOf(progress)
    local title
    for _, chapter in ipairs(tables.chapters) do
        if progress >= chapter.start then title = chapter.title or "Epilogue" end
    end
    return title or "Prologue"
end

------------------------------------------------------------------------------------------------
-- Slots and units

local function slotBase(slot) return HEADER + slot * SLOT_SIZE end

local function occupiedSlots(view)
    local slots = {}
    for slot = 0, SLOT_COUNT - 1 do
        if view:u16(slotBase(slot)) ~= 0 then slots[#slots + 1] = slot end
    end
    return slots
end

local function slotLabel(view, slot)
    local base = slotBase(slot)
    local hero = ascii(view:bytes(base + INFO + 1, 17))
    local title = ascii(view:bytes(base + 4, 64))
    local label = string.format("Slot %d", slot + 1)
    if hero ~= "" then label = label .. " - " .. hero end
    if title ~= "" then label = label .. " - " .. title end
    return label
end

local function unitActive(view, base, position)
    return view:u8(base) ~= 0 and view:u8(base + 1) == position
end

local function isMonster(job) return job >= 0x5E and job <= 0x8D end

local function unitName(view, base)
    local nickname = ascii(view:bytes(base + 0xDC, 16))
    if nickname ~= "" then return nickname end
    for _, key in ipairs({ view:u16(base + 0x11C), view:u16(base + 0x230) }) do
        if key ~= 0 and tables.names[tostring(key)] then return tables.names[tostring(key)] end
    end
    return "Generic"
end

local STATS = {
    { "HP", 0x20, 1 }, { "MP", 0x23, 2 }, { "Speed", 0x26, 3 }, { "Physical attack", 0x29, 4 }, { "Magick attack", 0x2C, 5 },
}

local EQUIPMENT = {
    { "Head", 0 }, { "Body", 1 }, { "Accessory", 2 },
    { "Right hand (weapon)", 3 }, { "Right hand (shield)", 4 }, { "Left hand (weapon)", 5 }, { "Left hand (shield)", 6 },
}

local function unlockBit(slot) return (slot // 8) * 8 + 7 - slot % 8 end

-- The story character's own command (Ramza's Mettle, Agrias's Holy Sword...) that replaces a job's
-- command for this unit, or nil.
local function specialGroup(view, base, slot)
    local found
    for _, special in ipairs(tables.special_jobs) do
        if special.slot == slot and (special.job == view:u8(base + 2) or special.job == view:u8(base)) then found = special end
    end
    return found
end

-- Every generic job unlocked; levels, JP and abilities stay as they are.
local function unlockAll(view, base)
    local unlocked = view:u16(base + 0x2F) | view:u8(base + 0x31) << 16
    for _, job in ipairs(tables.job_slots) do unlocked = unlocked | 1 << unlockBit(job.slot) end
    patch(view, { { base + 0x2F, string.pack("<I3", unlocked) } })
end

-- Every ability of the unit's own command learned.
local function learnSpecial(view, base, group)
    local at = base + 0x32 + group.slot * 3
    local flags = view:u16(at) | view:u8(at + 2) << 16
    for _, ability in ipairs(group.abilities) do flags = flags | 1 << ability.bit end
    patch(view, { { at, string.pack("<I3", flags) } })
end

-- Every generic job unlocked at level 8 with every ability learned; JP set to 9999.
local function masterAll(view, base)
    local edits = {}
    local unlocked = view:u16(base + 0x2F) | view:u8(base + 0x31) << 16
    for _, job in ipairs(tables.job_slots) do
        local slot = job.slot
        unlocked = unlocked | 1 << unlockBit(slot)
    end
    edits[1] = { base + 0x2F, string.pack("<I3", unlocked) }
    local flags = {}
    for slot = 0, 21 do flags[slot] = view:u16(base + 0x32 + slot * 3) | view:u8(base + 0x34 + slot * 3) << 16 end
    local groups = { table.unpack(tables.job_slots) }
    local own = view:u8(base + 2)
    for _, special in ipairs(tables.special_jobs) do
        if special.job == own or special.job == view:u8(base) then groups[#groups + 1] = special end
    end
    for _, group in ipairs(groups) do
        for _, ability in ipairs(group.abilities) do flags[group.slot] = flags[group.slot] | 1 << ability.bit end
    end
    local flagBytes = {}
    for slot = 0, 21 do flagBytes[#flagBytes + 1] = string.pack("<I3", flags[slot]) end
    edits[2] = { base + 0x32, table.concat(flagBytes) }
    local levels = { view:bytes(base + 0x74, 12):byte(1, 12) }
    for _, job in ipairs(tables.job_slots) do
        local index = job.slot // 2 + 1
        if job.slot % 2 == 0 then levels[index] = levels[index] & 0x0F | 0x80 else levels[index] = levels[index] & 0xF0 | 0x08 end
    end
    edits[3] = { base + 0x74, string.char(table.unpack(levels)) }
    local jp, total = {}, {}
    for slot = 0, 22 do
        jp[#jp + 1] = string.pack("<I2", 9999)
        total[#total + 1] = string.pack("<I2", math.max(view:u16(base + 0xAE + slot * 2), JOB_LEVEL_JP[9]))
    end
    edits[4] = { base + 0x80, table.concat(jp) }
    edits[5] = { base + 0xAE, table.concat(total) }
    patch(view, edits)
end

local function unitPage(ui, view, base, position)
    local job = view:u8(base + 2)
    local title = string.format("%d. %s (%s)", position + 1, unitName(view, base), name(tables.jobs, job, "Job " .. job))
    ui:page(title, function(page)
        page:section("Unit", function(section)
            section:text{ label = "Nickname", bind = view:text(base + 0xDC, 15) }
            if isMonster(job) then
                section:label{ label = "Job", value = name(tables.jobs, job) }
            else
                section:dropdown{ label = "Job", bind = view:field(base + 2, "u8"), options = JOB_OPTIONS }
            end
            section:int{ label = "Level", bind = view:field(base + 0x1D, "u8"), min = 1, max = 99 }
            section:int{ label = "Experience", bind = view:field(base + 0x1C, "u8"), min = 0, max = 99 }
            section:int{ label = "Bravery", bind = view:field(base + 0x1E, "u8"), min = 0, max = 100 }
            section:int{ label = "Faith", bind = view:field(base + 0x1F, "u8"), min = 0, max = 100 }
        end)

        if not isMonster(job) then
            page:section("Quick unlocks", function(section)
                section:button{ label = "Unlock every job", run = function() unlockAll(view, base) end,
                    help = "Unlocks all jobs; levels, JP and abilities are kept" }
                local special = specialGroup(view, base, 0)
                if special and #special.abilities > 0 then
                    section:button{ label = "Learn all " .. special.command, run = function() learnSpecial(view, base, special) end }
                end
                section:button{ label = "Master every job", run = function() masterAll(view, base) end,
                    help = "Every job at level 8, every ability learned, 9999 JP" }
            end)
        end

        -- Stats are stored as 24-bit growth values; the game shows raw * job multiplier / 1638400,
        -- before equipment bonuses. Edit the shown value and store the smallest raw value giving it.
        page:section("Base stats", function(section)
            local multipliers = tables.multipliers[tostring(job)]
            for _, stat in ipairs(STATS) do
                local raw = u24(view, base + stat[2])
                local multiplier = multipliers and multipliers[stat[3]] or 0
                if multiplier > 0 then
                    local shown = st.bind(function() return raw:get() * multiplier // STAT_SCALE end, function(value)
                        raw:set((value * STAT_SCALE + multiplier - 1) // multiplier)
                    end)
                    section:int{ label = stat[1], key = "stat" .. stat[2], bind = shown, min = 0,
                        max = math.min(999, 0xFFFFFF * multiplier // STAT_SCALE), help = "Before equipment" }
                else
                    section:int{ label = stat[1] .. " (raw)", key = "stat" .. stat[2], bind = raw, min = 0, max = 0xFFFFFF }
                end
            end
        end)

        if not isMonster(job) then
            page:section("Equipment", function(section)
                for _, slot in ipairs(EQUIPMENT) do
                    section:dropdown{ label = slot[1], key = "eq" .. slot[2], bind = view:field(base + 0x0E + slot[2] * 2, "u16"),
                        options = ITEM_OPTIONS }
                end
            end)

            page:section("Abilities", function(section)
                section:dropdown{ label = "Secondary command", bind = view:field(base + 0x07, "u8"), options = COMMAND_OPTIONS }
                section:dropdown{ label = "Reaction", bind = view:field(base + 0x08, "u16"), options = REACTION_OPTIONS }
                section:dropdown{ label = "Support", bind = view:field(base + 0x0A, "u16"), options = SUPPORT_OPTIONS }
                section:dropdown{ label = "Movement", bind = view:field(base + 0x0C, "u16"), options = MOVEMENT_OPTIONS }
            end)

            page:section({ title = "Jobs", key = "jobs", collapsed = true, actions = {
                { label = "Master every job", run = function() masterAll(view, base) end },
            } }, function(section)
                for _, entry in ipairs(tables.job_slots) do
                    local slot = entry.slot
                    local group = slot == 0 and specialGroup(view, base, 0) or entry
                    section:section({ title = name(tables.jobs, entry.job, entry.command), key = "job" .. slot, collapsed = true },
                        function(inner)
                            inner:toggle{ label = "Unlocked", key = "u" .. slot, bind = view:flag(base + 0x2F, unlockBit(slot)) }
                            inner:int{ label = "Job level", key = "l" .. slot, bind = nibble(view, base + 0x74 + slot // 2, slot % 2 == 0),
                                min = 0, max = 8 }
                            inner:int{ label = "JP", key = "jp" .. slot, bind = view:field(base + 0x80 + slot * 2, "u16"), min = 0, max = 9999 }
                            inner:int{ label = "Total JP", key = "tjp" .. slot, bind = view:field(base + 0xAE + slot * 2, "u16"), min = 0, max = 9999 }
                            local bits = {}
                            for _, ability in ipairs(group.abilities) do bits[#bits + 1] = { value = ability.bit, label = ability.label } end
                            if #bits > 0 then
                                inner:multiselect{ label = (group.command or "Abilities") .. " learned", key = "a" .. slot,
                                    bind = u24(view, base + 0x32 + slot * 3), bits = bits }
                            end
                        end)
                end
            end)
        end
    end)
end

------------------------------------------------------------------------------------------------
-- Screen

local function viewFor(save, ui)
    local names = saveFiles(save)
    local fileName = names[1]
    if #names > 1 then
        local choice = ui:state("file", names[1])
        local options = {}
        for i, n in ipairs(names) do options[i] = { value = n, label = n } end
        ui:dropdown{ label = "Save file", bind = choice, options = options }
        fileName = save:has(choice:get()) and choice:get() or names[1]
    end
    if not fileName then return nil end
    return memfile.view(save:file(fileName), unpack, pack, fileName)
end

-- Lists the save's files with their first bytes, for a save in a layout this editor does not know yet.
local function unknownSave(ui, save)
    ui:page("Save", function(page)
        page:warning{ text = "No Ivalice Chronicles save file found." }
        for _, name in ipairs(save:files()) do
            local file = save:file(name)
            local head = file:size() > 0 and st.hex(file:bytes(0, math.min(file:size(), 16))) or ""
            page:label{ label = name, value = string.format("%d bytes  %s", file:size(), head) }
        end
    end)
end

function build(ui, save)
    local view = viewFor(save, ui)
    if not view then return unknownSave(ui, save) end
    local slots = occupiedSlots(view)
    if #slots == 0 then
        ui:page("Save", function(page) page:warning{ text = "This save has no occupied slots." } end)
        return
    end
    local slotOptions = {}
    for i, slot in ipairs(slots) do slotOptions[i] = { value = slot, label = slotLabel(view, slot) } end
    local chosen = ui:state("slot", slots[1])
    ui:dropdown{ label = "Slot", bind = chosen, options = slotOptions }
    local slot = chosen:get()
    if view:u16(slotBase(slot)) == 0 then slot = slots[1] end
    local base = slotBase(slot)

    ui:page("Party", function(page)
        page:int{ label = "Gil", bind = view:field(base + GIL, "u32"), min = 0, max = 99999999, step = 10000,
            actions = { { label = "Max", run = function() view:set(base + GIL, "u32", 99999999) end } } }
        page:int{ label = "Month", bind = st.bind(function() return view:i32(base + MONTH) end, function(value)
            value = math.max(1, math.min(12, value))
            local day = math.min(view:i32(base + DAY), DAYS_IN_MONTH[value])
            patch(view, { { base + MONTH, string.pack("<i4", value) }, { base + DAY, string.pack("<i4", math.max(1, day)) } })
        end), min = 1, max = 12 }
        local monthValue = math.max(1, math.min(12, view:i32(base + MONTH)))
        page:int{ label = "Day", bind = view:field(base + DAY, "i32"), min = 1, max = DAYS_IN_MONTH[monthValue] }
        local progress = view:i32(base + USER)
        page:int{ label = "Story progress", bind = st.bind(function() return view:i32(base + USER) end, function(value)
            value = math.max(0, value)
            patch(view, { { base + INFO + 0x20, string.pack("<i4", value) }, { base + USER, string.pack("<i4", value) } })
        end), min = 0, max = 0x7FFFFFFF,
            help = chapterOf(progress) }
        page:dropdown{ label = "Difficulty", bind = view:field(base + DIFFICULTY, "u8"),
            options = { { value = 0, label = "Squire" }, { value = 1, label = "Knight" }, { value = 2, label = "Tactician" } } }
    end)

    ui:page("Inventory", function(page)
        local ids = {}
        for key in pairs(tables.items) do
            local id = tonumber(key)
            if id > 0 and id < 0x105 and id ~= 254 and id ~= EMPTY_ITEM then ids[#ids + 1] = id end
        end
        table.sort(ids, function(a, b) return tables.items[tostring(a)] < tables.items[tostring(b)] end)
        -- The party inventory only holds equipment and consumables; the game has no key items here.
        -- Ids 256..260 (Materia Blade+, the Akademy set, Ring of Aptitude) are the later special items
        -- normally handed out by the story or the Akademy.
        local function giveAll(withSpecial)
            local bytes = { view:bytes(base + COUNTS, 0x105):byte(1, -1) }
            for _, id in ipairs(ids) do
                if withSpecial or id < 256 then bytes[id + 1] = 99 end
            end
            patch(view, { { base + COUNTS, string.char(table.unpack(bytes)) } })
        end
        page:section({ title = "Items", actions = {
            { label = "Give all (99 each)", run = function() giveAll(true) end },
            { label = "Give all except story items", run = function() giveAll(false) end },
        } }, function(section)
            for _, id in ipairs(ids) do
                section:int{ label = tables.items[tostring(id)], key = "item" .. id, bind = view:field(base + COUNTS + id, "u8"),
                    min = 0, max = 99 }
            end
        end)
    end)

    for position = 0, UNIT_COUNT - 1 do
        local unit = base + BATTLE + position * UNIT_SIZE
        if unitActive(view, unit, position) then unitPage(ui, view, unit, position) end
    end

    ui:page("Achievements", function(page)
        for i, description in ipairs(tables.achievements) do
            page:toggle{ label = description, key = "ach" .. i, bind = view:field(base + ACHIEVEMENTS + i - 1, "u8"), on = 1, off = 0 }
        end
    end)
end
