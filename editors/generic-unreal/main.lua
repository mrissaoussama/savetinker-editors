local gvas = require("st.gvas")

local PAGE = 200

-- Every file that holds an Unreal save, plain or packed (zlib, gzip or Unreal's chunked compression).
local function saves(save)
    local found = {}
    for _, name in ipairs(save:files()) do
        local file = save:file(name)
        if file:size() >= 4 then
            local view, packing = gvas.open(file)
            if view then found[#found + 1] = { name = name, view = view, packing = packing } end
        end
    end
    return found
end

function detect(save)
    local found = saves(save)
    if #found == 0 then return false, "No Unreal save (GVAS) in this save data." end
    local parsed, reason = gvas.parse(found[1].view)
    if not parsed then return false, reason end
    return true
end

local fill

-- Blueprint struct fields end in "_<n>_<guid>".
local function pretty(name)
    return (name:gsub("_%d+_" .. ("%x"):rep(32) .. "$", ""))
end

local function widget(page, file, node, id)
    local binding = gvas.bind(file, node)
    local label = pretty(node.name)
    if node.children then
        local count = #node.children
        page:page({ title = label .. "  (" .. (node.struct or node.type or "") .. ", " .. count .. ")", key = id },
            function(sub) fill(sub, file, node.children, id) end)
    elseif node.kind == "entry" then
        page:section({ title = label, key = id, collapsed = true }, function(section)
            widget(section, file, node.key, id .. "/k")
            widget(section, file, node.value, id .. "/v")
        end)
    elseif node.kind == "bool" then
        page:toggle{ label = label, key = id, bind = binding }
    elseif node.kind == "f32" or node.kind == "f64" then
        page:float{ label = label, key = id, bind = binding }
    elseif node.kind == "string" then
        page:text{ label = label, key = id, bind = binding, max_length = math.max(256, #node.value * 2) }
    elseif binding then
        page:int{ label = label, key = id, bind = binding }
    else
        page:label{ label = label, key = id, value = (node.kind == "bytes" and "" or (node.type or "data") .. ", ") .. (node.length or 0) .. " bytes" }
    end
end

local function rows(page, file, nodes, prefix, first, last)
    for i = first, last do widget(page, file, nodes[i], prefix .. "/" .. i) end
end

-- Long lists are split into pages of 200 so every entry can be reached.
function fill(page, file, nodes, prefix)
    if #nodes <= PAGE then return rows(page, file, nodes, prefix, 1, #nodes) end
    for first = 1, #nodes, PAGE do
        local last = math.min(first + PAGE - 1, #nodes)
        page:page({ title = string.format("Entries %d to %d", first, last), key = prefix .. "#" .. first },
            function(sub) rows(sub, file, nodes, prefix, first, last) end)
    end
end

function build(ui, save)
    for _, found in ipairs(saves(save)) do
        local file = found.view
        ui:page({ title = found.name, key = found.name }, function(page)
            local parsed, reason = gvas.parse(file)
            if not parsed then
                page:warning(reason)
                return
            end
            page:label{ label = "Engine", value = parsed.header.engine }
            page:label{ label = "Save class", value = parsed.header.class }
            if found.packing ~= "plain" then
                page:label{ label = "Stored", value = found.packing .. " compressed", help = "Edits are compressed again the same way." }
            end
            page:separator()
            fill(page, file, parsed.properties, found.name)
        end)
    end
end
