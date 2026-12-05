-- Replaces only an edited value's bytes. Nodes have:
--   start, stop   byte positions in the raw data (1-based, inclusive)
--   write(value)  the bytes for the new value
-- Codecs with enclosing byte lengths pass fix(raw, at, delta) to splice.apply to correct them.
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
