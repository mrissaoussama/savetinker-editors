-- Codecs that know where each value sits write an edit by replacing only that value's bytes.
-- A node made by such a codec has:
--   start, stop   byte positions in the raw data (1-based, inclusive)
--   write(value)  the bytes for the new value
-- and, when an enclosing structure records a byte length, the codec passes fix(raw, at, delta) to
-- splice.apply, which corrects those lengths after the value grew or shrank by `delta` at `at`.
local splice = {}

local function changed(node)
    if node.changed then return node end
    for _, child in ipairs(node.children or {}) do
        local found = changed(child)
        if found then return found end
    end
end

function splice.apply(root, raw, fix)
    local node = changed(root)
    if not node then return raw end
    if not node.write then error("this value cannot be changed") end
    local bytes = node.write(node.value)
    local delta = #bytes - (node.stop - node.start + 1)
    raw = raw:sub(1, node.start - 1) .. bytes .. raw:sub(node.stop + 1)
    if delta ~= 0 and fix then raw = fix(raw, node.start, delta) end
    return raw
end

return splice
