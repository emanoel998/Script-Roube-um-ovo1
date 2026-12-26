--[[
=======================================================================
 ROUBE UM OVO (Steal an Egg) - HUB DO EVENTO DE NATAL (25/12 a 29/12)
 Interface: Rayfield | Arquitetura modular | Comentarios em pt-BR
=======================================================================

 O QUE E:
   Um conjunto de modulos independentes (Scanner, Combate, Krampus,
   Movimento, Debug...) ligados a uma interface Rayfield de 4 abas.

 PRINCIPIOS DE SEGURANCA / ESTABILIDADE:
   * Toda leitura de Workspace/ReplicatedStorage, todo teleporte e toda
     chamada de Remote passam por pcall.
   * Nenhum nome de RemoteEvent e fixo: o Scanner descobre tudo de forma
     dinamica (cache + botao Refresh). Um remote customizado so e usado se
     VOCE escolher um na aba Debug.
   * Loops usam task.wait() configuravel pela UI, debounce por acao e um
     limitador (janela movel) para remotes: evita kick por spam.
   * NAO existe logica de "gerar Robux" nem de "setar moeda": o script so
     automatiza acoes que um jogador faria (andar, bater, coletar, entregar).
   * O Calendario do Advento NUNCA e resgatado automaticamente: o script so
     localiza e avisa para voce resgatar manualmente antes de 26/12.

 AVISO: usar executores viola os Termos de Uso do Roblox e pode causar ban.
        Use por sua conta e risco.
=======================================================================
]]

-- =====================================================================
-- [0] GUARDA CONTRA EXECUCAO DUPLA
-- =====================================================================
local genv = (getgenv and getgenv()) or _G
if genv.__XMAS_EGG_HUB and type(genv.__XMAS_EGG_HUB.Destroy) == "function" then
    pcall(genv.__XMAS_EGG_HUB.Destroy) -- fecha a instancia anterior antes de abrir outra
end
local Hub = { Destroyed = false, Version = "1.0.0" }
genv.__XMAS_EGG_HUB = Hub

if not game:IsLoaded() then game.Loaded:Wait() end

-- =====================================================================
-- [1] SERVICOS E AMBIENTE DO EXECUTOR
-- =====================================================================
local Players           = game:GetService("Players")
local Workspace         = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService       = game:GetService("HttpService")
local TeleportService   = game:GetService("TeleportService")
local VirtualUser       = game:GetService("VirtualUser")
local Stats             = game:GetService("Stats")

local LocalPlayer = Players.LocalPlayer

-- Funcoes opcionais do executor (cada uma pode ser nil; sempre checamos antes de usar)
local Env = {
    fireprompt = fireproximityprompt,
    firetouch  = firetouchinterest,
    clipboard  = setclipboard or toclipboard or (Clipboard and Clipboard.set),
    queueTP    = queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport),
    request    = request or http_request or (syn and syn.request) or (http and http.request),
}

-- =====================================================================
-- [2] CONFIGURACAO (constantes) E ESTADO (valores ajustaveis pela UI)
-- =====================================================================
local CFG = {
    RayfieldUrls = {
        "https://sirius.menu/rayfield",
        "https://raw.githubusercontent.com/shlexware/Rayfield/main/source",
    },
    -- Janela do evento em UTC: { mes, dia, hora }
    Event = {
        StartUTC          = { 12, 25, 15 },
        EndUTC            = { 12, 29, 17 },
        AdventDeadlineUTC = { 12, 26, 0 }, -- prazo conservador para resgate MANUAL do calendario
    },
    MinTick = 0.03, -- nenhum loop roda mais rapido que isso (protecao contra travar o cliente)
    -- Intervalos (segundos) dos loops. Podem ser alterados na UI.
    Tick = { Farm = 0.15, Collect = 0.40, Krampus = 0.50, Dodge = 0.10, Gifts = 0.40, Speed = 0.25, HUD = 1.00 },
    Scanner = { TTL = 45 },
    Farm    = { TpStep = 12, StuckSeconds = 1.2, BanSeconds = 10 },
    Collect = { RetrySecs = 3.0, AvoidSteal = true }, -- AvoidSteal: ignora prompts de "roubar" (nao rouba de outros jogadores)
    Dodge   = { Hold = 0.6, StepMax = 14, MaxZoneSize = 120, StepCooldown = 0.25 },
    Gifts   = { StepSize = 25, StepDelay = 0.15 },
    Krampus = { ExitGrace = 8 },
    Speed   = { SafeMultiplier = 1.5, SensitiveRadius = 45 },
    Move    = { TpStep = 60, TpDelay = 0.06, MaxRubber = 4, RubberCooldown = 1.5 },
    Remote  = { MaxPerMinute = 80 },
    Hop     = { ReloadUrl = "" }, -- opcional: URL do seu loadstring para reexecutar apos o hop
}

local State = {
    -- toggles
    Farm = false, Collect = false, Rotation = false, Dodge = false, Gifts = false,
    Speed = false, AFK = false, AutoHop = false,
    -- farm
    maxDist = 220, safeDist = 5, attackRange = 8, attackInterval = 0.35, tpStep = false, anyNpc = false,
    -- coleta
    collectRadius = 80,
    -- krampus
    rageThreshold = 98, bossDist = 7, returnToFarm = true, forcedPhase = nil,
    dodgeRadius = 40, dodgeMargin = 5,
    giftRadius = 150, giftDelay = 1.0, requireYellow = true,
    -- movimento
    speedValue = 32, speedSafe = true, speedReapply = true, smoothTP = true, hopMin = 4,
    -- remotes
    remoteInterval = 0.35,
}

-- =====================================================================
-- [3] UTILITARIOS: Log, Maid, Debounce, Loop, Safe, UI (notificacao)
-- =====================================================================
local Log = { _last = {} }
function Log.info(...) print("[XmasEgg]", ...) end
function Log.warn(...)
    local parts = table.pack(...)
    for i = 1, parts.n do parts[i] = tostring(parts[i]) end
    local msg = table.concat(parts, " ", 1, parts.n)
    local now = os.clock()
    if Log._last[msg] and now - Log._last[msg] < 5 then return end -- evita flood no console
    Log._last[msg] = now
    warn("[XmasEgg] " .. msg)
end

-- Maid: guarda conexoes/instancias para limpar tudo em Hub.Destroy()
local Maid = {}
Maid.__index = Maid
function Maid.new() return setmetatable({ tasks = {} }, Maid) end
function Maid:Give(t) table.insert(self.tasks, t); return t end
function Maid:Clean()
    for i = #self.tasks, 1, -1 do
        local t = self.tasks[i]
        self.tasks[i] = nil
        local ty = typeof(t)
        if ty == "RBXScriptConnection" then pcall(function() t:Disconnect() end)
        elseif ty == "Instance" then pcall(function() t:Destroy() end)
        elseif ty == "function" then pcall(t) end
    end
end
Hub.maid = Maid.new()

-- Debounce: "pode executar agora?" por chave, com intervalo minimo
local Debounce = { _t = {} }
function Debounce.ready(key, interval)
    local now = os.clock()
    if now - (Debounce._t[key] or -1e9) >= interval then
        Debounce._t[key] = now
        return true
    end
    return false
end

-- Loop: laco com task.wait configuravel, pcall por passo e parada automatica
-- se o passo falhar 8 vezes seguidas (evita spam de erro e travamento).
local Loop = { _active = {} }
function Loop.start(name, getInterval, step, onFatal)
    if Loop._active[name] then return end
    local token = {}
    Loop._active[name] = token
    task.spawn(function()
        local fails = 0
        while Loop._active[name] == token and not Hub.Destroyed do
            local ok, err = pcall(step)
            if ok then
                fails = 0
            else
                fails = fails + 1
                Log.warn("loop '" .. name .. "' falhou:", err)
                if fails >= 8 then
                    Loop._active[name] = nil
                    if onFatal then pcall(onFatal, err) end
                    break
                end
            end
            task.wait(math.max(CFG.MinTick, tonumber(getInterval()) or 0.2))
        end
    end)
end
function Loop.stop(name) Loop._active[name] = nil end
function Loop.stopAll() for k in pairs(Loop._active) do Loop._active[k] = nil end end

-- Safe: leituras protegidas (Workspace/ReplicatedStorage podem mudar a qualquer hora)
local Safe = {}
function Safe.descendants(root)
    local ok, list = pcall(root.GetDescendants, root)
    return ok and list or {}
end
function Safe.fullName(inst)
    local ok, n = pcall(inst.GetFullName, inst)
    return ok and n or tostring(inst)
end

-- UI: ponte para o Rayfield (notificacoes funcionam mesmo antes da UI existir)
local UI = { rayfield = nil, toggles = {}, hud = nil, krampusHud = nil, lastHud = "", lastKHud = "" }
function UI.notify(title, content, duration)
    if UI.rayfield then
        local ok = pcall(function()
            UI.rayfield:Notify({ Title = title, Content = content, Duration = duration or 5, Image = 4483362458 })
        end)
        if ok then return end
    end
    print("[XmasEgg] " .. tostring(title) .. ": " .. tostring(content))
end
function UI.async(fn)
    task.spawn(function()
        local ok, err = pcall(fn)
        if not ok then Log.warn("acao da UI falhou:", err) end
    end)
end
function UI.setToggle(key, value)
    local t = UI.toggles[key]
    if t then pcall(function() t:Set(value) end) end
end

-- =====================================================================
-- [4] PALAVRAS-CHAVE E CLASSIFICACAO POR NOME (editaveis na aba Debug)
-- =====================================================================
local WORDS = {
    monsters = { "nutcracker", "snowman", "gingerbread", "crumbstar", "spirit", "elf", "grinch", "reindeer",
                 "monster", "monstro", "enemy", "mob", "xmas", "christmas", "natal", "cursed" },
    drops    = { "egg", "ovo", "drop", "coin", "moeda", "bell", "sino", "candy", "loot", "pickup", "collect", "orb" },
    danger   = { "warning", "danger", "alert", "telegraph", "indicator", "aoe", "marker", "mark", "zone", "hazard",
                 "slam", "shockwave", "cuidado", "perigo", "alerta" },
    gifts    = { "gift", "present", "presente" },
    deliver  = { "deliver", "delivery", "entrega", "entregar", "dropoff", "drop-off", "drop off", "altar", "santa", "devolver" },
    portal   = { "portal" },
    trails   = { "trail" },
    castle   = { "castle", "castelo" },
    spawn    = { "spawn" },
    sensitive= { "portal", "gate", "portao", "portão", "castle", "castelo", "entrada" },
    rage     = { "rage", "fury", "furia", "fúria", "anger" },
    boss     = { "krampus" },
    advent   = { "advent", "advento", "calendar", "calendario", "calendário" },
    weapons  = { "bat", "taco", "axe", "machado", "sword", "espada", "weapon", "arma" },
    steal    = { "steal", "roubar" },
    xmas     = { "christmas", "xmas", "natal", "winter", "snow" },
    awake    = { "awake", "awaken", "active", "enrage", "fight", "engaged", "acordado" },
    gateWords= { "gate", "portão", "portao", "castle", "castelo" },
    openWords= { "is open", "now open", "opened", "aberto", "aberta", "está aberto", "esta aberto" },
}

local Names = {}
function Names.hasAny(str, list) -- 'str' ja deve estar em minusculas
    for i = 1, #list do
        if string.find(str, list[i], 1, true) then return true end
    end
    return false
end
function Names.has(name, list) return Names.hasAny(string.lower(tostring(name)), list) end
function Names.parseList(text)
    local out = {}
    for token in string.gmatch(text or "", "[^,;]+") do
        token = string.lower(string.match(token, "^%s*(.-)%s*$"))
        if token ~= "" then table.insert(out, token) end
    end
    return out
end

-- Classificacao com memoria: milhares de instancias repetem o mesmo nome,
-- entao cada nome unico e analisado so uma vez (scan muito mais rapido).
local classifyMemo = {}
local function classify(name)
    local m = classifyMemo[name]
    if m ~= nil then return m end
    local l = string.lower(name)
    local f = nil
    local function add(k) f = f or {}; f[k] = true end
    if Names.hasAny(l, WORDS.drops)     then add("drop") end
    if Names.hasAny(l, WORDS.danger)    then add("danger") end
    if Names.hasAny(l, WORDS.gifts)     then add("gift") end
    if Names.hasAny(l, WORDS.deliver)   then add("deliver") end
    if Names.hasAny(l, WORDS.portal)    then add("portal") end
    if Names.hasAny(l, WORDS.trails)    then add("trail") end
    if Names.hasAny(l, WORDS.castle)    then add("castle") end
    if Names.hasAny(l, WORDS.spawn)     then add("spawn") end
    if Names.hasAny(l, WORDS.sensitive) then add("sensitive") end
    if Names.hasAny(l, WORDS.rage)      then add("rage") end
    if Names.hasAny(l, WORDS.advent)    then add("advent") end
    classifyMemo[name] = f or false
    return classifyMemo[name]
end
function Names.resetMemo() classifyMemo = {} end

-- =====================================================================
-- [5] SCANNER DINAMICO (cache + Refresh + hooks em tempo real)
--     Nao assume nomes fixos: classifica por tipo (Humanoid, Prompt, Remote)
--     e por palavras-chave. Os "sets" abaixo sao o cache consultado pelos modulos.
-- =====================================================================
local Scanner = { sets = {}, setList = {}, lastScan = 0, busy = false, inited = false }
local SET_NAMES = { "remotes", "npcs", "prompts", "drops", "gifts", "danger", "portals", "trails", "castles",
                    "spawns", "delivers", "sensitive", "advent", "rageObjs", "adventGui", "rageGui", "guiText" }
for _, n in ipairs(SET_NAMES) do
    local s = {}
    Scanner.sets[n] = s
    table.insert(Scanner.setList, s)
end
local SETS = Scanner.sets
local FLAG_TO_SET = {
    drop = "drops", gift = "gifts", danger = "danger", portal = "portals", trail = "trails", castle = "castles",
    spawn = "spawns", deliver = "delivers", sensitive = "sensitive", advent = "advent",
}
local REMOTE_CLASS = { RemoteEvent = true, RemoteFunction = true, UnreliableRemoteEvent = true }

-- Registra uma instancia do Workspace/ReplicatedStorage no cache
local function register(inst)
    local cls = inst.ClassName
    if REMOTE_CLASS[cls] then SETS.remotes[inst] = true; return end
    if cls == "ProximityPrompt" then SETS.prompts[inst] = true; return end
    if cls == "Humanoid" then
        local m = inst.Parent
        if m and m:IsA("Model") and not Players:GetPlayerFromCharacter(m) then SETS.npcs[m] = true end
        return
    end
    local f = classify(inst.Name)
    if not f then return end
    if inst:IsA("BasePart") or inst:IsA("Model") then
        for flag in pairs(f) do
            local s = FLAG_TO_SET[flag]
            if s then SETS[s][inst] = true end
        end
    elseif inst:IsA("ValueBase") and f.rage then
        SETS.rageObjs[inst] = true
    end
end

-- Registra elementos do PlayerGui (fúria, calendario, textos de aviso)
local function registerGui(inst)
    if inst:IsA("TextLabel") then SETS.guiText[inst] = true end
    local f = classify(inst.Name)
    if f then
        if f.advent then SETS.adventGui[inst] = true end
        if f.rage then SETS.rageGui[inst] = true end
    end
end

local function hookRoot(root, regFn)
    Hub.maid:Give(root.DescendantAdded:Connect(function(inst) pcall(regFn, inst) end))
    Hub.maid:Give(root.DescendantRemoving:Connect(function(inst)
        for i = 1, #Scanner.setList do Scanner.setList[i][inst] = nil end
    end))
end

function Scanner.init()
    if Scanner.inited then return end
    Scanner.inited = true
    pcall(hookRoot, Workspace, register)
    pcall(hookRoot, ReplicatedStorage, register)
    local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if pg then pcall(hookRoot, pg, registerGui) end
end

-- Varredura completa (em blocos, com task.wait para nao congelar o jogo).
-- force=true ignora o TTL do cache (botao Refresh).
function Scanner.refresh(force)
    if Scanner.busy then
        local t0 = os.clock()
        while Scanner.busy and os.clock() - t0 < 15 do task.wait(0.1) end
        return true
    end
    if not force and os.clock() - Scanner.lastScan < CFG.Scanner.TTL then return true end
    Scanner.busy = true
    local ok, err = pcall(function()
        for i = 1, #Scanner.setList do table.clear(Scanner.setList[i]) end
        local n = 0
        local function sweep(root, regFn)
            local list = Safe.descendants(root)
            for i = 1, #list do
                pcall(regFn, list[i])
                n = n + 1
                if n % 3000 == 0 then task.wait() end
            end
        end
        sweep(Workspace, register)
        sweep(ReplicatedStorage, register)
        local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if pg then sweep(pg, registerGui) end
    end)
    Scanner.busy = false
    Scanner.lastScan = os.clock()
    if not ok then Log.warn("scanner:", err) end
    return ok
end

function Scanner.counts()
    local out = {}
    for name, set in pairs(SETS) do
        local c = 0
        for _ in pairs(set) do c = c + 1 end
        out[name] = c
    end
    return out
end
function Scanner.summary()
    local c = Scanner.counts()
    return string.format("remotes=%d npcs=%d prompts=%d drops=%d presentes=%d perigo=%d portais=%d castelos=%d",
        c.remotes, c.npcs, c.prompts, c.drops, c.gifts, c.danger, c.portals, c.castles)
end

-- Lista de remotes ordenada por relevancia (palavras do evento no caminho)
local REMOTE_HINTS = { "collect", "claim", "attack", "damage", "hit", "gift", "present", "deliver", "egg", "krampus",
                       "advent", "calendar", "christmas", "xmas", "bell", "boss", "rage", "monster", "enemy", "pickup", "reward" }
function Scanner.remoteList(limit)
    local list = {}
    for r in pairs(SETS.remotes) do
        if r.Parent then
            local path = Safe.fullName(r)
            local l = string.lower(path)
            local score = 0
            for _, h in ipairs(REMOTE_HINTS) do
                if string.find(l, h, 1, true) then score = score + 1 end
            end
            table.insert(list, { inst = r, path = path, score = score })
        end
    end
    table.sort(list, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.path < b.path
    end)
    if limit then for i = #list, limit + 1, -1 do list[i] = nil end end
    return list
end

-- =====================================================================
-- [6] REMOTES SEGUROS (pcall + limitador anti-spam)
--     Nenhum remote e disparado "as cegas": so o remote customizado que
--     voce escolher na aba Debug, e sempre limitado por intervalo e por minuto.
-- =====================================================================
local Remotes = { custom = nil, useCustom = false, argMode = "Nenhum", byPath = {}, _sent = {}, _last = 0 }

local function remoteRateOk()
    local now = os.clock()
    local t = Remotes._sent
    while #t > 0 and now - t[1] > 60 do table.remove(t, 1) end -- janela movel de 60 s
    if #t >= CFG.Remote.MaxPerMinute then return false end
    return (now - Remotes._last) >= State.remoteInterval
end

function Remotes.safeFire(remote, ...)
    if typeof(remote) ~= "Instance" or not remote.Parent then return false, "remote invalido" end
    if not remoteRateOk() then return false, "limitado (anti-spam)" end
    Remotes._last = os.clock()
    table.insert(Remotes._sent, Remotes._last)
    local args = table.pack(...)
    if remote.ClassName == "RemoteFunction" then
        -- InvokeServer pode travar para sempre: roda em thread separada
        task.spawn(function()
            local ok, err = pcall(function() return remote:InvokeServer(table.unpack(args, 1, args.n)) end)
            if not ok then Log.warn("InvokeServer falhou:", err) end
        end)
        return true
    end
    local ok, err = pcall(function() remote:FireServer(table.unpack(args, 1, args.n)) end)
    if not ok then Log.warn("FireServer falhou:", err) end
    return ok, err
end

-- Usado pelo combate: dispara o remote customizado (se voce configurou um)
function Remotes.fireCustom(target)
    if not (Remotes.useCustom and Remotes.custom and target) then return end
    local mode = Remotes.argMode
    if mode == "Alvo (Model)" then
        Remotes.safeFire(Remotes.custom, target)
    elseif mode == "Alvo (Humanoid)" then
        local h = target:FindFirstChildOfClass("Humanoid")
        if h then Remotes.safeFire(Remotes.custom, h) end
    elseif mode == "Alvo (HumanoidRootPart)" then
        local r = target:FindFirstChild("HumanoidRootPart") or target.PrimaryPart
        if r then Remotes.safeFire(Remotes.custom, r) end
    else
        Remotes.safeFire(Remotes.custom)
    end
end

-- =====================================================================
-- [7] PERSONAGEM, PROMPTS E MOVIMENTO BASICO
-- =====================================================================
local Char = {}
function Char.get() return LocalPlayer.Character end
function Char.root() local c = LocalPlayer.Character; return c and c:FindFirstChild("HumanoidRootPart") end
function Char.hum() local c = LocalPlayer.Character; return c and c:FindFirstChildOfClass("Humanoid") end
function Char.alive() local h = Char.hum(); return h ~= nil and h.Health > 0 end

-- Posicao de qualquer coisa (parte, modelo, attachment, prompt)
local function positionOf(inst)
    if not inst then return nil end
    if inst:IsA("BasePart") then return inst.Position end
    if inst:IsA("Model") then
        local ok, cf = pcall(inst.GetPivot, inst)
        if ok and cf then return cf.Position end
        if inst.PrimaryPart then return inst.PrimaryPart.Position end
    end
    if inst:IsA("Attachment") then return inst.WorldPosition end
    if inst:IsA("ProximityPrompt") then return positionOf(inst.Parent) end
    return nil
end

function Char.setCFrame(cf)
    local root = Char.root()
    if not root then return false end
    local ok = pcall(function()
        root.CFrame = cf
        root.AssemblyLinearVelocity = Vector3.zero
    end)
    return ok
end

-- Raycast curto para detectar parede entre dois pontos
function Char.pathBlocked(from, to, extraIgnore)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ign = {}
    local c = Char.get()
    if c then table.insert(ign, c) end
    if extraIgnore then for _, i in ipairs(extraIgnore) do table.insert(ign, i) end end
    params.FilterDescendantsInstances = ign
    local ok, hit = pcall(Workspace.Raycast, Workspace, from, to - from, params)
    if ok and hit and hit.Instance and hit.Instance.CanCollide then return true, hit end
    return false
end

-- Um unico passo curto em direcao a um ponto (cada tick do loop chama de novo).
-- Passos pequenos = sem "blink" gigante = menos rubberband.
function Char.stepToward(pos, stopDist, maxStep)
    local root = Char.root()
    if not root then return false end
    local cur = root.Position
    local rem = pos - cur
    local d = rem.Magnitude
    if d <= stopDist + 0.5 then return true end
    local move = math.min(maxStep, d - stopDist)
    Char.setCFrame(CFrame.new(cur + rem.Unit * move) * root.CFrame.Rotation)
    return (d - move) <= stopDist + 0.5
end

-- Teleporte "suave": vai em passos, confere se o servidor reverteu (rubberband)
-- e desiste depois de algumas tentativas. Retorna ok, motivo.
function Char.teleportSmooth(destCF, opts)
    opts = opts or {}
    local root = Char.root()
    if not root then return false, "sem personagem" end
    if not (State.smoothTP or opts.step) then
        return Char.setCFrame(destCF), "teleporte direto"
    end
    local step  = opts.step  or CFG.Move.TpStep
    local delay = opts.delay or CFG.Move.TpDelay
    local dest  = destCF.Position
    local rubber, guard = 0, 0
    while true do
        guard = guard + 1
        if guard > 400 or Hub.Destroyed then return false, "limite de passos" end
        if opts.abort and opts.abort() then return false, "cancelado" end -- ex.: toggle desligado no meio do caminho
        root = Char.root()
        if not root then return false, "personagem sumiu" end
        local cur = root.Position
        local rem = dest - cur
        local d = rem.Magnitude
        if d <= 2 then Char.setCFrame(destCF); return true end
        local move = math.min(step, d)
        local np = cur + rem.Unit * move
        local isLast = (move >= d)
        if not Char.setCFrame(isLast and destCF or (CFrame.new(np) * root.CFrame.Rotation)) then
            return false, "falha no teleporte"
        end
        task.wait(delay)
        root = Char.root()
        if not root then return false, "personagem sumiu" end
        if (root.Position - np).Magnitude > 12 then -- servidor puxou de volta
            rubber = rubber + 1
            if rubber >= CFG.Move.MaxRubber then return false, "rubberband (o servidor reverteu o teleporte)" end
            task.wait(CFG.Move.RubberCooldown)
        elseif isLast then
            return true
        end
    end
end

-- Prompts (ProximityPrompt)
local Prompts = {}
function Prompts.text(p)
    return string.lower((p.ActionText or "") .. " " .. (p.ObjectText or "") .. " " .. (p.Parent and p.Parent.Name or ""))
end
function Prompts.find(inst)
    if inst:IsA("ProximityPrompt") then return inst end
    local ok, p = pcall(inst.FindFirstChildWhichIsA, inst, "ProximityPrompt", true)
    return ok and p or nil
end
function Prompts.trigger(p)
    if not p or not p.Parent or not p.Enabled then return false end
    if Env.fireprompt then
        return (pcall(Env.fireprompt, p))
    end
    -- alternativa nativa (sem funcao do executor): segurar/soltar o prompt
    return (pcall(function()
        p:InputHoldBegin()
        task.wait(math.min((p.HoldDuration or 0) + 0.05, 3))
        p:InputHoldEnd()
    end))
end

-- =====================================================================
-- [8] ESTADO COMPARTILHADO DOS MODULOS (declarado antes das funcoes)
-- =====================================================================
local Combat = {
    status = { state = "Inativo", target = nil, dist = nil },
    current = nil, busyUntil = 0,
    _stuckT = 0, _stuckPos = Vector3.zero, _stuck = 0,
}
local Dodge = { holdUntil = 0, dodges = 0 }
local Gifts = {
    status = "Inativo", busyUntil = 0, assumeUntil = 0, lastDeliverAt = -100, delivered = 0,
    blocked = setmetatable({}, { __mode = "k" }), yellowMemo = setmetatable({}, { __mode = "k" }),
}
local Collect = { status = "Inativo", tried = setmetatable({}, { __mode = "k" }), attempts = setmetatable({}, { __mode = "k" }) }
local Krampus = {
    phase = "FARM", rage = nil, rageSrc = nil, boss = nil, lastLocate = 0, lastBossSeen = 0,
    hintUntil = 0, returnCF = nil,
}

-- =====================================================================
-- [9] EVENTO (datas em UTC) E TEMPO RESTANTE
-- =====================================================================
local Event = {}
local function utcStamp(year, spec)
    return DateTime.fromUniversalTime(year, spec[1], spec[2], spec[3], 0, 0).UnixTimestamp
end
local function fmtDur(sec)
    sec = math.max(0, math.floor(sec))
    local d = math.floor(sec / 86400)
    local h = math.floor((sec % 86400) / 3600)
    local m = math.floor((sec % 3600) / 60)
    if d > 0 then return string.format("%dd %02dh %02dm", d, h, m) end
    return string.format("%02dh %02dm", h, m)
end
function Event.status()
    local ok, res = pcall(function()
        local now = DateTime.now()
        local y = now:ToUniversalTime().Year
        local s   = utcStamp(y, CFG.Event.StartUTC)
        local e   = utcStamp(y, CFG.Event.EndUTC)
        local adv = utcStamp(y, CFG.Event.AdventDeadlineUTC)
        local t = now.UnixTimestamp
        local label
        if t < s then label = "ainda não começou (faltam " .. fmtDur(s - t) .. ")"
        elseif t <= e then label = "ATIVO - termina em " .. fmtDur(e - t)
        else label = "encerrado (janela 25/12 a 29/12)" end
        local advLabel
        if t > adv then advLabel = "prazo de 26/12 já passou - confira o timer no jogo"
        else advLabel = "faltam " .. fmtDur(adv - t) end
        return { active = (t >= s and t <= e), label = label, advLabel = advLabel, advLeft = adv - t }
    end)
    if ok then return res end
    return { active = false, label = "data indisponível", advLabel = "?", advLeft = 0 }
end

-- =====================================================================
-- [10] TELEPORTES (resolve locais pelo Scanner e valida se existem)
-- =====================================================================
local Teleports = {}

local function nearestInSet(set, refPos, pred)
    local best, bestD
    for inst in pairs(set) do
        if inst.Parent and (not pred or pred(inst)) then
            local p = positionOf(inst)
            if p then
                local d = refPos and (p - refPos).Magnitude or 0
                if not bestD or d < bestD then best, bestD = inst, d end
            end
        end
    end
    return best, bestD
end

-- Ponto no chao, do lado de FORA do objeto (evita cair dentro de castelo/portal)
function Teleports.outsideCF(inst, fromPos)
    local center, size
    if inst:IsA("Model") then
        local ok, cf, sz = pcall(inst.GetBoundingBox, inst)
        if ok and cf then center, size = cf.Position, sz end
    elseif inst:IsA("BasePart") then
        center, size = inst.Position, inst.Size
    end
    if not center then return nil end
    local radius = math.min(math.max(size.X, size.Z) / 2, 120)
    local dir = Vector3.new(fromPos.X - center.X, 0, fromPos.Z - center.Z)
    if dir.Magnitude < 1 then dir = Vector3.new(0, 0, 1) end
    local target = center + dir.Unit * (radius + 10)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local c = Char.get()
    params.FilterDescendantsInstances = c and { c } or {}
    local ok, hit = pcall(Workspace.Raycast, Workspace,
        Vector3.new(target.X, center.Y + size.Y / 2 + 60, target.Z), Vector3.new(0, -400, 0), params)
    if ok and hit then
        return CFrame.new(target.X, hit.Position.Y + 3.5, target.Z)
    end
    return CFrame.new(target.X, center.Y + 4, target.Z)
end

-- key: "spawn" | "portal" | "castle"  ->  { inst, pos, cf }  ou  nil, motivo
function Teleports.resolve(key)
    local root = Char.root()
    local me = root and root.Position or Vector3.zero

    if key == "spawn" then
        local sp = LocalPlayer.RespawnLocation
        if not (sp and sp.Parent) then
            local ok, found = pcall(function() return Workspace:FindFirstChildWhichIsA("SpawnLocation", true) end)
            sp = ok and found or nil
        end
        if not sp then
            sp = nearestInSet(SETS.spawns, me, function(i) return i:IsA("BasePart") end)
        end
        if not sp then return nil, "Spawn não encontrado (tente Refresh Scanner)." end
        local p = positionOf(sp)
        local h = sp:IsA("BasePart") and sp.Size.Y / 2 or 1
        return { inst = sp, pos = p, cf = CFrame.new(p + Vector3.new(0, h + 3.5, 0)) }

    elseif key == "portal" then
        -- Escolhe o portal mais proximo da "Trails" (loja ao lado do portal de Natal)
        local trails = {}
        for inst in pairs(SETS.trails) do
            if inst.Parent then
                local tp = positionOf(inst)
                if tp then table.insert(trails, tp) end
            end
        end
        local best, bestScore
        for inst in pairs(SETS.portals) do
            if inst.Parent then
                local pp = positionOf(inst)
                if pp then
                    local score = 0
                    if #trails > 0 then
                        score = math.huge
                        for _, tp in ipairs(trails) do score = math.min(score, (tp - pp).Magnitude) end
                    end
                    local label = string.lower(inst.Name .. " " .. (inst.Parent and inst.Parent.Name or ""))
                    if Names.hasAny(label, WORDS.xmas) then score = score - 150 end
                    if not bestScore or score < bestScore then best, bestScore = inst, score end
                end
            end
        end
        if not best then return nil, "Portal do Mundo de Natal não encontrado (tente Refresh Scanner)." end
        local pos = positionOf(best)
        local cf = Teleports.outsideCF(best, me) or CFrame.new(pos + Vector3.new(0, 5, 0))
        return { inst = best, pos = pos, cf = cf }

    elseif key == "castle" then
        local best, bestScore
        for inst in pairs(SETS.castles) do
            if inst.Parent then
                local p = positionOf(inst)
                if p then
                    local score = (p - me).Magnitude
                    if Names.has(inst.Name, WORDS.boss) then score = score - 5000 end -- prefere "Krampus Castle"
                    if not bestScore or score < bestScore then best, bestScore = inst, score end
                end
            end
        end
        if not best then
            return nil, "Castelo do Krampus não encontrado. Se o jogo usa StreamingEnabled, chegue mais perto e use Refresh Scanner."
        end
        local pos = positionOf(best)
        local cf = Teleports.outsideCF(best, me) or CFrame.new(pos + Vector3.new(0, 8, 0))
        return { inst = best, pos = pos, cf = cf }
    end
    return nil, "local desconhecido"
end

function Teleports.go(key)
    if not Debounce.ready("tp_" .. key, 1.5) then
        UI.notify("Teleporte", "Aguarde um instante...", 2)
        return false
    end
    local loc, why = Teleports.resolve(key)
    if not loc then
        Scanner.refresh(true) -- segunda chance: refaz o cache
        loc, why = Teleports.resolve(key)
    end
    if not loc then
        UI.notify("Teleporte", tostring(why or "Local não encontrado."), 7)
        return false
    end
    local ok, err = Char.teleportSmooth(loc.cf)
    if ok then UI.notify("Teleporte", "Chegou: " .. key, 3)
    else UI.notify("Teleporte", "Falhou: " .. tostring(err), 6) end
    return ok
end

-- =====================================================================
-- [11] ALVOS (MONSTROS) E COMBATE
-- =====================================================================
local Targets = { banned = setmetatable({}, { __mode = "k" }) }
function Targets.rootOf(model)
    return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
end
function Targets.alive(model)
    if not (model and model.Parent) then return false end
    local h = model:FindFirstChildOfClass("Humanoid")
    return h ~= nil and h.Health > 0
end
function Targets.ban(model, secs) Targets.banned[model] = os.clock() + secs end
function Targets.isBanned(model)
    local t = Targets.banned[model]
    return t ~= nil and t > os.clock()
end
function Targets.insideCharacter(inst)
    for _, plr in ipairs(Players:GetPlayers()) do
        local c = plr.Character
        if c and inst:IsDescendantOf(c) then return true end
    end
    return false
end

-- Alvo valido mais proximo: NPC com Humanoid vivo, dentro da distancia maxima,
-- nome compativel com as palavras-chave (ou qualquer NPC se "anyNpc"), nao banido.
function Targets.pickMonster(pos)
    local myChar = Char.get()
    local best, bestD
    for model in pairs(SETS.npcs) do
        if model.Parent and model ~= myChar and not Targets.isBanned(model) and Targets.alive(model)
           and not Players:GetPlayerFromCharacter(model) then
            local r = Targets.rootOf(model)
            if r then
                local d = (r.Position - pos).Magnitude
                if d <= State.maxDist and (not bestD or d < bestD) then
                    local lname = string.lower(model.Name)
                    local isBoss = Names.hasAny(lname, WORDS.boss) -- o chefe e tratado pelo modulo Krampus
                    if not isBoss and (State.anyNpc or Names.hasAny(lname, WORDS.monsters)) then
                        -- com "qualquer NPC", ignora lojistas (NPCs que tem ProximityPrompt)
                        if not (State.anyNpc and model:FindFirstChildWhichIsA("ProximityPrompt", true)) then
                            best, bestD = model, d
                        end
                    end
                end
            end
        end
    end
    return best, bestD
end

-- Equipa a arma (bat/axe/etc.) pela mochila, se necessario
function Combat.equip()
    local char, hum = Char.get(), Char.hum()
    if not (char and hum) then return nil end
    local held = char:FindFirstChildOfClass("Tool")
    if held and Names.has(held.Name, WORDS.weapons) then return held end
    if not Debounce.ready("equip", 1.0) then return nil end
    local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
    if bp then
        for _, t in ipairs(bp:GetChildren()) do
            if t:IsA("Tool") and Names.has(t.Name, WORDS.weapons) then
                pcall(function() hum:EquipTool(t) end)
                return t
            end
        end
    end
    return nil
end

function Combat.attack(target)
    if not Debounce.ready("attack", State.attackInterval) then return end
    local tool = Combat.equip()
    if tool then
        pcall(function() tool:Activate() end)
    else
        Combat.status.state = "Sem arma equipável (ajuste as palavras da arma na aba Debug)"
    end
    Remotes.fireCustom(target) -- no-op, a menos que voce tenha escolhido um remote na aba Debug
end

-- Aproximacao: caminhada (MoveTo) com deteccao de travamento, ou passos curtos de teleporte
function Combat.approach(target, hum, mp, tp, safeDist, attackRange)
    local flat = Vector3.new(tp.X - mp.X, 0, tp.Z - mp.Z)
    local fd = flat.Magnitude
    if fd < 0.1 then return end
    local dir = flat.Unit
    local stopAt = (safeDist + attackRange) / 2 -- meio da faixa [distancia segura, alcance]

    if State.tpStep then
        local step = math.min(CFG.Farm.TpStep, math.max(0, fd - stopAt))
        if step > 0.5 then
            local root = Char.root()
            if root then
                Char.setCFrame(CFrame.new(mp.X + dir.X * step, tp.Y, mp.Z + dir.Z * step) * root.CFrame.Rotation)
            end
        end
        return
    end

    -- Anti-travamento em parede: se quase nao saiu do lugar, pula; se persistir, bane o alvo
    local now = os.clock()
    if now - Combat._stuckT >= CFG.Farm.StuckSeconds then
        if (mp - Combat._stuckPos).Magnitude < 1.5 then
            Combat._stuck = Combat._stuck + 1
            pcall(function() hum.Jump = true end)
            if Combat._stuck >= 2 then
                Targets.ban(target, CFG.Farm.BanSeconds)
                Combat._stuck, Combat.current = 0, nil
                Combat.status.state = "Preso em obstáculo - trocando de alvo"
                return
            end
        else
            Combat._stuck = 0
        end
        Combat._stuckT, Combat._stuckPos = now, mp
    end
    pcall(function() hum:MoveTo(Vector3.new(tp.X, mp.Y, tp.Z) - dir * stopAt) end)
end

-- Um "tick" de combate contra um alvo (usado pelo Farm e pelo modo Castelo)
function Combat.engage(target, safeDist, attackRange)
    local root, hum = Char.root(), Char.hum()
    local tRoot = Targets.rootOf(target)
    if not (root and hum and tRoot) then return end
    Combat.busyUntil = os.clock() + 0.6
    local mp, tp = root.Position, tRoot.Position
    local delta = tp - mp
    local dist = delta.Magnitude
    Combat.status.target, Combat.status.dist = target.Name, dist

    if dist < safeDist then -- dentro da zona segura: recua
        local away = Vector3.new(-delta.X, 0, -delta.Z)
        if away.Magnitude < 0.1 then away = Vector3.new(1, 0, 0) end
        pcall(function() hum:MoveTo(mp + away.Unit * (safeDist - dist + 1.5)) end)
        Combat.status.state = "Recuando (distância segura)"
        return
    end
    if dist > attackRange then
        Combat.status.state = "Aproximando"
        Combat.approach(target, hum, mp, tp, safeDist, attackRange)
        return
    end
    Combat.status.state = "Atacando"
    Combat._stuckT, Combat._stuckPos, Combat._stuck = os.clock(), mp, 0 -- zera a deteccao de travamento
    local flat = Vector3.new(tp.X - mp.X, 0, tp.Z - mp.Z)
    if flat.Magnitude > 0.5 and Debounce.ready("face", 0.15) then -- "mira" no alvo
        pcall(function() root.CFrame = CFrame.lookAt(mp, Vector3.new(tp.X, mp.Y, tp.Z)) end)
    end
    Combat.attack(target)
end

-- =====================================================================
-- [12] AUTO FARM (monstros) - tambem usado pela Rotacao do Krampus
-- =====================================================================
local Farm = {}
local function farmStep()
    local now = os.clock()
    if not Char.alive() then Combat.status.state = "Morto / aguardando respawn"; return end
    if now < Dodge.holdUntil then Combat.status.state = "Desviando de marca vermelha"; return end
    if now < Gifts.busyUntil then Combat.status.state = "Entregando presente"; return end
    local root = Char.root()
    if not root then return end

    -- Quem manda: a Rotacao do Krampus (fase) ou o toggle manual de Farm
    local mode
    if State.Rotation and Krampus.phase == "CASTLE" then mode = "boss"
    elseif State.Farm or (State.Rotation and Krampus.phase == "FARM") then mode = "monsters"
    else return end

    local target
    if mode == "boss" then
        if Krampus.boss and Targets.alive(Krampus.boss) then target = Krampus.boss end
    else
        local cur = Combat.current
        if cur and cur.Parent and Targets.alive(cur) and not Targets.isBanned(cur) then
            local r = Targets.rootOf(cur)
            if r and (r.Position - root.Position).Magnitude <= State.maxDist then target = cur end
        end
        if not target then
            target = Targets.pickMonster(root.Position)
        end
    end
    Combat.current = target
    if not target then
        Combat.status.target, Combat.status.dist = nil, nil
        Combat.status.state = (mode == "boss") and "Aguardando o chefe" or "Procurando alvo (ajuste distância/palavras)"
        return
    end

    local safe, range
    if mode == "boss" then safe = State.bossDist else safe = State.safeDist end
    range = math.max(State.attackRange, safe + 1.5)
    Combat.engage(target, safe, range)
end

function Farm.sync()
    if State.Farm or State.Rotation then
        Loop.start("farm", function() return CFG.Tick.Farm end, farmStep, function()
            State.Farm, State.Rotation = false, false
            UI.setToggle("farm", false)
            UI.setToggle("rotation", false)
            UI.notify("Farm", "Parado após erros repetidos. Veja o console.", 6)
        end)
    else
        Loop.stop("farm")
        Combat.status.state, Combat.status.target, Combat.status.dist = "Inativo", nil, nil
        Combat.current = nil
    end
end

-- =====================================================================
-- [13] AUTO COLETAR OVOS / DROPS PROXIMOS
-- =====================================================================
local function hasInteraction(item)
    local prompt = Prompts.find(item)
    if prompt then return prompt, nil end
    if item:IsA("BasePart") and item:FindFirstChildWhichIsA("TouchTransmitter") then return nil, item end
    if item:IsA("Model") then
        local tp = item:FindFirstChildWhichIsA("TouchTransmitter", true)
        if tp then return nil, tp.Parent end
    end
    return nil, nil
end

local function collectStep()
    if not Char.alive() then Collect.status = "Morto"; return end
    local now = os.clock()
    if now < Combat.busyUntil or now < Gifts.busyUntil or now < Dodge.holdUntil then
        Collect.status = "Aguardando (combate/desvio)"
        return
    end
    local root = Char.root()
    if not root then return end
    local pos = root.Position

    local best, bestD, bestPrompt, bestTouch, bestWalk
    for item in pairs(SETS.drops) do
        local last = Collect.tried[item]
        if item.Parent and (not last or now - last > CFG.Collect.RetrySecs) then
            local f = classify(item.Name)
            if not (f and (f.deliver or f.gift)) then -- presentes/entrega sao do modulo Krampus
                local p = positionOf(item)
                if p then
                    local d = (p - pos).Magnitude
                    if d <= State.collectRadius and (not bestD or d < bestD) and not Targets.insideCharacter(item) then
                        local prompt, touch = hasInteraction(item)
                        local stealPrompt = prompt and CFG.Collect.AvoidSteal and Names.hasAny(Prompts.text(prompt), WORDS.steal)
                        local okPrompt = prompt and prompt.Enabled and not stealPrompt
                        local walkOver = (not prompt) and (not touch) and item:IsA("BasePart")
                            and not item.CanCollide and item.Size.Magnitude < 8
                        if okPrompt or touch or walkOver then
                            best, bestD = item, d
                            bestPrompt, bestTouch, bestWalk = (okPrompt and prompt or nil), touch, walkOver
                        end
                    end
                end
            end
        end
    end
    if not best then Collect.status = "Nada por perto"; return end

    local p = positionOf(best)
    local reach = 3
    if bestPrompt then reach = math.max(2, math.min(bestPrompt.MaxActivationDistance or 8, 10) - 1.5) end
    if bestWalk then reach = 1.2 end

    if bestD > reach then -- aproxima em passos curtos
        local n = (Collect.attempts[best] or 0) + 1
        Collect.attempts[best] = n
        if n > 14 then Collect.tried[best] = now; Collect.attempts[best] = nil; return end
        Collect.status = "Indo até: " .. best.Name
        Char.stepToward(p, reach * 0.6, 20)
        return
    end

    Collect.tried[best] = now
    Collect.attempts[best] = nil
    if bestPrompt then
        Prompts.trigger(bestPrompt)
    elseif bestTouch and Env.firetouch then
        pcall(function()
            Env.firetouch(root, bestTouch, 0)
            task.wait()
            Env.firetouch(root, bestTouch, 1)
        end)
    end
    Collect.status = "Coletou: " .. best.Name
end

-- =====================================================================
-- [14] CALENDARIO DO ADVENTO (so localiza e AVISA - resgate e manual)
-- =====================================================================
local Advent = {}
function Advent.manualMessage()
    local ev = Event.status()
    return "Resgate o Calendário do Advento MANUALMENTE antes de 26/12 (" .. ev.advLabel .. ").\n"
        .. "Abra o menu do Evento de Natal pelo botão do ovo vermelho (lado direito, abaixo de 'Pets'), "
        .. "vá na aba Calendário do Advento e clique no dia disponível. Confira o timer dentro do jogo."
end
function Advent.find()
    local f = { prompts = {}, guis = {}, objs = {} }
    for p in pairs(SETS.prompts) do
        if p.Parent and Names.hasAny(Prompts.text(p), WORDS.advent) then table.insert(f.prompts, p) end
    end
    for g in pairs(SETS.adventGui) do if g.Parent then table.insert(f.guis, g) end end
    for o in pairs(SETS.advent) do if o.Parent then table.insert(f.objs, o) end end
    return f
end
-- goThere=true: teleporta para perto do prompt (se for um objeto do mapa). NUNCA aciona o resgate.
function Advent.locate(goThere)
    Scanner.refresh(false)
    local f = Advent.find()
    local n = 0
    for _, p in ipairs(f.prompts) do n = n + 1; Log.info("Advento [Prompt]:", Safe.fullName(p)) end
    for i, g in ipairs(f.guis) do if i <= 8 then n = n + 1; Log.info("Advento [GUI]:", Safe.fullName(g)) end end
    for i, o in ipairs(f.objs) do if i <= 8 then n = n + 1; Log.info("Advento [Objeto]:", Safe.fullName(o)) end end
    local head = (n > 0) and ("Encontrei " .. n .. " item(ns) (caminhos no console).\n")
        or "Nenhum prompt/UI do calendário foi detectado automaticamente.\n"
    UI.notify("Calendário do Advento", head .. Advent.manualMessage(), 15)
    if goThere then
        local p = f.prompts[1]
        local pos = p and positionOf(p.Parent)
        if pos then
            local ok, err = Char.teleportSmooth(CFrame.new(pos + Vector3.new(0, 3, 3)))
            if not ok then UI.notify("Advento", "Teleporte falhou: " .. tostring(err), 5) end
        else
            UI.notify("Advento", "Não há objeto do mapa para visitar: o calendário parece ser só UI (menu do ovo vermelho).", 7)
        end
    end
end

-- =====================================================================
-- [15] DESVIO DE MARCAS VERMELHAS (DANGER ZONES)
--      Detecta por consulta espacial (GetPartBoundsInRadius) as partes
--      "de alerta": nome suspeito, cor vermelha, decal vermelho ou attachment
--      de aviso - sempre planas e sem colisao (marcas no chao).
-- =====================================================================
local DangerMemo = setmetatable({}, { __mode = "k" })
local function isReddish(c)
    return c.R > 0.6 and c.G < 0.38 and c.B < 0.38 and (c.R - math.max(c.G, c.B)) > 0.3
end

local function isDangerPart(part)
    local now = os.clock()
    local cached = DangerMemo[part]
    if cached and now - cached.t < 0.75 then return cached.v end
    local v = false
    if not part.CanCollide and part.Transparency < 0.98 then
        local s = part.Size
        if s.Y <= 4 and s.X <= CFG.Dodge.MaxZoneSize and s.Z <= CFG.Dodge.MaxZoneSize then
            local f = classify(part.Name)
            local parent = part.Parent
            local pf = (parent and parent ~= Workspace) and classify(parent.Name) or false
            if (f and f.danger) or (pf and pf.danger) then
                v = true
            elseif isReddish(part.Color) and s.Y <= 1.5 then
                v = true
            else
                for _, ch in ipairs(part:GetChildren()) do
                    local c = ch.ClassName
                    if c == "Decal" or c == "Texture" then
                        if ch.Transparency < 0.98 and isReddish(ch.Color3) then v = true; break end
                    elseif c == "Attachment" then
                        local af = classify(ch.Name)
                        if af and af.danger then v = true; break end
                    end
                end
            end
        end
    end
    DangerMemo[part] = { t = now, v = v }
    return v
end

-- Estamos dentro da zona (com margem)? Retorna inside, centro, raio aproximado
local function zoneInfo(part, pos, margin)
    local center = part.Position
    if math.abs(pos.Y - center.Y) > 12 then return false end
    local s = part.Size
    if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder then
        local ry = part.CFrame.RightVector.Y
        if ry < 0.7 and ry > -0.7 then return false end -- disco precisa estar "deitado" no chao
        local r = math.max(s.Y, s.Z) / 2 + margin
        local flat = Vector3.new(pos.X - center.X, 0, pos.Z - center.Z).Magnitude
        return flat <= r, center, r
    end
    if math.abs(part.CFrame.UpVector.Y) < 0.7 then return false end
    local lp = part.CFrame:PointToObjectSpace(pos)
    local inside = math.abs(lp.X) <= s.X / 2 + margin and math.abs(lp.Z) <= s.Z / 2 + margin
    local r = 0.5 * math.sqrt(s.X * s.X + s.Z * s.Z) + margin
    return inside, center, r
end

local function dodgeStep()
    local root = Char.root()
    if not root or not Char.alive() then return end
    local pos = root.Position
    local params = OverlapParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local c = Char.get()
    params.FilterDescendantsInstances = c and { c } or {}
    params.MaxParts = 250
    local ok, parts = pcall(Workspace.GetPartBoundsInRadius, Workspace, pos, State.dodgeRadius, params)
    if not ok or not parts then return end

    local worst, worstC, worstPen
    for _, part in ipairs(parts) do
        if isDangerPart(part) then
            local inside, center, r = zoneInfo(part, pos, State.dodgeMargin)
            if inside then
                local pen = r - Vector3.new(pos.X - center.X, 0, pos.Z - center.Z).Magnitude
                if not worstPen or pen > worstPen then worst, worstC, worstPen = part, center, pen end
            end
        end
    end
    if not worst then return end

    Dodge.holdUntil = os.clock() + CFG.Dodge.Hold -- pausa farm/coleta por um instante
    if not Debounce.ready("dodge_move", CFG.Dodge.StepCooldown) then return end

    -- Candidatos: recuo radial + desvio lateral (perpendicular a direcao do alvo)
    local faceDir
    local cur = Combat.current
    local tr = cur and cur.Parent and Targets.rootOf(cur)
    if tr then faceDir = Vector3.new(tr.Position.X - pos.X, 0, tr.Position.Z - pos.Z) end
    local away = Vector3.new(pos.X - worstC.X, 0, pos.Z - worstC.Z)
    if away.Magnitude < 0.2 then away = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) end
    away = away.Unit
    local step = CFG.Dodge.StepMax
    local cands = { pos + away * step }
    if faceDir and faceDir.Magnitude > 0.5 then
        local lat = Vector3.new(-faceDir.Z, 0, faceDir.X).Unit
        table.insert(cands, pos + lat * step)
        table.insert(cands, pos - lat * step)
    end
    local best, bestScore
    for _, cnd in ipairs(cands) do
        local d = Vector3.new(cnd.X - worstC.X, 0, cnd.Z - worstC.Z).Magnitude
        local blocked = Char.pathBlocked(pos, cnd)
        local score = d - (blocked and 1000 or 0) -- evita candidatos atras de parede
        if not bestScore or score > bestScore then best, bestScore = cnd, score end
    end
    local hum = Char.hum()
    if best and bestScore > -500 then
        Char.setCFrame(CFrame.new(best) * root.CFrame.Rotation)
        if hum then pcall(function() hum:MoveTo(best) end) end
        Dodge.dodges = Dodge.dodges + 1
    elseif hum then
        pcall(function() hum.Jump = true end) -- tudo bloqueado: pelo menos pula
    end
end

-- =====================================================================
-- [16] AUTO DEVOLVER PRESENTES AMARELOS (com delay anti-rubberband)
-- =====================================================================
local function isYellow(c) return c.R > 0.7 and c.G > 0.55 and c.B < 0.5 and (c.R - c.B) > 0.35 end

function Gifts.isYellow(inst)
    local memo = Gifts.yellowMemo[inst]
    local now = os.clock()
    if memo and now - memo.t < 5 then return memo.v end
    local v = false
    local l = string.lower(inst.Name)
    if string.find(l, "yellow", 1, true) or string.find(l, "amarel", 1, true)
       or string.find(l, "gold", 1, true) or string.find(l, "dourad", 1, true) then
        v = true
    elseif inst:IsA("BasePart") then
        v = isYellow(inst.Color)
    else
        local n = 0
        for _, d in ipairs(inst:GetDescendants()) do
            if d:IsA("BasePart") then
                n = n + 1
                if isYellow(d.Color) then v = true; break end
                if n >= 15 then break end
            end
        end
    end
    Gifts.yellowMemo[inst] = { t = now, v = v }
    return v
end

-- Candidatos: objetos com nome de presente + prompts cujo texto fala de presente
function Gifts.candidates()
    local out = {}
    for inst in pairs(SETS.gifts) do
        if inst.Parent then table.insert(out, { inst = inst, prompt = Prompts.find(inst) }) end
    end
    for p in pairs(SETS.prompts) do
        if p.Parent and p.Enabled then
            local t = Prompts.text(p)
            if Names.hasAny(t, WORDS.gifts) and not Names.hasAny(t, WORDS.deliver) then
                table.insert(out, { inst = p.Parent, prompt = p })
            end
        end
    end
    return out
end

-- Ponto de entrega: prompt "entregar/devolver" ou objeto com nome de entrega
function Gifts.findDelivery(refPos)
    local best, bestD
    local function consider(pos, prompt)
        if not pos then return end
        local d = (pos - refPos).Magnitude
        if not bestD or d < bestD then best, bestD = { pos = pos, prompt = prompt }, d end
    end
    for p in pairs(SETS.prompts) do
        if p.Parent and p.Enabled then
            local t = Prompts.text(p)
            if Names.hasAny(t, WORDS.deliver) and not Names.hasAny(t, WORDS.steal) then
                consider(positionOf(p.Parent), p)
            end
        end
    end
    if not best then
        for inst in pairs(SETS.delivers) do
            if inst.Parent then consider(positionOf(inst), Prompts.find(inst)) end
        end
    end
    return best
end

-- Esta carregando um presente? (item no personagem, ou "assumido" logo apos coletar)
function Gifts.carrying()
    local now = os.clock()
    if now < Gifts.assumeUntil then return true end
    if now - Gifts.lastDeliverAt < 8 then return false end -- da tempo do jogo atualizar o inventario
    local char = Char.get()
    if not char then return false end
    for _, c in ipairs(char:GetChildren()) do
        if (c:IsA("Tool") or c:IsA("Accessory") or c:IsA("Model")) and Names.has(c.Name, WORDS.gifts) then
            return true
        end
    end
    return false
end

local function giftsStep()
    if not Char.alive() then Gifts.status = "Morto"; return end
    if os.clock() < Dodge.holdUntil then Gifts.status = "Desviando"; return end
    local root = Char.root()
    if not root then return end

    -- 1) Entregar
    if Gifts.carrying() then
        Gifts.busyUntil = os.clock() + 2
        local dp = Gifts.findDelivery(root.Position)
        if not dp then
            Gifts.status = "Com presente, mas sem ponto de entrega (Refresh Scanner)"
            Gifts.assumeUntil = 0
            return
        end
        Gifts.status = "Entregando (passos curtos)..."
        local ok, err = Char.teleportSmooth(CFrame.new(dp.pos + Vector3.new(0, 3, 0)),
            { step = CFG.Gifts.StepSize, delay = CFG.Gifts.StepDelay, abort = function() return not State.Gifts end })
        if not ok then
            Gifts.status = "Falha na entrega: " .. tostring(err)
            task.wait(State.giftDelay * 2)
            return
        end
        task.wait(State.giftDelay) -- anti-rubberband: espera o servidor "aceitar" a posicao
        if dp.prompt then Prompts.trigger(dp.prompt) end
        task.wait(State.giftDelay)
        Gifts.assumeUntil, Gifts.lastDeliverAt = 0, os.clock()
        Gifts.delivered = Gifts.delivered + 1
        Gifts.status = "Entregue (#" .. Gifts.delivered .. ")"
        return
    end

    -- 2) Procurar presente amarelo
    local now = os.clock()
    local best, bestD
    for _, c in ipairs(Gifts.candidates()) do
        local blockedUntil = Gifts.blocked[c.inst]
        if not (blockedUntil and blockedUntil > now) then
            local p = positionOf(c.inst)
            if p then
                local d = (p - root.Position).Magnitude
                if d <= State.giftRadius and (not bestD or d < bestD)
                   and (not State.requireYellow or Gifts.isYellow(c.inst)) then
                    best, bestD = c, d
                end
            end
        end
    end
    if not best then Gifts.status = "Sem presente amarelo por perto"; return end

    Gifts.busyUntil = now + 1.5
    local p = positionOf(best.inst)
    local reach = best.prompt and math.max(2, math.min(best.prompt.MaxActivationDistance or 8, 10) - 1.5) or 3
    if bestD > reach then
        Gifts.status = "Indo ao presente"
        Char.stepToward(p, reach * 0.6, CFG.Gifts.StepSize) -- passo limitado = menos rubberband
        return
    end
    if best.prompt then
        Prompts.trigger(best.prompt)
    elseif Env.firetouch then
        local part = best.inst:IsA("BasePart") and best.inst or best.inst:FindFirstChildWhichIsA("BasePart", true)
        if part then
            pcall(function()
                Env.firetouch(root, part, 0)
                task.wait()
                Env.firetouch(root, part, 1)
            end)
        end
    end
    Gifts.assumeUntil = now + 6
    Gifts.blocked[best.inst] = now + 5
    task.wait(State.giftDelay)
    Gifts.status = "Presente coletado"
end

-- =====================================================================
-- [17] KRAMPUS: ROTACAO FARM <-> CASTELO (fúria, chefe e portão)
--      Le a fúria de: NumberValue/Atributo/GUI (texto com % ou barra).
--      Se nada for detectavel, use "Forçar fase" na aba Krampus.
-- =====================================================================
local function parsePercent(text)
    local a, b = string.match(text, "(%d+%.?%d*)%s*/%s*(%d+%.?%d*)")
    if a and b and tonumber(b) and tonumber(b) > 0 then return tonumber(a) / tonumber(b) * 100 end
    local p = string.match(text, "(%d+%.?%d*)%s*%%")
    if p then return tonumber(p) end
    return nil
end

local function ancestorHas(inst, list)
    local a, depth = inst.Parent, 0
    while a and depth < 8 do
        if Names.has(a.Name, list) then return true end
        a, depth = a.Parent, depth + 1
    end
    return false
end

-- Descobre (e guarda em cache) de onde ler a fúria
function Krampus.locateRage()
    for lbl in pairs(SETS.guiText) do -- 1) texto do HUD com "%" e palavra de fúria
        if lbl.Parent and lbl.Text ~= "" and parsePercent(lbl.Text)
           and (Names.has(lbl.Text, WORDS.rage) or Names.has(lbl.Name, WORDS.rage) or ancestorHas(lbl, WORDS.rage)) then
            return { kind = "guitext", inst = lbl }
        end
    end
    for v in pairs(SETS.rageObjs) do -- 2) NumberValue/IntValue
        if v.Parent and (v:IsA("NumberValue") or v:IsA("IntValue")) then return { kind = "value", inst = v } end
    end
    for _, holder in ipairs({ Workspace, ReplicatedStorage, LocalPlayer }) do -- 3) atributos
        local ok, attrs = pcall(holder.GetAttributes, holder)
        if ok then
            for k, v in pairs(attrs) do
                if type(v) == "number" and Names.has(k, WORDS.rage) then return { kind = "attr", inst = holder, key = k } end
            end
        end
    end
    for g in pairs(SETS.rageGui) do -- 4) container de GUI: procura texto "%" ou barra de preenchimento
        if g.Parent and g:IsA("GuiObject") then
            for _, d in ipairs(g:GetDescendants()) do
                if d:IsA("TextLabel") and parsePercent(d.Text) then return { kind = "guitext", inst = d } end
            end
            for _, d in ipairs(g:GetDescendants()) do
                if d:IsA("Frame") and Names.has(d.Name, { "fill", "bar", "progress", "inner" })
                   and d.Parent and d.Parent:IsA("GuiObject") then
                    return { kind = "guifill", inst = d }
                end
            end
        end
    end
    return nil
end

function Krampus.readRage()
    local src = Krampus.rageSrc
    if not src then return nil end
    local inst = src.inst
    if src.kind ~= "attr" and not (inst and inst.Parent) then Krampus.rageSrc = nil; return nil end
    local v
    local ok = pcall(function()
        if src.kind == "value" then
            v = inst.Value
            if inst.ClassName == "NumberValue" and v <= 1 then v = v * 100 end
        elseif src.kind == "attr" then
            v = inst:GetAttribute(src.key)
            if type(v) == "number" and v <= 1 then v = v * 100 end
        elseif src.kind == "guitext" then
            v = parsePercent(inst.Text)
        elseif src.kind == "guifill" then
            local pw = inst.Parent.AbsoluteSize.X
            if pw > 0 then v = inst.AbsoluteSize.X / pw * 100 end
        end
    end)
    if not ok or type(v) ~= "number" then return nil end
    return math.clamp(v, 0, 100)
end

function Krampus.findBoss()
    local me = Char.root()
    local best, bestD
    for model in pairs(SETS.npcs) do
        if model.Parent and Names.has(model.Name, WORDS.boss) and Targets.alive(model) then
            local r = Targets.rootOf(model)
            if r then
                local d = me and (r.Position - me.Position).Magnitude or 0
                if not bestD or d < bestD then best, bestD = model, d end
            end
        end
    end
    return best
end

-- O chefe tem atributo booleano de "acordado/ativo"?
function Krampus.bossAwake(boss)
    local hum = boss:FindFirstChildOfClass("Humanoid")
    for _, holder in ipairs({ boss, hum }) do
        local ok, attrs = pcall(holder.GetAttributes, holder)
        if ok then
            for k, v in pairs(attrs) do
                if v == true and Names.has(k, WORDS.awake) then return true end
            end
        end
    end
    return false
end

-- Aviso na tela de que o portao do castelo abriu (texto contendo "gate/castle" + "open")
function Krampus.gateHint()
    local now = os.clock()
    if now < Krampus.hintUntil then return true end
    for lbl in pairs(SETS.guiText) do
        if lbl.Parent and lbl.Visible and lbl.TextTransparency < 1 then
            local t = string.lower(lbl.Text)
            if t ~= "" and #t < 200 and Names.hasAny(t, WORDS.gateWords) and Names.hasAny(t, WORDS.openWords) then
                Krampus.hintUntil = now + 20
                return true
            end
        end
    end
    return false
end

function Krampus.switch(want)
    local prev = Krampus.phase
    Krampus.phase = want
    Combat.current = nil
    if want == "CASTLE" then
        local root = Char.root()
        Krampus.returnCF = root and root.CFrame or nil
        UI.notify("Krampus", "Chefe acordou / fúria cheia: modo CASTELO.", 5)
        local loc = Teleports.resolve("castle")
        if loc and root and (loc.pos - root.Position).Magnitude > 120 then
            local ok, err = Char.teleportSmooth(loc.cf)
            if not ok then Log.warn("teleporte ao castelo falhou:", err) end
        end
    else
        if prev == "CASTLE" and State.returnToFarm and Krampus.returnCF then
            Char.teleportSmooth(Krampus.returnCF)
        end
        UI.notify("Krampus", "Fase de FARM: enchendo a fúria.", 4)
    end
end

local function krampusStep()
    local now = os.clock()
    if not Krampus.rageSrc and now - Krampus.lastLocate > 6 then
        Krampus.lastLocate = now
        Krampus.rageSrc = Krampus.locateRage()
    end
    local rage = Krampus.readRage()
    local boss = Krampus.findBoss()
    Krampus.rage, Krampus.boss = rage, boss
    if boss then Krampus.lastBossSeen = now end

    local want
    if State.forcedPhase then
        want = State.forcedPhase
    else
        local awake = boss ~= nil and Krampus.bossAwake(boss)
        local hint = Krampus.gateHint()
        local rageFull = rage ~= nil and rage >= State.rageThreshold
        if Krampus.phase == "CASTLE" then
            -- histerese: so volta ao farm se o chefe sumiu por um tempo e nao ha sinais de luta
            local gone = (not boss) and (now - Krampus.lastBossSeen > CFG.Krampus.ExitGrace)
            local longGone = (not boss) and (now - Krampus.lastBossSeen > 20)
            if gone and not hint and (not rageFull or longGone) then want = "FARM" else want = "CASTLE" end
        else
            want = (awake or hint or rageFull) and "CASTLE" or "FARM"
        end
    end
    if want ~= Krampus.phase then Krampus.switch(want) end
end

-- =====================================================================
-- [18] MOVIMENTO: SPEED BOOST (com modo Safe e reaplicacao no respawn)
--      O modo Safe: (1) nunca aplica mais que baseline x multiplicador,
--      (2) volta ao valor original perto de portais/portoes/castelo, para
--      nao interferir nas checagens de entrada (que usam o stat de velocidade).
-- =====================================================================
local Speed = { baseline = 16, lastApplied = nil, conn = nil }

function Speed.hook()
    local hum = Char.hum()
    if not hum then return end
    if Speed.conn then pcall(function() Speed.conn:Disconnect() end) end
    Speed.baseline = hum.WalkSpeed
    Speed.lastApplied = nil
    -- Se o PROPRIO jogo mudar o WalkSpeed, atualizamos o valor-base (nao brigamos com ele)
    Speed.conn = hum:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
        if hum.WalkSpeed ~= Speed.lastApplied then Speed.baseline = hum.WalkSpeed end
    end)
end
Hub.maid:Give(function() if Speed.conn then pcall(function() Speed.conn:Disconnect() end) end end)

function Speed.nearSensitive()
    local root = Char.root()
    if not root then return false end
    local pos = root.Position
    for inst in pairs(SETS.sensitive) do
        if inst.Parent then
            local p = positionOf(inst)
            if p and (p - pos).Magnitude <= CFG.Speed.SensitiveRadius then return true end
        end
    end
    return false
end

function Speed.target()
    local t = State.speedValue
    if State.speedSafe then
        t = math.min(t, Speed.baseline * CFG.Speed.SafeMultiplier)
        t = math.max(t, Speed.baseline) -- Safe so aumenta, nunca reduz abaixo do normal
        if Speed.nearSensitive() then t = Speed.baseline end
    end
    return math.max(t, 1)
end

local function speedStep()
    if not State.Speed then return end
    local hum = Char.hum()
    if not hum or hum.Health <= 0 then return end
    local t = Speed.target()
    if math.abs(hum.WalkSpeed - t) > 0.01 then
        Speed.lastApplied = t
        pcall(function() hum.WalkSpeed = t end)
    end
end

function Speed.restore()
    local hum = Char.hum()
    if hum and Speed.lastApplied then
        pcall(function() hum.WalkSpeed = Speed.baseline end)
    end
    Speed.lastApplied = nil
end

-- =====================================================================
-- [19] ANTI-AFK
-- =====================================================================
local AFK = { conn = nil }
function AFK.set(on)
    if on and not AFK.conn then
        AFK.conn = LocalPlayer.Idled:Connect(function()
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new(0, 0))
            end)
        end)
    elseif (not on) and AFK.conn then
        AFK.conn:Disconnect()
        AFK.conn = nil
    end
end
Hub.maid:Give(function() AFK.set(false) end)

-- =====================================================================
-- [20] SERVER HOP (procura servidor mais cheio, sem lotar)
-- =====================================================================
local Hop = { busy = false, tried = {}, lowSince = nil }

function Hop.fetch(cursor)
    local url = string.format(
        "https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Desc&excludeFullGames=true&limit=100", game.PlaceId)
    if cursor then url = url .. "&cursor=" .. cursor end
    local body
    pcall(function() body = game:HttpGet(url) end)
    if (not body) and Env.request then
        pcall(function()
            local r = Env.request({ Url = url, Method = "GET" })
            body = r and r.Body
        end)
    end
    if not body then return nil end
    local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
    return ok and data or nil
end

function Hop.pick()
    local candidates, cursor = {}, nil
    local cur = #Players:GetPlayers()
    for _ = 1, 3 do -- ate 3 paginas, com pausa (a API tem rate limit)
        local data = Hop.fetch(cursor)
        if not (data and data.data) then break end
        for _, s in ipairs(data.data) do
            if s.id ~= game.JobId and not Hop.tried[s.id] and s.playing and s.maxPlayers
               and s.playing < s.maxPlayers - 1 and s.playing > cur then
                table.insert(candidates, s)
            end
        end
        cursor = data.nextPageCursor
        if not cursor then break end
        task.wait(0.8)
    end
    table.sort(candidates, function(a, b) return a.playing > b.playing end)
    return candidates
end

function Hop.go()
    if Hop.busy or not Debounce.ready("hop", 20) then
        UI.notify("Server Hop", "Aguarde alguns segundos antes de tentar de novo.", 3)
        return
    end
    Hop.busy = true
    UI.notify("Server Hop", "Procurando servidor mais cheio...", 4)
    local list = Hop.pick()
    if #list == 0 then
        UI.notify("Server Hop", "Nenhum servidor melhor encontrado (você já deve estar em um cheio).", 6)
        Hop.busy = false
        return
    end
    if CFG.Hop.ReloadUrl ~= "" and Env.queueTP then
        pcall(Env.queueTP, 'loadstring(game:HttpGet("' .. CFG.Hop.ReloadUrl .. '"))()')
    end
    for i = 1, math.min(5, #list) do
        local s = list[i]
        Hop.tried[s.id] = true
        UI.notify("Server Hop", string.format("Entrando em servidor com %d/%d jogadores...", s.playing, s.maxPlayers), 4)
        local ok, err = pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, s.id, LocalPlayer)
        if not ok then Log.warn("TeleportToPlaceInstance falhou:", err) end
        task.wait(10) -- se ainda estamos aqui, o teleporte falhou: tenta o proximo
        if Hub.Destroyed then break end
    end
    Hop.busy = false
end

Hub.maid:Give(TeleportService.TeleportInitFailed:Connect(function(_, result, msg)
    Log.warn("TeleportInitFailed:", tostring(result), tostring(msg))
end))

local function autoHopStep()
    if not State.AutoHop then return end
    if #Players:GetPlayers() < State.hopMin then
        Hop.lowSince = Hop.lowSince or os.clock()
        if os.clock() - Hop.lowSince >= 90 then -- servidor vazio por 90 s seguidos
            Hop.lowSince = nil
            Hop.go()
        end
    else
        Hop.lowSince = nil
    end
end

-- =====================================================================
-- [21] DEBUG: DUMP DE WORKSPACE / REMOTES / PROMPTS / GUI
--      Imprime no console e copia para a area de transferencia, para voce
--      ajustar palavras-chave/paths quando o jogo atualizar.
-- =====================================================================
local Dump = { last = "" }

function Dump.run()
    Scanner.refresh(true)
    local L = {}
    local function add(s) L[#L + 1] = s end
    local function head(s) add(""); add("===== " .. s .. " =====") end

    add("DUMP - Hub de Natal v" .. Hub.Version .. " | PlaceId=" .. tostring(game.PlaceId) .. " | JobId=" .. tostring(game.JobId))
    add("Scanner: " .. Scanner.summary())
    add(string.format("Executor: fireproximityprompt=%s firetouchinterest=%s clipboard=%s request=%s",
        tostring(Env.fireprompt ~= nil), tostring(Env.firetouch ~= nil), tostring(Env.clipboard ~= nil), tostring(Env.request ~= nil)))

    head("REMOTES (ordenados por relevância, até 250)  [score] caminho <classe>")
    for _, e in ipairs(Scanner.remoteList(250)) do
        add(string.format("[%d] %s <%s>", e.score, e.path, e.inst.ClassName))
    end

    head("RAIZ: filhos diretos de Workspace e ReplicatedStorage")
    for _, root in ipairs({ Workspace, ReplicatedStorage }) do
        add("-- " .. root.Name)
        local ok, kids = pcall(root.GetChildren, root)
        if ok then
            for i, k in ipairs(kids) do
                if i > 150 then add("  ... (+" .. (#kids - 150) .. " itens)"); break end
                add(string.format("  %s <%s> (%d filhos)", k.Name, k.ClassName, #k:GetChildren()))
            end
        end
    end

    head("NPCs / HUMANOIDS agrupados por nome")
    local groups, order = {}, {}
    for m in pairs(SETS.npcs) do
        if m.Parent then
            local g = groups[m.Name]
            if not g then g = { n = 0, path = Safe.fullName(m) }; groups[m.Name] = g; table.insert(order, m.Name) end
            g.n = g.n + 1
        end
    end
    table.sort(order)
    for _, name in ipairs(order) do add(string.format("%s x%d (ex.: %s)", name, groups[name].n, groups[name].path)) end

    head("PROXIMITYPROMPTS agrupados por Acao | Objeto | Pai (até 150)")
    local pg, porder = {}, {}
    for p in pairs(SETS.prompts) do
        if p.Parent then
            local key = (p.ActionText or "") .. " | " .. (p.ObjectText or "") .. " | " .. (p.Parent and p.Parent.Name or "?")
            local g = pg[key]
            if not g then g = { n = 0, path = Safe.fullName(p) }; pg[key] = g; table.insert(porder, key) end
            g.n = g.n + 1
        end
    end
    table.sort(porder)
    for i, key in ipairs(porder) do
        if i > 150 then add("... (mais prompts omitidos)"); break end
        add(string.format("%s x%d (ex.: %s)", key, pg[key].n, pg[key].path))
    end

    local function listSet(title, set, limit)
        head(title)
        local n = 0
        for inst in pairs(set) do
            if inst.Parent then
                n = n + 1
                if n <= limit then add(Safe.fullName(inst) .. " <" .. inst.ClassName .. ">") end
            end
        end
        add("(total: " .. n .. ")")
    end
    listSet("DROPS candidatos (nomes de ovo/moeda/sino...)", SETS.drops, 25)
    listSet("PRESENTES candidatos", SETS.gifts, 25)
    listSet("PONTOS DE ENTREGA candidatos", SETS.delivers, 15)
    listSet("MARCAS DE PERIGO por nome", SETS.danger, 15)
    listSet("PORTAIS", SETS.portals, 15)
    listSet("TRAILS (loja ao lado do portal)", SETS.trails, 10)
    listSet("CASTELO", SETS.castles, 15)
    listSet("SPAWNS", SETS.spawns, 10)
    listSet("OBJETOS DO ADVENTO (mapa)", SETS.advent, 10)
    listSet("GUI do ADVENTO", SETS.adventGui, 10)
    listSet("GUI/VALORES de FÚRIA", SETS.rageGui, 10)
    listSet("VALORES (NumberValue/IntValue) de fúria", SETS.rageObjs, 10)

    head("FÚRIA / CHEFE detectados agora")
    local src = Krampus.rageSrc
    add("Fonte da fúria: " .. (src and (src.kind .. " -> " .. Safe.fullName(src.inst) .. (src.key and (" [" .. src.key .. "]") or "")) or "não detectada"))
    add("Leitura: " .. (Krampus.rage and string.format("%.1f%%", Krampus.rage) or "n/d"))
    add("Chefe: " .. (Krampus.boss and Safe.fullName(Krampus.boss) or "não encontrado"))

    Dump.last = table.concat(L, "\n")
    for i, line in ipairs(L) do
        print(line)
        if i % 80 == 0 then task.wait() end -- nao engasga o console
    end
    local copied = Env.clipboard and pcall(Env.clipboard, Dump.last)
    UI.notify("Dump concluído", #L .. " linhas no console (F9)." .. (copied and " Copiado para a área de transferência." or " (sem setclipboard no executor)"), 8)
end

-- =====================================================================
-- [22] ENCERRAMENTO (Hub.Destroy) E EVENTOS DE PERSONAGEM
-- =====================================================================
function Hub.Destroy()
    if Hub.Destroyed then return end
    Hub.Destroyed = true
    Loop.stopAll()
    pcall(Speed.restore)
    Hub.maid:Clean()
    if UI.rayfield then pcall(function() UI.rayfield:Destroy() end) end
    if genv.__XMAS_EGG_HUB == Hub then genv.__XMAS_EGG_HUB = nil end
end

Hub.maid:Give(LocalPlayer.CharacterAdded:Connect(function(char)
    Combat.current = nil
    task.spawn(function()
        char:WaitForChild("Humanoid", 10)
        task.wait(0.6)
        Speed.hook()
        if State.Speed and not State.speedReapply then -- usuario NAO quer reaplicar apos respawn
            State.Speed = false
            Loop.stop("speed")
            UI.setToggle("speed", false)
        end
    end)
end))

-- =====================================================================
-- [23] HUD (status ao vivo)
-- =====================================================================
local function hudStep()
    if not UI.hud then return end
    local ev = Event.status()
    local c = Combat.status
    local ping = "?"
    pcall(function() ping = string.format("%d ms", math.floor(Stats.Network.ServerStatsItem["Data Ping"]:GetValue())) end)

    local lines = {
        "Evento: " .. ev.label,
        "Estado: " .. tostring(c.state) .. " | Alvo: " .. (c.target or "-") .. (c.dist and string.format(" (%.1f studs)", c.dist) or ""),
        "Coleta: " .. Collect.status .. " | Presentes: " .. Gifts.status,
        "Servidor: " .. #Players:GetPlayers() .. "/" .. Players.MaxPlayers .. " jogadores | ping " .. ping .. " | job " .. string.sub(game.JobId, 1, 8),
        "Advento: resgate MANUAL antes de 26/12 (" .. ev.advLabel .. ")",
    }
    local content = table.concat(lines, "\n")
    if content ~= UI.lastHud then
        UI.lastHud = content
        pcall(function() UI.hud:Set({ Title = "Status ao vivo", Content = content }) end)
    end

    if UI.krampusHud then
        local src = Krampus.rageSrc
        local k = {
            "Fase: " .. Krampus.phase .. (State.forcedPhase and " (FORÇADA)" or " (automática)"),
            "Fúria: " .. (Krampus.rage and string.format("%.0f%%", Krampus.rage) or "não detectada") ..
                (src and (" | fonte: " .. src.kind) or ""),
            "Chefe: " .. (Krampus.boss and (Krampus.boss.Name .. " (vivo)") or "não encontrado"),
            "Desvios: " .. Dodge.dodges .. " | Presentes entregues: " .. Gifts.delivered,
        }
        local kc = table.concat(k, "\n")
        if kc ~= UI.lastKHud then
            UI.lastKHud = kc
            pcall(function() UI.krampusHud:Set({ Title = "Status do Krampus", Content = kc }) end)
        end
    end
end

-- =====================================================================
-- [24] INTERFACE RAYFIELD
-- =====================================================================
local function loadRayfield()
    for _, url in ipairs(CFG.RayfieldUrls) do
        local ok, lib = pcall(function() return loadstring(game:HttpGet(url))() end)
        if ok and lib then return lib end
        Log.warn("não consegui carregar o Rayfield de", url)
    end
    return nil
end

local Rayfield = loadRayfield()
if not Rayfield then
    warn("[XmasEgg] Rayfield indisponível. Verifique sua conexão/executor e tente de novo.")
    Hub.Destroy()
    return
end
UI.rayfield = Rayfield

local Window = Rayfield:CreateWindow({
    Name = "Roube um Ovo - Natal",
    LoadingTitle = "Roube um Ovo - Evento de Natal",
    LoadingSubtitle = "Hub modular v" .. Hub.Version,
    -- Salvar configuracao fica DESLIGADO de proposito: assim nenhum toggle liga sozinho ao abrir.
    ConfigurationSaving = { Enabled = false },
    Discord = { Enabled = false },
    KeySystem = false,
})

-- Helpers de UI (reduzem repeticao)
local ICON = 4483362458
local function addToggle(tab, key, name, default, cb)
    UI.toggles[key] = tab:CreateToggle({
        Name = name, CurrentValue = default or false, Flag = "tg_" .. key,
        Callback = function(v) UI.async(function() cb(v) end) end,
    })
end
local function addSlider(tab, key, name, min, max, inc, default, suffix, cb)
    tab:CreateSlider({
        Name = name, Range = { min, max }, Increment = inc, Suffix = suffix or "",
        CurrentValue = default, Flag = "sl_" .. key, Callback = function(v) cb(v) end,
    })
end
local function addButton(tab, name, fn)
    tab:CreateButton({ Name = name, Callback = function() UI.async(fn) end })
end
-- Liga/desliga um loop e mantem o toggle da UI coerente se o loop morrer por erro
local function loopToggle(stateKey, toggleKey, loopName, tickKey, step, onStop)
    return function(v)
        State[stateKey] = v
        if v then
            Loop.start(loopName, function() return CFG.Tick[tickKey] end, step, function()
                State[stateKey] = false
                UI.setToggle(toggleKey, false)
                UI.notify("Parado", loopName .. " foi desligado após erros repetidos (veja o console).", 6)
            end)
        else
            Loop.stop(loopName)
            if onStop then pcall(onStop) end
        end
    end
end

-- ---------------------------------------------------------------------
-- ABA 1: EVENTO & FARM
-- ---------------------------------------------------------------------
local TabFarm = Window:CreateTab("Evento & Farm", ICON)

TabFarm:CreateSection("Status ao vivo")
UI.hud = TabFarm:CreateParagraph({ Title = "Status ao vivo", Content = "Iniciando..." })

TabFarm:CreateSection("Auto Farm de Monstros (Mundo de Natal / Cursed Bells)")
addToggle(TabFarm, "farm", "Auto Farm Monstros", false, function(v) State.Farm = v; Farm.sync() end)
addSlider(TabFarm, "maxDist", "Distância máxima do alvo", 30, 600, 10, State.maxDist, " studs", function(v) State.maxDist = v end)
addSlider(TabFarm, "safeDist", "Distância segura (não chegar mais perto)", 2, 15, 1, State.safeDist, " studs", function(v) State.safeDist = v end)
addSlider(TabFarm, "atkRange", "Alcance de ataque", 4, 20, 1, State.attackRange, " studs", function(v) State.attackRange = v end)
addSlider(TabFarm, "atkInt", "Intervalo entre ataques", 0.1, 1.5, 0.05, State.attackInterval, " s", function(v) State.attackInterval = v end)
addSlider(TabFarm, "tickFarm", "Intervalo do loop de farm (task.wait)", 0.05, 1, 0.05, CFG.Tick.Farm, " s", function(v) CFG.Tick.Farm = v end)
addToggle(TabFarm, "tpStep", "Aproximar por teleporte curto (ajuda com paredes; mais arriscado)", false, function(v) State.tpStep = v end)
addToggle(TabFarm, "anyNpc", "Aceitar qualquer NPC com Humanoid (ignora palavras-chave)", false, function(v) State.anyNpc = v end)

TabFarm:CreateSection("Auto Coletar Ovos / Drops próximos")
addToggle(TabFarm, "collect", "Auto Coletar Ovos / Drops", false, loopToggle("Collect", "collect", "collect", "Collect", collectStep, function()
    Collect.status = "Inativo"
end))
addSlider(TabFarm, "collectRadius", "Distância máxima dos drops", 10, 400, 5, State.collectRadius, " studs", function(v) State.collectRadius = v end)
addSlider(TabFarm, "tickCollect", "Intervalo do loop de coleta", 0.1, 2, 0.05, CFG.Tick.Collect, " s", function(v) CFG.Tick.Collect = v end)

TabFarm:CreateSection("Calendário do Advento (resgate MANUAL)")
TabFarm:CreateParagraph({
    Title = "Atenção: resgate manual antes de 26/12",
    Content = "O script NUNCA resgata o calendário sozinho. Ele só tenta localizar o prompt/UI e avisa. "
        .. "Caminho no jogo: botão do ovo vermelho (lado direito, abaixo de 'Pets') > Calendário do Advento > clique no dia. "
        .. "Confira o timer dentro do jogo (as fontes divergem entre 26/12 e 28/12).",
})
addButton(TabFarm, "Procurar Calendário do Advento (UI/Prompt)", function() Advent.locate(false) end)
addButton(TabFarm, "Ir até o calendário (se for um objeto do mapa)", function() Advent.locate(true) end)
addButton(TabFarm, "Mostrar lembrete de resgate manual", function() UI.notify("Calendário do Advento", Advent.manualMessage(), 15) end)

-- ---------------------------------------------------------------------
-- ABA 2: KRAMPUS BOSS
-- ---------------------------------------------------------------------
local TabKrampus = Window:CreateTab("Krampus Boss", ICON)

TabKrampus:CreateSection("Status")
UI.krampusHud = TabKrampus:CreateParagraph({ Title = "Status do Krampus", Content = "Aguardando..." })

TabKrampus:CreateSection("Rotação automática: Farm (enche a fúria) <-> Castelo (chefe acordado)")
addToggle(TabKrampus, "rotation", "Auto Rotação Batalha do Krampus", false, function(v)
    State.Rotation = v
    if v then
        Krampus.phase = "FARM"
        Loop.start("krampus", function() return CFG.Tick.Krampus end, krampusStep, function()
            State.Rotation = false
            UI.setToggle("rotation", false)
            UI.notify("Krampus", "Rotação parada após erros repetidos (veja o console).", 6)
            Farm.sync()
        end)
    else
        Loop.stop("krampus")
    end
    Farm.sync() -- liga/desliga o loop de combate conforme necessario
end)
addSlider(TabKrampus, "rage", "Fúria mínima para ir ao castelo", 50, 100, 1, State.rageThreshold, " %", function(v) State.rageThreshold = v end)
addSlider(TabKrampus, "bossDist", "Distância do chefe (modo castelo)", 4, 20, 1, State.bossDist, " studs", function(v) State.bossDist = v end)
addToggle(TabKrampus, "returnFarm", "Voltar ao local de farm ao sair do castelo", true, function(v) State.returnToFarm = v end)
addButton(TabKrampus, "Forçar fase: FARM", function() State.forcedPhase = "FARM"; UI.notify("Krampus", "Fase forçada: FARM", 3) end)
addButton(TabKrampus, "Forçar fase: CASTELO", function() State.forcedPhase = "CASTLE"; UI.notify("Krampus", "Fase forçada: CASTELO", 3) end)
addButton(TabKrampus, "Voltar ao modo automático", function() State.forcedPhase = nil; UI.notify("Krampus", "Fase automática.", 3) end)
addButton(TabKrampus, "Reescanear fonte da fúria", function()
    Scanner.refresh(true)
    Krampus.rageSrc = Krampus.locateRage()
    local s = Krampus.rageSrc
    UI.notify("Fúria", s and ("Fonte: " .. s.kind .. " -> " .. Safe.fullName(s.inst)) or "Nenhuma barra/valor de fúria detectado. Use 'Forçar fase' ou rode o Dump.", 8)
end)

TabKrampus:CreateSection("Desvio de marcas vermelhas (danger zones)")
addToggle(TabKrampus, "dodge", "Desvio de Marcas Vermelhas", false, loopToggle("Dodge", "dodge", "dodge", "Dodge", dodgeStep))
addSlider(TabKrampus, "dodgeRadius", "Raio de detecção", 15, 80, 1, State.dodgeRadius, " studs", function(v) State.dodgeRadius = v end)
addSlider(TabKrampus, "dodgeMargin", "Margem de segurança da zona", 2, 12, 1, State.dodgeMargin, " studs", function(v) State.dodgeMargin = v end)
addSlider(TabKrampus, "tickDodge", "Intervalo do loop de desvio", 0.05, 0.5, 0.05, CFG.Tick.Dodge, " s", function(v) CFG.Tick.Dodge = v end)

TabKrampus:CreateSection("Presentes amarelos")
addToggle(TabKrampus, "gifts", "Auto Devolver Presentes Amarelos", false, loopToggle("Gifts", "gifts", "gifts", "Gifts", giftsStep, function()
    Gifts.status = "Inativo"
    Gifts.busyUntil = 0
end))
addToggle(TabKrampus, "yellow", "Exigir que o presente seja amarelo", true, function(v) State.requireYellow = v end)
addSlider(TabKrampus, "giftRadius", "Distância máxima para procurar presentes", 20, 300, 5, State.giftRadius, " studs", function(v) State.giftRadius = v end)
addSlider(TabKrampus, "giftDelay", "Delay anti-rubberband (coleta/entrega)", 0.3, 3, 0.1, State.giftDelay, " s", function(v) State.giftDelay = v end)

-- ---------------------------------------------------------------------
-- ABA 3: MOVIMENTO & SPEED
-- ---------------------------------------------------------------------
local TabMove = Window:CreateTab("Movimento & Speed", ICON)

TabMove:CreateSection("Speed Boost")
addToggle(TabMove, "speed", "Speed Boost", false, function(v)
    State.Speed = v
    if v then
        Speed.hook()
        Loop.start("speed", function() return CFG.Tick.Speed end, speedStep, function()
            State.Speed = false
            UI.setToggle("speed", false)
        end)
    else
        Loop.stop("speed")
        Speed.restore()
    end
end)
addSlider(TabMove, "speedValue", "WalkSpeed desejado", 16, 120, 1, State.speedValue, "", function(v) State.speedValue = v end)
addToggle(TabMove, "speedSafe", "Modo Safe (limita o boost e desliga perto de portal/castelo)", true, function(v) State.speedSafe = v end)
addToggle(TabMove, "speedReapply", "Reaplicar após Respawn", true, function(v) State.speedReapply = v end)

TabMove:CreateSection("Teleportes rápidos (checam se o local existe)")
addToggle(TabMove, "smoothTP", "Teleporte suave em passos (anti-rubberband)", true, function(v) State.smoothTP = v end)
addButton(TabMove, "Teleportar: Spawn", function() Teleports.go("spawn") end)
addButton(TabMove, "Teleportar: Portal Mundo de Natal (perto da Trails)", function() Teleports.go("portal") end)
addButton(TabMove, "Teleportar: Castelo do Krampus", function() Teleports.go("castle") end)

TabMove:CreateSection("Utilidades")
addToggle(TabMove, "afk", "Anti-AFK", false, function(v) State.AFK = v; AFK.set(v) end)
addButton(TabMove, "Server Hop (procurar servidor mais cheio)", function() Hop.go() end)
addToggle(TabMove, "autohop", "Auto Server Hop se o servidor esvaziar", false, function(v)
    State.AutoHop = v
    if v then
        Hop.lowSince = nil
        Loop.start("autohop", function() return 30 end, autoHopStep, function()
            State.AutoHop = false
            UI.setToggle("autohop", false)
        end)
    else
        Loop.stop("autohop")
    end
end)
addSlider(TabMove, "hopMin", "Mínimo de jogadores para ficar no servidor", 2, 20, 1, State.hopMin, "", function(v) State.hopMin = v end)

-- ---------------------------------------------------------------------
-- ABA 4: DEBUG / REMOTES
-- ---------------------------------------------------------------------
local TabDebug = Window:CreateTab("Debug / Remotes", ICON)

TabDebug:CreateSection("Scanner e Dump")
local scanInfo = TabDebug:CreateLabel("Scanner: aguardando primeira varredura...")
local remoteDropdown
local function refreshRemoteDropdown()
    local names = { "(nenhum)" }
    Remotes.byPath = {}
    for _, e in ipairs(Scanner.remoteList(80)) do
        table.insert(names, e.path)
        Remotes.byPath[e.path] = e.inst
    end
    Remotes.custom = nil
    if remoteDropdown then
        pcall(function() remoteDropdown:Refresh(names) end)
        pcall(function() remoteDropdown:Set({ "(nenhum)" }) end)
    end
    return names
end
addButton(TabDebug, "Dump Workspace / Remotes (console + área de transferência)", function() Dump.run() end)
addButton(TabDebug, "Refresh Scanner (limpa o cache e varre de novo)", function()
    UI.notify("Scanner", "Varrendo...", 2)
    Scanner.refresh(true)
    Krampus.rageSrc = nil
    refreshRemoteDropdown()
    local s = Scanner.summary()
    pcall(function() scanInfo:Set("Scanner: " .. s) end)
    UI.notify("Scanner", s, 8)
end)
addButton(TabDebug, "Copiar último dump novamente", function()
    if Dump.last == "" then UI.notify("Dump", "Ainda não há dump. Clique em 'Dump Workspace / Remotes'.", 4) return end
    local ok = Env.clipboard and pcall(Env.clipboard, Dump.last)
    UI.notify("Dump", ok and "Copiado!" or "Seu executor não tem setclipboard. Veja o console (F9).", 4)
end)

TabDebug:CreateSection("Remote customizado (avançado, opcional, DESLIGADO por padrão)")
TabDebug:CreateParagraph({
    Title = "Como funciona",
    Content = "O script NÃO dispara nenhum remote por conta própria. Se você descobrir (pelo Dump) o remote de ataque, "
        .. "escolha-o aqui: ele será chamado junto com cada ataque, com pcall e limite de intervalo/minuto.",
})
remoteDropdown = TabDebug:CreateDropdown({
    Name = "Remote (lista do Scanner, mais relevantes primeiro)",
    Options = { "(nenhum)" }, CurrentOption = { "(nenhum)" }, MultipleOptions = false, Flag = "dd_remote",
    Callback = function(opt)
        local v = type(opt) == "table" and opt[1] or opt
        Remotes.custom = Remotes.byPath[v] -- nil para "(nenhum)"
    end,
})
TabDebug:CreateDropdown({
    Name = "Argumento enviado ao remote",
    Options = { "Nenhum", "Alvo (Model)", "Alvo (Humanoid)", "Alvo (HumanoidRootPart)" },
    CurrentOption = { "Nenhum" }, MultipleOptions = false, Flag = "dd_remote_arg",
    Callback = function(opt) Remotes.argMode = type(opt) == "table" and opt[1] or opt end,
})
addToggle(TabDebug, "useRemote", "Usar remote customizado ao atacar", false, function(v)
    Remotes.useCustom = v and Remotes.custom ~= nil
    if v and not Remotes.custom then
        UI.notify("Remote", "Escolha um remote na lista primeiro.", 4)
        UI.setToggle("useRemote", false)
    end
end)
addSlider(TabDebug, "remoteInterval", "Intervalo mínimo entre remotes", 0.1, 2, 0.05, State.remoteInterval, " s", function(v) State.remoteInterval = v end)

TabDebug:CreateSection("Palavras-chave (separe por vírgula; aplica na hora)")
TabDebug:CreateInput({
    Name = "Monstros (nomes dos NPCs de Natal)", PlaceholderText = "nutcracker, snowman, gingerbread, crumbstar...",
    RemoveTextAfterFocusLost = false,
    Callback = function(text)
        local l = Names.parseList(text)
        if #l > 0 then WORDS.monsters = l; UI.notify("Palavras", "Monstros: " .. table.concat(l, ", "), 5) end
    end,
})
TabDebug:CreateInput({
    Name = "Drops (ovos, sinos, moedas...)", PlaceholderText = "egg, ovo, bell, candy, coin...",
    RemoveTextAfterFocusLost = false,
    Callback = function(text)
        local l = Names.parseList(text)
        if #l > 0 then
            WORDS.drops = l
            Names.resetMemo()
            UI.async(function() Scanner.refresh(true) end)
            UI.notify("Palavras", "Drops: " .. table.concat(l, ", "), 5)
        end
    end,
})
TabDebug:CreateInput({
    Name = "Arma (nome da ferramenta)", PlaceholderText = "bat, axe, sword...",
    RemoveTextAfterFocusLost = false,
    Callback = function(text)
        local l = Names.parseList(text)
        if #l > 0 then WORDS.weapons = l; UI.notify("Palavras", "Arma: " .. table.concat(l, ", "), 5) end
    end,
})

TabDebug:CreateSection("Encerrar")
addButton(TabDebug, "Destruir UI e parar tudo", function() Hub.Destroy() end)

-- =====================================================================
-- [25] BOOT
-- =====================================================================
Speed.hook() -- captura o WalkSpeed original do personagem atual

Loop.start("hud", function() return CFG.Tick.HUD end, hudStep)
Loop.start("advent_reminder", function() return 60 end, function()
    local ev = Event.status()
    if ev.advLeft > 0 and Debounce.ready("advent_remind", 900) then -- a cada 15 min
        UI.notify("Lembrete - Calendário do Advento", Advent.manualMessage(), 12)
    end
end)

task.spawn(function()
    Scanner.init()
    Scanner.refresh(true)
    refreshRemoteDropdown()
    pcall(function() scanInfo:Set("Scanner: " .. Scanner.summary()) end)
    UI.notify("Scanner pronto", Scanner.summary(), 6)
    Log.info("Hub de Natal v" .. Hub.Version .. " carregado. Evento: " .. Event.status().label)
end)
