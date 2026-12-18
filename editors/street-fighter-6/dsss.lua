-- RE Engine DSSS v2 save files, as Street Fighter 6 writes them on Switch 2 (flags 0: no
-- encryption, no compression).
--
--   0x00 "DSSS"   0x04 u32 version = 2   0x08 u32 flags = 0
--   0x0C repeated (u32 name hash, class) up to the last 4 bytes
--   end  u32 murmur3_32(everything before it, seed 0xFFFFFFFF)
--
-- class: u32 field count, u32 type hash, fields
-- field: u32 name hash, i32 type, value, then align 4
-- Names and types are murmur3_32 (seed 0xFFFFFFFF) of the UTF-8 field name / full type name.
--
-- Alignment is (pos + n - 1) & ~(n - 1) on absolute file offsets, even when n is not a power of two.
-- A change in length moves all padding after it, so those edits re-encode the whole file.
local M = {}

M.SEED = 0xFFFFFFFF

M.T = {
    ARRAY = -1, ENUM = 1, BOOL = 2, S8 = 3, U8 = 4, S16 = 5, U16 = 6, S32 = 7, U32 = 8,
    S64 = 9, U64 = 10, F32 = 11, F64 = 12, C8 = 13, C16 = 14, STRING = 15, STRUCT = 16, CLASS = 17,
}
local T = M.T

M.TYPE_NAMES = {
    [-1] = "Array", [1] = "Enum", [2] = "Bool", [3] = "S8", [4] = "U8", [5] = "S16", [6] = "U16",
    [7] = "S32", [8] = "U32", [9] = "S64", [10] = "U64", [11] = "F32", [12] = "F64", [13] = "C8",
    [14] = "C16", [15] = "String", [16] = "Struct", [17] = "Class",
}

-- file API type for a scalar of this field type and byte size
local SCALAR = {
    [T.BOOL] = "u8", [T.S8] = "s8", [T.U8] = "u8", [T.S16] = "s16", [T.U16] = "u16", [T.S32] = "s32",
    [T.U32] = "u32", [T.S64] = "s64", [T.U64] = "u64", [T.F32] = "f32", [T.F64] = "f64",
    [T.C8] = "u8", [T.C16] = "u16",
}
local ENUM_BY_SIZE = { [1] = "s8", [2] = "s16", [4] = "s32", [8] = "s64" }

function M.scalarType(t, size)
    if t == T.ENUM then return ENUM_BY_SIZE[size] end
    if t == T.STRUCT then
        if size == 4 then return "u32" elseif size == 8 then return "u64" end
        return nil
    end
    return SCALAR[t]
end

local cache = {}
function M.hash(name)
    local h = cache[name]
    if not h then
        h = st.hash.murmur3(name, M.SEED)
        cache[name] = h
    end
    return h
end

local function align(p, n)
    if n > 1 then return (p + n - 1) & ~(n - 1) end
    return p
end
M.align = align

-- UTF-16LE bytes -> UTF-8 string
function M.utf16to8(raw)
    local out, i, n = {}, 1, #raw
    while i + 1 <= n do
        local u = string.unpack("<I2", raw, i)
        i = i + 2
        if u >= 0xD800 and u <= 0xDBFF and i + 1 <= n then
            local lo = string.unpack("<I2", raw, i)
            if lo >= 0xDC00 and lo <= 0xDFFF then
                u = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00)
                i = i + 2
            end
        end
        out[#out + 1] = utf8.char(u)
    end
    return table.concat(out)
end

-- UTF-8 string -> UTF-16LE bytes, and the length in 16-bit units
function M.utf8to16(text)
    local out, units = {}, 0
    for _, c in utf8.codes(text) do
        if c >= 0x10000 then
            c = c - 0x10000
            out[#out + 1] = string.pack("<I2I2", 0xD800 + (c >> 10), 0xDC00 + (c & 0x3FF))
            units = units + 2
        else
            out[#out + 1] = string.pack("<I2", c)
            units = units + 1
        end
    end
    return table.concat(out), units
end

--[[ Parsed nodes. Offsets are 0-based file offsets.
  class node:  {kind = "class", type = typeHash, fields = {field...}, at = offset of the count}
  field node:  {kind = "field", name = nameHash, t = fieldType, at = offset of the name hash, ...}
     scalar:   size, voff (value offset)
     string:   voff (offset of the u32 length), len (16-bit units), text (UTF-8)
     class:    class (class node)
     array:    mt (member type), ms (member size), kind2 (0 values, 1 classes), count,
               hashes (optional list after the 0xFFEEFFEE marker), items:
                 classes -> class nodes
                 values  -> {t = mt, size = ms, voff = ...} or strings {voff, len, text}
  root: {roots = { {name = hash, class = node}, ... }, size = file size}
]]

-- Items of a value array, made when read: one table per value takes about 20 MB for a whole save.
local function valueItems(t, size, first, count)
    return setmetatable({}, {
        __len = function() return count end,
        __index = function(_, i)
            if math.type(i) ~= "integer" or i < 1 or i > count then return nil end
            return { t = t, size = size, voff = first + (i - 1) * size }
        end,
        __newindex = function() error("value arrays are read-only, replace items instead", 2) end,
    })
end

function M.parse(data)
    if #data < 16 or data:sub(1, 4) ~= "DSSS" then return nil, "not a DSSS save" end
    local version, flags = string.unpack("<I4I4", data, 5)
    if version ~= 2 then return nil, "DSSS version " .. version .. " is not supported" end
    if flags ~= 0 then
        return nil, string.format("this save is encrypted or compressed (flags 0x%X); only the plain Switch format is supported", flags)
    end

    local p = 0x0C
    local stop = #data - 4

    local function u32()
        local v = string.unpack("<I4", data, p + 1)
        p = p + 4
        return v
    end
    local function i32()
        local v = string.unpack("<i4", data, p + 1)
        p = p + 4
        return v
    end
    local function check(n)
        if p + n > stop then error(string.format("unexpected end of data at 0x%X", p), 0) end
    end
    local function str()
        p = align(p, 4)
        check(4)
        local voff = p
        local len = u32()
        check(len * 2)
        local text = M.utf16to8(data:sub(p + 1, p + len * 2))
        p = p + len * 2
        return { t = T.STRING, voff = voff, len = len, text = text }
    end

    local readClass

    local function readField()
        check(8)
        local f = { kind = "field", at = p }
        f.name = u32()
        f.t = i32()
        if f.t == T.CLASS then
            f.class = readClass()
        elseif f.t == T.ARRAY then
            p = align(p, 4)
            check(16)
            f.mt = i32(); f.ms = u32(); f.count = u32(); f.kind2 = i32()
            if f.count > 1000000 then error(string.format("bad array length at 0x%X", f.at), 0) end
            f.items = {}
            if f.kind2 == 1 then
                if p + 4 <= stop and string.unpack("<I4", data, p + 1) == 0xFFEEFFEE then
                    p = p + 4
                    f.hashes = {}
                    for i = 1, f.count do f.hashes[i] = u32() end
                end
                for i = 1, f.count do f.items[i] = readClass() end
            elseif f.mt ~= T.STRING and f.count > 0 and f.ms > 0 and f.ms & (f.ms - 1) == 0 then
                p = align(p, f.ms)
                check(f.count * f.ms)
                f.first = p
                f.items = valueItems(f.mt, f.ms, p, f.count)
                f.block = f.items
                p = p + f.count * f.ms
            else
                for i = 1, f.count do
                    if f.mt == T.STRING then
                        f.items[i] = str()
                    else
                        p = align(p, f.ms)
                        check(f.ms)
                        f.items[i] = { t = f.mt, size = f.ms, voff = p }
                        p = p + f.ms
                    end
                end
            end
        elseif f.t == T.STRING then
            local s = str()
            f.voff, f.len, f.text = s.voff, s.len, s.text
        elseif M.TYPE_NAMES[f.t] then
            p = align(p, 4)
            check(4)
            f.size = u32()
            p = align(p, f.size)
            check(f.size)
            f.voff = p
            p = p + f.size
        else
            error(string.format("unknown field type %d at 0x%X", f.t, f.at), 0)
        end
        p = align(p, 4)
        return f
    end

    function readClass()
        check(8)
        local c = { kind = "class", at = p, fields = {} }
        local n = u32()
        c.type = u32()
        if n > 100000 then error(string.format("bad field count at 0x%X", c.at), 0) end
        for i = 1, n do c.fields[i] = readField() end
        return c
    end

    local root = { roots = {}, size = #data, header = data:sub(1, 12) }
    local ok, err = pcall(function()
        while p < stop - 4 do
            local name = u32()
            root.roots[#root.roots + 1] = { name = name, class = readClass() }
        end
    end)
    if not ok then return nil, err end
    if p ~= stop then return nil, string.format("data ends at 0x%X, expected 0x%X", p, stop) end
    return root
end

-- Re-encodes a parsed tree. Values come from `data` (the bytes it was parsed from) unless a node
-- carries `newText` (strings) or `newRaw` (scalars). Padding is written as zeros.
function M.encode(root, data)
    local out, pos = {}, 0
    local function put(s)
        out[#out + 1] = s
        pos = pos + #s
    end
    local function pad(n)
        local q = align(pos, n)
        if q > pos then put(string.rep("\0", q - pos)) end
    end
    local function putStr(node)
        pad(4)
        local raw, len
        if node.newText then
            raw, len = M.utf8to16(node.newText)
        else
            len = node.len
            raw = data:sub(node.voff + 5, node.voff + 4 + len * 2)
        end
        put(string.pack("<I4", len))
        put(raw)
    end
    local function raw(node, size)
        return node.newRaw or data:sub(node.voff + 1, node.voff + size)
    end

    local writeClass
    local function writeField(f)
        put(string.pack("<I4i4", f.name, f.t))
        if f.t == T.CLASS then
            writeClass(f.class)
        elseif f.t == T.ARRAY then
            pad(4)
            put(string.pack("<i4I4I4i4", f.mt, f.ms, #f.items, f.kind2))
            if f.kind2 == 1 then
                if f.hashes then
                    put(string.pack("<I4", 0xFFEEFFEE))
                    for i = 1, #f.items do put(string.pack("<I4", f.hashes[i] or f.items[i].type)) end
                end
                for _, c in ipairs(f.items) do writeClass(c) end
            elseif f.block and f.items == f.block then
                pad(f.ms)
                put(data:sub(f.first + 1, f.first + f.count * f.ms))
            else
                for _, item in ipairs(f.items) do
                    if f.mt == T.STRING then
                        putStr(item)
                    else
                        pad(f.ms)
                        put(raw(item, f.ms))
                    end
                end
            end
        elseif f.t == T.STRING then
            putStr(f)
        else
            pad(4)
            put(string.pack("<I4", f.size))
            pad(f.size)
            put(raw(f, f.size))
        end
        pad(4)
    end
    function writeClass(c)
        put(string.pack("<I4I4", #c.fields, c.type))
        for _, f in ipairs(c.fields) do writeField(f) end
    end

    put(root.header)
    for _, r in ipairs(root.roots) do
        put(string.pack("<I4", r.name))
        writeClass(r.class)
    end
    local body = table.concat(out)
    return body .. string.pack("<I4", st.hash.murmur3(body, M.SEED))
end

function M.checksum(file)
    local size = file:size()
    return st.hash.murmur3(file:bytes(0, size - 4), M.SEED), file:u32(size - 4)
end

function M.fixChecksum(file)
    local calc, stored = M.checksum(file)
    if calc ~= stored then file:set(file:size() - 4, "u32", calc) end
    return calc ~= stored
end

-- Lookups by name

-- field of a class node by name (or hash)
function M.field(class, name)
    if not class or not class.fields then return nil end
    local h = type(name) == "number" and name or M.hash(name)
    for _, f in ipairs(class.fields) do
        if f.name == h then return f end
    end
    return nil
end

-- walk class -> field -> class ..., numbers index arrays (1-based)
function M.path(node, ...)
    for _, step in ipairs({ ... }) do
        if not node then return nil end
        if type(step) == "number" then
            node = node.items and node.items[step]
        else
            if node.kind == "field" then node = node.class end
            node = M.field(node, step)
        end
    end
    if node and node.kind == "field" and node.t == T.CLASS then return node.class end
    return node
end

-- first item of an array whose class type is `typeName`
function M.itemOfType(array, typeName)
    if not array or not array.items then return nil end
    local h = M.hash(typeName)
    for _, c in ipairs(array.items) do
        if c.type == h then return c end
    end
    return nil
end

function M.root(root, name)
    local h = M.hash(name)
    for _, r in ipairs(root.roots) do
        if r.name == h then return r.class end
    end
    return nil
end

return M
