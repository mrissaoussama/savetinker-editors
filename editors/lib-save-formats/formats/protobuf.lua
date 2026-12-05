-- Protocol Buffers without a schema: fields are shown by number. A length-delimited field is shown as
-- a nested message when its bytes parse as one, as text when they are printable UTF-8, else as bytes.
-- Lengths nest, so an edit rebuilds the enclosing messages; untouched parts are copied byte for byte.
local protobuf = {}

local function readVarint(data, pos, limit)
    local value, shift = 0, 0
    while true do
        if pos > limit or shift > 63 then error("bad varint") end
        local byte = data:byte(pos)
        value = value | ((byte & 0x7F) << shift)
        pos = pos + 1
        if byte < 0x80 then return value, pos end
        shift = shift + 7
    end
end

local function varint(value)
    local out = {}
    repeat
        local byte = value & 0x7F
        value = value >> 7
        if value ~= 0 then byte = byte | 0x80 end
        out[#out + 1] = string.char(byte)
    until value == 0
    return table.concat(out)
end

local parseMessage

local function printable(text)
    return #text > 0 and utf8.len(text) ~= nil and not text:find("[%z\1-\8\11\12\14-\31]")
end

-- Fields from data[first..last]; errors when the bytes are not a well formed message.
function parseMessage(data, first, last, depth)
    if depth > 64 then error("nested too deeply") end
    local fields = {}
    local pos = first
    while pos <= last do
        local start = pos
        local tag
        tag, pos = readVarint(data, pos, last)
        local number, wire = tag >> 3, tag & 7
        if number == 0 or number > 536870911 then error("bad field number") end
        local node = { key = "#" .. number, number = number, wire = wire, start = start }
        if wire == 0 then
            node.kind, node.value = "int", nil
            node.value, pos = readVarint(data, pos, last)
            node.help = node.value < 0 and string.format("unsigned %u", node.value)
                or string.format("signed (zigzag) %d", (node.value >> 1) ~ -(node.value & 1))
        elseif wire == 1 then
            if pos + 7 > last then error("short fixed64") end
            node.kind, node.value = "int", (string.unpack("<i8", data, pos))
            node.help = string.format("as double: %.17g", (string.unpack("<d", data, pos)))
            pos = pos + 8
        elseif wire == 5 then
            if pos + 3 > last then error("short fixed32") end
            local float = string.unpack("<f", data, pos)
            node.kind, node.value = "int", (string.unpack("<I4", data, pos))
            node.help = string.format("as float: %.9g", float)
            -- A fixed32 that reads as an ordinary float is most likely one.
            if float ~= 0 and math.abs(float) > 1e-6 and math.abs(float) < 1e9 then
                node.kind, node.value, node.float32 = "float", float, true
                node.help = string.format("as integer: %d", (string.unpack("<I4", data, pos)))
            end
            pos = pos + 4
        elseif wire == 2 then
            local length
            length, pos = readVarint(data, pos, last)
            if length < 0 or pos + length - 1 > last then error("length past the end") end
            local body = data:sub(pos, pos + length - 1)
            local ok, children = pcall(parseMessage, data, pos, pos + length - 1, depth + 1)
            if ok and #children > 0 and not printable(body) then
                node.kind, node.children = "map", children
            elseif printable(body) or length == 0 then
                node.kind, node.value = "string", body
            else
                node.kind, node.value, node.readonly = "bytes", body, true
            end
            pos = pos + length
        else
            error("unsupported wire type " .. wire)
        end
        node.stop = pos - 1
        fields[#fields + 1] = node
    end
    return fields
end

function protobuf.decode(raw)
    if #raw < 2 then return nil, "too short" end
    local ok, fields = pcall(parseMessage, raw, 1, #raw, 0)
    if not ok then return nil, "not a protobuf message" end
    if #fields < 2 then return nil, "too few fields to be sure this is protobuf" end
    return { kind = "map", type = "message", children = fields }
end

local function changedIn(node)
    if node.changed then return true end
    for _, child in ipairs(node.children or {}) do
        if changedIn(child) then return true end
    end
    return false
end

local serialize

local function field(node, raw)
    if not changedIn(node) then return raw:sub(node.start, node.stop) end
    local tag = varint((node.number << 3) | node.wire)
    if node.wire == 0 then return tag .. varint(node.value) end
    if node.wire == 1 then return tag .. string.pack("<i8", node.value) end
    if node.wire == 5 then
        if node.float32 then return tag .. string.pack("<f", node.value) end
        return tag .. string.pack("<I4", node.value & 0xFFFFFFFF)
    end
    local body = node.children and serialize(node.children, raw) or node.value
    return tag .. varint(#body) .. body
end

function serialize(fields, raw)
    local out = {}
    for i, node in ipairs(fields) do out[i] = field(node, raw) end
    return table.concat(out)
end

function protobuf.encode(root, raw)
    return serialize(root.children, raw)
end

return protobuf
