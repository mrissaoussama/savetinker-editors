-- Shows a decoded save as pages of fields and writes edits back through a model.
--
-- A node is a table:
--   kind      "map", "list", "int", "float", "string", "bool", "null", "bytes" or "bignum"
--   key       what the row is called (a string or a number)
--   value     for scalars
--   children  for "map" and "list"
--   readonly  true for values the codec cannot write back
--   help      optional text shown when the row is focused
--
-- A model has root() -> node or nil, reason; and set(path, value), where path lists child indexes.
local treeview = {}

local PAGE = 200

function treeview.find(root, path)
    local node = root
    for _, index in ipairs(path) do
        node = node and node.children and node.children[index]
    end
    return node
end

local function childPath(path, index)
    local copy = { table.unpack(path) }
    copy[#copy + 1] = index
    return copy
end

local function keyText(key, index)
    if key == nil then return "[" .. (index - 1) .. "]" end
    if type(key) == "number" then return "[" .. key .. "]" end
    return tostring(key)
end

local function bind(model, path, fallback)
    return st.bind(function()
        local root = model.root()
        local node = root and treeview.find(root, path)
        if not node or node.value == nil then return fallback end
        return node.value
    end, function(value) model.set(path, value) end)
end

local fill

local function widget(page, model, path, node, index)
    local id = table.concat(path, "/")
    local name = keyText(node.key, index)
    if node.kind == "map" or node.kind == "list" then
        local count = #(node.children or {})
        local detail = node.type and (node.type .. ", ") or ""
        page:page({ title = name .. "  (" .. detail .. count .. (node.kind == "list" and " items" or " fields") .. ")", key = id },
            function(sub) fill(sub, model, path) end)
        return
    end
    local spec = { label = name, key = id, help = node.help, readonly = node.readonly }
    if node.kind == "bool" then
        spec.bind = bind(model, path, false)
        page:toggle(spec)
    elseif node.kind == "int" then
        spec.bind, spec.min, spec.max = bind(model, path, 0), node.min, node.max
        page:int(spec)
    elseif node.kind == "float" then
        spec.bind = bind(model, path, 0.0)
        page:float(spec)
    elseif node.kind == "string" or node.kind == "bignum" then
        spec.bind = bind(model, path, "")
        spec.max_length = node.max_length or math.max(256, #tostring(node.value or "") * 2)
        page:text(spec)
    elseif node.kind == "bytes" then
        local value = node.value or ""
        page:label{ label = name, key = id, help = node.help,
                    value = #value <= 16 and st.hex(value) or (st.hex(value:sub(1, 16)) .. "... (" .. #value .. " bytes)") }
    else
        page:label{ label = name, key = id, value = node.kind == "null" and "null" or tostring(node.value) }
    end
end

local function rows(page, model, path, node, first, last)
    for i = first, last do widget(page, model, childPath(path, i), node.children[i], i) end
end

-- Every child of the node at `path`; long lists are split into pages of 200 so nothing is left out.
function fill(page, model, path)
    local root, reason = model.root()
    if not root then
        page:warning(reason or "cannot read this save")
        return
    end
    local node = treeview.find(root, path)
    if not node then
        page:warning("this part of the save is gone")
        return
    end
    local children = node.children or {}
    if #children == 0 then page:note("Empty.") return end
    if #children <= PAGE then return rows(page, model, path, node, 1, #children) end
    for first = 1, #children, PAGE do
        local last = math.min(first + PAGE - 1, #children)
        page:page({ title = string.format("%s %d to %d", node.kind == "list" and "Items" or "Fields", first, last),
                    key = table.concat(path, "/") .. "#" .. first }, function(sub)
            local fresh = treeview.find(model.root() or {}, path) or node
            rows(sub, model, path, fresh, first, math.min(last, #fresh.children))
        end)
    end
end

function treeview.fill(page, model, path)
    fill(page, model, path or {})
end

-- A model over a save file and a codec { decode(raw) -> node or nil, reason; encode(node, raw) -> raw }.
-- The decoded tree is kept until the file changes; an edit sets the value in a fresh decode and encodes it.
local models = {}

function treeview.model(file, codec, name)
    local key = (name or "") .. "\0" .. file:name()
    local model = models[key]
    if model and model.codec == codec then
        model.file = file
        return model
    end
    model = { file = file, codec = codec }
    function model.root()
        local revision = model.file:revision()
        if model.revision ~= revision then
            local ok, root, reason = pcall(codec.decode, model.file:content())
            if not ok then root, reason = nil, tostring(root) end
            model.tree, model.reason, model.revision = root, reason, revision
        end
        return model.tree, model.reason
    end
    function model.set(path, value)
        local raw = model.file:content()
        local root = assert(codec.decode(raw))
        local node = treeview.find(root, path)
        if not node then error("this value is no longer in the save") end
        if node.readonly then error("this value cannot be changed") end
        if node.kind == "int" then
            value = math.tointeger(value) or error("a whole number is needed")
        elseif node.kind == "float" then
            value = tonumber(value) + 0.0
        elseif node.kind == "bignum" then
            value = tostring(value)
            if not value:match("^-?%d+$") then error("a whole number is needed") end
        end
        node.value = value
        node.changed = true
        model.file:setContent(codec.encode(root, raw))
    end
    models[key] = model
    return model
end

return treeview
