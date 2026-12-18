local dsss = require("dsss")
local T = dsss.T

local MAIN = "data00-1.bin"
local FILES = {
    { name = "data00-1.bin", title = "Game data" },
    { name = "data200Slot.bin", title = "Replay data" },
    { name = "data400Slot.bin", title = "Training data" },
}

-- Names

local names
local function loadNames()
    if not names then names = st.json.decode(st.data("data/names.json")) end
    return names
end

local function fieldName(h)
    return loadNames().fields[string.format("%08x", h)] or string.format("#%08X", h)
end

local function typeName(h)
    local n = loadNames().types[string.format("%08x", h)]
    if not n then return string.format("#%08X", h) end
    return n:match("([^.]+)$") or n
end

-- Parsing, cached per file revision

local parsed = {}
local function tree(file)
    local key, rev = file:name(), file:revision()
    local c = parsed[key]
    if not c or c.rev ~= rev then
        local root, err = dsss.parse(file:content())
        c = { rev = rev, root = root, err = err }
        parsed[key] = c
    end
    return c.root, c.err
end

local function findAt(root, at)
    local found
    local function walkClass(c)
        for _, f in ipairs(c.fields) do
            if found then return end
            if f.at == at then found = f return end
            if f.t == T.CLASS then walkClass(f.class)
            elseif f.t == T.ARRAY and f.kind2 == 1 then
                for _, item in ipairs(f.items) do walkClass(item) end
            end
        end
    end
    for _, r in ipairs(root.roots) do walkClass(r.class) end
    return found
end

-- Bindings

-- Strings change the file length, so the whole file is re-encoded.
local function stringBind(file, f, item)
    local at, index = f.at, item
    return st.bind(function()
        if index then return f.items[index].text end
        return f.text
    end, function(text)
        local data = file:content()
        local root = assert(dsss.parse(data))
        local node = assert(findAt(root, at), "this value moved; reopen the page")
        if index then node = node.items[index] end
        node.newText = text
        file:setContent(dsss.encode(root, data))
    end)
end

-- Changes a value array (add or remove entries) and re-encodes the file.
local function editArray(file, at, mutate)
    local data = file:content()
    local root = assert(dsss.parse(data))
    local node = assert(findAt(root, at), "this list moved; reopen the page")
    mutate(node)
    file:setContent(dsss.encode(root, data))
end

local function arrayValues(file, f)
    local ft = dsss.scalarType(f.mt, f.ms)
    local out = {}
    for i, item in ipairs(f.items) do out[i] = file:get(item.voff, ft) end
    return out
end

local INT_FORMAT = { u8 = "<I1", s8 = "<i1", u16 = "<I2", s16 = "<i2", u32 = "<I4", s32 = "<i4", u64 = "<I8", s64 = "<i8" }

local function addValue(file, f, value)
    local ft = dsss.scalarType(f.mt, f.ms)
    local fmt = INT_FORMAT[ft]
    editArray(file, f.at, function(node)
        node.items[#node.items + 1] = { t = node.mt, size = node.ms, newRaw = string.pack(fmt, value) }
    end)
end

local function setValues(file, f, values)
    local fmt = INT_FORMAT[dsss.scalarType(f.mt, f.ms)]
    editArray(file, f.at, function(node)
        node.items = {}
        for i, v in ipairs(values) do node.items[i] = { t = node.mt, size = node.ms, newRaw = string.pack(fmt, v) } end
    end)
end

-- Appends every value not yet in the list, in one re-encode. Returns how many were added.
local function addValues(file, f, values)
    local ft = dsss.scalarType(f.mt, f.ms)
    local fmt = INT_FORMAT[ft]
    local have = {}
    for _, v in ipairs(arrayValues(file, f)) do have[v] = true end
    local added = 0
    editArray(file, f.at, function(node)
        for _, v in ipairs(values) do
            if not have[v] then
                have[v] = true
                added = added + 1
                node.items[#node.items + 1] = { t = node.mt, size = node.ms, newRaw = string.pack(fmt, v) }
            end
        end
    end)
    return added
end

local function removeValue(file, f, index)
    editArray(file, f.at, function(node) table.remove(node.items, index) end)
end

local function isIntArray(f)
    local ft = f.kind2 == 0 and dsss.scalarType(f.mt, f.ms)
    return ft and ft ~= "f32" and ft ~= "f64" and f.mt ~= T.STRUCT and f.mt ~= T.BOOL
end

local INT_RANGE = {
    u8 = { 0, 255 }, s8 = { -128, 127 }, u16 = { 0, 65535 }, s16 = { -32768, 32767 },
    u32 = { 0, 4294967295 }, s32 = { -2147483648, 2147483647 },
}

-- `spec.find` looks the array up again, because other edits move it. `spec.options` names known ids.
local function intListEditor(page, file, f, keyBase, spec)
    if page.list then
        local range = INT_RANGE[dsss.scalarType(f.mt, f.ms)] or {}
        local function array() return assert(spec.find(), "this list moved; reopen the page") end
        page:list{ label = spec.label or "Values", key = keyBase .. "/list", unique = spec.unique,
            options = spec.options and st.map(spec.options), custom = true, min = range[1], max = range[2],
            bind = st.bind(function() return arrayValues(file, array()) end,
                function(values) setValues(file, array(), values) end) }
        return
    end
    -- SaveTinker 0.5.1 and older: rows with a remove action, and an add box.
    local labels = spec.options
    local values = arrayValues(file, f)
    if #values == 0 then page:note("Empty.") end
    for i, v in ipairs(values) do
        local label = labels and labels[v] and (v .. "  " .. labels[v]) or tostring(v)
        page:label{ label = "[" .. (i - 1) .. "]", value = label, key = keyBase .. "/v" .. i,
            actions = { { label = "Remove", run = function() removeValue(file, f, i) end } } }
    end
    local new = page:state(keyBase .. "/new", 0)
    page:int{ label = "New value", bind = new, key = keyBase .. "/newv" }
    page:button{ label = "Add value", key = keyBase .. "/add", run = function()
        for _, v in ipairs(values) do if v == new:get() then error("already in the list") end end
        addValue(file, f, new:get())
    end }
end

local function scalarBind(file, voff, t, size)
    local ft = dsss.scalarType(t, size)
    if not ft then return nil end
    return file:field(voff, ft)
end

local function valueWidget(page, file, spec, t, size, voff, strNode, f, index)
    if t == T.STRING then
        spec.bind = stringBind(file, f, index)
        spec.max_length = spec.max_length or math.max(64, utf8.len(strNode.text) or 0)
        page:text(spec)
        return
    end
    local bind = scalarBind(file, voff, t, size)
    if not bind then
        spec.value = st.hex(file:bytes(voff, math.min(size, 32))) .. (size > 32 and "..." or "")
        spec.help = spec.help or (size .. "-byte struct, shown as raw bytes")
        page:label(spec)
        return
    end
    spec.bind = bind
    if t == T.BOOL then
        page:toggle(spec)
    elseif t == T.F32 or t == T.F64 then
        page:float(spec)
    else
        if t == T.STRUCT then spec.format = "hex" end
        page:int(spec)
    end
end

local function fieldWidget(page, file, f, label, extra)
    local spec = { label = label or fieldName(f.name), key = "f" .. tostring(extra and extra.key or f.at) }
    if extra then for k, v in pairs(extra) do if k ~= "key" then spec[k] = v end end end
    valueWidget(page, file, spec, f.t, f.size, f.voff, f, f)
end

-- Tree browser

local PAGE = 150
local fillClass

local function itemTitle(c, i)
    return "[" .. (i - 1) .. "] " .. typeName(c.type)
end

local function fillArray(page, file, f, keyBase)
    if isIntArray(f) and #f.items <= PAGE then
        page:page({ title = "Add or remove values", key = keyBase .. "/edit" }, function(p)
            local at = f.at
            intListEditor(p, file, f, keyBase, { find = function() return findAt(tree(file), at) end })
        end)
    end
    if #f.items == 0 then page:note("Empty list.") return end
    local function rows(sub, first, last)
        for i = first, last do
            local item = f.items[i]
            if f.kind2 == 1 then
                local title = itemTitle(item, i)
                local idField = item.fields[1]
                if idField and idField.voff and idField.size and idField.size <= 4 and idField.t ~= T.STRUCT then
                    local ft = dsss.scalarType(idField.t, idField.size)
                    if ft and ft ~= "f32" then
                        title = title .. "  (" .. fieldName(idField.name) .. " " .. file:get(idField.voff, ft) .. ")"
                    end
                end
                sub:page({ title = title, key = keyBase .. "/" .. i }, function(p)
                    fillClass(p, file, item, keyBase .. "/" .. i)
                end)
            else
                local spec = { label = "[" .. (i - 1) .. "]", key = keyBase .. "/" .. i }
                valueWidget(sub, file, spec, item.t, item.size, item.voff, item, f, f.mt == T.STRING and i or nil)
            end
        end
    end
    if #f.items <= PAGE then return rows(page, 1, #f.items) end
    for first = 1, #f.items, PAGE do
        local last = math.min(first + PAGE - 1, #f.items)
        page:page({ title = string.format("Items %d to %d", first - 1, last - 1), key = keyBase .. "#" .. first },
            function(sub) rows(sub, first, last) end)
    end
end

function fillClass(page, file, c, keyBase)
    if #c.fields == 0 then page:note("No fields.") return end
    for i, f in ipairs(c.fields) do
        local key = keyBase .. "." .. i
        local name = fieldName(f.name)
        if f.t == T.CLASS then
            page:page({ title = name .. "  (" .. typeName(f.class.type) .. ")", key = key },
                function(p) fillClass(p, file, f.class, key) end)
        elseif f.t == T.ARRAY then
            local what = f.kind2 == 1 and "items" or (dsss.TYPE_NAMES[f.mt] or "?") .. " values"
            page:page({ title = name .. "  (" .. #f.items .. " " .. what .. ")", key = key },
                function(p) fillArray(p, file, f, key) end)
        else
            fieldWidget(page, file, f, name, { key = key,
                help = (dsss.TYPE_NAMES[f.t] or "?") .. (f.size and (" " .. f.size .. " bytes") or "") ..
                       string.format(" at 0x%X", f.voff or f.at) })
        end
    end
end

local function browse(page, save)
    for _, info in ipairs(FILES) do
        if save:has(info.name) then
            local file = save:file(info.name)
            page:page({ title = info.title .. "  (" .. info.name .. ")", key = "browse-" .. info.name }, function(p)
                local root, err = tree(file)
                if not root then p:warning(err) return end
                for i, r in ipairs(root.roots) do
                    p:page({ title = typeName(r.class.type), key = info.name .. ":" .. i }, function(sub)
                        fillClass(sub, file, r.class, info.name .. ":" .. i)
                    end)
                end
            end)
        end
    end
end

-- Curated pages

local function listItem(root, typeName_)
    for _, r in ipairs(root.roots) do
        local list = dsss.field(r.class, "List")
        local hit = list and dsss.itemOfType(list, typeName_)
        if hit then return hit end
    end
    return nil
end

local function wtPart(wt, typeName_)
    return wt and dsss.itemOfType(dsss.field(wt, "PlayerSaveDataList"), typeName_)
end

local function intField(page, file, c, name, label, extra)
    local f = dsss.field(c, name)
    if f and f.voff then
        fieldWidget(page, file, f, label, extra)
        return f
    end
end

local function profile(page, file, root)
    local sys = listItem(root, "app.SystemSaveData")
    if not sys then page:warning("System data not found in this save.") return end
    local name = dsss.field(sys, "PlayerName")
    if name then
        fieldWidget(page, file, name, "Fighter name", { max_length = 16,
            help = "Name shown in Fighting Ground and Battle Hub. Changing the length re-encodes the file." })
    end
    intField(page, file, sys, "CreatedPlayer", "Avatar created")
    intField(page, file, sys, "FirstStarted_FG", "Fighting Ground started")
    intField(page, file, sys, "VolumeValue", "Commentary volume", { max = 100 })
    intField(page, file, sys, "IsCommentatorEnable", "Commentary on")
    intField(page, file, sys, "IsSubtitlesEnable", "Subtitles")
    local gv = dsss.field(sys, "GameVersion")
    if gv and gv.size == 12 then
        local a, b, c = string.unpack("<I4I4I4", file:bytes(gv.voff, 12))
        page:label{ label = "Save version", value = a .. "." .. b .. "." .. c, help = "GameVersion field of the system data" }
    end
    page:page({ title = "All system settings", key = "sys-all" }, function(p) fillClass(p, file, sys, "sys") end)
end

local WALLETS = { [1] = "Zenny (wallet 1)", [2] = "Wallet 2" }

local function worldTour(page, file, root)
    local wt = listItem(root, "app.worldtour.WTPlayerDataSaveData")
    if not wt then page:warning("World Tour data not found in this save.") return end

    local general = wtPart(wt, "app.worldtour.WTPlayerDataGeneralSaveData")
    if general then
        local played = dsss.field(general, "mIsPlayedWT")
        if played and file:u8(played.voff) == 0 then
            page:note("World Tour has not been started in this save. Values here may be reset when it is.")
        end
    end

    local wallet = wtPart(wt, "app.worldtour.WTPlayerDataWalletSaveData")
    page:section({ title = "Money", key = "wt-money" }, function(s)
        local list = wallet and dsss.field(wallet, "WalletList")
        if not list or #list.items == 0 then s:note("No wallets yet.") return end
        for i, w in ipairs(list.items) do
            local id = dsss.field(w, "WalletId")
            local num = dsss.field(w, "Num")
            if id and num then
                local idv = file:u32(id.voff)
                fieldWidget(s, file, num, WALLETS[idv] or ("Wallet " .. idv), { key = "wallet" .. i, max = 99999999,
                    help = "WalletList entry with WalletId " .. idv .. ". Wallet 1 starts at 1000, like Zenny.",
                    actions = { { label = "Set 9,999,999", run = function() file:set(num.voff, "u32", 9999999) end } } })
            end
        end
    end)

    local status = wtPart(wt, "app.worldtour.WTPlayerDataStatusSaveData")
    if status then
        page:section({ title = "Avatar status", key = "wt-status" }, function(s)
            intField(s, file, status, "Exp", "Experience")
            intField(s, file, status, "Hp", "HP")
            intField(s, file, status, "FocusGauge", "Drive gauge")
            intField(s, file, status, "SAGauge", "Super Art gauge")
        end)
    end

    if general then
        page:section({ title = "Progress", key = "wt-progress", collapsed = true }, function(s)
            intField(s, file, general, "mIsPlayedWT", "Started World Tour")
            intField(s, file, general, "mIsEditedWT", "Avatar edited")
            intField(s, file, general, "mPlayTime", "Play time", { help = "Raw S64 value" })
        end)
    end

    local items = wtPart(wt, "app.worldtour.WTPlayerDataItemSaveData")
    page:page({ title = "Items", key = "wt-items" }, function(p)
        local storages = items and dsss.field(items, "ItemStorageList")
        if not storages or #storages.items == 0 then p:note("No items.") return end
        for si, storage in ipairs(storages.items) do
            local st_ = dsss.field(storage, "StorageType")
            local list = dsss.field(storage, "ItemList")
            local title = "Storage " .. (st_ and file:get(st_.voff, dsss.scalarType(st_.t, st_.size)) or si)
            p:section({ title = title .. "  (" .. (list and #list.items or 0) .. " items)", key = "storage" .. si }, function(s)
                if not list then return end
                for ii, item in ipairs(list.items) do
                    local id = dsss.field(item, "ItemId")
                    local num = dsss.field(item, "Num")
                    if id and num then
                        local idv = file:u32(id.voff)
                        fieldWidget(s, file, num, "Item " .. idv, { key = "item" .. si .. "-" .. ii,
                            help = "Count of item " .. idv, max = 999 })
                    end
                end
            end)
        end
    end)

    local masters = wtPart(wt, "app.worldtour.WTPlayerDataMasterSaveData")
    page:page({ title = "Masters", key = "wt-masters" }, function(p)
        local list = masters and dsss.field(masters, "MasterParamList")
        if not list or #list.items == 0 then p:note("No masters met yet.") return end
        for i, m in ipairs(list.items) do
            local id = dsss.field(m, "MasterId")
            p:section({ title = "Master " .. (id and file:u32(id.voff) or i), key = "master" .. i }, function(s)
                intField(s, file, m, "IsEncount", "Met")
                intField(s, file, m, "IsEntry", "Joined")
                intField(s, file, m, "IsExpert", "Expert")
                intField(s, file, m, "Favorite", "Bond", { help = "Favorite value" })
                intField(s, file, m, "AssistLevel", "Assist level")
                intField(s, file, m, "AssistCount", "Assist count")
            end)
        end
    end)

    local styles = wtPart(wt, "app.worldtour.WTPlayerDataStyleSaveData")
    page:page({ title = "Styles", key = "wt-styles" }, function(p)
        local list = styles and dsss.field(styles, "StyleList")
        if not list or #list.items == 0 then p:note("No styles.") return end
        for i, sty in ipairs(list.items) do
            local id = dsss.field(sty, "StyleId")
            local status_ = dsss.path(sty, "Status")
            p:section({ title = "Style " .. (id and file:u32(id.voff) or i), key = "style" .. i }, function(s)
                if status_ then
                    intField(s, file, status_, "StyleExp", "Style experience")
                    intField(s, file, status_, "AdditionalStyleExp", "Additional experience")
                end
            end)
        end
    end)

    page:page({ title = "All World Tour data", key = "wt-all" }, function(p) fillClass(p, file, wt, "wt") end)
end

local function avatar(page, file, root)
    local wt = listItem(root, "app.worldtour.WTPlayerDataSaveData")
    local edit = wt and wtPart(wt, "app.worldtour.WTPlayerDataEditSaveData")
    local data = edit and dsss.path(edit, "EditData")
    if not data then page:warning("Avatar data not found.") return end
    page:note("Character creator values. Out-of-range values can break the avatar; keep a backup.")
    for _, n in ipairs({ "gender", "BodyHeight", "SittingHeight", "HairType", "BeardType", "HairLength", "SkinDetail" }) do
        intField(page, file, data, n, n)
    end
    page:page({ title = "All avatar values", key = "avatar-all" }, function(p) fillClass(p, file, data, "avatar") end)
end

local FIGHTERS = {
    [1] = "Ryu", [2] = "Luke", [3] = "Kimberly", [4] = "Chun-Li", [5] = "Manon", [6] = "Zangief", [7] = "JP",
    [8] = "Dhalsim", [9] = "Cammy", [10] = "Ken", [11] = "Dee Jay", [12] = "Lily", [13] = "A.K.I.", [14] = "Rashid",
    [15] = "Blanka", [16] = "Juri", [17] = "Marisa", [18] = "Guile", [19] = "Ed", [20] = "E. Honda", [21] = "Jamie",
    [22] = "Akuma", [25] = "Sagat", [26] = "M. Bison", [27] = "Terry", [28] = "Mai", [29] = "Elena", [30] = "C. Viper",
    [31] = "Alex", [32] = "Ingrid", [33] = "Yasmine", [34] = "Arjun",
}

local UNLOCK_LISTS = {
    { "CharacterList", "Characters", "Fighter ids unlocked through the game itself. Purchased DLC fighters are "
        .. "owned through the eShop, not this list. A Steam save with a fighter unlocked had 34 (Arjun) here.",
        fighters = true },
    { "DlcCharacterList", "DLC characters", fighters = true },
    { "ColorList", "Colors" }, { "DlcColorList", "DLC colors" },
    { "CostumeList", "Costumes" }, { "DlcCostumeList", "DLC costumes" },
    { "StageList", "Stages" }, { "DlcStageList", "DLC stages" },
    { "CameraFrameList", "Camera frames" }, { "StampList", "Stamps" },
    { "NewChallengerImageList", "New challenger images" }, { "NewChallengerEffectList", "New challenger effects" },
}

-- Every fighter id the save knows: each fighter has a settings entry (MatchingFighterSetting and friends).
local roster = {}
function rosterIds(file, root)
    if roster.root == root then return roster.ids end
    local seen, ids = {}, {}
    local want = dsss.hash("FighterId")
    local function walk(c)
        for _, f in ipairs(c.fields) do
            if f.name == want and f.t == T.U32 and f.voff then
                local v = file:u32(f.voff)
                if not seen[v] and v > 0 and v < 1000 then seen[v] = true; ids[#ids + 1] = v end
            elseif f.t == T.CLASS and f.class then walk(f.class)
            elseif f.t == T.ARRAY and f.kind2 == 1 then
                for _, item in ipairs(f.items) do if item.fields then walk(item) end end
            end
        end
    end
    local sys = listItem(root, "app.SystemSaveData")
    if sys then walk(sys) end
    table.sort(ids)
    roster = { root = root, ids = ids }
    return ids
end

function idRanges(ids)
    local out, i = {}, 1
    while i <= #ids do
        local j = i
        while j < #ids and ids[j + 1] == ids[j] + 1 do j = j + 1 end
        out[#out + 1] = (i == j) and tostring(ids[i]) or (ids[i] .. "-" .. ids[j])
        i = j + 1
    end
    return table.concat(out, ", ")
end

local function unlocks(page, file, root)
    local sys = listItem(root, "app.SystemSaveData")
    if not sys then page:warning("System data not found in this save.") return end
    page:note("Lists of unlocked ids. Adding an id the game does not know may be ignored or removed by the game. Keep a backup.")
    local roster = rosterIds(file, root)
    local chars = dsss.field(sys, "CharacterList")
    if chars and #roster > 0 then
        page:label{ label = "Fighters in this save", key = "roster", value = #roster .. "  (ids " .. idRanges(roster) .. ")" }
        page:note("Fighters you bought as DLC are tied to your account's purchases, not to the save: a Steam save that "
            .. "owns Akuma has no entry for him in any list. Adding ids here can't unlock paid fighters.")
        page:button{ label = "Add all fighters to the character list", key = "unl-allchars", run = function()
            local added = addValues(file, chars, roster)
            return added .. " added"
        end }
    end
    for _, entry in ipairs(UNLOCK_LISTS) do
        local f = dsss.field(sys, entry[1])
        if f and f.t == T.ARRAY and isIntArray(f) then
            page:page({ title = entry[2] .. "  (" .. #f.items .. ")", key = "unl-" .. entry[1] }, function(p)
                if entry[3] then p:note(entry[3]) end
                intListEditor(p, file, f, "unl-" .. entry[1], {
                    label = entry[2], unique = true, options = entry.fighters and FIGHTERS,
                    find = function()
                        local data = listItem(tree(file), "app.SystemSaveData")
                        return data and dsss.field(data, entry[1])
                    end,
                })
            end)
        end
    end
end

local function info(page, save)
    page:note("Each section ends with 'Version' and 'Hash' fields. The Hash values are the same in a Switch save and "
        .. "a Steam save with different contents, so they are fixed ids, not checksums. The file checksum is fixed on save.")
    for _, f in ipairs(FILES) do
        if save:has(f.name) then
            local file = save:file(f.name)
            local root, err = tree(file)
            page:section({ title = f.name, key = "info-" .. f.name }, function(s)
                s:label{ label = "Size", value = file:size() .. " bytes", key = "size" }
                if not root then s:warning(err) return end
                local calc, stored = dsss.checksum(file)
                s:label{ label = "Checksum", key = "sum", value = string.format("%08X (%s)", stored, calc == stored and "ok" or "fixed on save") }
                s:label{ label = "Sections", key = "sections", value = tostring(#root.roots) }
            end)
        end
    end
end

-- Entry points

function detect(save)
    if not save:has(MAIN) then return false, "No " .. MAIN .. " in this save." end
    local file = save:file(MAIN)
    if file:size() < 16 or file:bytes(0, 4) ~= "DSSS" then return false, MAIN .. " is not a DSSS save." end
    local root, err = tree(file)
    if not root then return false, err end
    return true
end

function before_save(save)
    for _, f in ipairs(FILES) do
        if save:has(f.name) then
            local file = save:file(f.name)
            if file:size() >= 16 and file:bytes(0, 4) == "DSSS" then dsss.fixChecksum(file) end
        end
    end
end

function build(ui, save)
    if not save:has(MAIN) then
        ui:page("Info", function(p)
            p:warning("This save has no " .. MAIN .. ". Open the save that has it to edit your profile and unlocks.")
            local names = {}
            for _, f in ipairs(save:files()) do names[#names + 1] = type(f) == "string" and f or (type(f) == "table" and (f.name or f.path)) or (type(f) == "userdata" and f:name()) or tostring(f) end
            p:note("Files in this save: " .. (#names > 0 and table.concat(names, ", ") or "none"))
        end)
        for _, f in ipairs(FILES) do
            if f.name ~= MAIN and save:has(f.name) then
                ui:page("Browse", function(p) browse(p, save) end)
                break
            end
        end
        return
    end
    local file = save:file(MAIN)
    local root, err = tree(file)
    if not root then
        ui:page("Error", function(p) p:warning(err) end)
        return
    end
    ui:page("Profile", function(p) profile(p, file, root) end)
    ui:page("World Tour", function(p) worldTour(p, file, root) end)
    ui:page("Unlocks", function(p) unlocks(p, file, root) end)
    ui:page("Avatar", function(p) avatar(p, file, root) end)
    ui:page("Browse", function(p) browse(p, save) end)
    ui:page("Info", function(p) info(p, save) end)
end
