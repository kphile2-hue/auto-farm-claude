--[[
  Blox Fruits Remote Tool - Delta X
  QUET: liet ke moi remote trong game (chi doc, khong hook).
  SPY : ghi lai remote game goi len server kem tham so, KHONG chan / KHONG sua.
  MODULE: liet ke ModuleScript, cham de doc bang du lieu ben trong.
  TIM QUEST: tu tim module co du lieu quest/level va luu ra file.
  LAY HET : gom bang quest + moi doan code game co goi server vao MOT file BF_All.txt.
  Ket qua co san RemotePath + Args dung dang CONFIG.Quest cua BF Farm.
  Khong hardcode ten remote nao: tat ca doc truc tiep tu game dang chay.
]]

----------------------------------------------------------------- CONFIG
local CONFIG = {
    IncludeExecutorCalls = false, -- true = ghi ca remote do script executor goi
    SamplesPerKind = 3,           -- so mau tham so khac nhau giu lai moi kieu goi
    KindsPerRemote = 120,         -- so kieu goi toi da moi remote
    QueueMax       = 400,         -- hang doi giua hook va phan xu ly
    DrainPerFrame  = 30,
    MaxRows        = 150,         -- so dong hien trong menu (file luu thi du het)
    MaxString      = 300,
    MaxDepth       = 6,
    MaxItems       = 200,
    FileName       = "BF_Remotes.txt",
    ModuleListFile = "BF_Modules.txt",
    QuestFile      = "BF_Quests.txt",
    AllFile        = "BF_All.txt",
    ScriptFolder   = "BF_Scripts_", -- + PlaceVersion; giu code day du de lan sau khoi lam lai
    ContextLines   = 6,           -- so dong lay kem truoc va sau moi loi goi server
    LinesPerScript = 500,
    DecompileTimeout = 25,        -- giay cho moi script
    RetryDelay     = 5,           -- nghi truoc khi thu lai script loi
    CommandYield   = 1500,        -- so ham doc giua hai lan nghi, giam neu bi khung
    ModuleTimeout  = 5,           -- giay cho moi module khi doc
    ModuleMaxDepth = 8,
    ModuleMaxItems = 5000,
    ModuleMaxNodes = 40000,       -- tong so gia tri toi da moi module
}

----------------------------------------------------------------- SERVICES
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInput  = game:GetService("UserInputService")
local player     = Players.LocalPlayer
local env        = (getgenv and getgenv()) or _G

if type(env.BFRemoteToolStop) == "function" then pcall(env.BFRemoteToolStop) end

local REMOTE_CLASS = { RemoteEvent = true, RemoteFunction = true, UnreliableRemoteEvent = true }
local CALL_METHOD = {
    FireServer = "FireServer", fireServer = "FireServer",
    InvokeServer = "InvokeServer", invokeServer = "InvokeServer",
}

local SKIP_SERVICE = { CoreGui = true, CorePackages = true }

----------------------------------------------------------------- SERIALIZE
local ARG_LIMITS = { depth = CONFIG.MaxDepth, items = CONFIG.MaxItems }
local limits = ARG_LIMITS
local function quote(s)
    local cut = #s > CONFIG.MaxString
    if cut then s = string.sub(s, 1, CONFIG.MaxString) end
    s = string.gsub(s, '[%c"\\\127-\255]', function(c)
        if c == "\n" then return "\\n" elseif c == '"' then return '\\"' elseif c == "\\" then return "\\\\" end
        return string.format("\\%03d", string.byte(c))
    end)
    return '"' .. s .. '"' .. (cut and " --[[bi cat]]" or "")
end

local function num(n)
    if n ~= n then return "0/0" end
    if n == math.huge then return "math.huge" end
    if n == -math.huge then return "-math.huge" end
    if n == math.floor(n) and math.abs(n) < 1e15 then return string.format("%d", n) end
    return string.format("%.6g", n)
end

local function isName(s) return string.match(s, "^[%a_][%w_]*$") ~= nil end

-- Tra ve danh sach ten tu service xuong, hoac nil neu instance khong nam trong game
local function pathOf(inst)
    local parts, node = {}, inst
    for _ = 1, 64 do
        local parent = node.Parent
        if parent == nil then return nil end
        if parent == game then
            table.insert(parts, 1, node.ClassName)
            return parts
        end
        table.insert(parts, 1, node.Name)
        node = parent
    end
    return nil
end

local function pathTable(parts)
    local out = {}
    for i, name in ipairs(parts) do out[i] = quote(name) end
    return "{" .. table.concat(out, ", ") .. "}"
end

local function pathExpr(inst)
    if inst == game then return "game" end
    if inst == player then return 'game:GetService("Players").LocalPlayer' end
    local parts = pathOf(inst)
    if not parts then return "nil --[[" .. inst.ClassName .. " ngoai game]]" end
    local first = 2
    local out = 'game:GetService("' .. parts[1] .. '")'
    if parts[1] == "Players" and parts[2] == player.Name then
        out, first = out .. ".LocalPlayer", 3
    end
    for i = first, #parts do
        out = out .. (isName(parts[i]) and ":WaitForChild(" .. quote(parts[i]) .. ")"
            or ":FindFirstChild(" .. quote(parts[i]) .. ")")
    end
    return out
end

-- So truoc (tang dan), roi den chuoi, cuoi cung la kieu khac
local function keyLess(a, b)
    local ta, tb = type(a), type(b)
    if ta == tb and (ta == "number" or ta == "string") then return a < b end
    if ta ~= tb then
        if ta == "number" or tb == "number" then return ta == "number" end
        if ta == "string" or tb == "string" then return ta == "string" end
    end
    return tostring(a) < tostring(b)
end

local serialize
local function serializeTable(t, depth, seen)
    if seen[t] then return "nil --[[lap vong]]" end
    if depth >= limits.depth then return "{} --[[qua sau]]" end
    seen[t] = true
    local out, count, arrayLen, cut = {}, 0, rawlen(t), false
    for i = 1, arrayLen do
        if count >= limits.items then cut = true break end
        out[#out + 1] = serialize(rawget(t, i), depth + 1, seen)
        count += 1
    end
    local keys = {}
    for k in next, t do
        if not (type(k) == "number" and k >= 1 and k <= arrayLen and k == math.floor(k)) then
            keys[#keys + 1] = k
        end
    end
    table.sort(keys, keyLess)
    for _, k in ipairs(keys) do
        if count >= limits.items then cut = true break end
        count += 1
        local key = (type(k) == "string" and isName(k)) and k or "[" .. serialize(k, depth + 1, seen) .. "]"
        out[#out + 1] = key .. " = " .. serialize(rawget(t, k), depth + 1, seen)
    end
    seen[t] = nil
    if limits.pretty and depth < limits.pretty and #out > 0 then
        local pad = string.rep("  ", depth + 1)
        return "{\n" .. pad .. table.concat(out, ",\n" .. pad)
            .. (cut and ",\n" .. pad .. "--[[bi cat]]" or "") .. "\n" .. string.rep("  ", depth) .. "}"
    end
    return "{" .. table.concat(out, ", ") .. (cut and " --[[bi cat]]" or "") .. "}"
end

local function components(ctor, ...)
    local out = {}
    for i = 1, select("#", ...) do out[i] = num((select(i, ...))) end
    return ctor .. "(" .. table.concat(out, ", ") .. ")"
end

function serialize(v, depth, seen)
    local t = typeof(v)
    if limits.nodes then
        if limits.nodes <= 0 then return "nil --[[het han muc]]" end
        limits.nodes -= 1
    end
    if v == nil then return "nil" end
    if t == "string" then return quote(v) end
    if t == "number" then return num(v) end
    if t == "boolean" then return tostring(v) end
    if t == "table" then return serializeTable(v, depth or 0, seen or {}) end
    if t == "Instance" then return pathExpr(v) end
    if t == "Vector3" then return components("Vector3.new", v.X, v.Y, v.Z) end
    if t == "Vector2" then return components("Vector2.new", v.X, v.Y) end
    if t == "CFrame" then return components("CFrame.new", v:GetComponents()) end
    if t == "Color3" then return components("Color3.new", v.R, v.G, v.B) end
    if t == "UDim2" then return components("UDim2.new", v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset) end
    if t == "EnumItem" then return tostring(v) end
    if t == "buffer" then
        return "buffer.fromstring(" .. quote(buffer.tostring(v)) .. ")"
    end
    return "nil --[[" .. t .. "]]"
end

local function serializeArgs(args)
    local out = {}
    for i = 1, args.n do out[i] = serialize(args[i]) end
    return table.concat(out, ", ")
end

-- Gom loi goi: remote kieu dieu phoi thuong dung chuoi dau tien lam ten lenh
local function kindOf(method, args)
    local out = { method }
    for i = 1, args.n do
        local v = args[i]
        out[#out + 1] = (i == 1 and type(v) == "string") and quote(v) or typeof(v)
    end
    return table.concat(out, "|")
end

----------------------------------------------------------------- STORE
local store = {}   -- [remote] = record
local order = {}   -- record theo thu tu tim thay
local queue = {}
local stats = { calls = 0, dropped = 0 }
local running, spying, dirty = true, false, true
local connections = {}

local function getRecord(remote)
    local r = store[remote]
    if r then return r end
    r = {
        remote = remote, name = remote.Name, class = remote.ClassName,
        path = pathOf(remote), expr = pathExpr(remote),
        calls = 0, kinds = {}, kindOrder = {},
    }
    store[remote] = r
    order[#order + 1] = r
    dirty = true
    return r
end

local function scan()
    local before = #order
    local all = game:GetDescendants()
    for i, inst in ipairs(all) do
        if REMOTE_CLASS[inst.ClassName] then getRecord(inst) end
        if i % 20000 == 0 then task.wait() end
    end
    if getnilinstances then
        local ok, list = pcall(getnilinstances)
        if ok and type(list) == "table" then
            for _, inst in ipairs(list) do
                if typeof(inst) == "Instance" and REMOTE_CLASS[inst.ClassName] then getRecord(inst) end
            end
        end
    end
    return #order - before
end

local function processCall(item)
    local r = getRecord(item.remote)
    r.calls += 1
    stats.calls += 1
    dirty = true
    local key = kindOf(item.method, item.args)
    local kind = r.kinds[key]
    if not kind then
        if #r.kindOrder >= CONFIG.KindsPerRemote then
            r.overflow = (r.overflow or 0) + 1
            return
        end
        kind = { method = item.method, count = 0, samples = {}, seen = {} }
        r.kinds[key] = kind
        r.kindOrder[#r.kindOrder + 1] = kind
    end
    kind.count += 1
    if #kind.samples >= CONFIG.SamplesPerKind then return end
    local text = serializeArgs(item.args)
    if kind.seen[text] then return end
    kind.seen[text] = true
    local source = item.source
    kind.samples[#kind.samples + 1] = {
        text = text, n = item.args.n,
        source = typeof(source) == "Instance" and pathExpr(source) or nil,
    }
end

----------------------------------------------------------------- SPY
-- Trong hook khong duoc goi method dang a:b(): no ghi de namecall method dang chay.
local function snapshot(v, depth, seen)
    if type(v) ~= "table" then
        if typeof(v) == "buffer" and buffer.len(v) <= 4096 then
            return buffer.fromstring(buffer.tostring(v))
        end
        return v
    end
    if seen[v] then return seen[v] end
    local copy = {}
    seen[v] = copy
    if depth >= CONFIG.MaxDepth then return copy end
    local count = 0
    for k, x in next, v do
        count += 1
        if count > CONFIG.MaxItems then break end
        copy[k] = snapshot(x, depth + 1, seen)
    end
    return copy
end

local function capture(remote, method, ...)
    if #queue >= CONFIG.QueueMax then
        stats.dropped += 1
        return
    end
    local args = { n = select("#", ...) }
    local seen = {}
    for i = 1, args.n do args[i] = snapshot((select(i, ...)), 0, seen) end
    local source
    if getcallingscript then
        local ok, s = pcall(getcallingscript)
        if ok then source = s end
    end
    queue[#queue + 1] = { remote = remote, method = method, args = args, source = source }
end

local function onCall(remote, method, ...)
    if not spying or not running then return end
    local name = CALL_METHOD[method]
    if not name or typeof(remote) ~= "Instance" or not REMOTE_CLASS[remote.ClassName] then return end
    if not CONFIG.IncludeExecutorCalls and checkcaller and checkcaller() then return end
    capture(remote, name, ...)
end

-- Hook chi cai mot lan moi phien game; chay lai tool thi thay env.BFRemoteToolCall
local function installHook()
    if env.BFRemoteToolHooked then return true end
    if not (hookmetamethod and getnamecallmethod) then
        return false, "Executor khong co hookmetamethod/getnamecallmethod"
    end
    local old
    local function hook(self, ...)
        local method = getnamecallmethod()
        local listener = env.BFRemoteToolCall
        if listener and CALL_METHOD[method] then
            pcall(listener, self, method, ...)
            if setnamecallmethod then setnamecallmethod(method) end
        end
        return old(self, ...)
    end
    local ok, result = pcall(hookmetamethod, game, "__namecall", newcclosure and newcclosure(hook) or hook)
    if not ok or type(result) ~= "function" then
        return false, "Hook that bai: " .. tostring(result)
    end
    old = result
    env.BFRemoteToolHooked = true
    return true
end

----------------------------------------------------------------- REPORT
local function recordText(r)
    local out = { string.format("[%s] %s  (goi %d lan)", r.class, r.name, r.calls), "  " .. r.expr }
    if r.path then
        out[#out + 1] = "  RemotePath = " .. pathTable(r.path) .. ","
    end
    for _, kind in ipairs(r.kindOrder) do
        for i, s in ipairs(kind.samples) do
            out[#out + 1] = string.format("  %s%s(%s)", i == 1 and "x" .. kind.count .. " " or "   ", kind.method, s.text)
            if kind.method == "InvokeServer" then
                out[#out + 1] = "      Args = {" .. s.text .. "},"
            end
            if s.source then out[#out + 1] = "      -- tu: " .. s.source end
        end
    end
    if r.overflow then out[#out + 1] = "  ... con " .. r.overflow .. " lan goi thuoc kieu khac chua ghi" end
    return table.concat(out, "\n")
end

local function sorted()
    local list = table.clone(order)
    table.sort(list, function(a, b)
        if a.calls ~= b.calls then return a.calls > b.calls end
        return a.expr < b.expr
    end)
    return list
end

local function report()
    local executor = "?"
    if identifyexecutor then
        local ok, name, version = pcall(identifyexecutor)
        if ok then executor = tostring(name) .. " " .. tostring(version or "") end
    end
    local out = {
        "== BF REMOTE TOOL ==",
        string.format("GameId=%s PlaceId=%s PlaceVersion=%s", tostring(game.GameId), tostring(game.PlaceId), tostring(game.PlaceVersion)),
        "Executor=" .. executor .. "  Luc=" .. os.date("!%Y-%m-%d %H:%M UTC"),
        string.format("Remote=%d  LoiGoi=%d  BoSot=%d", #order, stats.calls, stats.dropped),
        "",
    }
    for _, r in ipairs(sorted()) do out[#out + 1] = recordText(r) .. "\n" end
    return table.concat(out, "\n")
end

local function copyText(text)
    local clip = setclipboard or toclipboard
    if not clip then return false end
    return (pcall(clip, text))
end

----------------------------------------------------------------- MODULES
local modules = {}       -- danh sach record theo thu tu hien thi
local moduleRecord = {}  -- [ModuleScript] = record

local function isQuestName(name) return string.find(string.lower(name), "quest", 1, true) ~= nil end

local function moduleTag(m)
    if m.loaded == nil then return "?" end
    return m.loaded and "da nap" or "chua nap"
end

local function scanModules()
    local loaded
    if getloadedmodules then
        local ok, list = pcall(getloadedmodules)
        if ok and type(list) == "table" then
            loaded = {}
            for _, inst in ipairs(list) do loaded[inst] = true end
        end
    end
    local function add(inst)
        local path = pathOf(inst)
        if path and SKIP_SERVICE[path[1]] then return end
        local m = moduleRecord[inst]
        if not m then
            m = { inst = inst, name = inst.Name, path = path, expr = pathExpr(inst), quest = isQuestName(inst.Name) }
            moduleRecord[inst] = m
            modules[#modules + 1] = m
        end
        if loaded then m.loaded = loaded[inst] == true end
    end
    for i, inst in ipairs(game:GetDescendants()) do
        if inst.ClassName == "ModuleScript" then add(inst) end
        if i % 20000 == 0 then task.wait() end
    end
    table.sort(modules, function(a, b)
        if a.quest ~= b.quest then return a.quest end
        if a.loaded ~= b.loaded then return a.loaded == true end
        return a.expr < b.expr
    end)
    dirty = true
    return #modules
end

-- Module game da nap: require tra lai bang co san. Module chua nap: require se CHAY code cua no.
local function readModule(m)
    local finished, ok, value = false, false, nil
    local thread = task.spawn(function()
        ok, value = pcall(require, m.inst)
        local setIdentity = setthreadidentity or setidentity
        local getIdentity = getthreadidentity or getidentity
        if not ok and setIdentity and getIdentity then
            local old = getIdentity()
            setIdentity(2)
            local ok2, value2 = pcall(require, m.inst)
            setIdentity(old)
            if ok2 then ok, value = true, value2 end
        end
        finished = true
    end)
    local deadline = os.clock() + CONFIG.ModuleTimeout
    while not finished and os.clock() < deadline do task.wait() end
    if not finished then
        pcall(task.cancel, thread)
        return false, "qua " .. CONFIG.ModuleTimeout .. " giay"
    end
    return ok, value
end

-- Dem dau hieu bang quest: chuoi co chu "quest" va khoa level/lvl kem so
local function questScore(root)
    local quests, levels, budget, seen = 0, 0, CONFIG.ModuleMaxNodes, {}
    local function visit(t, depth)
        if seen[t] or depth > CONFIG.ModuleMaxDepth then return end
        seen[t] = true
        for k, v in next, t do
            budget -= 1
            if budget <= 0 then return end
            if type(k) == "string" then
                local key = string.lower(k)
                if string.find(key, "quest", 1, true) then quests += 1 end
                if string.find(key, "level", 1, true) or string.find(key, "lvl", 1, true) then
                    if type(v) == "number" or type(v) == "table" then levels += 1 end
                end
            end
            if type(v) == "string" and #v < 200 and string.find(string.lower(v), "quest", 1, true) then quests += 1 end
            if type(v) == "table" then visit(v, depth + 1) end
        end
    end
    visit(root, 0)
    return quests, levels
end

local function dumpValue(value)
    limits = {
        depth = CONFIG.ModuleMaxDepth, items = CONFIG.ModuleMaxItems,
        nodes = CONFIG.ModuleMaxNodes, pretty = 3,
    }
    local ok, text = pcall(serialize, value)
    limits = ARG_LIMITS
    return ok and text or "nil --[[loi xuat: " .. tostring(text) .. "]]"
end

local function moduleText(m, ok, value)
    local out = {
        string.format("-- [ModuleScript] %s (%s)", m.name, moduleTag(m)),
        "-- " .. m.expr,
    }
    if ok and type(value) == "table" then
        out[#out + 1] = "return " .. dumpValue(value)
        return table.concat(out, "\n")
    end
    out[#out + 1] = ok and "-- Khong tra ve bang, ma tra ve: " .. typeof(value) or "-- Khong doc duoc: " .. tostring(value)
    if decompile then
        local good, source = pcall(decompile, m.inst)
        out[#out + 1] = good and "-- Ban decompile:\n" .. tostring(source) or "-- decompile loi: " .. tostring(source)
    end
    return table.concat(out, "\n")
end

local function gameHeader()
    return string.format("-- GameId=%s PlaceId=%s PlaceVersion=%s", tostring(game.GameId),
        tostring(game.PlaceId), tostring(game.PlaceVersion))
end

local function moduleListText()
    local out = { gameHeader(), "-- Module=" .. #modules }
    for _, m in ipairs(modules) do out[#out + 1] = string.format("[%s] %s", moduleTag(m), m.expr) end
    return table.concat(out, "\n")
end

-- Chi tu dong doc module da nap, hoac module co chu "quest" trong ten
local function findQuests(progress)
    scanModules()
    local found, failed, read = {}, 0, 0
    for i, m in ipairs(table.clone(modules)) do
        if not running then return nil end
        if m.loaded or m.quest then
            read += 1
            local ok, value = readModule(m)
            if not ok then
                failed += 1
                if m.quest then found[#found + 1] = { m = m, ok = false, value = value, score = 0 } end
            elseif type(value) == "table" then
                local quests, levels = questScore(value)
                if m.quest or (quests > 0 and levels > 0) then
                    m.hit = true
                    found[#found + 1] = { m = m, ok = true, value = value, score = math.min(quests, levels) + (m.quest and 1e6 or 0) }
                end
            elseif m.quest then
                found[#found + 1] = { m = m, ok = true, value = value, score = 0 }
            end
        end
        if i % 25 == 0 then
            progress(i, #modules)
            task.wait()
        end
    end
    table.sort(found, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.m.expr < b.m.expr
    end)
    local out = { gameHeader(), string.format("-- Da doc %d module, loi %d, khop %d", read, failed, #found), "" }
    for _, f in ipairs(found) do out[#out + 1] = moduleText(f.m, f.ok, f.value) .. "\n" end
    dirty = true
    return table.concat(out, "\n"), #found, read
end

-- Luu file neu duoc, khong thi copy; tra ve cau bao trang thai
local function export(name, text)
    if writefile then
        local ok, err = pcall(writefile, name, text)
        if ok then return "Da luu workspace/" .. name end
        warn("[BF Remote] " .. tostring(err))
    end
    return copyText(text) and "Khong luu duoc file, da copy" or "Khong luu / copy duoc"
end

----------------------------------------------------------------- COMMANDS
-- Ham nao co hang so "InvokeServer"/"FireServer" thi cac chuoi con lai trong ham do
-- thuong la ten remote va ten lenh. Chi doc, khong goi ham nao.
local function findCommands(progress)
    local readConstants = (debug and debug.getconstants) or getconstants
    local readProtos = (debug and debug.getprotos) or getprotos
    if not (getgc and readConstants) then error("Executor khong co getgc/getconstants", 0) end

    local sources, sourceOrder, seenFn, seenKey = {}, {}, {}, {}
    local stat = { functions = 0, unreadable = 0, hits = 0 }

    local function describe(f)
        local ok, src, line, name = pcall(debug.info, f, "sln")
        if not ok then return "?", 0, "" end
        return tostring(src), tonumber(line) or 0, tostring(name or "")
    end

    local function visit(f, depth, parentSource)
        if seenFn[f] or depth > 8 then return end
        seenFn[f] = true
        stat.functions += 1
        local ok, constants = pcall(readConstants, f)
        if not ok or type(constants) ~= "table" then
            stat.unreadable += 1
            return
        end
        local src, line, name = describe(f)
        if src == "?" or src == "" then src = parentSource or "?" end
        local methods, strings, had = {}, {}, {}
        for _, c in next, constants do
            if type(c) == "string" and not had[c] then
                had[c] = true
                if CALL_METHOD[c] then
                    methods[#methods + 1] = c
                elseif #c > 0 and #c <= 80 then
                    strings[#strings + 1] = c
                end
            end
        end
        if #methods > 0 then
            table.sort(methods)
            table.sort(strings)
            local text = table.concat(methods, "+") .. ": "
            for i, c in ipairs(strings) do text ..= (i > 1 and ", " or "") .. quote(c) end
            local key = src .. "|" .. line .. "|" .. text
            if not seenKey[key] then
                seenKey[key] = true
                stat.hits += 1
                if not sources[src] then
                    sources[src] = {}
                    sourceOrder[#sourceOrder + 1] = src
                end
                table.insert(sources[src], { line = line, text = string.format("  dong %d %s  %s", line, name, text) })
            end
        end
        if readProtos then
            local good, protos = pcall(readProtos, f)
            if good and type(protos) == "table" then
                for _, p in next, protos do
                    if type(p) == "function" then visit(p, depth + 1, src) end
                end
            end
        end
    end

    local all = getgc()
    for i, f in ipairs(all) do
        if type(f) == "function" and not (iscclosure and iscclosure(f))
            and not (isexecutorclosure and isexecutorclosure(f)) then
            visit(f, 0)
        end
        if i % CONFIG.CommandYield == 0 then
            progress(i, #all)
            task.wait()
            if not running then return nil end
        end
    end

    table.sort(sourceOrder)
    local out = { gameHeader(), string.format("-- Da doc %d ham (%d khong doc duoc), %d ham co goi server",
        stat.functions, stat.unreadable, stat.hits) }
    for _, src in ipairs(sourceOrder) do
        out[#out + 1] = "\n[" .. src .. "]"
        table.sort(sources[src], function(a, b)
            if a.line ~= b.line then return a.line < b.line end
            return a.text < b.text
        end)
        for _, item in ipairs(sources[src]) do out[#out + 1] = item.text end
    end
    return table.concat(out, "\n"), stat.hits, stat.functions
end

----------------------------------------------------------------- SOURCES
local function hasCall(text)
    return string.find(text, "InvokeServer", 1, true) ~= nil or string.find(text, "FireServer", 1, true) ~= nil
end

-- Lay cac dong co goi server kem ngu canh; cac doan sat nhau thi gop lai
local function callExcerpt(source)
    local lines, keep = {}, {}
    for line in string.gmatch(source .. "\n", "(.-)\r?\n") do lines[#lines + 1] = line end
    for i, line in ipairs(lines) do
        if hasCall(line) then
            for j = math.max(1, i - CONFIG.ContextLines), math.min(#lines, i + CONFIG.ContextLines) do keep[j] = true end
        end
    end
    local out, last = {}, nil
    for i = 1, #lines do
        if keep[i] then
            if #out >= CONFIG.LinesPerScript then
                out[#out + 1] = "-- (con nua, da cat bot)"
                break
            end
            if last and i > last + 1 then out[#out + 1] = "  ..." end
            out[#out + 1] = i .. ": " .. string.sub(lines[i], 1, CONFIG.MaxString)
            last = i
        end
    end
    return table.concat(out, "\n")
end

-- Chay fn co gioi han thoi gian; tra ve ok, ket qua
local function callTimed(seconds, fn, ...)
    local finished, ok, value = false, false, nil
    local thread = task.spawn(function(...)
        ok, value = pcall(fn, ...)
        finished = true
    end, ...)
    local deadline = os.clock() + seconds
    while not finished and os.clock() < deadline do task.wait() end
    if not finished then
        pcall(task.cancel, thread)
        return false, "qua " .. seconds .. " giay"
    end
    return ok, value
end

-- Script co goi server, bo ban trung (vu khi cua nguoi choi khac...), CommF_ xep truoc
local function listCallers(progress)
    local found, seen, total = {}, {}, 0
    local all = game:GetDescendants()
    for i, inst in ipairs(all) do
        local class = inst.ClassName
        if class == "LocalScript" or class == "ModuleScript" or class == "Script" then
            local path = pathOf(inst)
            if path and not SKIP_SERVICE[path[1]] then
                total += 1
                local ok, code = pcall(getscriptbytecode, inst)
                if ok and type(code) == "string" and hasCall(code) and not seen[code] then
                    seen[code] = true
                    found[#found + 1] = {
                        inst = inst, expr = pathExpr(inst), size = #code,
                        main = string.find(code, "CommF_", 1, true) ~= nil,
                    }
                end
                if total % 50 == 0 then
                    progress(string.format("Loc script: %d%%", math.floor(i / #all * 100)))
                    task.wait()
                    if not running then return found, total end
                end
            end
        end
    end
    table.sort(found, function(a, b)
        if a.main ~= b.main then return a.main end
        return a.expr < b.expr
    end)
    return found, total
end

local function readSource(item, folder)
    local file
    if folder then
        local name = string.gsub(item.expr, "[^%w]+", "_")
        file = folder .. "/" .. string.sub(name, -90) .. "_" .. item.size .. ".lua"
        if isfile and readfile and isfile(file) then
            local ok, text = pcall(readfile, file)
            if ok and hasCall(text) then return true, text end
        end
    end
    local ok, source
    for try = 1, 2 do
        ok, source = callTimed(CONFIG.DecompileTimeout, decompile, item.inst)
        if ok and type(source) == "string" and hasCall(source) then
            if file then pcall(writefile, file, source) end
            return true, source
        end
        if try == 1 then task.wait(CONFIG.RetryDelay) end
        if not running then break end
    end
    return false, ok and "ket qua khong co loi goi server" or tostring(source)
end

local function collectAll(progress)
    if not (decompile and getscriptbytecode) then error("Executor thieu decompile/getscriptbytecode", 0) end
    progress("Buoc 1/2: doc bang quest...")
    local okQuest, quests = pcall(findQuests, function(i, n) progress(string.format("Buoc 1/2: module %d/%d", i, n)) end)
    if not running then return nil end
    local parts = {
        gameHeader(), "", "######## BANG QUEST ########",
        okQuest and tostring(quests) or "-- Loi: " .. tostring(quests),
        "", "######## CODE GOI SERVER ########",
    }

    local callers, total = listCallers(progress)
    local folder
    if makefolder and writefile then
        folder = CONFIG.ScriptFolder .. tostring(game.PlaceVersion)
        if not (isfolder and isfolder(folder)) and not pcall(makefolder, folder) then folder = nil end
    end
    local good, failed = 0, {}
    for i, item in ipairs(callers) do
        if not running then return nil end
        progress(string.format("Buoc 2/2: %d/%d, loi %d", i, #callers, #failed))
        local ok, source = readSource(item, folder)
        if ok then
            good += 1
            parts[#parts + 1] = "\n[" .. item.expr .. "]\n" .. callExcerpt(source)
        else
            failed[#failed + 1] = "-- " .. item.expr .. " | " .. string.sub(source, 1, 200)
        end
        -- Luu dan de lo game vang thi khong mat het
        if writefile and i % 15 == 0 then pcall(writefile, CONFIG.AllFile, table.concat(parts, "\n")) end
        task.wait()
    end
    parts[#parts + 1] = string.format("\n######## TONG KET ########\n-- %d script, %d co goi server, doc duoc %d, loi %d",
        total, #callers, good, #failed)
    for _, line in ipairs(failed) do parts[#parts + 1] = line end
    if #failed > 0 then
        -- Script khong dich duoc thi it nhat lay ten lenh tu hang so
        local okCommands, commands = pcall(findCommands, function(i, n)
            progress(string.format("Lay ten lenh bu: %d%%", math.floor(i / n * 100)))
        end)
        parts[#parts + 1] = "\n######## TEN LENH ########\n" .. tostring(okCommands and commands or "-- Loi: " .. tostring(commands))
    end
    return table.concat(parts, "\n"), good, #callers
end

----------------------------------------------------------------- UI
local view = "remote"
local COLOR = {
    bg = Color3.fromRGB(22, 24, 30), bar = Color3.fromRGB(34, 38, 48), row = Color3.fromRGB(30, 33, 42),
    text = Color3.fromRGB(232, 235, 240), dim = Color3.fromRGB(150, 156, 168),
    on = Color3.fromRGB(46, 160, 98), button = Color3.fromRGB(52, 88, 170), stop = Color3.fromRGB(176, 58, 58),
    hit = Color3.fromRGB(255, 205, 90),
}

local function make(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local gui = make("ScreenGui", { Name = "BFRemoteTool", ResetOnSpawn = false, DisplayOrder = 9999 }, nil)
if not pcall(function() gui.Parent = gethui and gethui() or game:GetService("CoreGui") end) then
    gui.Parent = player:WaitForChild("PlayerGui")
end

local frame = make("Frame", {
    Size = UDim2.fromOffset(350, 290), Position = UDim2.new(0.5, -175, 0.5, -145),
    BackgroundColor3 = COLOR.bg, BorderSizePixel = 0, ClipsDescendants = true, Active = true,
}, gui)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, frame)

local bar = make("TextLabel", {
    Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = COLOR.bar, BorderSizePixel = 0, Active = true,
    Text = "  BF Remote Tool v4", TextXAlignment = Enum.TextXAlignment.Left,
    TextColor3 = COLOR.text, Font = Enum.Font.GothamBold, TextSize = 14,
}, frame)

local function button(text, x, y, w, color, parent, onClick)
    local b = make("TextButton", {
        Size = UDim2.fromOffset(w, 28), Position = UDim2.fromOffset(x, y), BackgroundColor3 = color,
        BorderSizePixel = 0, Text = text, TextColor3 = COLOR.text, Font = Enum.Font.GothamBold, TextSize = 12,
    }, parent)
    make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
    connections[#connections + 1] = b.Activated:Connect(onClick)
    return b
end

local status = make("TextLabel", {
    Size = UDim2.new(1, -16, 0, 18), Position = UDim2.new(0, 8, 1, -21), BackgroundTransparency = 1,
    Text = "Bam QUET, hoac bat SPY roi choi binh thuong", TextColor3 = COLOR.dim, Font = Enum.Font.Gotham,
    TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
}, frame)
local function setStatus(text) status.Text = text end

local search = make("TextBox", {
    Size = UDim2.fromOffset(140, 28), Position = UDim2.fromOffset(8, 71), BackgroundColor3 = COLOR.row,
    BorderSizePixel = 0, Text = "", PlaceholderText = "Loc theo ten...", ClearTextOnFocus = false,
    TextColor3 = COLOR.text, PlaceholderColor3 = COLOR.dim, Font = Enum.Font.Gotham, TextSize = 12,
}, frame)

local list = make("ScrollingFrame", {
    Size = UDim2.new(1, -16, 1, -126), Position = UDim2.fromOffset(8, 102), BackgroundTransparency = 1,
    BorderSizePixel = 0, ScrollBarThickness = 5, CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
}, frame)
make("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, list)

local rows = {}
local function rowAt(i)
    local row = rows[i]
    if row then return row end
    row = {}
    row.button = make("TextButton", {
        Size = UDim2.new(1, -8, 0, 34), BackgroundColor3 = COLOR.row, BorderSizePixel = 0, LayoutOrder = i,
        Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = COLOR.text, Text = "",
        TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
    }, list)
    connections[#connections + 1] = row.button.Activated:Connect(function()
        local r = row.record
        if not r then return end
        if row.isModule then
            setStatus("Dang doc " .. r.name .. "...")
            task.spawn(function()
                local ok, value = readModule(r)
                if not running then return end
                local text = moduleText(r, ok, value)
                local file = "BF_Module_" .. string.gsub(r.name, "[^%w_%-]", "_") .. ".txt"
                setStatus((ok and "" or "Doc loi. ") .. export(file, text))
            end)
            return
        end
        setStatus(copyText(recordText(r)) and "Da copy: " .. r.name or "Executor khong co setclipboard")
    end)
    rows[i] = row
    return row
end

local function refresh()
    local filter, shown, isModule = string.lower(search.Text), 0, view == "module"
    for _, r in ipairs(isModule and modules or sorted()) do
        if filter == "" or string.find(string.lower(r.expr), filter, 1, true) then
            if shown >= CONFIG.MaxRows then break end
            shown += 1
            local row = rowAt(shown)
            row.record, row.isModule = r, isModule
            row.button.Visible = true
            local where = r.path and table.concat(r.path, ".") or "(ngoai game)"
            if isModule then
                row.button.TextColor3 = (r.hit or r.quest) and COLOR.hit or r.loaded and COLOR.text or COLOR.dim
                row.button.Text = string.format("  %s  [%s]\n  %s", r.name, moduleTag(r), where)
            else
                row.button.TextColor3 = r.calls > 0 and COLOR.text or COLOR.dim
                row.button.Text = string.format("  x%d  %s  [%s]\n  %s", r.calls, r.name, r.class, where)
            end
        end
    end
    for i = shown + 1, #rows do
        rows[i].record = nil
        rows[i].button.Visible = false
    end
end

local scanning = false
button("QUET", 8, 38, 48, COLOR.button, frame, function()
    if scanning then return end
    scanning = true
    setStatus("Dang quet...")
    task.spawn(function()
        local isModule = view == "module"
        local ok, result = pcall(isModule and scanModules or scan)
        scanning = false
        if not running then return end
        if ok and isModule then return setStatus("Tong " .. result .. " module. Cham vao de doc va luu") end
        setStatus(ok and string.format("Tong %d remote (+%d moi)", #order, result) or "Loi quet: " .. tostring(result))
    end)
end)

local spyButton
spyButton = button("SPY: TAT", 60, 38, 70, COLOR.stop, frame, function()
    if not spying then
        local ok, reason = installHook()
        if not ok then return setStatus(reason) end
    end
    spying = not spying
    spyButton.Text = spying and "SPY: BAT" or "SPY: TAT"
    spyButton.BackgroundColor3 = spying and COLOR.on or COLOR.stop
    setStatus(spying and "Dang ghi. Gio vao game nhan quest / danh / mua do..." or "Da dung ghi")
end)

button("COPY", 134, 38, 50, COLOR.button, frame, function()
    setStatus(copyText(view == "module" and moduleListText() or report()) and "Da copy toan bo" or "Copy that bai, thu LUU")
end)

button("LUU", 188, 38, 42, COLOR.button, frame, function()
    if not writefile then return setStatus("Executor khong co writefile, dung COPY") end
    local name = view == "module" and CONFIG.ModuleListFile or CONFIG.FileName
    local ok, err = pcall(writefile, name, view == "module" and moduleListText() or report())
    setStatus(ok and "Da luu workspace/" .. name or "Loi luu: " .. tostring(err))
end)

button("XOA", 234, 38, 42, COLOR.button, frame, function()
    if scanning then return end
    if view == "module" then
        table.clear(modules)
        table.clear(moduleRecord)
        dirty = true
        return setStatus("Da xoa danh sach module")
    end
    table.clear(store)
    table.clear(order)
    table.clear(queue)
    stats.calls, stats.dropped = 0, 0
    dirty = true
    setStatus("Da xoa danh sach")
end)

local tabButton
tabButton = button("MODULE", 280, 38, 62, COLOR.bar, frame, function()
    view = view == "remote" and "module" or "remote"
    tabButton.Text = view == "remote" and "MODULE" or "REMOTE"
    list.CanvasPosition = Vector2.new()
    refresh()
    setStatus(view == "module" and "Dang xem MODULE. Bam QUET hoac TIM QUEST" or "Dang xem REMOTE")
end)

button("LAY HET", 152, 71, 92, COLOR.on, frame, function()
    if scanning then return end
    scanning = true
    task.spawn(function()
        local ok, text, good, total = pcall(collectAll, setStatus)
        scanning = false
        if not running then return end
        if not ok then return setStatus("Loi: " .. tostring(text)) end
        setStatus(string.format("XONG %d/%d script. %s", good, total, export(CONFIG.AllFile, text)))
    end)
end)

button("TIM QUEST", 248, 71, 94, COLOR.on, frame, function()
    if scanning then return end
    scanning = true
    setStatus("Dang tim bang quest...")
    task.spawn(function()
        local ok, text, found, read = pcall(findQuests, function(i, total)
            setStatus(string.format("Dang doc module %d/%d", i, total))
        end)
        scanning = false
        if not running then return end
        if not ok then return setStatus("Loi tim quest: " .. tostring(text)) end
        setStatus(string.format("Khop %d/%d. %s", found, read, export(CONFIG.QuestFile, text)))
    end)
end)

local minimized = false
local minButton
minButton = button("-", 284, 2, 28, COLOR.bar, frame, function()
    minimized = not minimized
    frame.Size = UDim2.fromOffset(350, minimized and 32 or 290)
    minButton.Text = minimized and "+" or "-"
end)

local function stop()
    if not running then return end
    running, spying = false, false
    env.BFRemoteToolCall = nil
    env.BFRemoteToolStop = nil
    for _, c in ipairs(connections) do c:Disconnect() end
    table.clear(queue)
    gui:Destroy()
end
button("X", 316, 2, 28, COLOR.stop, frame, stop)

-- Keo menu bang chuot hoac cam ung
local dragInput, dragStart, startPos
connections[#connections + 1] = bar.InputBegan:Connect(function(input)
    local t = input.UserInputType
    if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
        dragInput, dragStart, startPos = input, input.Position, frame.Position
    end
end)
connections[#connections + 1] = UserInput.InputChanged:Connect(function(input)
    if not dragInput then return end
    if input == dragInput or (input.UserInputType == Enum.UserInputType.MouseMovement
        and dragInput.UserInputType == Enum.UserInputType.MouseButton1) then
        local d = input.Position - dragStart
        frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end)
connections[#connections + 1] = UserInput.InputEnded:Connect(function(input)
    if input == dragInput then dragInput = nil end
end)
connections[#connections + 1] = search:GetPropertyChangedSignal("Text"):Connect(function() dirty = true end)

----------------------------------------------------------------- LOOP
local lastRefresh = 0
connections[#connections + 1] = RunService.Heartbeat:Connect(function()
    local n = math.min(#queue, CONFIG.DrainPerFrame)
    if n > 0 then
        local batch = table.move(queue, 1, n, 1, {})
        local total = #queue
        table.move(queue, n + 1, total, 1)
        for i = total - n + 1, total do queue[i] = nil end
        for _, item in ipairs(batch) do
            local ok, err = pcall(processCall, item)
            if not ok then warn("[BF Remote] " .. tostring(err)) end
        end
    end
    if dirty and not minimized and os.clock() - lastRefresh > 0.5 then
        dirty, lastRefresh = false, os.clock()
        refresh()
        if spying and view == "remote" and not scanning then
            setStatus(string.format("Dang ghi: %d loi goi, %d remote, bo sot %d", stats.calls, #order, stats.dropped))
        end
    end
end)

env.BFRemoteToolCall = onCall
env.BFRemoteToolStop = stop
