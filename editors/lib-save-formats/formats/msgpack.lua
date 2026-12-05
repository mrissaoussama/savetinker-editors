-- MessagePack (msgpack.org), used by many Unity games through MessagePack-CSharp.
-- Containers record element counts, not byte sizes, so a value is rewritten in place even when its
-- encoding grows. Extension values (such as LZ4 blocks) are shown but not edited.
local splice = require("formats.splice")

local msgpack = {}

local function encodeInt(value)
    if value >= 0 then
        if value < 0x80 then return string.char(value) end
        if value < 0x100 then return "\xCC" .. string.pack(">I1", value) end
        if value < 0x10000 then return "\xCD" .. string.pack(">I2", value) end
        if value < 0x100000000 then return "\xCE" .. string.pack(">I4", value) end
        return "\xCF" .. string.pack(">i8", value)
    end
    if value >= -32 then return string.pack(">i1", value) end
    if value >= -128 then return "\xD0" .. string.pack(">i1", value) end
    if value >= -32768 then return "\xD1" .. string.pack(">i2", value) end
    if value >= -2147483648 then return "\xD2" .. string.pack(">i4", value) end
    return "\xD3" .. string.pack(">i8", value)
end

local function encodeString(text)
    local n = #text
    if n < 32 then return string.char(0xA0 + n) .. text end
    if n < 0x100 then return "\xD9" .. string.pack(">I1", n) .. text end
    if n < 0x10000 then return "\xDA" .. string.pack(">I2", n) .. text end
    return "\xDB" .. string.pack(">I4", n) .. text
end

local decode

local function scalar(kind, value, start, stop, write)
    return { kind = kind, value = value, start = start, stop = stop, write = write }, stop + 1
end

local function container(data, pos, count, isMap, start, depth)
    local node = { kind = isMap and "map" or "list", children = {}, start = start }
    for i = 1, count do
        local key
        if isMap then
            key, pos = decode(data, pos, depth + 1)
        end
        local value
        value, pos = decode(data, pos, depth + 1)
        if isMap then
            value.key = key.value ~= nil and (type(key.value) == "string" and key.value or tostring(key.value)) or ("key " .. i)
        else
            value.key = i - 1
        end
        node.children[i] = value
    end
    node.stop = pos - 1
    return node, pos
end

function decode(data, pos, depth)
    if depth > 200 then error("nested too deeply") end
    local byte = data:byte(pos)
    if not byte then error("unexpected end of data") end
    local u = function(format, at) return (string.unpack(format, data, at)) end
    if byte < 0x80 then return scalar("int", byte, pos, pos, encodeInt) end
    if byte >= 0xE0 then return scalar("int", byte - 0x100, pos, pos, encodeInt) end
    if byte >= 0x80 and byte <= 0x8F then return container(data, pos + 1, byte - 0x80, true, pos, depth) end
    if byte >= 0x90 and byte <= 0x9F then return container(data, pos + 1, byte - 0x90, false, pos, depth) end
    if byte >= 0xA0 and byte <= 0xBF then
        local n = byte - 0xA0
        return scalar("string", data:sub(pos + 1, pos + n), pos, pos + n, encodeString)
    end
    if byte == 0xC0 then return scalar("null", nil, pos, pos) end
    if byte == 0xC2 or byte == 0xC3 then
        return scalar("bool", byte == 0xC3, pos, pos, function(v) return v and "\xC3" or "\xC2" end)
    end
    local sizes = { [0xC4] = 1, [0xC5] = 2, [0xC6] = 4 }
    if sizes[byte] then
        local width = sizes[byte]
        local n = u(">I" .. width, pos + 1)
        local first = pos + 1 + width
        return scalar("bytes", data:sub(first, first + n - 1), pos, first + n - 1)
    end
    if byte == 0xCA then
        return scalar("float", u(">f", pos + 1), pos, pos + 4, function(v) return "\xCA" .. string.pack(">f", v) end)
    end
    if byte == 0xCB then
        return scalar("float", u(">d", pos + 1), pos, pos + 8, function(v) return "\xCB" .. string.pack(">d", v) end)
    end
    local ints = { [0xCC] = ">I1", [0xCD] = ">I2", [0xCE] = ">I4", [0xCF] = ">i8", [0xD0] = ">i1", [0xD1] = ">i2", [0xD2] = ">i4", [0xD3] = ">i8" }
    if ints[byte] then
        local width = string.packsize(ints[byte])
        local value = u(ints[byte], pos + 1)
        local node = scalar("int", value, pos, pos + width, encodeInt)
        -- uint64 above the signed range stays as text.
        if byte == 0xCF and value < 0 then
            node.kind, node.value = "bignum", string.format("%u", value)
            node.write = function(v) return "\xCF" .. string.pack(">i8", math.tointeger(tonumber(v)) or error("too large")) end
        end
        return node, pos + width + 1
    end
    local fixext = { [0xD4] = 1, [0xD5] = 2, [0xD6] = 4, [0xD7] = 8, [0xD8] = 16 }
    if fixext[byte] then
        local n = fixext[byte]
        local node = scalar("bytes", data:sub(pos + 2, pos + 1 + n), pos, pos + 1 + n)
        node.help = "extension type " .. u(">i1", pos + 1)
        return node, pos + 2 + n
    end
    local ext = { [0xC7] = 1, [0xC8] = 2, [0xC9] = 4 }
    if ext[byte] then
        local width = ext[byte]
        local n = u(">I" .. width, pos + 1)
        local first = pos + 2 + width
        local node = scalar("bytes", data:sub(first, first + n - 1), pos, first + n - 1)
        node.help = "extension type " .. u(">i1", pos + 1 + width)
        return node, first + n
    end
    local strs = { [0xD9] = 1, [0xDA] = 2, [0xDB] = 4 }
    if strs[byte] then
        local width = strs[byte]
        local n = u(">I" .. width, pos + 1)
        local first = pos + 1 + width
        return scalar("string", data:sub(first, first + n - 1), pos, first + n - 1, encodeString)
    end
    if byte == 0xDC or byte == 0xDD then
        local width = byte == 0xDC and 2 or 4
        return container(data, pos + 1 + width, u(">I" .. width, pos + 1), false, pos, depth)
    end
    if byte == 0xDE or byte == 0xDF then
        local width = byte == 0xDE and 2 or 4
        return container(data, pos + 1 + width, u(">I" .. width, pos + 1), true, pos, depth)
    end
    error(string.format("byte 0x%02X is not MessagePack", byte))
end

-- The whole data must be one MessagePack value (a map or an array with at least one entry).
function msgpack.decode(raw)
    if #raw < 2 then return nil, "too short" end
    local ok, root, pos = pcall(decode, raw, 1, 0)
    if not ok then return nil, tostring(root) end
    if pos <= #raw then return nil, "data after the MessagePack value" end
    if root.kind ~= "map" and root.kind ~= "list" or #root.children == 0 then return nil, "not a MessagePack map or array" end
    return root
end

function msgpack.encode(root, raw)
    return splice.apply(root, raw)
end

return msgpack
