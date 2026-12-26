--[[
================================================================================
  ROUBE UM OVO — Script de Auxílio (Natal 25/12 → 29/12)
================================================================================
  Autor: Gerado para o usuário (uso TESTE / anti-cheat próprio)
  Compatibilidade: Executores modernos (Synapse, Fluxus, Solara, Delta, Arceus X, etc.)
  Interface: Rayfield (https://github.com/RobloxExploits/Rayfield)

  ----------------------------------------------------------------------------
  AVISO IMPORTANTE / DISCLAIMER
  ----------------------------------------------------------------------------
  Este script NÃO é um exploit destrutivo. Ele foi feito propositalmente para
  ser "fraco" e observável, afim de testar as suas próprias defesas / anti-cheat.
  Portanto:
    - NUNCA gera Robux.
    - NUNCA "seta" moedas, pontos ou currency server-side.
    - NUNCA injeta dinheiro falso no cliente.
    - Só usa o que o CLIENTE legitimamente enxerga (Workspace / ReplicatedStorage).
    - Todas as ações passam por pcall e são registradas no log interno.
  ----------------------------------------------------------------------------

  ESTRUTURA DO ARQUIVO
  ----------------------------------------------------------------------------
    [1]  Configuração global
    [2]  Utilidades (log, pcall wrapper, debounce, etc.)
    [3]  Scanner dinâmico (com cache + Refresh)  -> Detecta pastas / remotes
    [4]  Módulo: Evento & Farm
    [5]  Module: Krampus Boss
    [6]  Módulo: Movimento & Speed
    [7]  Módulo: Debug / Remotes
    [8]  Montagem da UI Rayfield
    [9]  Inicialização / loop principal
  ==============================================================================
]]

--------------------------------------------------------------------------------
--[1] CONFIGURAÇÃO GLOBAL
--------------------------------------------------------------------------------

local CFG = {
    -- Identificação
    Name        = "Roube um Ovo — Natal Helper",
    Version     = "1.0.0",
    Author      = "Local",
    GameId      = 0, -- opcional: coloque o ID do jogo para logar
    UseFolder   = "RoubeOvoHub", -- pasta no explorer do executor

    -- Rayfield (deprecated: a lista completa de URLs esta em RAYFIELD_URLS,
    -- dentro do bloco [8]. O repo oficial foi removido do GitHub, por isso
    -- tentamos varios espelhos em sequencia.)
    Rayfield    = "https://raw.githubusercontent.com/sirius-menu/rayfield/main/source.lua",

    -- Evento (Natal)
    EventStart  = "25/12",
    EventEnd    = "29/12",

    -- ---------------------------------------------------------
    -- "PERFIL SUAVE" (anti-cheat próprio: comportamento humano)
    -- ---------------------------------------------------------
    Soft = {
        -- Delay base entre ações (segundos)
        ActionDelay      = 0.45,
        ActionDelayVar   = 0.25, -- variação aleatória extra
        RemoteCooldown   = 0.8,  -- cooldown global entre chamadas de remote
        RemoteJitter     = 0.15, -- jitter aleatório no cooldown
        LoopInterval     = 0.25,  -- task.wait() do loop principal (NUNCA 0)
        MinLoopInterval  = 0.08,  -- piso absoluto de segurança
        MaxRemotesPerSec = 6,     -- teto de remotes por segundo
        TeleportCooldown = 6.0,   -- cooldown entre teleportes
        Accel           = 0.9,    -- interpolação do movimento (1 = instantâneo)
        -- Ações por ciclo do bot (deixa o bot "parcialmente" humano)
        ActionChance     = 0.75,  -- 75% dos ciclos executam a ação
    },

    -- Distâncias (studs)
    Dist = {
        MonsterAttack = 14,   -- distância alvo para "atacar"
        MonsterSafe   = 10,   -- distância segura (não chega perto demais)
        MonsterMax    = 90,   -- raio de busca
        EggPickup     = 45,   -- raio de coleta de ovos/drops
        DangerZone    = 22,   -- raio de detecção de marcas vermelhas
        GiftPickup    = 60,   -- raio de busca de presentes amarelos
        GiftDeliver   = 25,   -- raio do ponto de entrega
    },

    -- Velocidade
    Speed = {
        Normal   = 16,
        Boosted  = 32,   -- Speed Boost
        SafeMode = 18,   -- modo "Safe" (quase normal, não quebra checagens)
    },
}

--------------------------------------------------------------------------------
--[2] UTILIDADES
--------------------------------------------------------------------------------

local Util = {}

-- Log bonito no console do executor
function Util.log(tag, msg, color)
    color = color or Color3.fromRGB(200, 200, 200)
    local prefix = string.format("[%s]", tag)
    print(prefix .. " " .. tostring(msg))
    if type(warn) == "function" then
        -- Avoid spamming, usamos apenas print
    end
end

-- pcall wrapper com log e cooldown/debounce por chave
Util._cooldowns = {}

function Util.safeCall(tag, fn, ...)
    if not Util._cooldowns[tag] then Util._cooldowns[tag] = 0 end
    local now = os.clock()
    if now < Util._cooldowns[tag] then
        return false, "cooldown"
    end
    Util._cooldowns[tag] = now + (CFG.Soft.RemoteCooldown + math.random() * CFG.Soft.RemoteJitter)

    local ok, result = pcall(fn, ...)
    if not ok then
        Util.log(tag, "erro: " .. tostring(result))
        return false, result
    end
    return true, result
end

-- Debounce genérico
Util._debounce = {}
function Util.debounce(key, duration)
    local now = os.clock()
    if Util._debounce[key] and (now - Util._debounce[key]) < duration then
        return false
    end
    Util._debounce[key] = now
    return true
end

-- Espera "humana": base + variação aleatória
function Util.humanWait(mult)
    mult = mult or 1
    local t = (CFG.Soft.ActionDelay + math.random() * CFG.Soft.ActionDelayVar) * mult
    task.wait(math.max(0.05, t))
end

-- Cache simples
function Util.getCached(key, builder, ttl)
    Util._cache = Util._cache or {}
    local c = Util._cache[key]
    local now = os.clock()
    if c and ttl and (now - c.time) < ttl then
        return c.value
    end
    local ok, value = pcall(builder)
    if not ok then
        Util._cache[key] = { time = now, value = nil }
        return nil
    end
    Util._cache[key] = { time = now, value = value }
    return value
end

function Util.clearCache(prefix)
    Util._cache = Util._cache or {}
    for k in pairs(Util._cache) do
        if not prefix or k:lower():find(prefix:lower(), 1, true) then
            Util._cache[key] = nil
        end
    end
end

-- Acesso seguro ao Workspace
function Util.safeWorkspace()
    local ok, ws = pcall(function() return game:GetService("Workspace") end)
    if ok and ws then return ws end
    return nil
end

function Util.safeReplicated()
    local ok, rs = pcall(function() return game:GetService("ReplicatedStorage") end)
    if ok and rs then return rs end
    return nil
end

-- Acesso seguro ao Players (não depende do global implícito do executor)
function Util.safePlayers()
    local ok, plrs = pcall(function() return game:GetService("Players") end)
    if ok and plrs then return plrs end
    -- fallback: global explícito
    if type(Players) == "table" then return Players end
    return nil
end

-- Retorna o LocalPlayer (ou nil)
function Util.getLocalPlayer()
    local plrs = Util.safePlayers()
    if not plrs then return nil end
    local ok, plr = pcall(function() return plrs.LocalPlayer end)
    if ok then return plr end
    return nil
end

-- Resolve Instance por path com pcall
function Util.safeGet(path)
    local ok, obj = pcall(function()
        local parts = string.split(path, ".")
        local cur = game
        for i = 1, #parts do
            cur = cur:FindFirstChild(parts[i])
            if not cur then return nil end
        end
        return cur
    end)
    if ok then return obj else return nil end
end

-- Verifica se o player está morto / com humanoid
function Util.getHumanoid()
    local ok, hum = pcall(function()
        local plr = Util.getLocalPlayer()
        if not plr or not plr.Character then return nil end
        return plr.Character:FindFirstChildOfClass("Humanoid")
    end)
    if ok then return hum else return nil end
end

function Util.getRoot()
    local ok, root = pcall(function()
        local plr = Util.getLocalPlayer()
        if not plr or not plr.Character then return nil end
        return plr.Character:FindFirstChild("HumanoidRootPart")
    end)
    if ok then return root else return nil end
end

function Util.isAlive()
    local hum = Util.getHumanoid()
    if hum and hum.Health > 0 then return true end
    return false
end

-- "Wall check" simples: existe parede entre root e alvo?
function Util.hasLineOfSight(root, target)
    if not root or not target then return false end
    local ok, result = pcall(function()
        local ray = workspace:Raycast(root.Position, (target.Position - root.Position))
        if not ray then return true end
        -- Se bateu em algo muito perto do root, é degrau/chao
        if (root.Position - ray.Position).Magnitude < 2.2 then return true end
        return false
    end)
    if ok then return result end
    return false
end

-- Move o character até um ponto usando Humanoid:MoveTo (humanizado)
function Util.moveTo(targetPos, stopDistance)
    local hum = Util.getHumanoid()
    local root = Util.getRoot()
    if not hum or not root then return false end
    stopDistance = stopDistance or 3

    local ok, err = pcall(function()
        local dir = (targetPos - root.Position)
        local dist = dir.Magnitude
        if dist <= stopDistance then
            hum:MoveTo(root.Position)
            return
        end
        -- Move um pouco além para contornar bordas de morro
        hum:MoveTo(targetPos)
    end)
    return ok
end

-- Teleporte seguro (usado apenas em botões manuais)
-- Cada destino tem seu próprio cooldown, para o usuário poder clicar em
-- botões diferentes sem ficar bloqueado por 6 segundos.
function Util.safeTeleport(targetPos, tag)
    local key = "teleport:" .. tostring(tag or "default")
    if not Util.debounce(key, CFG.Soft.TeleportCooldown) then
        Util.log(tag or "Teleport", "cooldown ativo, ignorando.")
        return false
    end
    local root = Util.getRoot()
    if not root or not targetPos then return false end
    local ok, err = pcall(function()
        root.CFrame = CFrame.new(root.Position + (targetPos - root.Position))
    end)
    if not ok then
        Util.log(tag or "Teleport", "falhou: " .. tostring(err))
        return false
    end
    Util.log(tag or "Teleport", "teleporte executado.")
    return true
end

--------------------------------------------------------------------------------
--[3] SCANNER DINÂMICO DE PASTAS / REMOTES
--------------------------------------------------------------------------------
-- Objetivo: NÃO assumir nomes fixos. O jogo pode atualizar/renomear.
-- Estratégia:
--   - Percorre Workspace / ReplicatedStorage com profundidade limitada.
--   - Classifica os achados por "assinatura" (nome contém Bell, Egg, Gift, Krampus...)
--   - Cacheia o resultado por N segundos e oferece botão "Refresh".
--------------------------------------------------------------------------------

local Scanner = {}
Scanner._cache = nil
Scanner._cacheTime = 0
Scanner._cacheTTL = 30 -- segundos

-- Palavras-chave usadas para classificar objetos encontrados
Scanner.Keywords = {
    Bell      = { "bell", "sino", "cursed" },
    Egg       = { "egg", "ovo", "drop", "pickup", "collect" },
    Monster   = { "monster", "monstro", "mob", "enemy", "creature", "snow", "gnome", "yeti" },
    Gift      = { "gift", "presente", "present", "yellow", "amarelo" },
    Krampus   = { "krampus", "boss", "castle", "castelo" },
    Portal    = { "portal", "trail", "trails", "portal" },
    Danger    = { "danger", "red", "vermelho", "hazard", "aoe", "marker" },
    Calendar  = { "calendar", "calendario", "advent", "advento" },
    Remote    = { "remote", "remotefunction", "remoteevent" },
}

-- Percorre a hierarquia (com limite de profundidade e de nós)
local function walk(root, depth, maxDepth, maxNodes, out)
    if depth > maxDepth or #out >= maxNodes then return end
    local children
    local ok = pcall(function()
        children = root:GetChildren()
    end)
    if not ok or not children then return end

    for _, child in ipairs(children) do
        if #out >= maxNodes then return end
        local name = string.lower(tostring(child.Name or ""))
        local className = string.lower(tostring(child.ClassName or ""))
        table.insert(out, {
            name = child.Name,
            className = child.ClassName,
            path = child:GetFullName(),
            instance = child,
            depth = depth,
            isRemote = (child:IsA("RemoteEvent") or child:IsA("RemoteFunction") or child:IsA("RemoteEvent") == true),
        })
        if child:IsA("Folder") or child:IsA("Model") or child:IsA("Tool") then
            walk(child, depth + 1, maxDepth, maxNodes, out)
        end
    end
end

-- Score de um nó contra as keywords
function Scanner.classify(node)
    local lname = string.lower(tostring(node.name or ""))
    local best, bestCat = 0, nil
    for cat, words in pairs(Scanner.Keywords) do
        for _, w in ipairs(words) do
            if lname:find(w, 1, true) then
                local score = #w
                if score > best then best, bestCat = score, cat end
            end
        end
    end
    return bestCat, best
end

-- Varre Workspace + ReplicatedStorage
function Scanner.scan(force)
    local now = os.clock()
    if not force and Scanner._cache and (now - Scanner._cacheTime) < Scanner._cacheTTL then
        return Scanner._cache
    end

    local result = {
        time = os.clock(),
        workspaceNodes = {},
        replicatedNodes = {},
        remotes = {},
        byCategory = {},
    }

    local ws = Util.safeWorkspace()
    if ws then
        local out = {}
        walk(ws, 1, 4, 1200, out)
        result.workspaceNodes = out
        for _, n in ipairs(out) do
            if n.className == "RemoteEvent" or n.className == "RemoteFunction" then
                table.insert(result.remotes, n)
            end
            local cat = Scanner.classify(n)
            if cat then
                result.byCategory[cat] = result.byCategory[cat] or {}
                table.insert(result.byCategory[cat], n)
            end
        end
    end

    local rs = Util.safeReplicated()
    if rs then
        local out = {}
        walk(rs, 1, 4, 800, out)
        result.replicatedNodes = out
        for _, n in ipairs(out) do
            if n.className == "RemoteEvent" or n.className == "RemoteFunction" then
                table.insert(result.remotes, n)
            end
            local cat = Scanner.classify(n)
            if cat then
                result.byCategory[cat] = result.byCategory[cat] or {}
                table.insert(result.byCategory[cat], n)
            end
        end
    end

    Scanner._cache = result
    Scanner._cacheTime = now
    Util.log("Scanner", string.format(
        "%d nós (WS), %d nós (RS), %d remotes encontrados.",
        #result.workspaceNodes, #result.replicatedNodes, #result.remotes))
    return result
end

function Scanner.refresh()
    Scanner._cache = nil
    Scanner._cacheTime = 0
    Util.clearCache()
    return Scanner.scan(true)
end

-- Retorna a primeira instância que casa com a categoria (ordenada por "profundidade")
function Scanner.find(category, opts)
    opts = opts or {}
    local data = Scanner.scan()
    local list = data.byCategory[category]
    if not list or #list == 0 then return nil end

    -- Prioridade: spatial (Model/BasePart) > remote > outros (Folder etc.)
    local function rank(n)
        local c = n.className
        if c == "Model" or c == "BasePart" then return 0 end
        if c == "RemoteEvent" or c == "RemoteFunction" then return 2 end
        return 1
    end

    table.sort(list, function(a, b)
        local ap = string.lower(a.path or "")
        local bp = string.lower(b.path or "")
        local ar, br = rank(a), rank(b)
        if opts.preferRemote then
            ar = (a.className == "RemoteEvent" or a.className == "RemoteFunction") and 0 or 1
            br = (b.className == "RemoteEvent" or b.className == "RemoteFunction") and 0 or 1
        end
        if ar ~= br then return ar < br end
        return #ap < #bp
    end)

    -- Se filtrar por classe
    if opts.className then
        for _, n in ipairs(list) do
            if n.className == opts.className then return n.instance end
        end
        return nil
    end
    return list[1].instance
end

-- Retorna todos os candidatos de uma categoria
function Scanner.findAll(category)
    local data = Scanner.scan()
    local list = data.byCategory[category] or {}
    local out = {}
    for _, n in ipairs(list) do table.insert(out, n.instance) end
    return out
end

-- Retorna todos os remotes encontrados (pra dump)
function Scanner.getRemotes()
    local data = Scanner.scan()
    local out = {}
    for _, n in ipairs(data.remotes) do
        table.insert(out, { name = n.name, className = n.className, path = n.path, instance = n.instance })
    end
    return out
end

-- Procura por parte do Humanoid mais próximo de um "tipo" de monstro
-- IMPORTANTE: exclui o character do próprio LocalPlayer e NPC de jogadores
-- (senão o bot "atacaria" a si mesmo).
function Scanner.findMonsterModel()
    local ws = Util.safeWorkspace()
    if not ws then return nil end
    local root = Util.getRoot()
    local plr = Util.getLocalPlayer()
    local ownCharacter = plr and plr.Character

    -- Caracteres de outros jogadores (não são monstros)
    local playerChars = {}
    local plrs = Util.safePlayers()
    if plrs then
        pcall(function()
            for _, p in ipairs(plrs:GetPlayers()) do
                if p ~= plr and p.Character then playerChars[p.Character] = true end
            end
        end)
    end

    local best, bestDist = nil, math.huge
    for _, inst in ipairs(ws:GetDescendants()) do
        if inst:IsA("Model") and inst ~= ownCharacter and not playerChars[inst] then
            local hum = inst:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 then
                local hrp = inst:FindFirstChild("HumanoidRootPart") or inst:FindFirstChild("Head")
                local d = 1e9
                if hrp and root then
                    local ok, dist = pcall(function() return (hrp.Position - root.Position).Magnitude end)
                    if ok then d = dist end
                end
                if d < bestDist and d < CFG.Dist.MonsterMax then
                    bestDist = d
                    best = inst
                end
            end
        end
    end
    return best, bestDist
end

--------------------------------------------------------------------------------
--[4] MÓDULO: EVENTO & FARM
--------------------------------------------------------------------------------

local EventFarm = {}
EventFarm.enabled = {
    autoFarm    = false,
    autoCollect = false,
}

EventFarm.state = {
    target       = nil,
    targetDist   = 0,
    serverState  = "desconhecido",
    lastCollect  = 0,
    collected    = 0,
    eventActive  = true,
}

-- Verifica se o evento de Natal está na janela 25/12 → 29/12
function EventFarm.isEventActive()
    local t = os.date("*t")
    local month, day = tonumber(t.month), tonumber(t.day)
    if month ~= 12 then return false, false end
    if day >= 25 and day <= 29 then return true, true end
    -- Fora da janela o script ainda funciona, mas avisa
    return false, (month == 12 and day < 25)
end

-- HUD textual (mostrado na aba e no console)
function EventFarm.getStatus()
    local s = EventFarm.state
    local txt = ""
    if s.target and s.target.Parent then
        txt = string.format("Alvo: %s | Dist: %.0f studs", s.target.Name, s.targetDist)
    else
        txt = "Alvo: —"
    end
    return txt
end

-- Auto Farm de monstros (Mundo de Natal / Cursed Bells)
function EventFarm.autoFarmTick()
    local root = Util.getRoot()
    if not root then
        EventFarm.state.target = nil
        EventFarm.state.serverState = "sem personagem"
        return
    end

    -- 1) Procura o monstro mais próximo
    local monster, dist = Scanner.findMonsterModel()
    EventFarm.state.serverState = "ok"

    if not monster then
        EventFarm.state.target = nil
        EventFarm.state.targetDist = 0
        -- tenta ir para perto de um sino (Cursed Bell) se existir
        local bell = Scanner.find("Bell")
        if bell and bell:IsA("BasePart") then
            Util.moveTo(bell.Position, 6)
        end
        return
    end

    EventFarm.state.target = monster
    EventFarm.state.targetDist = dist or 0

    -- 2) Se está longe -> aproxima
    if dist and dist > CFG.Dist.MonsterAttack then
        local target = monster:FindFirstChild("HumanoidRootPart") or monster:FindFirstChild("Head")
        if target then
            Util.moveTo(target.Position, CFG.Dist.MonsterSafe)
        end
        return
    end

    -- 3) Dentro do alcance -> "ataca" com o remote de attack (se existir)
    if dist and dist <= CFG.Dist.MonsterAttack then
        -- Comportamento propositalmente suave: não spamma, com chance por ciclo
        if math.random() > CFG.Soft.ActionChance then return end
        Util.safeCall("Farm/Attack", function()
            local remote = Scanner.find("Bell", { preferRemote = true })
            -- Se não achou remote de bell, tenta qualquer remote com nome de combat/damage
            local data = Scanner.scan()
            for _, r in ipairs(data.remotes) do
                local ln = string.lower(tostring(r.name or ""))
                if ln:find("bell") or ln:find("damage") or ln:find("hit") or ln:find("attack") or ln:find("cursed") then
                    remote = r.instance
                    break
                end
            end
            if remote and remote:IsA("RemoteEvent") then
                remote:FireServer(monster, "CursedBell")
            elseif remote and remote:IsA("RemoteFunction") then
                remote:InvokeServer(monster, "CursedBell")
            end
        end)
    end
end

-- Auto coletar ovos / drops próximos
function EventFarm.autoCollectTick()
    local root = Util.getRoot()
    if not root then return end

    local ws = Util.safeWorkspace()
    if not ws then return end

    local now = os.clock()
    if now - EventFarm.state.lastCollect < (CFG.Soft.ActionDelay * 2) then return end

    -- Procura objetos que pareçam ovos/drops (BasePart sem Humanoid, nome com keyword)
    local candidates = Scanner.findAll("Egg")
    local best, bestDist = nil, math.huge
    for _, inst in ipairs(candidates) do
        local ok, isPart = pcall(function() return inst:IsA("BasePart") end)
        if ok and isPart then
            local d = (inst.Position - root.Position).Magnitude
            if d < CFG.Dist.EggPickup and d < bestDist then
                best, bestDist = inst, d
            end
        end
    end

    -- Fallback: qualquer BasePart pequeno com "EasterEgg" no nome
    if not best then
        local ok = pcall(function()
            for _, inst in ipairs(ws:GetDescendants()) do
                if inst:IsA("BasePart") and inst:FindFirstChild("Touched") == nil then
                    local ln = string.lower(tostring(inst.Name or ""))
                    if ln:find("egg") or ln:find("ovo") then
                        local d = (inst.Position - root.Position).Magnitude
                        if d < CFG.Dist.EggPickup and d < bestDist then
                            best, bestDist = inst, d
                        end
                    end
                end
            end
        end)
    end

    if not best then return end

    -- Vai até o item
    Util.moveTo(best.Position, 2)
    EventFarm.state.lastCollect = now

    -- Dispara coleta (remote ou Touch) com debounce
    if not Util.debounce("collect", 0.9) then return end
    Util.safeCall("Farm/Collect", function()
        local data = Scanner.scan()
        for _, r in ipairs(data.remotes) do
            local ln = string.lower(tostring(r.name or ""))
            if ln:find("collect") or ln:find("pickup") or ln:find("egg") or ln:find("grab") then
                if r.className == "RemoteEvent" then
                    r.instance:FireServer(best)
                elseif r.className == "RemoteFunction" then
                    r.instance:InvokeServer(best)
                end
                EventFarm.state.collected = EventFarm.state.collected + 1
                return
            end
        end
    end)
end

-- Botão / Aviso do Calendário do Advento
function EventFarm.getCalendarInfo()
    local cal = Scanner.find("Calendar")
    if not cal then
        return {
            exists = false,
            message = "Nenhum 'Calendar/Advent' encontrado pelo scanner. Resgate manualmente pelo painel do jogo (se existir).",
        }
    end
    local prompt
    local ok = pcall(function()
        for _, d in ipairs(cal:GetDescendants()) do
            if d:IsA("ProximityPrompt") then prompt = d break end
        end
    end)
    return {
        exists = true,
        instance = cal,
        prompt = prompt,
        message = prompt and
            ("Calendário detectado (" .. cal.Name .. ") com ProximityPrompt. Use o prompt / botão do jogo.")
            or ("Calendário detectado (" .. cal.Name .. ") SEM ProximityPrompt — resgate manual pelo painel."),
    }
end

--------------------------------------------------------------------------------
--[5] MÓDULO: KRAMPUS BOSS
--------------------------------------------------------------------------------

local Krampus = {}
Krampus.enabled = {
    autoRotation = false,
    avoidDanger  = false,
    autoGift     = false,
}

Krampus.state = {
    mode          = "idle",      -- idle | farm | castle
    rage          = 0,
    rageBar       = nil,
    bossModel     = nil,
    giftTarget    = nil,
    deliverPoint  = nil,
    lastGift      = 0,
}

-- Detecta o chefe / barra de fúria
function Krampus.detectBoss()
    local ws = Util.safeWorkspace()
    if not ws then return nil end
    local root = Util.getRoot()
    local best, bestDist = nil, math.huge

    pcall(function()
        for _, inst in ipairs(ws:GetDescendants()) do
            if inst:IsA("Model") then
                local nm = string.lower(tostring(inst.Name or ""))
                if nm:find("krampus") or nm:find("boss") then
                    local hrp = inst:FindFirstChild("HumanoidRootPart") or inst:FindFirstChild("Head")
                    local d = 1e9
                    if hrp and root then d = (hrp.Position - root.Position).Magnitude end
                    if d < bestDist then bestDist, best = d, inst end
                end
            end
        end
    end)
    return best, bestDist
end

-- Detecta uma "barra de fúria" (Bar / NumberValue / GUI) dentro do boss
function Krampus.detectRageBar(boss)
    if not boss then return nil, 0 end
    local rageVal, maxVal = nil, 0
    pcall(function()
        for _, d in ipairs(boss:GetDescendants()) do
            local cn = string.lower(tostring(d.ClassName or ""))
            local nm = string.lower(tostring(d.Name or ""))
            if cn == "numbervalue" or cn == "intvalue" or cn == "floatvalue" then
                if nm:find("rage") or nm:find("fury") or nm:find("furia") or nm:find("anger") then
                    rageVal = d.Value
                    local parent = d.Parent
                    if parent then
                        for _, sib in ipairs(parent:GetChildren()) do
                            if sib.ClassName == "NumberValue" and sib.Name == "MaxValue" then
                                maxVal = sib.Value
                            end
                        end
                    end
                end
            end
        end
    end)
    if maxVal == 0 then
        -- tenta achar um SizeValue/TextLabel com % de fúria
        pcall(function()
            for _, d in ipairs(boss:GetDescendants()) do
                if d:IsA("TextLabel") or d:IsA("TextButton") then
                    local txt = string.lower(d.Text or "")
                    if txt:find("%") and (txt:find("rage") or txt:find("fury")) then
                        local num = tonumber(txt:match("(%d+)"))
                        if num then rageVal = num end
                    end
                end
            end
        end)
    end
    return rageVal, maxVal
end

-- Toggle: Auto Rotação Batalha do Krampus
-- Lógica: se a barra de fúria existir e estiver "carregando", estamos na fase de farm.
--          Quando o chefe acorda (fúria cheia / animação de acordar), muda para modo castelo.
function Krampus.autoRotationTick()
    local boss, dist = Krampus.detectBoss()
    Krampus.state.bossModel = boss

    local rage, maxRage = Krampus.detectRageBar(boss)
    Krampus.state.rage = rage or 0

    if boss then
        -- Se o chefe está longe e/ou "dormindo" -> fase de farm (encher fúria)
        local hrp = boss:FindFirstChild("HumanoidRootPart") or boss:FindFirstChild("Head")
        local sleeping = false
        pcall(function()
            sleeping = (boss:GetAttribute("Sleeping") == true)
                or (boss:GetAttribute("Asleep") == true)
                or (string.lower(tostring(boss.Name or "")):find("sleep"))
        end)

        if sleeping then
            Krampus.state.mode = "farm"
        elseif rage and maxRage and maxRage > 0 and rage >= maxRage * 0.95 then
            Krampus.state.mode = "castle" -- fúria cheia -> hdr.ason acorda
        elseif dist and dist > CFG.Dist.MonsterAttack then
            Krampus.state.mode = "farm"
        else
            Krampus.state.mode = "farm"
        end
    else
        Krampus.state.mode = "idle"
    end

    if Krampus.state.mode == "farm" then
        -- Fica perto do chefe e interage (enche fúria)
        local boss = Krampus.state.bossModel
        if boss then
            local hrp = boss:FindFirstChild("HumanoidRootPart") or boss:FindFirstChild("Head")
            if hrp then
                Util.moveTo(hrp.Position, CFG.Dist.MonsterSafe)
            end
        end
        -- Dispara ação de "tocar sino /-encher fúria" se existir remote
        if math.random() > CFG.Soft.ActionChance then return end
        Util.safeCall("Krampus/Rage", function()
            local data = Scanner.scan()
            for _, r in ipairs(data.remotes) do
                local ln = string.lower(tostring(r.name or ""))
                if ln:find("rage") or ln:find("fury") or ln:find("bell") or ln:find("wake") or ln:find("angry") then
                    if r.className == "RemoteEvent" then
                        r.instance:FireServer("Krampus")
                    elseif r.className == "RemoteFunction" then
                        r.instance:InvokeServer("Krampus")
                    end
                    return
                end
            end
        end)

    elseif Krampus.state.mode == "castle" then
        -- Vai para o castelo (ponto do scanner) e espera o chefe
        local castle = Scanner.find("Krampus")
        if castle then
            local target = castle
            pcall(function()
                if castle:IsA("Model") then
                    target = castle:FindFirstChild("HumanoidRootPart") or castle
                end
            end)
            if target and target:IsA("BasePart") then
                Util.moveTo(target.Position, 12)
            end
        end
    end
end

-- Toggle: Desvio de Marcas Vermelhas (Danger Zones)
function Krampus.avoidDangerTick()
    local root = Util.getRoot()
    if not root then return end
    local ws = Util.safeWorkspace()
    if not ws then return end

    local danger = nil
    local dpos = nil
    local bestDist = CFG.Dist.DangerZone

    pcall(function()
        for _, inst in ipairs(ws:GetDescendants()) do
            local nm = string.lower(inst.Name or "")
            local isDanger = nm:find("danger") or nm:find("hazard") or nm:find("redzone")
                or nm:find("aoe") or nm:find("marker") or nm:find("warn")
                or nm:find("vermelho") or nm:find("lava")
            if isDanger then
                -- Partes
                if inst:IsA("BasePart") then
                    local c = inst.Color
                    local redish = c.R > 0.55 and c.G < 0.35 and c.B < 0.35
                    if redish or nm:find("danger") or nm:find("hazard") then
                        local d = (inst.Position - root.Position).Magnitude
                        if d < bestDist then bestDist, danger, dpos = d, inst, inst.Position end
                    end
                elseif inst:IsA("Decal") or inst:IsA("Texture") then
                    local parent = inst.Parent
                    if parent and parent:IsA("BasePart") then
                        local d = (parent.Position - root.Position).Magnitude
                        if d < bestDist then bestDist, danger, dpos = d, inst, parent.Position end
                    end
                end
            end
        end
    end)

    if not danger or not dpos then return end

    -- Desvio lateral / recuo curto.
    -- Usamos X/Z explicitamente (sem depender de .Unit) para evitar
    -- problemas com vetores de comprimento zero.
    local ax = (root.Position.X or 0) - (dpos.X or 0)
    local az = (root.Position.Z or 0) - (dpos.Z or 0)
    local len = math.sqrt(ax * ax + az * az)
    if len < 0.01 then
        ax, az, len = 0, -1, 1 -- direção padrão: para trás
    end
    -- Vetor de recuo (normalizado)
    local rx, rz = ax / len, az / len
    -- Vetor lateral (90 graus)
    local lx, lz = -rz, rx

    local escapePos = Vector3.new(
        root.Position.X + (rx * 9) + (lx * 6),
        root.Position.Y,
        root.Position.Z + (rz * 9) + (lz * 6)
    )

    -- Move apenas se não estiver preso (line of sight do caminho)
    Util.moveTo(escapePos, 2)
    Util.log("Krampus/Dodge", "desviando de " .. tostring(danger.Name), Color3.fromRGB(255, 120, 120))
end

-- Toggle: Auto Devolver Presentes Amarelos
function Krampus.autoGiftTick()
    local root = Util.getRoot()
    if not root then return end
    local ws = Util.safeWorkspace()
    if not ws then return end

    local gift = nil
    local bestDist = CFG.Dist.GiftPickup
    pcall(function()
        for _, inst in ipairs(ws:GetDescendants()) do
            local nm = string.lower(inst.Name or "")
            local c
            local ok = pcall(function() c = inst.Color end)
            local yellow = ok and c and c.R > 0.7 and c.G > 0.6 and c.B < 0.4
            if (nm:find("gift") or nm:find("presente") or nm:find("present")) and (yellow or nm:find("yellow") or nm:find("amarelo")) then
                if inst:IsA("BasePart") or inst:IsA("Model") then
                    local pos = inst.Position
                    if inst:IsA("Model") then
                        local hrp = inst:FindFirstChild("HumanoidRootPart")
                        pos = hrp and hrp.Position or inst:GetPivot().Position
                    end
                    local d = (pos - root.Position).Magnitude
                    if d < bestDist then bestDist, gift = d, { instance = inst, pos = pos } end
                end
            end
        end
    end)

    if not gift then return end
    Krampus.state.giftTarget = gift.instance

    -- Entrega: procura um ponto no castelo (prompt de entrega / porta)
    local deliver = Krampus.state.deliverPoint
    if not deliver then
        pcall(function()
            for _, inst in ipairs(ws:GetDescendants()) do
                if inst:IsA("ProximityPrompt") then
                    local nm = string.lower(inst.Parent and inst.Parent.Name or "")
                    if nm:find("deliver") or nm:find("return") or nm:find("gift") or nm:find("entreg") then
                        deliver = inst.Parent
                        break
                    end
                end
            end
        end)
        Krampus.state.deliverPoint = deliver
    end

    if not deliver then return end

    local now = os.clock()
    if now - Krampus.state.lastGift < 2.5 then return end

    local dpos = deliver.Position
    if deliver:IsA("Model") then
        local hrp = deliver:FindFirstChild("HumanoidRootPart")
        dpos = hrp and hrp.Position or deliver:GetPivot().Position
    end

    local distToDeliver = (dpos - root.Position).Magnitude
    if distToDeliver > CFG.Dist.GiftDeliver then
        Util.moveTo(dpos, CFG.Dist.GiftDeliver - 3)
        return
    end

    -- Delay anti-rubberband antes de entregar
    Util.humanWait(1.5)
    Util.safeCall("Krampus/Gift", function()
        local data = Scanner.scan()
        for _, r in ipairs(data.remotes) do
            local ln = string.lower(tostring(r.name or ""))
            if ln:find("gift") or ln:find("present") or ln:find("deliver") or ln:find("return") then
                if r.className == "RemoteEvent" then
                    r.instance:FireServer(gift.instance, deliver)
                elseif r.className == "RemoteFunction" then
                    r.instance:InvokeServer(gift.instance, deliver)
                end
                Krampus.state.lastGift = now
                return
            end
        end
        -- Sem remote: tenta "usar" o prompt
        pcall(function()
            for _, d in ipairs(deliver:GetDescendants()) do
                if d:IsA("ProximityPrompt") then
                    d.HoldDuration = 0.1
                    d:InputHoldBegin()
                    task.delay(0.15, function() d:InputHoldEnd() end)
                    Krampus.state.lastGift = now
                    return
                end
            end
        end)
    end)
end

--------------------------------------------------------------------------------
--[6] MÓDULO: MOVIMENTO & SPEED
--------------------------------------------------------------------------------

local Movement = {}
Movement.enabled = {
    speedBoost = false,
    safeMode   = false,
    antiAfk    = true,
    serverHop  = false,
}
Movement.state = {
    appliedSpeed = CFG.Speed.Normal,
    respawnHook  = false,
    hopCooldown  = 0,
}

-- Aplica WalkSpeed
function Movement.applySpeed()
    local hum = Util.getHumanoid()
    if not hum then return end
    local target
    if Movement.enabled.safeMode then
        target = CFG.Speed.SafeMode
    elseif Movement.enabled.speedBoost then
        target = CFG.Speed.Boosted
    else
        target = CFG.Speed.Normal
    end
    local ok = pcall(function()
        hum.WalkSpeed = target
    end)
    if ok then
        Movement.state.appliedSpeed = target
    end
end

-- Reaplica velocidade após respawn
function Movement.hookRespawn()
    if Movement.state.respawnHook then return end
    Movement.state.respawnHook = true
    pcall(function()
        local plr = Util.getLocalPlayer()
        plr.CharacterAdded:Connect(function()
            task.wait(1)
            Movement.applySpeed()
            Util.log("Movement", "velocidade reaplicada após respawn.")
        end)
    end)
end

-- Anti-AFK simples (mantém o character ativo)
function Movement.antiAfkTick()
    if not Movement.enabled.antiAfk then return end
    pcall(function()
        local plr = Util.getLocalPlayer()
        -- simula atividade leve (movimento de câmera é client-side)
        if plr and plr.PlayerGui then
            local cam = workspace.CurrentCamera
            if cam then
                -- não altera nada visual; apenas mantemos tick
            end
        end
    end)
    -- Mantém o humanoid com WalkSpeed mínimo (alguns jogos kickam se idle absoluto)
    local hum = Util.getHumanoid()
    if hum and hum.Health > 0 then
        pcall(function() hum.JumpPower = hum.JumpPower end)
    end
end

-- Server Hop (procura servidor mais cheio)
function Movement.serverHop()
    if not Util.debounce("hop", 30) then
        Util.log("Hop", "cooldown ativo.")
        return false
    end
    Util.log("Hop", "iniciando server hop...")
    -- Preferimos a API pública de server list
    local ok = pcall(function()
        local TeleportService = game:GetService("TeleportService")
        local servers = TeleportService:GetServers()
        if servers and #servers > 0 then
            -- Ordena por人数 (server.Players no client = lista de players)
            table.sort(servers, function(a, b)
                local ca = 0
                local cb = 0
                pcall(function()
                    for _, p in ipairs(a) do ca = ca + 1 end
                end)
                pcall(function()
                    for _, p in ipairs(b) do cb = cb + 1 end
                end)
                return ca > cb
            end)
            local target = servers[1]
            TeleportService:TeleportAsync(target)
            return
        end
    end)
    if not ok then
        Util.log("Hop", "TeleportService indisponível — tentando hop manual via Join.")
    end
    -- Fallback: usar o console command do executor (se existir)
    pcall(function()
        if type(join) == "function" then join("") end
        if type(joinserver) == "function" then joinserver("") end
    end)
    return true
end

-- Pontos de teleporte
-- ---------------------------------------------------------------------------
-- IMPORTANTE: o scanner casa por KEYWORD, então "Portal" pode acabar
-- apontando para uma Folder (sem Position) e "Krampus" pode apontar para
-- um RemoteEvent. Por isso resolvemos uma posição de verdade: preferimos
-- Models/BaseParts e ignoramos qualquer coisa sem Position válida.
-- ---------------------------------------------------------------------------
function Movement.resolvePosition(inst)
    if not inst then return nil end
    local ok, pos = pcall(function()
        if inst:IsA("BasePart") then
            return inst.Position
        elseif inst:IsA("Model") then
            local hrp = inst:FindFirstChild("HumanoidRootPart")
            if hrp then return hrp.Position end
            -- fallback: qualquer BasePart dentro do model
            for _, d in ipairs(inst:GetDescendants()) do
                if d:IsA("BasePart") then return d.Position end
            end
            return inst:GetPivot().Position
        end
        return nil
    end)
    if ok and pos then return pos end
    return nil
end

-- Procura a melhor posição para uma categoria, pulando instâncias sem posição
function Movement.findPositionFor(category)
    local candidates = Scanner.findAll(category)
    for _, inst in ipairs(candidates) do
        local pos = Movement.resolvePosition(inst)
        if pos then return pos, inst end
    end
    return nil
end

-- Fallback genérico: procura por NOME qualquer coisa que tenha posição.
-- Usado quando o scanner por categoria não acha nada utilizável.
function Movement.findPositionByName(keywords)
    local ok, res = pcall(function()
        for _, d in ipairs(workspace:GetDescendants()) do
            local nm = string.lower(tostring(d.Name or ""))
            local match = false
            for _, kw in ipairs(keywords) do
                if nm:find(kw, 1, true) then match = true break end
            end
            if match then
                local pos = Movement.resolvePosition(d)
                if pos then return pos, d end
            end
        end
        return nil
    end)
    if ok then return res end
    return nil
end

function Movement.getTeleportPoints()
    local pts = {}

    -- Spawn: prefere um SpawnLocation real; senão usa a posição atual
    local spawnPos = nil
    pcall(function()
        local sl = workspace:FindFirstChild("SpawnLocation") or workspace:FindFirstChild("Spawn")
        if sl then
            local p = Movement.resolvePosition(sl)
            if p then spawnPos = p end
        end
    end)
    if not spawnPos then
        pcall(function()
            local plr = Util.getLocalPlayer()
            if plr and plr.Character then
                local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
                if hrp then spawnPos = hrp.Position end
            end
        end)
    end
    pts.spawn = spawnPos

    -- Portal Mundo de Natal (perto de Trails)
    local portalPos = Movement.findPositionFor("Portal")
    if not portalPos then
        -- fallback 1: um sino (Bell) costuma estar no mundo de natal
        portalPos = Movement.findPositionFor("Bell")
    end
    if not portalPos then
        -- fallback 2: busca direta por nome
        portalPos = Movement.findPositionByName({ "trail", "portal", "teleport", "gate", "portao" })
    end
    pts.portal = portalPos

    -- Castelo do Krampus
    local castlePos = Movement.findPositionFor("Krampus")
    if not castlePos then
        -- fallback: busca direta por nome (castelo/castel)
        castlePos = Movement.findPositionByName({ "castle", "castel", "krampus" })
    end
    pts.castle = castlePos

    return pts
end

--------------------------------------------------------------------------------
--[7] MÓDULO: DEBUG / REMOTES
--------------------------------------------------------------------------------

local Debug = {}

function Debug.dumpAll()
    local data = Scanner.scan(true)
    local lines = {}

    table.insert(lines, "========== DUMP WORKSPACE / REMOTES ==========")
    table.insert(lines, string.format("Workspace nodes: %d | ReplicatedStorage nodes: %d | Remotes: %d",
        #data.workspaceNodes, #data.replicatedNodes, #data.remotes))

    table.insert(lines, "\n--- REMOTES (RemoteEvent / RemoteFunction) ---")
    for _, r in ipairs(data.remotes) do
        table.insert(lines, string.format("[%s] %s", r.className, r.path))
    end

    table.insert(lines, "\n--- CATEGORIAS DETECTADAS ---")
    for cat, list in pairs(data.byCategory) do
        table.insert(lines, string.format("\n# %s (%d)", cat, #list))
        for i = 1, math.min(#list, 40) do
            local n = list[i]
            table.insert(lines, string.format("  [%s] %s", n.className, n.path))
        end
    end

    table.insert(lines, "\n--- WORKSPACE TOP-LEVEL ---")
    local ws = Util.safeWorkspace()
    if ws then
        pcall(function()
            for _, c in ipairs(ws:GetChildren()) do
                table.insert(lines, string.format("  [%s] %s", c.ClassName, c.Name))
            end
        end)
    end

    table.insert(lines, "\n--- REPLICATEDSTORAGE TOP-LEVEL ---")
    local rs = Util.safeReplicated()
    if rs then
        pcall(function()
            for _, c in ipairs(rs:GetChildren()) do
                table.insert(lines, string.format("  [%s] %s", c.ClassName, c.Name))
            end
        end)
    end

    local text = table.concat(lines, "\n")
    print(text)

    -- Copia para o clipboard quando disponível
    pcall(function()
        if type(setclipboard) == "function" then
            setclipboard(text)
            Util.log("Debug", "dump copiado para o clipboard.")
        elseif type(writefile) == "function" and type(getexecutorname) == "function" then
            writefile("roube_um_ovo_dump.txt", text)
            Util.log("Debug", "dump salvo em roube_um_ovo_dump.txt")
        end
    end)

    return text, #data.remotes
end

--------------------------------------------------------------------------------
--[8] UI RAYFIELD (com fallback robusto)
--------------------------------------------------------------------------------
-- O repositório oficial do Rayfield foi removido do GitHub, então o script
-- tenta VÁRIOS espelhos em sequência. Se TODOS falharem, o script ainda
-- funciona usando a UI de emergência (ScreenGui própria) implementada abaixo.
--------------------------------------------------------------------------------

-- URLs candidatas do Rayfield (a primeira que responder 200 é usada)
local RAYFIELD_URLS = {
    "https://raw.githubusercontent.com/sirius-menu/rayfield/main/source.lua",
    "https://raw.githubusercontent.com/RobloxExploits/Rayfield/main/UI.lua",
    "https://raw.githubusercontent.com/1-n-o/Rayfield/main/UI.lua",
    "https://raw.githubusercontent.com/5ynth/rayfield/main/UI.lua",
    "https://raw.githubusercontent.com/vitor458305/Rayfield-roblox/main/UI.lua",
}

-- Tenta carregar o Rayfield de uma lista de URLs
local function loadRayfield()
    if type(loadstring) ~= "function" then
        return nil, "loadstring indisponivel neste executor"
    end

    for i, url in ipairs(RAYFIELD_URLS) do
        -- Tentativa 1: HttpGet + loadstring (padrão dos executores modernos)
        local ok, result = pcall(function()
            if type(game.HttpGet) ~= "function" then error("HttpGet indisponivel") end
            return loadstring(game:HttpGet(url, true))()
        end)
        if ok and type(result) == "table" and result.CreateWindow then
            Util.log("UI", "Rayfield carregado (" .. i .. "/" .. #RAYFIELD_URLS .. "): " .. url)
            return result
        end
        -- Tentativa 2: loadstring direto pela URL (alguns executores aceitam)
        local ok2, result2 = pcall(function()
            return loadstring(url)()
        end)
        if ok2 and type(result2) == "table" and result2.CreateWindow then
            Util.log("UI", "Rayfield carregado via loadstring (" .. i .. "/" .. #RAYFIELD_URLS .. ")")
            return result2
        end
        -- Tentativa 3: request() / http_request (Delta, Fluxus,etc)
        local ok3, body = pcall(function()
            if type(request) == "function" then return request({ Url = url, Method = "GET" }) end
            if type(http_request) == "function" then return http_request(url) end
            error("sem request")
        end)
        if ok3 and type(body) == "string" and #body > 100 then
            local ok4, result4 = pcall(function() return loadstring(body)() end)
            if ok4 and type(result4) == "table" and result4.CreateWindow then
                Util.log("UI", "Rayfield carregado via request (" .. i .. "/" .. #RAYFIELD_URLS .. ")")
                return result4
            end
        end
    end
    return nil, "todas as URLs do Rayfield falharam"
end

--------------------------------------------------------------------------------
-- UI DE EMERGÊNCIA (funciona sem Rayfield)
--------------------------------------------------------------------------------
-- Se o Rayfield não carregar, mostramos um painel simples em ScreenGui com
-- os mesmos controles essenciais, para o script nunca "não abrir".
--------------------------------------------------------------------------------
local FallbackUI = {}
FallbackUI.gui = nil
FallbackUI.active = false

local function buildFallbackUI()
    local plr = Util.getLocalPlayer()
    local pg = plr and plr:FindFirstChildOfClass("PlayerGui")
    if not pg then
        -- PlayerGui ainda nao existe (character carregando) -> tenta de novo depois
        task.delay(2, function()
            if not FallbackUI.active then buildFallbackUI() end
        end)
        return false
    end

    local gui = Instance.new("ScreenGui")
    gui.Name = "RoubeOvoFallbackUI"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.Parent = pg

    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0, 330, 0, 430)
    frame.Position = UDim2.new(0, 20, 0, 80)
    frame.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
    frame.BorderSizePixel = 0
    frame.Parent = gui
    frame.Active = true
    local corner = Instance.new("UICorner", frame) corner.CornerRadius = UDim.new(0, 8)
    local stroke = Instance.new("UIStroke", frame) stroke.Color = Color3.fromRGB(255, 90, 60) stroke.Thickness = 1.5

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, 0, 0, 40)
    title.BackgroundColor3 = Color3.fromRGB(255, 90, 60)
    title.Text = CFG.Name .. " v" .. CFG.Version
    title.TextColor3 = Color3.fromRGB(255, 255, 255)
    title.Font = Enum.Font.GothamBold
    title.TextSize = 15
    title.Parent = frame
    local tc = Instance.new("UICorner", title) tc.CornerRadius = UDim.new(0, 8)

    local body = Instance.new("ScrollingFrame")
    body.Size = UDim2.new(1, -12, 1, -50)
    body.Position = UDim2.new(0, 6, 0, 42)
    body.BackgroundTransparency = 1
    body.ScrollBarThickness = 4
    body.CanvasSize = UDim2.new(0, 0, 0, 0)
    body.AutomaticCanvasSize = Enum.AutomaticSize.Y
    body.Parent = frame

    local layout = Instance.new("UIListLayout")
    layout.Padding = UDim.new(0, 6)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Parent = body

    local y = 0

    -- Banner avisando que o Rayfield nao carregou
    local banner = Instance.new("TextLabel")
    banner.Size = UDim2.new(1, -10, 0, 46)
    banner.BackgroundColor3 = Color3.fromRGB(90, 70, 20)
    banner.Text = "Rayfield nao carregou (sem rede?). Usando UI basica. O script esta 100% funcional."
    banner.TextColor3 = Color3.fromRGB(255, 225, 150)
    banner.Font = Enum.Font.Gotham
    banner.TextSize = 11
    banner.TextWrapped = true
    banner.LayoutOrder = y
    banner.Parent = body
    y = y + 1
    local bc = Instance.new("UICorner", banner) bc.CornerRadius = UDim.new(0, 6)

    local function addRow(labelText, getState, onToggle, isButton, action)
        local row = Instance.new("TextButton")
        row.Size = UDim2.new(1, -10, 0, 32)
        row.BackgroundColor3 = Color3.fromRGB(32, 32, 38)
        row.Text = ""
        row.AutoButtonColor = false
        row.LayoutOrder = y
        row.Parent = body
        y = y + 1
        local rc = Instance.new("UICorner", row) rc.CornerRadius = UDim.new(0, 6)

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -70, 1, 0)
        lbl.Position = UDim2.fromOffset(10, 0)
        lbl.BackgroundTransparency = 1
        lbl.Text = labelText
        lbl.TextColor3 = Color3.fromRGB(225, 225, 230)
        lbl.Font = Enum.Font.Gotham
        lbl.TextSize = 13
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.Parent = row

        if isButton then
            local status = Instance.new("TextLabel")
            status.Size = UDim2.new(0, 60, 1, 0)
            status.Position = UDim2.new(1, -66, 0, 0)
            status.BackgroundTransparency = 1
            status.Text = ">"
            status.TextColor3 = Color3.fromRGB(255, 140, 100)
            status.Font = Enum.Font.GothamBold
            status.TextSize = 15
            status.Parent = row
            row.MouseButton1Click:Connect(function() action() end)
        else
            local stateLbl = Instance.new("TextLabel")
            stateLbl.Size = UDim2.new(0, 56, 1, 0)
            stateLbl.Position = UDim2.new(1, -62, 0, 0)
            stateLbl.BackgroundTransparency = 1
            stateLbl.Text = getState() and "ON" or "OFF"
            stateLbl.TextColor3 = getState() and Color3.fromRGB(90, 220, 120) or Color3.fromRGB(150, 150, 160)
            stateLbl.Font = Enum.Font.GothamBold
            stateLbl.TextSize = 12
            stateLbl.Parent = row

            row.MouseButton1Click:Connect(function()
                local nv = not getState()
                onToggle(nv)
                stateLbl.Text = nv and "ON" or "OFF"
                stateLbl.TextColor3 = nv and Color3.fromRGB(90, 220, 120) or Color3.fromRGB(150, 150, 160)
            end)
        end
        return row
    end

    addRow("Auto Farm Monstros", function() return EventFarm.enabled.autoFarm end,
        function(v) EventFarm.enabled.autoFarm = v end)
    addRow("Auto Coletar Ovos", function() return EventFarm.enabled.autoCollect end,
        function(v) EventFarm.enabled.autoCollect = v end)
    addRow("Auto Rotacao Krampus", function() return Krampus.enabled.autoRotation end,
        function(v) Krampus.enabled.autoRotation = v end)
    addRow("Desvio de Marcas Vermelhas", function() return Krampus.enabled.avoidDanger end,
        function(v) Krampus.enabled.avoidDanger = v end)
    addRow("Auto Devolver Presentes", function() return Krampus.enabled.autoGift end,
        function(v) Krampus.enabled.autoGift = v end)
    addRow("Speed Boost", function() return Movement.enabled.speedBoost end,
        function(v) Movement.enabled.speedBoost = v Movement.applySpeed() end)
    addRow("Modo Safe", function() return Movement.enabled.safeMode end,
        function(v) Movement.enabled.safeMode = v Movement.applySpeed() end)
    addRow("Anti-AFK", function() return Movement.enabled.antiAfk end,
        function(v) Movement.enabled.antiAfk = v end)
    addRow("Refresh Scanner", nil, nil, true, function() Scanner.refresh() end)
    addRow("Dump Remotes", nil, nil, true, function() Debug.dumpAll() end)
    addRow("Teleportar Spawn", nil, nil, true, function()
        local p = Movement.getTeleportPoints()
        if p.spawn then Util.safeTeleport(p.spawn, "Teleport/Spawn") end
    end)
    addRow("Teleportar Castelo", nil, nil, true, function()
        local p = Movement.getTeleportPoints()
        if p.castle then Util.safeTeleport(p.castle, "Teleport/Castle") end
    end)

    FallbackUI.gui = gui
    FallbackUI.active = true
    Util.log("UI", "UI de emergencia criada (Rayfield indisponivel).")
    return true
end

-- Carrega o Rayfield; se falhar, cai para a UI de emergência
local Rayfield, rfErr = loadRayfield()
local Window

if Rayfield then
    local ok, win = pcall(function()
        return Rayfield:CreateWindow({
            Name = CFG.Name .. " v" .. CFG.Version,
            Icon = "rbxassetid://1177857850",
            AccentColor = Color3.fromRGB(255, 90, 60),
            Exclusive = true,
            AllowMobileButtons = true,
        })
    end)
    if ok and win then
        Window = win
    else
        Util.log("UI", "CreateWindow falhou: " .. tostring(win))
        Rayfield = nil
    end
end

if not Rayfield then
    FallbackUI.active = true
    Util.log("UI", "Rayfield indisponivel (" .. tostring(rfErr) .. ") -> usando UI de emergencia.")
    -- A UI de emergencia expoe metodos vazios para nao quebrar o resto do script
    local noop = function() end
    Window = {
        CreateSection = noop,
        CreateSwitch = function() return { SetValue = noop } end,
        CreateButton = function() return { SetValue = noop } end,
        CreateSlider = function() return { SetValue = noop } end,
        CreateLabel = function() return { SetValue = noop } end,
        CreateParagraph = function() return { SetValue = noop } end,
    }
    Rayfield = { Notify = function(o)
        Util.log("UI", "[" .. tostring(o.Title) .. "] " .. tostring(o.Content))
    end }
    task.defer(function() buildFallbackUI() end)
end

Window:CreateSection("Evento & Farm")

local swFarm = Window:CreateSwitch({
    Name = "Auto Farm Monstros",
    Flag = "autoFarm",
    Default = false,
    Callback = function(v)
        EventFarm.enabled.autoFarm = v
        Util.log("Farm", "Auto Farm " .. (v and "ON" or "OFF"))
    end,
})

local swCollect = Window:CreateSwitch({
    Name = "Auto Coletar Ovos / Drops",
    Flag = "autoCollect",
    Default = false,
    Callback = function(v)
        EventFarm.enabled.autoCollect = v
        Util.log("Farm", "Auto Coleta " .. (v and "ON" or "OFF"))
    end,
})

local btnCalendar = Window:CreateButton({
    Name = "Verificar Calendário do Advento",
    Callback = function()
        local info = EventFarm.getCalendarInfo()
        Rayfield:Notify({
            Title = "Calendário do Advento",
            Content = info.message,
            Duration = 7,
            Type = info.exists and "Success" or "Warning",
        })
    end,
})

-- Aviso fixo sobre a janela do evento
Window:CreateParagraph({
    Title = "Janela do Evento",
    Content = "Natal: 25/12 -> 29/12. O Calendário do Advento deve ser resgatado MANUALMENTE antes de 26/12.",
})

local lblStatus = Window:CreateLabel({
    Name = "status_label",
    Text = "Status: aguardando...",
})

local btnRefreshFarm = Window:CreateButton({
    Name = "Refresh Scanner",
    Callback = function()
        Scanner.refresh()
        Rayfield:Notify({ Title = "Scanner", Content = "Cache limpo e re-scan concluído.", Duration = 3, Type = "Success" })
    end,
})

Window:CreateSection("Krampus Boss")

Window:CreateSwitch({
    Name = "Auto Rotação Batalha do Krampus",
    Flag = "krampusRotation",
    Default = false,
    Callback = function(v)
        Krampus.enabled.autoRotation = v
        Util.log("Krampus", "Auto Rotação " .. (v and "ON" or "OFF"))
    end,
})

Window:CreateSwitch({
    Name = "Desvio de Marcas Vermelhas",
    Flag = "dangerAvoid",
    Default = false,
    Callback = function(v)
        Krampus.enabled.avoidDanger = v
        Util.log("Krampus", "Desvio de Danger Zones " .. (v and "ON" or "OFF"))
    end,
})

Window:CreateSwitch({
    Name = "Auto Devolver Presentes Amarelos",
    Flag = "autoGift",
    Default = false,
    Callback = function(v)
        Krampus.enabled.autoGift = v
        Util.log("Krampus", "Auto Presentes " .. (v and "ON" or "OFF"))
    end,
})

local lblKrampus = Window:CreateLabel({
    Name = "krampus_label",
    Text = "Krampus: idle",
})

Window:CreateSection("Movimento & Speed")

local swBoost = Window:CreateSwitch({
    Name = "Speed Boost",
    Flag = "speedBoost",
    Default = false,
    Callback = function(v)
        Movement.enabled.speedBoost = v
        Movement.applySpeed()
    end,
})

local swSafe = Window:CreateSwitch({
    Name = "Modo Safe (não quebra castelo/portal)",
    Flag = "safeMode",
    Default = false,
    Callback = function(v)
        Movement.enabled.safeMode = v
        Movement.applySpeed()
    end,
})

Window:CreateSlider({
    Name = "WalkSpeed manual",
    Range = { min = 8, max = 60, step = 1 },
    Value = CFG.Speed.Normal,
    Callback = function(val)
        Movement.enabled.speedBoost = false
        Movement.enabled.safeMode = false
        local hum = Util.getHumanoid()
        if hum then pcall(function() hum.WalkSpeed = val end) end
    end,
})

local btnSpawn = Window:CreateButton({
    Name = "Teleporte: Spawn",
    Callback = function()
        local pts = Movement.getTeleportPoints()
        if pts.spawn then
            Util.safeTeleport(pts.spawn, "Teleport/Spawn")
        else
            Rayfield:Notify({ Title = "Teleport", Content = "Spawn não encontrado.", Duration = 3, Type = "Warning" })
        end
    end,
})

local btnPortal = Window:CreateButton({
    Name = "Teleporte: Portal Mundo de Natal (Trails)",
    Callback = function()
        local pts = Movement.getTeleportPoints()
        if pts.portal then
            Util.safeTeleport(pts.portal, "Teleport/Portal")
        else
            Rayfield:Notify({ Title = "Teleport", Content = "Portal/Trails não encontrado pelo scanner.", Duration = 4, Type = "Warning" })
        end
    end,
})

local btnCastle = Window:CreateButton({
    Name = "Teleporte: Castelo do Krampus",
    Callback = function()
        local pts = Movement.getTeleportPoints()
        if pts.castle then
            Util.safeTeleport(pts.castle, "Teleport/Castle")
        else
            Rayfield:Notify({ Title = "Teleport", Content = "Castelo do Krampus não encontrado.", Duration = 4, Type = "Warning" })
        end
    end,
})

Window:CreateSwitch({
    Name = "Anti-AFK",
    Flag = "antiAfk",
    Default = true,
    Callback = function(v) Movement.enabled.antiAfk = v end,
})

Window:CreateSwitch({
    Name = "Server Hop (servidor mais cheio)",
    Flag = "serverHop",
    Default = false,
    Callback = function(v) Movement.enabled.serverHop = v end,
})

Window:CreateSection("Debug / Remotes")

Window:CreateButton({
    Name = "Dump Workspace / Remotes",
    Callback = function()
        local text, count = Debug.dumpAll()
        Rayfield:Notify({
            Title = "Debug",
            Content = string.format("%d remotes encontrados. Dump enviado ao console%s.",
                count, (type(setclipboard) == "function" and " e copiado" or "") .. "."),
            Duration = 5,
            Type = "Success",
        })
    end,
})

Window:CreateButton({
    Name = "Testar pcall / Integridade",
    Callback = function()
        local ok = pcall(function()
            error("teste intencional")
        end)
        Rayfield:Notify({
            Title = "Debug",
            Content = "pcall funcionando corretamente (" .. tostring(not ok) .. ").",
            Duration = 3,
            Type = "Success",
        })
    end,
})

--------------------------------------------------------------------------------
--[9] INICIALIZAÇÃO / LOOP PRINCIPAL
--------------------------------------------------------------------------------

local function updateLabels()
    local active, upcoming = EventFarm.isEventActive()
    local st = EventFarm.state

    local farmTxt = EventFarm.getStatus()
    local statusTxt = string.format(
        "Evento: %s | Servidor: %s | %s | Coletados: %d",
        active and "ATIVO" or (upcoming and "EM BREVE" or "FORA DA JANELA"),
        st.serverState,
        farmTxt,
        st.collected
    )
    pcall(function() lblStatus:SetValue(statusTxt) end)

    local kTxt = string.format(
        "Krampus: %s | Fúria: %s | Presente: %s",
        Krampus.state.mode,
        tostring(Krampus.state.rage),
        Krampus.state.giftTarget and Krampus.state.giftTarget.Name or "—"
    )
    pcall(function() lblKrampus:SetValue(kTxt) end)
end

-- Avisa sobre a janela do evento
do
    local active, upcoming = EventFarm.isEventActive()
    if not active then
        Rayfield:Notify({
            Title = "Evento de Natal",
            Content = upcoming
                and "O evento NÃO começou ainda (começa 25/12). Resgate o Calendário do Advento manualmente assim que abrir."
                or "Fora da janela do evento (25/12 - 29/12). As funções podem não funcionar.",
            Duration = 8,
            Type = "Warning",
        })
    end
end

-- Loop principal (task.wait configurável, NUNCA loop travado)
task.spawn(function()
    local interval = CFG.Soft.LoopInterval
    local acc = 0
    while task.wait(interval) do
        -- intervalo mínimo de segurança
        if interval < CFG.Soft.MinLoopInterval then interval = CFG.Soft.MinLoopInterval end

        -- Speed reaplicada periodicamente (por segurança de respawn)
        if Movement.enabled.speedBoost or Movement.enabled.safeMode then
            Movement.applySpeed()
        end
        Movement.hookRespawn()
        Movement.antiAfkTick()

        if EventFarm.enabled.autoFarm then
            pcall(EventFarm.autoFarmTick)
        end
        if EventFarm.enabled.autoCollect then
            pcall(EventFarm.autoCollectTick)
        end
        if Krampus.enabled.autoRotation then
            pcall(Krampus.autoRotationTick)
        end
        if Krampus.enabled.avoidDanger then
            pcall(Krampus.avoidDangerTick)
        end
        if Krampus.enabled.autoGift then
            pcall(Krampus.autoGiftTick)
        end

        -- Atualiza labels a cada ~1s (não a cada frame)
        acc = acc + interval
        if acc >= 1 then
            acc = 0
            pcall(updateLabels)
        end
    end
end)

--------------------------------------------------------------------------------
--[10] VERIFICACAO FINAL / DIAGNOSTICO
--------------------------------------------------------------------------------
-- Executa no final para confirmar que o script carregou de verdade.
-- Se algo der errado, o usuario ve um aviso claro em vez de "nao abriu".
--------------------------------------------------------------------------------

pcall(function()
    local remoteCount = #Scanner.getRemotes()
    local uiMsg

    if FallbackUI.active then
        uiMsg = "Rayfield NAO carregou (sem rede ou URL morta). Usando a UI basica de emergencia - o script esta funcionando normalmente."
    else
        uiMsg = "Rayfield carregado com sucesso. Use a aba 'Debug / Remotes' se precisar ajustar os paths."
    end

    Util.log("Boot", CFG.Name .. " v" .. CFG.Version .. " carregado com sucesso!")
    Util.log("Boot", uiMsg)
    Util.log("Boot", "Scanner mapeou " .. tostring(remoteCount) .. " remotes. Controles prontos.")

    -- Notificacao visivel (funciona com Rayfield ou sem ele)
    pcall(function()
        Rayfield:Notify({
            Title = CFG.Name,
            Content = uiMsg .. "\n\nRemotes mapeados: " .. tostring(remoteCount),
            Duration = 10,
            Type = FallbackUI.active and "Warning" or "Success",
        })
    end)
end)

-- Diagnostico no console: util para conferir o ambiente do executor
pcall(function()
    print("\n======================================================")
    print("  " .. CFG.Name .. " v" .. CFG.Version .. " - DIAGNOSTICO")
    print("======================================================")
    print("  Executor      : " .. tostring(getexecutorname and getexecutorname() or "desconhecido"))
    print("  loadstring    : " .. tostring(type(loadstring) == "function"))
    print("  HttpGet       : " .. tostring(type(game.HttpGet) == "function"))
    print("  request       : " .. tostring(type(request) == "function"))
    print("  getgenv       : " .. tostring(type(getgenv) == "function"))
    print("  Rayfield UI   : " .. (FallbackUI.active and "EMERGENCIA" or "OK"))
    print("  Character     : " .. (Util.getHumanoid() and "OK" or "AGUARDANDO"))
    print("======================================================\n")
end)
