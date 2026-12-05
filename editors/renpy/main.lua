-- Ren'Py saves: a .save file is a zip whose "log" entry is a pickle of (roots, log); roots maps
-- "store.<name>" to each game variable. The persistent file is a zlib-compressed pickle.
local pickle = require("formats.pickle")
local treeview = require("formats.treeview")

local saveCodec = {}

function saveCodec.decode(raw)
    if raw:sub(1, 2) ~= "PK" then return nil, "not a Ren'Py save" end
    local ok, entries = pcall(st.zip.read, raw)
    if not ok then return nil, entries end
    for index, entry in ipairs(entries) do
        if entry.name == "log" then
            local root, reason = pickle.decode(entry.data)
            if not root then return nil, reason end
            root.zip, root.logIndex = entries, index
            return root
        end
    end
    return nil, "the save has no log entry"
end

function saveCodec.encode(root, raw)
    local entries = root.zip
    local log = entries[root.logIndex]
    log.data = pickle.encode(root, log.data)
    return st.zip.write(entries)
end

local persistentCodec = {}

function persistentCodec.decode(raw)
    local ok, data = pcall(st.zlib.decompress, raw)
    if not ok then return nil, "not Ren'Py persistent data" end
    local root, reason = pickle.decode(data)
    if not root then return nil, reason end
    root.plain = data
    return root
end

function persistentCodec.encode(root, raw)
    return st.zlib.compress(pickle.encode(root, root.plain))
end

local function kind(name)
    local base = name:match("[^/]+$"):lower()
    if base:match("%.save$") then return "save" end
    if base == "persistent" then return "persistent" end
end

local function files(save)
    local found = {}
    for _, name in ipairs(save:files()) do
        local which = kind(name)
        if which then
            local file = save:file(name)
            local model = treeview.model(file, which == "save" and saveCodec or persistentCodec, which)
            if model.root() then found[#found + 1] = { name = name, model = model, kind = which } end
        end
    end
    return found
end

function detect(save)
    if #files(save) == 0 then return false, "No Ren'Py save (.save) or persistent file here." end
    return true
end

-- In a save, the first item of the pickled tuple is the roots dict: the store variables.
local function variables(page, model, root)
    local roots = root.children and root.children[1]
    if not roots or roots.kind ~= "map" then return end
    page:page({ title = "Variables", key = "variables" }, function(sub)
        sub:note("Game variables, by name. Ren'Py may warn that the save was made elsewhere; that is expected after editing.")
        local current = model.root()
        local fresh = current and current.children and current.children[1]
        if not fresh then return end
        local order = {}
        for index, child in ipairs(fresh.children) do
            local name = tostring(child.key)
            if name:match("^store%.") and not name:match("^store%._") then order[#order + 1] = { index = index, name = name:sub(7) } end
        end
        table.sort(order, function(a, b) return a.name < b.name end)
        for _, item in ipairs(order) do
            local child = fresh.children[item.index]
            local path = { 1, item.index }
            if child.kind == "map" or child.kind == "list" then
                sub:page({ title = item.name .. "  (" .. (child.type or child.kind) .. ")", key = "v/" .. item.name }, function(inner)
                    treeview.fill(inner, model, path)
                end)
            elseif child.kind == "int" and not child.readonly then
                sub:int{ label = item.name, key = "v/" .. item.name, bind = st.bind(function()
                    local node = treeview.find(model.root(), path)
                    return node and node.value or 0
                end, function(value) model.set(path, value) end) }
            elseif child.kind == "float" and not child.readonly then
                sub:float{ label = item.name, key = "v/" .. item.name, bind = st.bind(function()
                    local node = treeview.find(model.root(), path)
                    return node and node.value or 0
                end, function(value) model.set(path, value) end) }
            elseif child.kind == "bool" and not child.readonly then
                sub:toggle{ label = item.name, key = "v/" .. item.name, bind = st.bind(function()
                    local node = treeview.find(model.root(), path)
                    return node and node.value or false
                end, function(value) model.set(path, value) end) }
            elseif child.kind == "string" and not child.readonly then
                sub:text{ label = item.name, key = "v/" .. item.name, max_length = 512, bind = st.bind(function()
                    local node = treeview.find(model.root(), path)
                    return node and node.value or ""
                end, function(value) model.set(path, value) end) }
            else
                sub:label{ label = item.name, key = "v/" .. item.name, value = child.kind == "null" and "None" or tostring(child.value or child.kind) }
            end
        end
    end)
end

function build(ui, save)
    for _, entry in ipairs(files(save)) do
        ui:page({ title = entry.name, key = entry.name }, function(page)
            local root, reason = entry.model.root()
            if not root then
                page:warning(reason or "cannot read this file")
                return
            end
            if entry.kind == "save" then variables(page, entry.model, root) end
            page:page({ title = "Everything", key = "all" }, function(sub) treeview.fill(sub, entry.model) end)
        end)
    end
end
