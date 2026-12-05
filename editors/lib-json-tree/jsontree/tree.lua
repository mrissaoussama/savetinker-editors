-- Shows a JSON document as pages of fields. The document comes from a source:
--   text()                 the current JSON text
--   replace(start, stop, s) puts `s` in place of bytes start..stop (1-based, inclusive)
-- so the same screens work for plain JSON files and for JSON hidden inside compressed or encrypted saves.
local scan = require("jsontree.scan")

local tree = {}

local PAGE = 200

local Doc = {}
Doc.__index = Doc

function tree.document(source)
    return setmetatable({ source = source }, Doc)
end

-- A plain JSON file, edited in place byte for byte.
function tree.file(file)
    return tree.document({
        text = function() return file:content() end,
        replace = function(start, stop, text) file:splice(start - 1, stop - start + 1, text) end,
    })
end

-- Parsed once per text: the screen is rebuilt after every change.
function Doc:root()
    local text = self.source.text()
    if self.text ~= text then
        local root, reason = scan.parse(text)
        self.text, self.tree, self.reason = text, root, reason
    end
    return self.tree, self.reason
end

function Doc:find(path)
    local root = self:root()
    return root and scan.find(root, path)
end

-- Reads the value through `path` every time, so undo, reset and the change list always see the save as it is.
function Doc:bind(path, fallback)
    return st.bind(function()
        local node = self:find(path)
        if not node or node.value == nil then return fallback end
        return node.value
    end, function(value)
        local node = self:find(path)
        if not node then error("this value is no longer in the save") end
        self.source.replace(node.start, node.stop, scan.encode(node, value))
    end)
end

-- Adds `key: valueText` at the end of the object at `path`.
function Doc:insert(path, key, valueText)
    local node = self:find(path)
    if not node or node.kind ~= "object" then error("cannot add here") end
    local entry = st.json.encode(tostring(key)) .. ":" .. valueText
    if #node.children > 0 then entry = "," .. entry end
    self.source.replace(node.stop, node.stop - 1, entry)
end

local function childPath(path, key)
    local copy = { table.unpack(path) }
    copy[#copy + 1] = key
    return copy
end

local function label(key)
    return type(key) == "number" and "[" .. key .. "]" or key
end

local function describe(node)
    local count = #node.children
    return node.kind == "array" and count .. " items" or count .. " fields"
end

local fill

local function widget(doc, page, key, path, node, options)
    local id = table.concat(path, "/")
    local name = options.label and options.label(key, node, path) or label(key)
    if node.kind == "object" or node.kind == "array" then
        page:page({ title = name .. "  (" .. describe(node) .. ")", key = id }, function(sub)
            fill(doc, sub, path, doc:find(path) or node, options)
        end)
    elseif node.kind == "bool" then
        page:toggle{ label = name, key = id, bind = doc:bind(path, false) }
    elseif node.kind == "number" then
        local spec = { label = name, key = id, bind = doc:bind(path, 0) }
        if node.float then page:float(spec) else page:int(spec) end
    elseif node.kind == "bignum" then
        page:text{ label = name, key = id, bind = doc:bind(path, "0"), max_length = 40, help = "Whole number too large for the number field" }
    elseif node.kind == "string" then
        page:text{ label = name, key = id, bind = doc:bind(path, ""), max_length = math.max(256, #node.value * 2) }
    elseif node.kind == "binary" then
        page:label{ label = name, key = id, value = node.value, help = "Not valid UTF-8 text, shown as stored" }
    else
        page:label{ label = name, key = id, value = "null" }
    end
end

local function rows(doc, page, path, node, first, last, options)
    for i = first, last do
        local child = node.children[i]
        widget(doc, page, child.key, childPath(path, child.key), child.node, options)
    end
end

-- Lists every child of `node`; long lists are split into pages of 200 so nothing is left out.
function fill(doc, page, path, node, options)
    options = options or {}
    local count = #node.children
    if count == 0 then page:note("Empty.") return end
    if count <= PAGE then return rows(doc, page, path, node, 1, count, options) end
    for first = 1, count, PAGE do
        local last = math.min(first + PAGE - 1, count)
        page:page({ title = string.format("%s %d to %d", node.kind == "array" and "Items" or "Fields", first, last),
                    key = table.concat(path, "/") .. "#" .. first }, function(sub)
            local fresh = doc:find(path) or node
            rows(doc, sub, path, fresh, first, math.min(last, #fresh.children), options)
        end)
    end
end

-- options.label(key, node, path) can rename rows.
function Doc:fill(page, path, options)
    path = path or {}
    local node = self:find(path)
    if not node then
        local _, reason = self:root()
        page:warning(reason or "this part of the save is gone")
        return
    end
    fill(self, page, path, node, options)
end

tree.scan = scan
return tree
