-- Reads JSON text into a tree that remembers where each value sits, so edits can replace
-- just that value and leave the rest of the file untouched.
local scan = {}

local function fail(pos, message)
    error({ scan = true, message = message .. " at byte " .. pos }, 0)
end

local function skip(text, pos)
    return text:find("[^ \t\r\n]", pos) or #text + 1
end

local value

local function stringEnd(text, pos)
    local i = pos + 1
    while true do
        local stop = text:find('["\\]', i)
        if not stop then fail(pos, "unterminated string") end
        if text:sub(stop, stop) == '"' then return stop end
        i = stop + 2
    end
end

local function object(text, pos)
    local node = { kind = "object", start = pos, children = {} }
    pos = skip(text, pos + 1)
    if text:sub(pos, pos) == "}" then node.stop = pos return node, pos + 1 end
    while true do
        if text:sub(pos, pos) ~= '"' then fail(pos, "expected a key") end
        local keyEnd = stringEnd(text, pos)
        local key = st.json.decode(text:sub(pos, keyEnd))
        pos = skip(text, keyEnd + 1)
        if text:sub(pos, pos) ~= ":" then fail(pos, "expected ':'") end
        local child
        child, pos = value(text, skip(text, pos + 1))
        node.children[#node.children + 1] = { key = key, node = child }
        pos = skip(text, pos)
        local c = text:sub(pos, pos)
        if c == "}" then node.stop = pos return node, pos + 1 end
        if c ~= "," then fail(pos, "expected ',' or '}'") end
        pos = skip(text, pos + 1)
    end
end

local function array(text, pos)
    local node = { kind = "array", start = pos, children = {} }
    pos = skip(text, pos + 1)
    if text:sub(pos, pos) == "]" then node.stop = pos return node, pos + 1 end
    while true do
        local child
        child, pos = value(text, pos)
        node.children[#node.children + 1] = { key = #node.children, node = child }
        pos = skip(text, pos)
        local c = text:sub(pos, pos)
        if c == "]" then node.stop = pos return node, pos + 1 end
        if c ~= "," then fail(pos, "expected ',' or ']'") end
        pos = skip(text, pos + 1)
    end
end

-- Integers too big for a 64-bit Lua integer (Steam ids, hashes) stay text, so they are never rounded.
local function number(node, raw)
    if raw:find("[.eE]") then
        node.float = true
        node.value = tonumber(raw)
        return
    end
    local integer = math.tointeger(tonumber(raw))
    if integer and tostring(integer) == raw:gsub("^(-?)0+(%d)", "%1%2") then
        node.value = integer
    else
        node.kind, node.value = "bignum", raw
    end
end

function value(text, pos)
    local c = text:sub(pos, pos)
    if c == "{" then return object(text, pos) end
    if c == "[" then return array(text, pos) end
    local stop
    local kind
    if c == '"' then
        stop, kind = stringEnd(text, pos), "string"
    else
        local literal = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
        if literal and #literal > 0 then
            stop, kind = pos + #literal - 1, "number"
        else
            for word, wordKind in pairs({ ["true"] = "bool", ["false"] = "bool", ["null"] = "null" }) do
                if text:sub(pos, pos + #word - 1) == word then stop, kind = pos + #word - 1, wordKind end
            end
        end
    end
    if not stop then fail(pos, "unexpected character") end
    local raw = text:sub(pos, stop)
    local node = { kind = kind, start = pos, stop = stop }
    if kind == "number" then
        number(node, raw)
    elseif kind == "bool" then
        node.value = raw == "true"
    elseif kind == "string" then
        local ok, decoded = pcall(st.json.decode, raw)
        if ok then node.value = decoded else node.kind, node.value = "binary", raw end
    end
    return node, stop + 1
end

function scan.parse(text)
    local first = skip(text, text:sub(1, 3) == "\239\187\191" and 4 or 1)
    local c = text:sub(first, first)
    if c ~= "{" and c ~= "[" then return nil, "not JSON" end
    local ok, tree, pos = pcall(value, text, first)
    if not ok then
        if type(tree) == "table" and tree.scan then return nil, tree.message end
        error(tree, 0)
    end
    -- Some engines end the text with NUL bytes.
    local rest = skip(text, pos)
    if rest <= #text and not text:sub(rest):match("^%z*$") then return nil, "text after the JSON value" end
    return tree
end

function scan.find(tree, path)
    local node = tree
    for _, key in ipairs(path) do
        local found
        for _, child in ipairs(node.children or {}) do
            if child.key == key then found = child.node break end
        end
        if not found then return nil end
        node = found
    end
    return node
end

-- JSON text for `value` written where `node` was, keeping integers as integers.
function scan.encode(node, value)
    if node.kind == "bool" or type(value) == "boolean" then return value and "true" or "false" end
    if node.kind == "bignum" then
        local digits = tostring(value)
        if not digits:match("^-?%d+$") then error("a whole number is needed") end
        return digits
    end
    if node.kind == "number" and not node.float then
        return string.format("%d", math.tointeger(value) or math.floor(value))
    end
    if node.kind == "number" and math.type(value) == "integer" then return string.format("%d.0", value) end
    return st.json.encode(value)
end

return scan
