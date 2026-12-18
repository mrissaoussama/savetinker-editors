-- Final Fantasy VII Rebirth (Switch 2). The slot file (ff7rebirth000, 001, ...) is one zlib stream. Inside, a
-- chain of chunks: a 16-byte header (u8 group, u8 index, u8 1, u8 0, u32 next chunk offset, u32 size, u32 kind),
-- then a 16-byte magic ("RESD" x4), u32, u32 length, data. Group 0 is the current game state (RESD), group 2 an
-- older copy. The LOSD, MLSD and NVSD groups hold map and location data.

local SLOT_PREFIX = "ff7rebirth0"
local STATE_MAGIC = "RESDRESDRESDRESD"

-- Offsets inside the RESD state data.
local CHAR_BASE, CHAR_STRIDE, CHAR_COUNT = 0x08, 0x100, 15
-- The state holds three parties, each with its own members (15 records) and inventory (items, accessories,
-- materia). Set 1 is the main party, set 2 the flashback party.
local SET_COUNT, SET_CHAR_STRIDE, SET_INVENTORY_STRIDE = 3, 15 * 0x100, 0x19000
local TABLES = {
    { key = "items", title = "Items", base = 0x4FA40, count = 2048 },
    { key = "accessories", title = "Accessories", base = 0x5FA40, count = 128 },
    { key = "materia", title = "Materia", base = 0x60A40, count = 1024 },
}
local ENTRY = 0x20
local EMPTY_CATEGORY = 0xFF
local CATEGORY_NAMES = { [0] = "Item", [3] = "Accessory", [4] = "Weapon", [5] = "Armor", [6] = "Materia", [8] = "Gil" }
local CHAR_NAMES = { "Cloud", "Barret", "Tifa", "Aerith", "Red XIII", "Yuffie", "Cait Sith", "Sephiroth (guest)", "Zack?" }

local function slotFiles(save)
    local out = {}
    for _, f in ipairs(save:files()) do
        local name = type(f) == "string" and f or (type(f) == "table" and (f.name or f.path)) or (f.name and f:name())
        if name and name:sub(1, #SLOT_PREFIX) == SLOT_PREFIX and not name:find("common") then out[#out + 1] = name end
    end
    table.sort(out)
    return out
end

-- The slot inflates to about 23 MB, so only the first state chunk is held in the script's memory.
-- The game keeps the state twice and loads the second, so every edit is written to each copy.
local NATIVE = st.zlib.patch ~= nil
local EDIT_LEVEL, SAVE_LEVEL = 1, 6

local SplitView = {}
SplitView.__index = SplitView
local cache = {}

local SIZES = { u8 = 1, u16 = 2, u32 = 4, s32 = 4, f32 = 4 }
local FORMATS = { u8 = "<I1", u16 = "<I2", u32 = "<I4", s32 = "<i4", f32 = "<f" }

local function slice(raw, offset, length)
    return st.zlib.decompress(raw, { offset = offset, length = length })
end

function SplitView:sync()
    local rev = self.file:revision()
    if self.rev == rev then return end
    local raw = self.file:content()
    if #raw < 2 or raw:byte(1) ~= 0x78 then error("not a zlib stream", 0) end
    -- Walk the chunk chain and note where each state (RESD) chunk's data starts.
    local copies, p, guard = {}, 0, 0
    while guard < 4096 do
        guard = guard + 1
        local h = slice(raw, p, 0x28)
        if #h < 0x10 then break end
        local nxt = string.unpack("<I4", h, 5)
        if #h >= 0x28 and h:sub(0x11, 0x20) == STATE_MAGIC then
            copies[#copies + 1] = { data = p + 0x28, len = string.unpack("<I4", h, 0x25) }
        end
        if nxt == 0 or nxt <= p then break end
        p = nxt
    end
    if #copies == 0 or copies[1].data ~= 0x28 then error("state chunk not found", 0) end
    self.copies = copies
    self.head = slice(raw, 0, 0x28 + copies[1].len)
    self.rev = rev
end

function SplitView:size() self:sync() return #self.head end
function SplitView:get(offset, kind)
    self:sync()
    return (string.unpack(FORMATS[kind], self.head, offset + 1))
end
function SplitView:u8(offset) return self:get(offset, "u8") end
function SplitView:u32(offset) return self:get(offset, "u32") end
function SplitView:bytes(offset, length)
    self:sync()
    return self.head:sub(offset + 1, offset + length)
end

-- Applies { {offset, kind, value}, ... } to every state copy and repacks the file once.
function SplitView:setMany(edits)
    self:sync()
    local head, patches = self.head, {}
    for _, e in ipairs(edits) do
        local offset, kind, value = e[1], e[2], e[3]
        local packed = string.pack(FORMATS[kind], value)
        head = head:sub(1, offset) .. packed .. head:sub(offset + SIZES[kind] + 1)
        for _, copy in ipairs(self.copies) do
            local rel = offset - 0x28
            if rel >= 0 and rel + #packed <= copy.len then patches[#patches + 1] = { copy.data + rel, packed } end
        end
    end
    self.head = head
    self.file:setContent(st.zlib.patch(self.file:content(), patches, EDIT_LEVEL))
    self.rev = self.file:revision()
    self.dirty = true
end
function SplitView:set(offset, kind, value) self:setMany({ { offset, kind, value } }) end

-- Edits pack fast; the save itself is packed as tightly as the game packs it.
function SplitView:finish()
    if not self.dirty then return end
    self.file:setContent(st.zlib.patch(self.file:content(), {}, SAVE_LEVEL))
    self.rev = self.file:revision()
    self.dirty = false
end

function SplitView:field(offset, kind)
    return st.bind(function() return self:get(offset, kind) end, function(v) self:set(offset, kind, v) end)
end

local function open(save, name)
    if not NATIVE then return nil, "This editor needs a newer SaveTinker (st.zlib.patch)." end
    local view = cache[name]
    if not view then
        view = setmetatable({ file = save:file(name) }, SplitView)
        cache[name] = view
    else
        view.file = save:file(name)
    end
    local ok, err = pcall(view.sync, view)
    if not ok then return nil, tostring(err) end
    return view
end

-- Data offset of the first chunk of `group` with the RESD magic; nil when the chain has none.
local function stateOffset(view, group)
    local p, guard = 0, 0
    while p + 0x28 <= view:size() and guard < 4096 do
        guard = guard + 1
        local g, nxt = view:u8(p), view:u32(p + 4)
        if g == group and view:bytes(p + 0x10, 16) == STATE_MAGIC then return p + 0x28, view:u32(p + 0x24) end
        if nxt == 0 or nxt <= p then return nil end
        p = nxt
    end
end

local function check(view)
    if view:size() < 0x28 or view:bytes(0x10, 16) ~= STATE_MAGIC then return nil, "no RESD state chunk at the start" end
    local at, len = stateOffset(view, 0)
    if not at then return nil, "state chunk not found" end
    if len < 0x68A40 then return nil, string.format("state chunk is 0x%X bytes, smaller than expected", len) end
    return at
end

local function category(view, at) return (view:u32(at) >> 16) & 0xFF end

-- Party

local function party(page, view, base, set)
    page:note("HP, MP and stats are recalculated by the game from level, gear and materia when it loads, so they are "
        .. "shown only. Level and EXP are stored; change them, then check in game. Stat names after Defense are guesses.")
    for i = 1, CHAR_COUNT do
        local at = base + CHAR_BASE + set * SET_CHAR_STRIDE + (i - 1) * CHAR_STRIDE
        if view:u32(at + 0x14) > 1 then
            local name = set == 0 and CHAR_NAMES[i] or (i == 1 and "Cloud" or ("Member " .. i))
            page:page({ title = string.format("%s  (Lv %d)", name, view:u8(at)), key = "char" .. i }, function(p)
                p:int{ label = "Level", bind = view:field(at, "u8"), min = 1, max = 70, key = "lv" }
                p:int{ label = "EXP", bind = view:field(at + 0x20, "u32"), min = 0, max = 99999999, key = "exp" }
                p:label{ label = "HP", value = view:u32(at + 0x10) .. " / " .. view:u32(at + 0x14), key = "hp" }
                p:label{ label = "MP", value = view:u32(at + 0x18) .. " / " .. view:u32(at + 0x1C), key = "mp" }
                local stats = { "Attack", "Magic Attack", "Defense", "Magic Defense", "Stat 5", "Stat 6", "Stat 7", "Stat 8" }
                for s, label in ipairs(stats) do
                    p:label{ label = label, value = tostring(view:u32(at + 0x28 + (s - 1) * 4)), key = "st" .. s }
                end
            end)
        end
    end
end

-- Inventory tables

local function findEntry(view, base, tbl, wantCategory, wantId)
    for i = 0, tbl.count - 1 do
        local at = base + tbl.base + i * ENTRY
        if category(view, at) == wantCategory and view:u32(at + 8) == wantId then return at end
    end
end

local function nextOrder(view, base, tbl)
    local top = 0
    for i = 0, tbl.count - 1 do
        local at = base + tbl.base + i * ENTRY
        if category(view, at) ~= EMPTY_CATEGORY then top = math.max(top, view:u32(at + 0x10)) end
    end
    return top + 1
end

local function freeSlot(view, base, tbl)
    for i = 0, tbl.count - 1 do
        local at = base + tbl.base + i * ENTRY
        if category(view, at) == EMPTY_CATEGORY then return at end
    end
end

local function tablePage(page, view, base, tbl, defaultCategory, set)
    local shown = 0
    for i = 0, tbl.count - 1 do
        local at = base + tbl.base + i * ENTRY
        local cat = category(view, at)
        if cat ~= EMPTY_CATEGORY and cat ~= 8 then
            shown = shown + 1
            local label = string.format("%s %d", CATEGORY_NAMES[cat] or ("Type " .. cat), view:u32(at + 8))
            if cat == 0 then
                page:int{ label = label, bind = view:field(at + 0x0C, "u32"), min = 0, max = 99, key = tbl.key .. i }
            else
                page:label{ label = label, value = "owned", key = tbl.key .. i }
            end
        end
    end
    if shown == 0 then page:note("Empty.") end
    local newId = page:state(tbl.key .. "/id", 0)
    local newCount = page:state(tbl.key .. "/n", 1)
    page:section({ title = "New entry", key = tbl.key .. "/add" }, function(s)
        s:note("Ids are the game's own item ids; copy one from an entry above. An id the game does not know may "
            .. "crash it or be dropped. Keep a backup.")
        s:int{ label = "Item id", bind = newId, min = 1, max = 99999, key = "id" }
        s:int{ label = "Count", bind = newCount, min = 1, max = 99, key = "n" }
        s:button{ label = "Add to inventory", key = "go", run = function()
            local id = newId:get()
            local existing = findEntry(view, base, tbl, defaultCategory, id)
            if existing and defaultCategory == 0 then
                view:set(existing + 0x0C, "u32", math.min(99, view:u32(existing + 0x0C) + newCount:get()))
                return "added to the existing stack"
            end
            local at = freeSlot(view, base, tbl)
            if not at then error("no free slot") end
            local order = nextOrder(view, base, tbl)
            view:setMany({
                { at, "u32", (view:u32(at) & 0xFF000000) | (defaultCategory << 16) | set },
                { at + 8, "u32", id },
                { at + 0x0C, "u32", newCount:get() },
                { at + 0x10, "u32", order },
            })
            return "added"
        end }
    end)
end

local function gilEntry(view, base, set)
    return findEntry(view, base + set * SET_INVENTORY_STRIDE, TABLES[1], 8, 1)
end

local function inventory(page, view, stateBase, set)
    local base = stateBase + set * SET_INVENTORY_STRIDE
    local gil = findEntry(view, base, TABLES[1], 8, 1)
    if gil then
        page:int{ label = "Gil", bind = view:field(gil + 0x0C, "u32"), min = 0, max = 9999999, key = "gil",
            actions = { { label = "Max", run = function() view:set(gil + 0x0C, "u32", 9999999) end } } }
    else
        page:warning("Gil entry not found.")
    end
    page:page({ title = "Items, weapons and armor", key = "items" }, function(p) tablePage(p, view, base, TABLES[1], 0, set) end)
    page:page({ title = "Accessories", key = "acc" }, function(p) tablePage(p, view, base, TABLES[2], 3, set) end)
    page:page({ title = "Materia", key = "mat" }, function(p) tablePage(p, view, base, TABLES[3], 6, set) end)
end

-- Entry points

function detect(save)
    local slots = slotFiles(save)
    if #slots == 0 then return false, "No ff7rebirth0xx slot file in this save." end
    local view, err = open(save, slots[1])
    if not view then return false, err end
    local at, why = check(view)
    if not at then return false, why end
    return true
end

function before_save(save)
    for _, name in ipairs(slotFiles(save)) do
        local view = cache[name]
        if view then
            view.file = save:file(name)
            view:finish()
        end
    end
end

function build(ui, save)
    local slots = slotFiles(save)
    if #slots == 0 then
        ui:page("Save", function(p) p:warning("No ff7rebirth0xx slot file in this save.") end)
        return
    end
    for _, name in ipairs(slots) do
        local title = #slots == 1 and "" or (" (" .. name .. ")")
        local view, err = open(save, name)
        local base, why
        if view then base, why = check(view) end
        if not base then
            ui:page("Save" .. title, function(p) p:warning(name .. ": " .. tostring(err or why)) end)
        else
            local sets = {}
            for set = 0, SET_COUNT - 1 do
                local used = gilEntry(view, base, set) ~= nil or view:u32(base + CHAR_BASE + set * SET_CHAR_STRIDE + 0x14) > 1
                if used then sets[#sets + 1] = set end
            end
            local SET_TITLES = { [0] = "Set 1 (main party)", [1] = "Set 2 (flashback party)", [2] = "Set 3" }
            ui:page("Gil" .. title, function(p)
                p:note("The game keeps a separate party and inventory for some story parts (the demo's flashback uses "
                    .. "set 2). The one shown in game depends on where you are.")
                local entries = {}
                for _, set in ipairs(sets) do
                    local gil = gilEntry(view, base, set)
                    if gil then
                        entries[#entries + 1] = gil
                        p:int{ label = "Gil, " .. SET_TITLES[set], bind = view:field(gil + 0x0C, "u32"), min = 0, max = 9999999,
                            key = "gil" .. set }
                    end
                end
                local amount = p:state("all", 9999999)
                p:int{ label = "Amount for every set", bind = amount, min = 0, max = 9999999, key = "allv" }
                p:button{ label = "Set Gil in every set", key = "allgo", run = function()
                    local edits = {}
                    for _, at in ipairs(entries) do edits[#edits + 1] = { at + 0x0C, "u32", amount:get() } end
                    view:setMany(edits)
                end }
            end)
            for _, set in ipairs(sets) do
                ui:page(SET_TITLES[set] .. title, function(p)
                    p:page({ title = "Inventory", key = "inv" }, function(q) inventory(q, view, base, set) end)
                    p:page({ title = "Party", key = "party" }, function(q) party(q, view, base, set) end)
                end)
            end
        end
    end
end
