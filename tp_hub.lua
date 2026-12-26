--[[
    TP HUB | Rayfield UI | feito para celular (Delta Executor)

    - Nenhuma coordenada fixa: os destinos vêm do próprio mapa ou de posições
      onde você esteve.
    - O teleporte é feito no cliente. O jogo pode desfazer (anti-cheat).
    - Favoritos e histórico duram enquanto você estiver na sessão.
]]

---------------------------------------------------------------- Serviços
local Players          = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService     = game:GetService("TweenService")
local CoreGui          = game:GetService("CoreGui")
local Workspace        = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

---------------------------------------------------------------- Sessão
local env = (getgenv and getgenv()) or _G

-- Se o script for executado de novo, remove a versão anterior
if env.TPHubCleanup then pcall(env.TPHubCleanup) end

env.TPHubData = env.TPHubData or {}
env.TPHubData[game.PlaceId] = env.TPHubData[game.PlaceId] or { favorites = {}, history = {} }
local data = env.TPHubData[game.PlaceId]

-- Spawns capturados só valem para o mesmo servidor
if data.jobId ~= game.JobId then
    data.jobId = game.JobId
    data.spawn = nil
end

local connections = {}
local function connect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(connections, c)
    return c
end

---------------------------------------------------------------- Rayfield
local ok, Rayfield = pcall(function()
    return loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
end)
if not ok or not Rayfield then
    warn("[TP Hub] Não foi possível carregar o Rayfield: " .. tostring(Rayfield))
    return
end

---------------------------------------------------------------- Estado
local enabled = {
    spawn = false,
    places = true,
    favorites = true,
    history = true,
    notifications = true,
}

local function notify(title, content, force)
    if not (enabled.notifications or force) then return end
    Rayfield:Notify({ Title = title, Content = content, Duration = 4 })
end

local function success(msg) notify("✅ Sucesso", msg) end
local function fail(msg) notify("❌ Erro", msg) end

---------------------------------------------------------------- Personagem
local function getCharacter()
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not (hum and root) or hum.Health <= 0 then return nil end
    return char, hum, root
end

---------------------------------------------------------------- Teleporte
local teleporting = false
local refreshHistory -- definida depois da interface

local function addHistory(name, cf)
    if not enabled.history then return end
    for i = #data.history, 1, -1 do
        if data.history[i].name == name then table.remove(data.history, i) end
    end
    table.insert(data.history, 1, { name = name, cf = cf })
    while #data.history > 10 do table.remove(data.history) end
    if refreshHistory then refreshHistory() end
end

local function teleport(cf, name, keepInHistory)
    if teleporting then return end
    local char, hum, root = getCharacter()
    if not char then
        fail("Personagem indisponível. Espere renascer.")
        return
    end

    teleporting = true
    local done, err = pcall(function()
        -- Em mapas com StreamingEnabled, pede o carregamento da área
        if Workspace.StreamingEnabled then
            pcall(function() LocalPlayer:RequestStreamAroundAsync(cf.Position, 3) end)
        end
        if hum.SeatPart then
            hum.Sit = false
            task.wait(0.15)
        end
        char:PivotTo(cf)
        root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        root.AssemblyAngularVelocity = Vector3.new(0, 0, 0)

        -- Confere se o jogo não puxou o personagem de volta
        task.wait(1)
        if LocalPlayer.Character ~= char or hum.Health <= 0 then
            fail("Você morreu após o teleporte (área perigosa ou proteção do jogo).")
            return
        end
        local diff = root.Position - cf.Position
        if Vector3.new(diff.X, 0, diff.Z).Magnitude > 25 then
            fail("O jogo desfez o teleporte para '" .. name .. "' (anti-cheat ou validação do servidor).")
            return
        end
        success("Teleportado para " .. name)
        if keepInHistory ~= false then addHistory(name, cf) end
    end)
    teleporting = false
    if not done then fail("Falha no teleporte: " .. tostring(err)) end
end

---------------------------------------------------------------- Spawn
local function cframeAbove(cf, size, extra)
    local halfHeight = (math.abs(cf.RightVector.Y) * size.X
        + math.abs(cf.UpVector.Y) * size.Y
        + math.abs(cf.LookVector.Y) * size.Z) / 2
    return CFrame.new(cf.Position + Vector3.new(0, halfHeight + (extra or 4), 0))
end

-- Procura um SpawnLocation que o seu time possa usar
local function findSpawnLocation()
    local chosen = LocalPlayer.RespawnLocation
    if chosen and chosen:IsDescendantOf(Workspace) then return chosen end

    local neutralSpawn
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("SpawnLocation") and obj.Enabled then
            if not LocalPlayer.Neutral and not obj.Neutral and obj.TeamColor == LocalPlayer.TeamColor then
                return obj
            end
            if obj.Neutral then neutralSpawn = neutralSpawn or obj end
        end
    end
    return neutralSpawn
end

-- Grava onde você realmente nasceu (atualiza a cada renascimento)
local function onCharacterAdded(char)
    local root = char:WaitForChild("HumanoidRootPart", 10)
    if not root then return end
    task.wait(0.5) -- tempo para o jogo posicionar o personagem
    if LocalPlayer.Character == char and root.Parent then
        data.spawn = root.CFrame
    end
end
connect(LocalPlayer.CharacterAdded, onCharacterAdded)

local function teleportSpawn()
    local cf = data.spawn
    if not cf then
        local sp = findSpawnLocation()
        if sp then cf = cframeAbove(sp.CFrame, sp.Size) end
    end
    if not cf then
        fail("Spawn não encontrado. Morra/renasça uma vez para o script registrar.")
        return
    end
    teleport(cf, "Spawn", false)
end

---------------------------------------------------------------- Locais do mapa
local GENERIC = {
    part = true, meshpart = true, model = true, union = true,
    unionoperation = true, wedge = true, wedgepart = true,
    handle = true, block = true, folder = true,
}

local places = {} -- lista de { label, name, obj, rank }

local function insideCharacter(obj)
    local current = obj
    while current and current ~= Workspace do
        if current:IsA("Camera") or current:IsA("Tool") then return true end
        if current:IsA("Model") and current:FindFirstChildOfClass("Humanoid") then return true end
        current = current.Parent
    end
    return false
end

local function depthOf(obj)
    local d, current = 0, obj
    while current and current ~= Workspace do
        d = d + 1
        current = current.Parent
    end
    return d
end

local function scanPlaces()
    local found, count = {}, {}
    for _, obj in ipairs(Workspace:GetDescendants()) do
        local isModel = obj:IsA("Model")
        local isPart = obj:IsA("BasePart") and not obj:IsA("Terrain")
        local lower = string.lower(obj.Name)
        if (isModel or isPart) and not GENERIC[lower] and not tonumber(lower)
            and not insideCharacter(obj) then
            count[lower] = (count[lower] or 0) + 1
            if count[lower] <= 5 then -- no máximo 5 objetos com o mesmo nome
                local rank = 4
                if obj:IsA("SpawnLocation") then
                    rank = 1
                elseif isModel then
                    rank = depthOf(obj) <= 2 and 2 or 3
                end
                local label = obj.Name
                if count[lower] > 1 then label = label .. " #" .. count[lower] end
                table.insert(found, { label = label, name = lower, obj = obj, rank = rank })
            end
        end
    end
    table.sort(found, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.label < b.label
    end)
    places = found
end

local function searchPlaces(text)
    local query = string.lower((string.gsub(text or "", "^%s*(.-)%s*$", "%1")))
    local exact, partial = {}, {}
    for _, p in ipairs(places) do
        local label = string.lower(p.label)
        if query == "" then
            table.insert(partial, p)
        elseif label == query then
            table.insert(exact, p)
        elseif string.find(label, query, 1, true) then
            table.insert(partial, p)
        end
    end
    if #exact > 0 then return exact end
    return partial
end

local function placeCFrame(obj)
    if not obj or not obj:IsDescendantOf(Workspace) then return nil end
    if obj:IsA("BasePart") then
        return cframeAbove(obj.CFrame, obj.Size)
    end
    if not obj:FindFirstChildWhichIsA("BasePart", true) then return nil end
    local cf, size = obj:GetBoundingBox()
    return cframeAbove(cf, size)
end

---------------------------------------------------------------- Interface flutuante
local gui = Instance.new("ScreenGui")
gui.Name = "TPHubFloating"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999
do
    local parented = pcall(function()
        gui.Parent = (gethui and gethui()) or CoreGui
    end)
    if not parented then gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end
end

local PURPLE = Color3.fromRGB(140, 70, 255)

local function createFloatingButton(text, size, position, onTap)
    local button = Instance.new("TextButton")
    button.Size = UDim2.fromOffset(size, size)
    button.AnchorPoint = Vector2.new(0.5, 0.5)
    button.Position = position
    button.BackgroundColor3 = Color3.fromRGB(18, 10, 28)
    button.TextColor3 = Color3.new(1, 1, 1)
    button.Font = Enum.Font.GothamBold
    button.TextSize = 13
    button.Text = text
    button.AutoButtonColor = false
    button.Active = true
    button.Visible = false
    button.Parent = gui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = button

    local stroke = Instance.new("UIStroke")
    stroke.Color = PURPLE
    stroke.Thickness = 3
    stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    stroke.Parent = button

    local scale = Instance.new("UIScale")
    scale.Parent = button
    local function animate(value)
        TweenService:Create(scale, TweenInfo.new(0.15, Enum.EasingStyle.Back), { Scale = value }):Play()
    end

    local activeInput, startTouch, startPos, moved

    local function clamp(x, y)
        local screen, half = gui.AbsoluteSize, size / 2
        return UDim2.fromOffset(
            math.clamp(x, half, math.max(half, screen.X - half)),
            math.clamp(y, half, math.max(half, screen.Y - half)))
    end

    connect(button.InputBegan, function(input)
        if activeInput then return end
        if input.UserInputType == Enum.UserInputType.Touch
            or input.UserInputType == Enum.UserInputType.MouseButton1 then
            activeInput = input
            moved = false
            startTouch = input.Position
            startPos = button.AbsolutePosition + button.AbsoluteSize / 2 - gui.AbsolutePosition
            animate(0.85)
        end
    end)

    connect(UserInputService.InputChanged, function(input)
        if not activeInput then return end
        -- só acompanha o dedo que tocou no botão (o analógico continua livre)
        local sameFinger = input == activeInput
        local mouse = activeInput.UserInputType == Enum.UserInputType.MouseButton1
            and input.UserInputType == Enum.UserInputType.MouseMovement
        if not (sameFinger or mouse) then return end
        local delta = input.Position - startTouch
        if delta.Magnitude > 10 then moved = true end
        if moved then
            button.Position = clamp(startPos.X + delta.X, startPos.Y + delta.Y)
        end
    end)

    connect(UserInputService.InputEnded, function(input)
        if input ~= activeInput then return end
        activeInput = nil
        animate(1)
        if not moved and button.Visible then task.spawn(onTap) end
    end)

    -- Mantém o botão na tela ao girar o celular
    connect(gui:GetPropertyChangedSignal("AbsoluteSize"), function()
        if button.Position.X.Scale == 0 then
            button.Position = clamp(button.Position.X.Offset, button.Position.Y.Offset)
        end
    end)

    return button
end

-- Posições iniciais longe do analógico e do botão de pulo
local spawnButton = createFloatingButton("SPAWN", 62, UDim2.fromScale(0.85, 0.35), function()
    if enabled.spawn then teleportSpawn() end
end)

local menuButton
menuButton = createFloatingButton("MENU", 50, UDim2.fromScale(0.1, 0.3), function()
    menuButton.Visible = false
    Rayfield:SetVisibility(true)
end)

---------------------------------------------------------------- Janela
local bg, panel, element = Color3.fromRGB(12, 8, 18), Color3.fromRGB(22, 13, 36), Color3.fromRGB(30, 18, 48)
local white, dim = Color3.fromRGB(240, 235, 255), Color3.fromRGB(150, 130, 180)

local Window = Rayfield:CreateWindow({
    Name = "TP Hub",
    LoadingTitle = "TP Hub",
    LoadingSubtitle = "Carregando...",
    ConfigurationSaving = { Enabled = false },
    KeySystem = false,
    Theme = {
        TextColor = white,
        Background = bg,
        Topbar = panel,
        Shadow = Color3.new(0, 0, 0),
        NotificationBackground = panel,
        NotificationActionsBackground = PURPLE,
        TabBackground = element,
        TabStroke = PURPLE,
        TabBackgroundSelected = PURPLE,
        TabTextColor = white,
        SelectedTabTextColor = Color3.new(1, 1, 1),
        ElementBackground = element,
        ElementBackgroundHover = Color3.fromRGB(45, 26, 72),
        SecondaryElementBackground = panel,
        ElementStroke = Color3.fromRGB(80, 45, 130),
        SecondaryElementStroke = Color3.fromRGB(60, 35, 100),
        SliderBackground = Color3.fromRGB(70, 35, 130),
        SliderProgress = PURPLE,
        SliderStroke = PURPLE,
        ToggleBackground = panel,
        ToggleEnabled = PURPLE,
        ToggleDisabled = Color3.fromRGB(75, 70, 85),
        ToggleEnabledStroke = Color3.fromRGB(175, 120, 255),
        ToggleDisabledStroke = Color3.fromRGB(100, 95, 110),
        ToggleEnabledOuterStroke = Color3.fromRGB(90, 50, 160),
        ToggleDisabledOuterStroke = Color3.fromRGB(45, 40, 55),
        DropdownSelected = Color3.fromRGB(60, 32, 105),
        DropdownUnselected = panel,
        InputBackground = panel,
        InputStroke = PURPLE,
        PlaceholderColor = dim,
    },
})

local TeleportTab = Window:CreateTab("Teleporte")
local FavoritesTab = Window:CreateTab("Favoritos")
local SettingsTab = Window:CreateTab("Configurações")

-- Devolve o texto selecionado em um dropdown do Rayfield
local function first(option)
    if type(option) == "table" then return option[1] end
    return option
end

---------------------------------------------------------------- Aba Teleporte
TeleportTab:CreateSection("Spawn")

TeleportTab:CreateToggle({
    Name = "TP para Spawn",
    CurrentValue = false,
    Callback = function(value)
        enabled.spawn = value
        spawnButton.Visible = value
    end,
})

TeleportTab:CreateButton({
    Name = "Voltar ao Spawn",
    Callback = function()
        if not enabled.spawn then
            fail("Ative 'TP para Spawn' primeiro.")
            return
        end
        teleportSpawn()
    end,
})

TeleportTab:CreateSection("Por local")

local typed, selected = "", nil
local labelMap = {}
local placeDropdown

TeleportTab:CreateToggle({
    Name = "TP por Local",
    CurrentValue = true,
    Callback = function(value) enabled.places = value end,
})

local function showPlaces(list)
    labelMap = {}
    local labels = {}
    for i = 1, math.min(#list, 50) do
        local p = list[i]
        -- evita rótulos repetidos com maiúsculas diferentes
        local label = p.label
        if labelMap[label] then label = label .. " (" .. i .. ")" end
        labelMap[label] = p
        table.insert(labels, label)
    end
    selected = nil
    placeDropdown:Refresh(labels)
end

local function goToPlace(p)
    local cf = placeCFrame(p.obj)
    if not cf then
        fail("'" .. p.label .. "' não está carregado ou não tem parte física.")
        return
    end
    teleport(cf, p.label)
end

TeleportTab:CreateInput({
    Name = "Nome do local",
    PlaceholderText = "Digite o nome...",
    RemoveTextAfterFocusLost = false,
    Callback = function(text) typed = text end,
})

TeleportTab:CreateButton({
    Name = "Teleportar",
    Callback = function()
        if not enabled.places then fail("'TP por Local' está desativado.") return end
        if typed == "" then fail("Digite o nome de um local.") return end
        scanPlaces()
        local matches = searchPlaces(typed)
        if #matches == 0 then
            fail("O local '" .. typed .. "' não existe (ou ainda não foi carregado).")
        elseif #matches == 1 then
            goToPlace(matches[1])
        else
            showPlaces(matches)
            notify("Vários resultados", #matches .. " locais parecidos. Escolha na lista abaixo.", true)
        end
    end,
})

placeDropdown = TeleportTab:CreateDropdown({
    Name = "Destinos do mapa",
    Options = {},
    CurrentOption = {},
    MultipleOptions = false,
    Callback = function(option) selected = labelMap[first(option) or ""] end,
})

TeleportTab:CreateButton({
    Name = "Ir ao destino selecionado",
    Callback = function()
        if not enabled.places then fail("'TP por Local' está desativado.") return end
        if not selected then fail("Selecione um destino na lista.") return end
        goToPlace(selected)
    end,
})

TeleportTab:CreateButton({
    Name = "Atualizar lista (filtra pelo nome digitado)",
    Callback = function()
        scanPlaces()
        local matches = searchPlaces(typed)
        showPlaces(matches)
        success(#matches .. " locais encontrados (mostrando até 50).")
    end,
})

---------------------------------------------------------------- Aba Favoritos
local favName, favSelected, histSelected = "", nil, nil
local favDropdown, histDropdown

local function favoriteNames()
    local names = {}
    for name in pairs(data.favorites) do table.insert(names, name) end
    table.sort(names)
    return names
end

local function refreshFavorites()
    favSelected = nil
    favDropdown:Refresh(favoriteNames())
end

local function saveFavorite(cf, defaultName)
    local name = favName ~= "" and favName or defaultName
    data.favorites[name] = cf
    refreshFavorites()
    success("Favorito salvo: " .. name)
end

local function favoritesOn()
    if not enabled.favorites then fail("'Favoritos' está desativado.") end
    return enabled.favorites
end

FavoritesTab:CreateSection("Cadastrar destino")

FavoritesTab:CreateInput({
    Name = "Nome do favorito",
    PlaceholderText = "Ex.: Loja",
    RemoveTextAfterFocusLost = false,
    Callback = function(text) favName = text end,
})

FavoritesTab:CreateButton({
    Name = "Salvar minha posição atual",
    Callback = function()
        if not favoritesOn() then return end
        local char, _, root = getCharacter()
        if not char then fail("Personagem indisponível.") return end
        saveFavorite(root.CFrame, "Local " .. (#favoriteNames() + 1))
    end,
})

FavoritesTab:CreateButton({
    Name = "Salvar destino selecionado do mapa",
    Callback = function()
        if not favoritesOn() then return end
        local cf = selected and placeCFrame(selected.obj)
        if not cf then fail("Selecione um destino válido na aba Teleporte.") return end
        saveFavorite(cf, selected.label)
    end,
})

FavoritesTab:CreateSection("Meus favoritos")

favDropdown = FavoritesTab:CreateDropdown({
    Name = "Favoritos",
    Options = favoriteNames(),
    CurrentOption = {},
    MultipleOptions = false,
    Callback = function(option) favSelected = first(option) end,
})

FavoritesTab:CreateButton({
    Name = "Teleportar ao favorito",
    Callback = function()
        if not favoritesOn() then return end
        local cf = favSelected and data.favorites[favSelected]
        if not cf then fail("Selecione um favorito.") return end
        teleport(cf, favSelected)
    end,
})

FavoritesTab:CreateButton({
    Name = "Remover favorito",
    Callback = function()
        if not favoritesOn() then return end
        if not favSelected then fail("Selecione um favorito.") return end
        local name = favSelected
        data.favorites[name] = nil
        refreshFavorites()
        success("Removido: " .. name)
    end,
})

FavoritesTab:CreateSection("Histórico (últimos 10)")

local function historyNames()
    local names = {}
    for i, item in ipairs(data.history) do names[i] = item.name end
    return names
end

histDropdown = FavoritesTab:CreateDropdown({
    Name = "Últimos locais",
    Options = historyNames(),
    CurrentOption = {},
    MultipleOptions = false,
    Callback = function(option) histSelected = first(option) end,
})

refreshHistory = function()
    histSelected = nil
    histDropdown:Refresh(historyNames())
end

FavoritesTab:CreateButton({
    Name = "Teleportar pelo histórico",
    Callback = function()
        if not enabled.history then fail("'Histórico' está desativado.") return end
        for _, item in ipairs(data.history) do
            if item.name == histSelected then
                teleport(item.cf, item.name)
                return
            end
        end
        fail("Selecione um item do histórico.")
    end,
})

FavoritesTab:CreateButton({
    Name = "Limpar histórico",
    Callback = function()
        data.history = {}
        refreshHistory()
        success("Histórico limpo.")
    end,
})

---------------------------------------------------------------- Aba Configurações
SettingsTab:CreateSection("Funções")

local function featureToggle(label, key)
    SettingsTab:CreateToggle({
        Name = label,
        CurrentValue = enabled[key],
        Callback = function(value) enabled[key] = value end,
    })
end

featureToggle("Favoritos", "favorites")
featureToggle("Histórico", "history")
featureToggle("Notificações", "notifications")

SettingsTab:CreateSection("Interface")

SettingsTab:CreateButton({
    Name = "Esconder interface (toque em MENU para voltar)",
    Callback = function()
        Rayfield:SetVisibility(false)
        menuButton.Visible = true
    end,
})

local function cleanup()
    for _, c in ipairs(connections) do c:Disconnect() end
    connections = {}
    gui:Destroy()
    pcall(function() Rayfield:Destroy() end)
    env.TPHubCleanup = nil
end
env.TPHubCleanup = cleanup

SettingsTab:CreateButton({ Name = "Fechar script", Callback = cleanup })

---------------------------------------------------------------- Início
scanPlaces()
showPlaces(places)

-- Se o personagem já existe, não sabemos se ele ainda está no spawn:
-- usa o SpawnLocation do mapa até o próximo renascimento.
notify("TP Hub", "Carregado! Renasça uma vez para registrar seu spawn exato.")
