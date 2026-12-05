-- Godot binary variants, as written by FileAccess.store_var (a 32-bit length, then the value) or
-- var_to_bytes. Godot 3 and 4 number their types differently; both are tried. Values are rewritten in
-- place, and the length in front of each stored value is updated when text changes size.
-- Encrypted files (FileAccess.open_encrypted) are not supported.
local splice = require("formats.splice")

local godot = {}

local FLAG_64 = 1 << 16

-- Per version: type number -> shape.
local function table4()
    return {
        [0] = "nil", [1] = "bool", [2] = "int", [3] = "float", [4] = "string", [5] = { "Vector2", "f", 2 }, [6] = { "Vector2i", "i", 2 },
        [7] = { "Rect2", "f", 4 }, [8] = { "Rect2i", "i", 4 }, [9] = { "Vector3", "f", 3 }, [10] = { "Vector3i", "i", 3 },
        [11] = { "Transform2D", "f", 6 }, [12] = { "Vector4", "f", 4 }, [13] = { "Vector4i", "i", 4 }, [14] = { "Plane", "f", 4 },
        [15] = { "Quaternion", "f", 4 }, [16] = { "AABB", "f", 6 }, [17] = { "Basis", "f", 9 }, [18] = { "Transform3D", "f", 12 },
        [19] = { "Projection", "f", 16 }, [20] = { "Color", "c", 4 }, [21] = "string", [23] = "rid", [27] = "dict", [28] = "array",
        [29] = "bytes", [30] = { "PackedInt32Array", "i", 1, true }, [31] = { "PackedInt64Array", "l", 1, true },
        [32] = { "PackedFloat32Array", "c", 1, true }, [33] = { "PackedFloat64Array", "d", 1, true }, [34] = "strings",
        [35] = { "PackedVector2Array", "c", 2, true }, [36] = { "PackedVector3Array", "c", 3, true }, [37] = { "PackedColorArray", "c", 4, true },
        [38] = { "PackedVector4Array", "c", 4, true },
    }
end

local function table3()
    return {
        [0] = "nil", [1] = "bool", [2] = "int", [3] = "float", [4] = "string", [5] = { "Vector2", "f", 2 }, [6] = { "Rect2", "f", 4 },
        [7] = { "Vector3", "f", 3 }, [8] = { "Transform2D", "f", 6 }, [9] = { "Plane", "f", 4 }, [10] = { "Quat", "f", 4 },
        [11] = { "AABB", "f", 6 }, [12] = { "Basis", "f", 9 }, [13] = { "Transform", "f", 12 }, [14] = { "Color", "c", 4 },
        [16] = "rid", [18] = "dict", [19] = "array", [20] = "bytes", [21] = { "PoolIntArray", "i", 1, true },
        [22] = { "PoolRealArray", "c", 1, true }, [23] = "strings", [24] = { "PoolVector2Array", "c", 2, true },
        [25] = { "PoolVector3Array", "c", 3, true }, [26] = { "PoolColorArray", "c", 4, true },
    }
end

local AXES = { "x", "y", "z", "w" }

local function pad(n) return (4 - n % 4) % 4 end

local function encodeString(v) return string.pack("<I4", #v) .. v .. string.rep("\0", pad(#v)) end

local Reader = {}
Reader.__index = Reader

function Reader:need(n) if self.pos + n - 1 > self.last then error("unexpected end of data") end end
function Reader:unpack(format, n)
    self:need(n)
    local v = string.unpack(format, self.data, self.pos)
    self.pos = self.pos + n
    return v
end

function Reader:number(kind, wide, key)
    local start = self.pos
    local format, size, nodeKind
    if kind == "i" then format, size, nodeKind = "<i4", 4, "int"
    elseif kind == "l" then format, size, nodeKind = "<i8", 8, "int"
    elseif kind == "d" then format, size, nodeKind = "<d", 8, "float"
    elseif kind == "c" then format, size, nodeKind = "<f", 4, "float"
    else format, size, nodeKind = wide and "<d" or "<f", wide and 8 or 4, "float" end
    local value = self:unpack(format, size)
    return { kind = nodeKind, key = key, value = value, start = start, stop = self.pos - 1,
             write = function(v) return string.pack(format, nodeKind == "float" and v + 0.0 or v) end }
end

function Reader:string(key)
    local start = self.pos
    local n = self:unpack("<I4", 4)
    self:need(n + pad(n))
    local text = self.data:sub(self.pos, self.pos + n - 1)
    self.pos = self.pos + n + pad(n)
    return { kind = "string", key = key, value = text, start = start, stop = self.pos - 1, write = encodeString }
end

function Reader:value(depth, key)
    if depth > 128 then error("nested too deeply") end
    local start = self.pos
    local header = self:unpack("<I4", 4)
    local typeId, flags = header & 0xFF, header & 0xFFFF0000
    local shape = self.types[typeId] or error("type " .. typeId .. " is not supported")
    local wide = flags & FLAG_64 ~= 0
    if shape == "nil" then return { kind = "null", key = key } end
    if shape == "bool" then
        local node = { kind = "bool", key = key, start = self.pos }
        node.value = self:unpack("<I4", 4) ~= 0
        node.stop = self.pos - 1
        node.write = function(v) return string.pack("<I4", v and 1 or 0) end
        return node
    end
    if shape == "int" then return self:number(wide and "l" or "i", false, key) end
    if shape == "float" then return self:number("f", wide, key) end
    if shape == "string" then return self:string(key) end
    if shape == "rid" then self:unpack("<I8", 8) return { kind = "string", key = key, value = "RID", readonly = true } end
    if shape == "bytes" then
        local n = self:unpack("<I4", 4)
        self:need(n + pad(n))
        local bytes = self.data:sub(self.pos, self.pos + n - 1)
        self.pos = self.pos + n + pad(n)
        return { kind = "bytes", key = key, value = bytes, readonly = true }
    end
    if shape == "strings" then
        local node = { kind = "list", key = key, type = "PackedStringArray", children = {} }
        for i = 1, self:unpack("<I4", 4) do node.children[i] = self:string(i - 1) end
        return node
    end
    if shape == "dict" then
        if flags ~= 0 then error("typed dictionaries are not supported") end
        local count = self:unpack("<I4", 4) & 0x7FFFFFFF
        local node = { kind = "map", key = key, type = "Dictionary", children = {} }
        for i = 1, count do
            local k = self:value(depth + 1)
            local label = k.value ~= nil and tostring(k.value) or (k.type or k.kind)
            node.children[i] = self:value(depth + 1, label)
        end
        return node
    end
    if shape == "array" then
        local typed = (flags >> 16) & 3
        if typed == 1 then self:unpack("<I4", 4) elseif typed >= 2 then self:string() end
        local count = self:unpack("<I4", 4) & 0x7FFFFFFF
        local node = { kind = "list", key = key, type = "Array", children = {} }
        for i = 1, count do node.children[i] = self:value(depth + 1, i - 1) end
        return node
    end
    -- Vectors, colours and packed arrays of them.
    local name, kind, parts, packed = shape[1], shape[2], shape[3], shape[4]
    local function group(groupKey)
        if parts == 1 then return self:number(kind, wide, groupKey) end
        local node = { kind = "map", key = groupKey, type = name:gsub("Packed", ""):gsub("Pool", ""):gsub("Array$", ""), children = {} }
        for i = 1, parts do
            local axis = parts <= 4 and (name:find("Color") and ({ "r", "g", "b", "a" })[i] or AXES[i]) or tostring(i - 1)
            node.children[i] = self:number(kind, wide, axis)
        end
        return node
    end
    if packed then
        local node = { kind = "list", key = key, type = name, children = {} }
        for i = 1, self:unpack("<I4", 4) do node.children[i] = group(i - 1) end
        return node
    end
    local node = group(key)
    node.type = name
    return node
end

local function parseAll(raw, types, prefixed)
    local reader = setmetatable({ data = raw, pos = 1, last = #raw, types = types }, Reader)
    local values, lengths = {}, {}
    while reader.pos <= #raw do
        if prefixed then
            local at = reader.pos
            local length = reader:unpack("<I4", 4)
            if length == 0 or reader.pos + length - 1 > #raw then error("bad length") end
            lengths[#lengths + 1] = { at = at, first = reader.pos, last = reader.pos + length - 1 }
            local stop = reader.pos + length
            reader.last = stop - 1
            values[#values + 1] = reader:value(0, #values)
            if reader.pos ~= stop then error("value does not fill its length") end
            reader.last = #raw
        else
            values[#values + 1] = reader:value(0, #values)
            if reader.pos <= #raw then error("data after the value") end
        end
    end
    return values, lengths
end

function godot.decode(raw)
    if #raw < 8 then return nil, "too short" end
    for _, attempt in ipairs({ { table4(), true, "Godot 4" }, { table3(), true, "Godot 3" }, { table4(), false, "Godot 4" }, { table3(), false, "Godot 3" } }) do
        local ok, values, lengths = pcall(parseAll, raw, attempt[1], attempt[2])
        if ok and #values > 0 and (values[1].kind == "map" or values[1].kind == "list") and #values[1].children > 0 then
            local root = #values == 1 and values[1] or { kind = "list", type = "values", children = values }
            root.lengths, root.version = lengths, attempt[3]
            return root
        end
    end
    return nil, "not Godot store_var data"
end

function godot.encode(root, raw)
    return splice.apply(root, raw, function(data, at, delta)
        for _, length in ipairs(root.lengths or {}) do
            if at >= length.first and at <= length.last then
                local value = string.unpack("<I4", data, length.at) + delta
                return data:sub(1, length.at - 1) .. string.pack("<I4", value) .. data:sub(length.at + 4)
            end
        end
        return data
    end)
end

return godot
