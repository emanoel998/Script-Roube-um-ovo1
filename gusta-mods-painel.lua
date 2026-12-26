--[[
  GUSTA MODS - Painel de informacoes (Roube um Ovo)
  Versao 1.1.0 - somente leitura: nao dispara remotes e nao altera o personagem.
]]

local Players    = game:GetService("Players")
local UIS        = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Http       = game:GetService("HttpService")
local Workspace  = game:GetService("Workspace")
local Stats      = game:GetService("Stats")

local player = Players.LocalPlayer
local env = (getgenv and getgenv()) or _G

-- Fecha a instancia anterior se o script for executado de novo
if env.GustaModsClose then pcall(env.GustaModsClose) end

---------------------------------------------------------------- Configuracao
local FILE = "gusta_mods_config.json"
local ACCENTS = {
    { "Roxo",    Color3.fromRGB(168, 85, 247) },
    { "Magenta", Color3.fromRGB(217, 70, 239) },
    { "Ciano",   Color3.fromRGB(34, 211, 238) },
    { "Verde",   Color3.fromRGB(34, 197, 94) },
    { "Ambar",   Color3.fromRGB(245, 158, 11) },
}
local config = { accent = 1, scale = 1, alerts = true }

local function load()
    pcall(function()
        local data = Http:JSONDecode(readfile(FILE))
        for k, v in pairs(data) do
            if type(v) == type(config[k]) then config[k] = v end
        end
    end)
    if not ACCENTS[config.accent] then config.accent = 1 end
    config.scale = math.clamp(config.scale, 0.7, 1.3)
end

local function save()
    pcall(function() writefile(FILE, Http:JSONEncode(config)) end)
end

load()

local C = {
    bg     = Color3.fromRGB(13, 4, 25),
    header = Color3.fromRGB(23, 8, 46),
    card   = Color3.fromRGB(28, 12, 50),
    text   = Color3.fromRGB(243, 232, 255),
    dim    = Color3.fromRGB(179, 157, 219),
    red    = Color3.fromRGB(244, 63, 94),
}
local function accent() return ACCENTS[config.accent][2] end

---------------------------------------------------------------- Leitura do jogo
local RARITY = {
    { "mythic",    "Mitico",   { "mythic", "mitico", "primordial", "ultimate" } },
    { "legendary", "Lendario", { "legend", "lendario", "astral", "krampus" } },
    { "epic",      "Epico",    { "epic", "abissal", "sombrio" } },
    { "rare",      "Raro",     { "rare", "raro", "glacial", "vulcan" } },
    -- "incomum" precisa vir antes de "comum"
    { "uncommon",  "Incomum",  { "uncommon", "incomum", "neve" } },
    { "common",    "Comum",    { "common", "comum" } },
}
local IS_RARE = { Mitico = true, Lendario = true, Epico = true }

local function rarityOf(egg)
    local raw = egg:GetAttribute("Rarity")
    if raw == nil then
        local node = egg:FindFirstChild("Rarity")
        if node and node:IsA("ValueBase") then raw = node.Value end
    end
    local text = string.lower(tostring(raw or egg.Name))
    -- "uncommon" contem "common", por isso a ordem da lista importa
    for _, r in ipairs(RARITY) do
        for _, key in ipairs(r[3]) do
            if string.find(text, key, 1, true) then return r[2] end
        end
    end
    return "Comum"
end

local function positionOf(obj)
    if obj:IsA("Model") then return obj:GetPivot().Position end
    if obj:IsA("BasePart") then return obj.Position end
    return nil
end

local function rootPart()
    local char = player.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

local function listEggs()
    local folder = Workspace:FindFirstChild("Eggs")
        or Workspace:FindFirstChild("EggsFolder")
        or Workspace:FindFirstChild("Ovos")
    local out = {}
    if not folder then return out, false end
    local root = rootPart()
    for _, egg in ipairs(folder:GetChildren()) do
        local pos = positionOf(egg)
        if pos and egg:GetAttribute("Taken") ~= true then
            out[#out + 1] = {
                obj = egg,
                name = egg.Name,
                rarity = rarityOf(egg),
                dist = root and math.floor((root.Position - pos).Magnitude) or nil,
            }
        end
    end
    table.sort(out, function(a, b) return (a.dist or math.huge) < (b.dist or math.huge) end)
    return out, true
end

---------------------------------------------------------------- Construcao da GUI
local function make(class, props, parent)
    local obj = Instance.new(class)
    for k, v in pairs(props) do obj[k] = v end
    obj.Parent = parent
    return obj
end

local function corner(obj, radius)
    make("UICorner", { CornerRadius = UDim.new(0, radius or 10) }, obj)
end

local gui = make("ScreenGui", {
    Name = "GustaModsUI",
    ResetOnSpawn = false,
    DisplayOrder = 200,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, nil)

local parented = pcall(function()
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)
if not parented then gui.Parent = player:WaitForChild("PlayerGui") end

local panel = make("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    BackgroundColor3 = C.bg,
    BorderSizePixel = 0,
    ClipsDescendants = true,
}, gui)
corner(panel, 16)
local stroke = make("UIStroke", { Thickness = 2 }, panel)
local uiScale = make("UIScale", {}, panel)

local header = make("Frame", {
    Size = UDim2.new(1, 0, 0, 44),
    BackgroundColor3 = C.header,
    BorderSizePixel = 0,
    Active = true,
}, panel)

local title = make("TextLabel", {
    Position = UDim2.fromOffset(14, 0),
    Size = UDim2.new(1, -110, 1, 0),
    BackgroundTransparency = 1,
    Text = "GUSTA MODS",
    Font = Enum.Font.GothamBlack,
    TextSize = 18,
    TextXAlignment = Enum.TextXAlignment.Left,
}, header)

local function headerButton(text, offset, color)
    local b = make("TextButton", {
        Position = UDim2.new(1, -offset, 0, 7),
        Size = UDim2.fromOffset(36, 30),
        BackgroundColor3 = color,
        BorderSizePixel = 0,
        Text = text,
        TextColor3 = C.text,
        Font = Enum.Font.GothamBold,
        TextSize = 16,
    }, header)
    corner(b, 8)
    return b
end
local minButton = headerButton("-", 86, C.card)
local closeButton = headerButton("X", 44, C.red)

local tabBar = make("ScrollingFrame", {
    Position = UDim2.fromOffset(8, 52),
    Size = UDim2.new(1, -16, 0, 34),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 0,
    ScrollingDirection = Enum.ScrollingDirection.X,
    AutomaticCanvasSize = Enum.AutomaticSize.X,
    CanvasSize = UDim2.new(),
}, panel)
make("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 6),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, tabBar)

local search = make("TextBox", {
    Position = UDim2.fromOffset(8, 94),
    Size = UDim2.new(1, -16, 0, 32),
    BackgroundColor3 = C.card,
    BorderSizePixel = 0,
    Text = "",
    PlaceholderText = "Pesquisar ovo ou raridade...",
    TextColor3 = C.text,
    PlaceholderColor3 = C.dim,
    Font = Enum.Font.Gotham,
    TextSize = 13,
    ClearTextOnFocus = false,
    Visible = false,
}, panel)
corner(search, 8)

local body = make("ScrollingFrame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 4,
    ScrollingDirection = Enum.ScrollingDirection.Y,
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    CanvasSize = UDim2.new(),
}, panel)
make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, body)

local fab = make("TextButton", {
    Position = UDim2.new(1, -70, 0.5, -28),
    Size = UDim2.fromOffset(56, 56),
    BorderSizePixel = 0,
    Text = "\u{1F451}",
    TextSize = 26,
}, gui)
corner(fab, 28)

---------------------------------------------------------------- Paginas
-- Cada pagina devolve linhas: { texto, detalhe, acao }
local fps, frames, lastFps = 0, 0, os.clock()
local alerts = {}
local current = "Inicio"

local function ping()
    local ok, value = pcall(function() return player:GetNetworkPing() end)
    return ok and math.floor(value * 1000) or 0
end

local pages = {}

pages.Inicio = function()
    local eggs, found = listEggs()
    local rare = 0
    for _, e in ipairs(eggs) do
        if IS_RARE[e.rarity] then rare = rare + 1 end
    end
    return {
        { "Jogador", player.DisplayName },
        { "Ovos no mapa", found and tostring(#eggs) or "pasta nao encontrada" },
        { "Ovos raros", tostring(rare) },
        { "Jogadores", #Players:GetPlayers() .. "/" .. Players.MaxPlayers },
    }
end

pages.Ovos = function()
    local eggs, found = listEggs()
    if not found then return { { "Pasta de ovos nao encontrada", "Eggs / EggsFolder / Ovos" } } end
    local query = string.lower(search.Text)
    local rows = {}
    for _, e in ipairs(eggs) do
        if query == "" or string.find(string.lower(e.name .. " " .. e.rarity), query, 1, true) then
            rows[#rows + 1] = { e.name, e.rarity .. (e.dist and (" | " .. e.dist .. " studs") or "") }
        end
    end
    if #rows == 0 then rows[1] = { "Nenhum ovo encontrado", "" } end
    return rows
end

pages.Jogador = function()
    local rows = {
        { "Nome", "@" .. player.Name },
        { "UserId", tostring(player.UserId) },
        { "Idade da conta", player.AccountAge .. " dias" },
    }
    local stats = player:FindFirstChild("leaderstats")
    if stats then
        for _, s in ipairs(stats:GetChildren()) do
            if s:IsA("ValueBase") then rows[#rows + 1] = { s.Name, tostring(s.Value) } end
        end
    end
    return rows
end

pages.Servidor = function()
    local ok, memory = pcall(function() return Stats:GetTotalMemoryUsageMb() end)
    return {
        { "Ping", ping() .. " ms" },
        { "FPS", tostring(fps) },
        { "Memoria", ok and (math.floor(memory) .. " MB") or "-" },
        { "Place ID", tostring(game.PlaceId) },
        { "Job ID", string.sub(game.JobId, 1, 18) },
    }
end

pages.Alertas = function()
    local rows = {}
    for i = #alerts, 1, -1 do rows[#rows + 1] = alerts[i] end
    if #rows == 0 then rows[1] = { "Nenhum alerta ainda", "Ovos raros aparecem aqui" } end
    return rows
end

local render, applyStyle

pages.Ajustes = function()
    local function change(key, value)
        config[key] = value
        save()
        applyStyle()
        render(true)
    end
    return {
        { "Cor de destaque", ACCENTS[config.accent][1], function() change("accent", config.accent % #ACCENTS + 1) end },
        { "Aumentar tamanho", math.floor(config.scale * 100 + 0.5) .. "%", function() change("scale", math.min(1.3, config.scale + 0.1)) end },
        { "Diminuir tamanho", math.floor(config.scale * 100 + 0.5) .. "%", function() change("scale", math.max(0.7, config.scale - 0.1)) end },
        { "Alertas de ovos raros", config.alerts and "LIGADO" or "DESLIGADO", function() change("alerts", not config.alerts) end },
        { "Limpar alertas", #alerts .. " no historico", function() alerts = {} render(true) end },
    }
end

---------------------------------------------------------------- Renderizacao
local signature = ""

-- So redesenha quando o conteudo muda (nao atrapalha o scroll nem os toques)
render = function(force)
    local ok, rows = pcall(pages[current])
    if not ok then
        warn("[GUSTA] " .. tostring(rows))
        rows = { { "Erro nesta pagina", tostring(rows) } }
    end
    local parts = { current }
    for _, r in ipairs(rows) do parts[#parts + 1] = r[1] .. "=" .. r[2] end
    local sig = table.concat(parts, "\n")
    if sig == signature and not force then return end
    signature = sig

    for _, child in ipairs(body:GetChildren()) do
        if child:IsA("GuiObject") then child:Destroy() end
    end
    for i, r in ipairs(rows) do
        local row = make(r[3] and "TextButton" or "Frame", {
            Size = UDim2.new(1, -6, 0, 46),
            BackgroundColor3 = C.card,
            BorderSizePixel = 0,
            LayoutOrder = i,
        }, body)
        corner(row, 8)
        if r[3] then
            row.Text = ""
            row.Activated:Connect(r[3])
        end
        local function line(text, y, color, size, font)
            make("TextLabel", {
                Position = UDim2.fromOffset(10, y),
                Size = UDim2.new(1, -20, 0, 18),
                BackgroundTransparency = 1,
                Text = text,
                TextColor3 = color,
                TextSize = size,
                Font = font,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
            }, row)
        end
        line(r[1], 5, C.text, 13, Enum.Font.GothamBold)
        line(r[2], 24, r[3] and accent() or C.dim, 12, Enum.Font.Gotham)
    end
end

local tabs, minimized = {}, false

applyStyle = function()
    uiScale.Scale = config.scale
    stroke.Color = accent()
    title.TextColor3 = accent()
    fab.BackgroundColor3 = accent()
    for name, b in pairs(tabs) do
        b.BackgroundColor3 = name == current and accent() or C.card
        b.TextColor3 = name == current and C.bg or C.dim
    end
end

local connections = {}
local function connect(signal, fn)
    connections[#connections + 1] = signal:Connect(fn)
end

-- Ajusta o painel a tela (celular em pe ou deitado, e desktop)
local function layout()
    local screen = gui.AbsoluteSize
    if screen.X <= 0 then return end
    local w = math.min(460, (screen.X - 20) / config.scale)
    local h = math.min(420, (screen.Y - 40) / config.scale)
    panel.Size = UDim2.fromOffset(w, minimized and 44 or h)
    local top = current == "Ovos" and 134 or 94
    search.Visible = current == "Ovos" and not minimized
    tabBar.Visible = not minimized
    body.Visible = not minimized
    body.Position = UDim2.fromOffset(8, top)
    body.Size = UDim2.new(1, -16, 1, -(top + 8))
end

for i, name in ipairs({ "Inicio", "Ovos", "Jogador", "Servidor", "Alertas", "Ajustes" }) do
    local b = make("TextButton", {
        Size = UDim2.fromOffset(82, 32),
        BorderSizePixel = 0,
        Text = name,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        LayoutOrder = i,
    }, tabBar)
    corner(b, 8)
    tabs[name] = b
    b.Activated:Connect(function()
        current = name
        body.CanvasPosition = Vector2.zero
        applyStyle()
        layout()
        render(true)
    end)
end

---------------------------------------------------------------- Arrastar e botoes
-- Funciona com mouse e toque. Toque curto chama onTap.
local function draggable(handle, target, onTap)
    local active, start, origin, moved
    connect(handle.InputBegan, function(input)
        local t = input.UserInputType
        if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
            active, start, origin, moved = input, input.Position, target.Position, false
        end
    end)
    connect(UIS.InputChanged, function(input)
        if not active then return end
        local mouse = active.UserInputType == Enum.UserInputType.MouseButton1
            and input.UserInputType == Enum.UserInputType.MouseMovement
        if input ~= active and not mouse then return end
        local d = input.Position - start
        if d.Magnitude > 8 then moved = true end
        if moved then
            target.Position = UDim2.new(origin.X.Scale, origin.X.Offset + d.X,
                origin.Y.Scale, origin.Y.Offset + d.Y)
        end
    end)
    connect(UIS.InputEnded, function(input)
        if not active or input.UserInputType ~= active.UserInputType then return end
        if input.UserInputType == Enum.UserInputType.Touch and input ~= active then return end
        active = nil
        if not moved and onTap then onTap() end
    end)
end

local function toggle()
    panel.Visible = not panel.Visible
    if panel.Visible then render(true) end
end

draggable(header, panel)
draggable(fab, fab, toggle)
closeButton.Activated:Connect(toggle)
minButton.Activated:Connect(function()
    minimized = not minimized
    layout()
end)
connect(search:GetPropertyChangedSignal("Text"), function() render(false) end)
connect(gui:GetPropertyChangedSignal("AbsoluteSize"), layout)
connect(uiScale:GetPropertyChangedSignal("Scale"), layout)

---------------------------------------------------------------- Loop
local seen = setmetatable({}, { __mode = "k" })
local elapsed = 0

connect(RunService.Heartbeat, function(dt)
    frames = frames + 1
    local now = os.clock()
    if now - lastFps >= 1 then
        fps = math.floor(frames / (now - lastFps))
        frames, lastFps = 0, now
    end

    elapsed = elapsed + dt
    if elapsed < 1 then return end
    elapsed = 0

    if config.alerts then
        for _, e in ipairs((listEggs())) do
            if IS_RARE[e.rarity] and not seen[e.obj] then
                seen[e.obj] = true
                alerts[#alerts + 1] = { "Ovo raro: " .. e.name, e.rarity .. " | " .. os.date("%H:%M:%S") }
                if #alerts > 30 then table.remove(alerts, 1) end
            end
        end
    end
    if panel.Visible and not minimized then render(false) end
end)

env.GustaModsClose = function()
    for _, c in ipairs(connections) do c:Disconnect() end
    gui:Destroy()
end

applyStyle()
layout()
render(true)
