-- .NET BinaryFormatter data (MS-NRBF), common in older Unity games' .dat saves. Records hold no
-- byte lengths, so numbers and strings are rewritten in place. Objects show as pages named after
-- their class; references to an object written elsewhere show its id.
local splice = require("formats.splice")

local nrbf = {}

local PRIMITIVE = {
    [1] = { "bool", "<B", 1 }, [2] = { "int", "<B", 1 }, [6] = { "float", "<d", 8 }, [7] = { "int", "<i2", 2 },
    [8] = { "int", "<i4", 4 }, [9] = { "int", "<i8", 8 }, [10] = { "int", "<b", 1 }, [11] = { "float", "<f", 4 },
    [12] = { "int", "<i8", 8 }, [13] = { "int", "<i8", 8 }, [14] = { "int", "<I2", 2 }, [15] = { "int", "<I4", 4 },
    [16] = { "int", "<i8", 8 },
}
local PRIMITIVE_NAMES = { [1] = "Boolean", [2] = "Byte", [3] = "Char", [5] = "Decimal", [6] = "Double", [7] = "Int16", [8] = "Int32",
    [9] = "Int64", [10] = "SByte", [11] = "Single", [12] = "TimeSpan", [13] = "DateTime", [14] = "UInt16", [15] = "UInt32",
    [16] = "UInt64", [18] = "String" }
local RANGES = { [2] = { 0, 255 }, [7] = { -32768, 32767 }, [8] = { -2147483648, 2147483647 }, [10] = { -128, 127 },
    [14] = { 0, 65535 }, [15] = { 0, 4294967295 } }

local function lengthPrefix(n)
    local out = {}
    repeat
        local byte = n & 0x7F
        n = n >> 7
        if n > 0 then byte = byte | 0x80 end
        out[#out + 1] = string.char(byte)
    until n == 0
    return table.concat(out)
end

local Reader = {}
Reader.__index = Reader

function Reader:need(n)
    if self.pos + n - 1 > #self.data then error("unexpected end of data") end
end

function Reader:u8() self:need(1) local v = self.data:byte(self.pos) self.pos = self.pos + 1 return v end
function Reader:i32() self:need(4) local v = string.unpack("<i4", self.data, self.pos) self.pos = self.pos + 4 return v end

function Reader:lps()
    local start = self.pos
    local n, shift = 0, 0
    repeat
        local byte = self:u8()
        n = n | ((byte & 0x7F) << shift)
        shift = shift + 7
        if shift > 35 then error("bad string length") end
    until byte < 0x80
    self:need(n)
    local text = self.data:sub(self.pos, self.pos + n - 1)
    self.pos = self.pos + n
    return text, start, self.pos - 1
end

function Reader:primitive(kind)
    local start = self.pos
    if kind == 18 or kind == 5 then
        local text, first, last = self:lps()
        return { kind = "string", value = text, start = first, stop = last, write = function(v) return lengthPrefix(#v) .. v end,
                 readonly = kind == 5, type = PRIMITIVE_NAMES[kind] }
    end
    if kind == 3 then
        local byte = self.data:byte(self.pos) or 0
        local n = byte < 0x80 and 1 or byte < 0xE0 and 2 or byte < 0xF0 and 3 or 4
        self:need(n)
        self.pos = self.pos + n
        return { kind = "string", value = self.data:sub(start, start + n - 1), start = start, stop = start + n - 1, readonly = true, type = "Char" }
    end
    local spec = PRIMITIVE[kind] or error("unknown primitive type " .. tostring(kind))
    self:need(spec[3])
    local value = string.unpack(spec[2], self.data, self.pos)
    self.pos = self.pos + spec[3]
    local node = { kind = spec[1], value = value, start = start, stop = self.pos - 1, type = PRIMITIVE_NAMES[kind] }
    if spec[1] == "bool" then
        node.value = value ~= 0
        node.write = function(v) return v and "\1" or "\0" end
    else
        node.write = function(v) return string.pack(spec[2], spec[1] == "float" and v + 0.0 or v) end
        if RANGES[kind] then node.min, node.max = RANGES[kind][1], RANGES[kind][2] end
        if kind == 12 or kind == 13 then node.help = kind == 13 and "DateTime ticks" or "TimeSpan ticks" end
    end
    return node
end

function Reader:memberTypes(count)
    local types = {}
    for i = 1, count do types[i] = { binary = self:u8() } end
    for i = 1, count do
        local t = types[i]
        if t.binary == 0 or t.binary == 7 then t.primitive = self:u8()
        elseif t.binary == 3 then t.class = self:lps()
        elseif t.binary == 4 then t.class = self:lps() self:i32() end
    end
    return types
end

function Reader:classInfo()
    local info = { id = self:i32(), name = self:lps(), members = {} }
    local count = self:i32()
    if count < 0 or count > 100000 then error("bad member count") end
    for i = 1, count do info.members[i] = self:lps() end
    return info
end

local function shortName(name)
    return (name:gsub("`%d+%[.*$", ""):match("([^.+]+)$")) or name
end

-- One value of a member or array element; `types` says how it is written, nil means "a record".
function Reader:value(member)
    if member and (member.binary == 0) then return self:primitive(member.primitive) end
    return self:record()
end

function Reader:object(info, types, start)
    local node = { kind = "map", type = shortName(info.name), children = {}, start = start, help = info.name }
    self.objects[info.id] = node
    for i, name in ipairs(info.members) do
        local child = self:value(types and types[i])
        if child.nulls then
            child = { kind = "null" }
        end
        child.key = name:gsub("^<(.-)>k__BackingField$", "%1")
        node.children[#node.children + 1] = child
    end
    return node
end

function Reader:elements(node, count, elementType)
    local i = 0
    while i < count do
        local child = elementType and self:primitive(elementType) or self:record()
        if child.nulls then
            for _ = 1, child.nulls do
                node.children[#node.children + 1] = { kind = "null", key = i }
                i = i + 1
            end
        else
            child.key = i
            node.children[#node.children + 1] = child
            i = i + 1
        end
    end
    return node
end

function Reader:record()
    local start = self.pos
    local kind = self:u8()
    if kind == 0 then
        self.root = self:i32()
        self:i32() self:i32() self:i32()
        return { header = true }
    elseif kind == 12 then
        self:i32() self:lps()
        return self:record()
    elseif kind == 5 or kind == 4 then
        local info = self:classInfo()
        local types = self:memberTypes(#info.members)
        if kind == 5 then self:i32() end
        self.classes[info.id] = { info = info, types = types }
        return self:object(info, types, start)
    elseif kind == 3 or kind == 2 then
        local info = self:classInfo()
        if kind == 3 then self:i32() end
        self.classes[info.id] = { info = info }
        return self:object(info, nil, start)
    elseif kind == 1 then
        local id, metadata = self:i32(), self:i32()
        local class = self.classes[metadata] or error("unknown class " .. metadata)
        local info = { id = id, name = class.info.name, members = class.info.members }
        return self:object(info, class.types, start)
    elseif kind == 6 then
        local id = self:i32()
        local node = self:primitive(18)
        self.objects[id] = node
        return node
    elseif kind == 8 then
        return self:primitive(self:u8())
    elseif kind == 9 then
        local id = self:i32()
        return { kind = "string", value = "reference to object " .. id, readonly = true, ref = id }
    elseif kind == 10 then
        return { kind = "null" }
    elseif kind == 13 then
        return { nulls = self:u8() }
    elseif kind == 14 then
        return { nulls = self:i32() }
    elseif kind == 15 then
        local id, count = self:i32(), self:i32()
        local primitive = self:u8()
        local node = { kind = "list", type = (PRIMITIVE_NAMES[primitive] or "?") .. "[]", children = {} }
        self.objects[id] = node
        return self:elements(node, count, primitive)
    elseif kind == 16 or kind == 17 then
        local id, count = self:i32(), self:i32()
        local node = { kind = "list", type = kind == 17 and "String[]" or "Object[]", children = {} }
        self.objects[id] = node
        return self:elements(node, count)
    elseif kind == 7 then
        local id = self:i32()
        local arrayType = self:u8()
        local rank = self:i32()
        local count = 1
        for _ = 1, rank do count = count * self:i32() end
        if arrayType >= 3 and arrayType <= 5 then for _ = 1, rank do self:i32() end end
        local elementType = self:memberTypes(1)[1]
        local node = { kind = "list", type = "array", children = {} }
        self.objects[id] = node
        return self:elements(node, count, elementType.binary == 0 and elementType.primitive or nil)
    elseif kind == 11 then
        return { finished = true }
    end
    error(string.format("record type %d is not supported", kind))
end

function nrbf.decode(raw)
    -- The header record: type 0, root id, header id, major version 1, minor version 0.
    if #raw < 17 or raw:byte(1) ~= 0 or string.unpack("<i4", raw, 10) ~= 1 or string.unpack("<i4", raw, 14) ~= 0 then
        return nil, "not BinaryFormatter data"
    end
    local reader = setmetatable({ data = raw, pos = 1, classes = {}, objects = {} }, Reader)
    local ok, result = pcall(function()
        local top = {}
        while true do
            local node = reader:record()
            if node.finished then break end
            if not node.header and not node.nulls then top[#top + 1] = node end
        end
        return top
    end)
    if not ok then return nil, tostring(result) end
    local root = reader.objects[reader.root] or result[1]
    if not root then return nil, "no objects" end
    -- Objects written after their first reference are shown in place of the reference.
    local function resolve(node, seen)
        for i, child in ipairs(node.children or {}) do
            if child.ref and reader.objects[child.ref] and not seen[child.ref] then
                local target = reader.objects[child.ref]
                target.key = child.key
                seen[child.ref] = true
                node.children[i] = target
                resolve(target, seen)
            else
                resolve(child, seen)
            end
        end
    end
    resolve(root, { [reader.root or -1] = true })
    return root
end

function nrbf.encode(root, raw)
    return splice.apply(root, raw)
end

return nrbf
