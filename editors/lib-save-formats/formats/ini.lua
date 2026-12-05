-- INI and similar key = value text: GameMaker saves, Godot ConfigFile (.cfg), many PC games' .ini saves.
-- Only the value text changes on edit, so comments, order and spacing stay as they were. GameMaker
-- ds_map values (hex) open as their own pages.
local splice = require("formats.splice")
local gmmap = require("formats.gmmap")

local ini = {}

local function classify(text)
    if text == "true" or text == "false" then return "bool", text == "true" end
    local integer = text:match("^[-+]?%d+$") and math.tointeger(tonumber(text))
    if integer and tostring(integer) == text:gsub("^%+", "") then return "int", integer end
    if text:match("^[-+]?%d+%.%d*$") or text:match("^[-+]?%d*%.%d+$") or text:match("^[-+]?%d+%.?%d*[eE][-+]?%d+$") then
        return "float", tonumber(text)
    end
    return "string", text
end

local function formatValue(kind, value, original)
    if kind == "bool" then return value and "true" or "false" end
    if kind == "int" then return string.format("%d", value) end
    if kind == "float" then
        local text = string.format("%.15g", value)
        if not text:find("[%.eEn]") and original:find("%.") then text = text .. ".0" end
        return text
    end
    return tostring(value)
end

-- True when the text reads as INI: mostly [sections] and key=value lines.
function ini.looks(text)
    if #text == 0 or text:find("%z") then return false end
    local good, bad = 0, 0
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        local trimmed = line:match("^%s*(.-)%s*$")
        if trimmed == "" or trimmed:match("^[;#]") then
        elseif trimmed:match("^%[.+%]$") or trimmed:match("^[^=]+=") then
            good = good + 1
        else
            bad = bad + 1
        end
        if good + bad > 200 then break end
    end
    return good > 0 and bad <= good // 4
end

function ini.decode(raw)
    if not ini.looks(raw) then return nil, "not INI text" end
    local root = { kind = "map", children = {} }
    local section = root
    local pos = 1
    while pos <= #raw do
        local lineEnd = raw:find("\n", pos, true) or #raw + 1
        local line = raw:sub(pos, lineEnd - 1):gsub("\r$", "")
        local name = line:match("^%s*%[(.-)%]%s*$")
        if name then
            section = { kind = "map", key = name, children = {} }
            root.children[#root.children + 1] = section
        elseif not line:match("^%s*[;#]") then
            local keyStart, key, valueStart = line:match("^()%s*([^=]-)%s*=%s*()")
            if key and key ~= "" then
                local valueText = line:sub(valueStart):gsub("%s+$", "")
                local quote = valueText:match('^(")') or valueText:match("^(')")
                local first = pos + valueStart - 1
                if quote and #valueText >= 2 and valueText:sub(-1) == quote then
                    valueText = valueText:sub(2, -2)
                    first = first + 1
                end
                local node
                if gmmap.looks(valueText) then
                    local ok, tree, data = pcall(gmmap.decode, valueText)
                    if ok and tree then
                        node = tree
                        node.gm = { data = data, upper = valueText == valueText:upper() }
                    end
                end
                if not node then
                    local kind, value = classify(valueText)
                    if quote then kind, value = "string", valueText end
                    node = { kind = kind, value = value }
                    node.write = function(v) return formatValue(kind, v, valueText) end
                end
                node.key = key
                node.start, node.stop = first, first + #valueText - 1
                section.children[#section.children + 1] = node
            end
        end
        pos = lineEnd + 1
    end
    -- Keys before the first section sit at the top.
    return root
end

local function changedIn(node)
    if node.changed then return true end
    for _, child in ipairs(node.children or {}) do
        if changedIn(child) then return true end
    end
    return false
end

function ini.encode(root, raw)
    for _, section in ipairs(root.children) do
        for _, node in ipairs(section.children or { section }) do
            if node.gm and changedIn(node) then
                local hex = gmmap.encode(node, node.gm.data, node.gm.upper)
                return raw:sub(1, node.start - 1) .. hex .. raw:sub(node.stop + 1)
            end
        end
        if section.gm and changedIn(section) then
            local hex = gmmap.encode(section, section.gm.data, section.gm.upper)
            return raw:sub(1, section.start - 1) .. hex .. raw:sub(section.stop + 1)
        end
    end
    return splice.apply(root, raw)
end

return ini
