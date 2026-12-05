-- Python pickles (protocols 0 to 5), as used by Ren'Py saves and many Python games. The pickle is
-- read without running anything: classes become named pages, dicts and lists become pages, and numbers,
-- text and switches are edited by rewriting just their opcode. FRAME lengths (protocol 4+) are kept right.
local splice = require("formats.splice")

local pickle = {}

local MARK = {}

local function int1(v) return v >= 0 and v < 0x100 end
local function int2(v) return v >= 0 and v < 0x10000 end
local function int4(v) return v >= -0x80000000 and v < 0x80000000 end

local function longBytes(v)
    -- Two's complement, little endian, as short as possible.
    local out = {}
    repeat
        out[#out + 1] = string.char(v & 0xFF)
        local sign = v & 0x80
        v = v >> 8
        if v == 0x00FFFFFFFFFFFFFF then v = -1 end
    until (v == 0 and sign == 0) or (v == -1 and sign ~= 0)
    return table.concat(out)
end

local function writeInt(v)
    if int1(v) then return "K" .. string.char(v) end
    if int2(v) then return "M" .. string.pack("<I2", v) end
    if int4(v) then return "J" .. string.pack("<i4", v) end
    local bytes = longBytes(v)
    return "\x8A" .. string.char(#bytes) .. bytes
end

local function readLong(bytes)
    if #bytes == 0 then return 0 end
    if #bytes > 8 then return nil end
    local v = 0
    for i = #bytes, 1, -1 do v = (v << 8) | bytes:byte(i) end
    if #bytes < 8 and bytes:byte(#bytes) >= 0x80 then v = v - (1 << (#bytes * 8)) end
    return v
end

local function className(node)
    return node and node.global or "object"
end

local function shortClass(name)
    return name:match("([^.]+)$") or name
end

local function appendItems(target, items)
    target.children = target.children or {}
    for _, item in ipairs(items) do
        item.key = item.key or #target.children
        target.children[#target.children + 1] = item
    end
end

local function setItems(target, items)
    target.children = target.children or {}
    for i = 1, #items - 1, 2 do
        local key, value = items[i], items[i + 1]
        local keyText = key.value ~= nil and key.value or (key.global or key.kind)
        if type(keyText) == "boolean" then keyText = tostring(keyText) end
        -- A value shared through the memo gets its own entry so each place shows its own key.
        local entry = value
        if entry.key ~= nil and entry.key ~= keyText then
            entry = setmetatable({ key = keyText }, { __index = value, __newindex = value })
        else
            entry.key = keyText
        end
        target.children[#target.children + 1] = entry
    end
end

function pickle.decode(raw)
    local pos, stack, memo, frames = 1, {}, {}, {}
    local function need(n) if pos + n - 1 > #raw then error("unexpected end of pickle") end end
    local function byte() need(1) local b = raw:byte(pos) pos = pos + 1 return b end
    local function take(n) need(n) local s = raw:sub(pos, pos + n - 1) pos = pos + n return s end
    local function line() local stop = raw:find("\n", pos, true) or error("unterminated line") local s = raw:sub(pos, stop - 1) pos = stop + 1 return s end
    local function push(v) stack[#stack + 1] = v end
    local function pop() local v = stack[#stack] if v == nil then error("stack underflow") end stack[#stack] = nil return v end
    local function popMark()
        local items = {}
        while true do
            local v = pop()
            if v == MARK then break end
            table.insert(items, 1, v)
        end
        return items
    end
    local function scalar(kind, value, start, write)
        push({ kind = kind, value = value, start = start, stop = pos - 1, write = write })
    end

    local ok, result = pcall(function()
        while true do
            local start = pos
            local op = string.char(byte())
            if op == "\x80" then byte()
            elseif op == "\x95" then
                need(8)
                frames[#frames + 1] = { at = pos, first = pos + 8, last = pos + 7 + string.unpack("<I8", raw, pos) }
                pos = pos + 8
            elseif op == "." then return pop()
            elseif op == "(" then push(MARK)
            elseif op == "}" then push({ kind = "map", type = "dict", children = {} })
            elseif op == "]" then push({ kind = "list", type = "list", children = {} })
            elseif op == ")" then push({ kind = "list", type = "tuple", children = {} })
            elseif op == "\x8F" then push({ kind = "list", type = "set", children = {} })
            elseif op == "t" then local node = { kind = "list", type = "tuple", children = {} } appendItems(node, popMark()) push(node)
            elseif op == "\x85" or op == "\x86" or op == "\x87" then
                local n = op:byte() - 0x84
                local items = {}
                for i = n, 1, -1 do items[i] = pop() end
                local node = { kind = "list", type = "tuple", children = {} }
                appendItems(node, items)
                push(node)
            elseif op == "l" then local node = { kind = "list", type = "list", children = {} } appendItems(node, popMark()) push(node)
            elseif op == "d" then local node = { kind = "map", type = "dict", children = {} } setItems(node, popMark()) push(node)
            elseif op == "\x91" then local node = { kind = "list", type = "frozenset", children = {} } appendItems(node, popMark()) push(node)
            elseif op == "a" then local item = pop() appendItems(stack[#stack], { item })
            elseif op == "e" or op == "\x90" then local items = popMark() appendItems(stack[#stack], items)
            elseif op == "s" then local value = pop() local key = pop() setItems(stack[#stack], { key, value })
            elseif op == "u" then local items = popMark() setItems(stack[#stack], items)
            elseif op == "J" then need(4) local v = string.unpack("<i4", raw, pos) pos = pos + 4 scalar("int", v, start, writeInt)
            elseif op == "K" then scalar("int", byte(), start, writeInt)
            elseif op == "M" then need(2) local v = string.unpack("<I2", raw, pos) pos = pos + 2 scalar("int", v, start, writeInt)
            elseif op == "\x8A" or op == "\x8B" then
                local n = op == "\x8A" and byte() or (function() need(4) local v = string.unpack("<I4", raw, pos) pos = pos + 4 return v end)()
                local bytes = take(n)
                local v = readLong(bytes)
                if v then scalar("int", v, start, writeInt)
                else push({ kind = "bignum", value = "(" .. n .. "-byte integer)", readonly = true }) end
            elseif op == "I" or op == "L" then
                local text = line():gsub("L$", "")
                if text == "00" or text == "01" then scalar("bool", text == "01", start)
                else scalar("int", math.tointeger(tonumber(text)) or 0, start) end
                stack[#stack].readonly = true
            elseif op == "G" then need(8) local v = string.unpack(">d", raw, pos) pos = pos + 8
                scalar("float", v, start, function(x) return "G" .. string.pack(">d", x + 0.0) end)
            elseif op == "F" then scalar("float", tonumber(line()) or 0, start) stack[#stack].readonly = true
            elseif op == "N" then push({ kind = "null", start = start, stop = start })
            elseif op == "\x88" or op == "\x89" then
                scalar("bool", op == "\x88", start, function(v) return v and "\x88" or "\x89" end)
            elseif op == "X" or op == "\x8C" or op == "\x8D" then
                local n = op == "X" and (function() need(4) local v = string.unpack("<I4", raw, pos) pos = pos + 4 return v end)()
                    or op == "\x8C" and byte() or (function() need(8) local v = string.unpack("<I8", raw, pos) pos = pos + 8 return v end)()
                local text = take(n)
                local short = op == "\x8C"
                scalar("string", text, start, function(v)
                    if short and #v < 256 then return "\x8C" .. string.char(#v) .. v end
                    return "X" .. string.pack("<I4", #v) .. v
                end)
            elseif op == "T" or op == "U" then
                local n = op == "U" and byte() or (function() need(4) local v = string.unpack("<i4", raw, pos) pos = pos + 4 return v end)()
                local text = take(n)
                scalar("string", text, start, function(v)
                    if #v < 256 then return "U" .. string.char(#v) .. v end
                    return "T" .. string.pack("<i4", #v) .. v
                end)
            elseif op == "B" or op == "C" or op == "\x8E" or op == "\x96" then
                local n = op == "C" and byte() or op == "B" and (function() need(4) local v = string.unpack("<I4", raw, pos) pos = pos + 4 return v end)()
                    or (function() need(8) local v = string.unpack("<I8", raw, pos) pos = pos + 8 return v end)()
                push({ kind = "bytes", value = take(n), readonly = true })
            elseif op == "V" then scalar("string", line(), start) stack[#stack].readonly = true
            elseif op == "S" then scalar("string", line(), start) stack[#stack].readonly = true
            elseif op == "c" then
                local module = line()
                local name = line()
                push({ kind = "string", value = module .. "." .. name, global = module .. "." .. name, readonly = true })
            elseif op == "\x93" then
                local name, module = pop(), pop()
                local full = tostring(module.value) .. "." .. tostring(name.value)
                push({ kind = "string", value = full, global = full, readonly = true })
            elseif op == "R" or op == "\x81" or op == "\x92" then
                local kwargs = op == "\x92" and pop() or nil
                local args = pop()
                local callable = pop()
                local name = className(callable)
                if name:match("_reconstructor$") and args.children and args.children[1] then name = className(args.children[1]) end
                local node = { kind = "map", type = shortClass(name), help = name, children = {} }
                -- Plain values built by a call (sets, OrderedDicts, dates) keep their arguments visible.
                if args.children and #args.children > 0 and not name:match("_reconstructor$") and op == "R" then
                    for _, item in ipairs(args.children) do
                        if item.kind == "list" or item.kind == "map" then appendItems(node, item.children)
                        else appendItems(node, { item }) end
                    end
                end
                if kwargs and kwargs.children then appendItems(node, kwargs.children) end
                push(node)
            elseif op == "o" then
                local items = popMark()
                local node = { kind = "map", type = shortClass(className(items[1])), help = className(items[1]), children = {} }
                push(node)
            elseif op == "i" then
                local full = line() .. "." .. line()
                popMark()
                push({ kind = "map", type = shortClass(full), help = full, children = {} })
            elseif op == "b" then
                local state = pop()
                local target = stack[#stack]
                if state.type == "tuple" and state.children then
                    for _, part in ipairs(state.children) do
                        if part.kind == "map" then setItems(target, (function()
                            local flat = {}
                            for _, child in ipairs(part.children) do flat[#flat + 1] = { value = child.key, kind = "string" } flat[#flat + 1] = child end
                            return flat
                        end)()) end
                    end
                elseif state.kind == "map" then
                    target.children = target.children or {}
                    for _, child in ipairs(state.children) do target.children[#target.children + 1] = child end
                end
            elseif op == "p" then memo[tonumber(line())] = stack[#stack]
            elseif op == "q" then memo[byte()] = stack[#stack]
            elseif op == "r" then need(4) memo[string.unpack("<I4", raw, pos)] = stack[#stack] pos = pos + 4
            elseif op == "\x94" then local n = 0 for _ in pairs(memo) do n = n + 1 end memo[n] = stack[#stack]
            elseif op == "g" then push(memo[tonumber(line())] or error("bad memo reference"))
            elseif op == "h" then push(memo[byte()] or error("bad memo reference"))
            elseif op == "j" then need(4) local i = string.unpack("<I4", raw, pos) pos = pos + 4 push(memo[i] or error("bad memo reference"))
            elseif op == "0" then pop()
            elseif op == "2" then push(stack[#stack])
            elseif op == "1" then popMark()
            else
                error(string.format("pickle opcode 0x%02X is not supported", op:byte()))
            end
        end
    end)
    if not ok then return nil, tostring(result) end
    if type(result) ~= "table" or result == MARK then return nil, "empty pickle" end
    result.frames = frames
    if result.kind ~= "map" and result.kind ~= "list" then
        result = { kind = "list", type = "value", children = { result }, frames = frames }
    end
    return result
end

function pickle.encode(root, raw)
    return splice.apply(root, raw, function(data, at, delta)
        for _, frame in ipairs(root.frames or {}) do
            if at >= frame.first and at <= frame.last then
                local length = string.unpack("<I8", data, frame.at) + delta
                return data:sub(1, frame.at - 1) .. string.pack("<I8", length) .. data:sub(frame.at + 8)
            end
        end
        return data
    end)
end

return pickle
