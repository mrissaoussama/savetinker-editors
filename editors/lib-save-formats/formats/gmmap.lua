-- GameMaker ds_map and ds_list as written by ds_map_write / ds_list_write: upper-case hex of
-- a little-endian binary, often stored as a value in an .ini save.
--   ds_map:  u32 0x193 or 0x194, u32 count, then count key/value pairs
--   ds_list: u32 0x12F or 0x130, u32 count, then count values
--   value:   u32 type, 0 = double, 1 = string (u32 length + bytes); other types are kept but not editable
local gmmap = {}

local MAP = { [0x193] = true, [0x194] = true }
local LIST = { [0x12F] = true, [0x130] = true }

function gmmap.looks(text)
    if #text < 16 or #text % 2 ~= 0 or text:find("[^0-9A-Fa-f]") then return false end
    local ok, data = pcall(st.unhex, text:sub(1, 8))
    if not ok then return false end
    local magic = string.unpack("<I4", data)
    return MAP[magic] or LIST[magic] or false
end

local function readValue(data, pos)
    local kind = string.unpack("<I4", data, pos)
    if kind == 0 then
        local value = string.unpack("<d", data, pos + 4)
        local node = { start = pos, stop = pos + 11 }
        if value == math.floor(value) and math.abs(value) < 2 ^ 53 then
            node.kind, node.value = "int", math.tointeger(value)
            node.write = function(v) return string.pack("<I4d", 0, v + 0.0) end
        else
            node.kind, node.value = "float", value
            node.write = function(v) return string.pack("<I4d", 0, v + 0.0) end
        end
        return node, pos + 12
    elseif kind == 1 then
        local length = string.unpack("<I4", data, pos + 4)
        local text = data:sub(pos + 8, pos + 7 + length)
        if #text ~= length then error("string runs past the end") end
        return { kind = "string", value = text, start = pos, stop = pos + 7 + length,
                 write = function(v) return string.pack("<I4s4", 1, v) end }, pos + 8 + length
    end
    error(string.format("value type %d is not supported", kind))
end

-- A tree of the map or list; each node knows its bytes, so edits splice the binary in place.
function gmmap.decode(hex)
    local data = st.unhex(hex)
    local magic, count = string.unpack("<I4I4", data)
    local isMap = MAP[magic]
    if not isMap and not LIST[magic] then return nil, "not a ds_map or ds_list" end
    local root = { kind = isMap and "map" or "list", type = isMap and "ds_map" or "ds_list", children = {} }
    local pos = 9
    for i = 1, count do
        local key
        if isMap then
            key, pos = readValue(data, pos)
        end
        local value
        value, pos = readValue(data, pos)
        value.key = key and key.value or (i - 1)
        root.children[i] = value
    end
    return root, data
end

-- Hex text after the changed node in `root` was given its new value; the case of the original is kept.
function gmmap.encode(root, data, upper)
    local splice = require("formats.splice")
    local hex = st.hex(splice.apply(root, data))
    return upper and hex:upper() or hex
end

return gmmap
