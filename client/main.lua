-- ============================================================
--  rodz-som | client/main.lua
--  Controla o boombox 3D, interface NUI e sincronização com
--  outros jogadores via eventos de rede.
-- ============================================================

if not Config then
    print('[rodz-som] ERRO: Config não foi carregado! Verifique o fxmanifest.lua')
    return
end

print('[rodz-som] Sistema iniciado com sucesso')
if Config.Permissions.EnableCommand then
    print('[rodz-som] Comando /' .. Config.Permissions.CommandName .. ' disponível')
end

-- ── Estado local ─────────────────────────────────────────────
local isSpotifyOpen       = false  -- interface NUI aberta?
local hasBoombox          = false  -- jogador tem o item boombox?
local boomboxObject       = nil
local boomboxProp         = nil    -- prop do boombox na mão
local boomboxNetId        = nil
local isPlaying           = false
local currentMusicData    = nil
local boomboxGroundNetId  = nil
local boomboxVehicleNetId = nil
local activeSessions      = {}     -- sessões 3D de outros jogadores
local boomboxOnGround     = false  -- boombox está no chão?
local boomboxGroundCoords = nil
local boomboxGroundObject = nil
local boomboxInVehicle    = false  -- boombox conectado via Bluetooth ao veículo?
local boomboxVehicle      = nil

-- Volume pessoal para ouvir as músicas de outros jogadores (0.0 – 1.0)
local local3DVolume       = 1.0
local currentMaxDistance  = Config.Audio.MaxDistance
local currentSourceVolume = 1.0

-- ── Utilitários ──────────────────────────────────────────────

local function Clamp(value, min, max, fallback)
    local number = tonumber(value)
    if not number then return fallback end
    if number < min then return min end
    if number > max then return max end
    return number
end

-- Retorna o NetId de uma entidade, garantindo que está disponível em todas as máquinas
local function GetEntityNetId(entity)
    if entity and entity ~= 0 and DoesEntityExist(entity) then
        local netId = NetworkGetNetworkIdFromEntity(entity)
        if netId and netId ~= 0 then
            SetNetworkIdExistsOnAllMachines(netId, true)
            SetNetworkIdCanMigrate(netId, true)
            return netId
        end
    end
    return nil
end

-- ── Comando de volume 3D ─────────────────────────────────────
-- Permite ajustar o volume das músicas de OUTROS jogadores
-- sem afetar a própria música do jogador.
RegisterCommand('volumesom', function(source, args)
    local input = tonumber(args[1])
    if input == nil then
        exports.qbx_core:Notify('Uso: /volumesom [0-100] | Volume atual: ' .. math.floor(local3DVolume * 100) .. '%', 'primary', 4000)
        return
    end
    input = math.max(0, math.min(100, input))
    local3DVolume = input / 100.0
    exports.qbx_core:Notify('Volume do som ao redor: ' .. input .. '%', 'success', 3000)
end, false)

-- ── Modelo 3D do Boombox ─────────────────────────────────────

local function LoadModel(model)
    local modelHash = GetHashKey(model)
    RequestModel(modelHash)
    while not HasModelLoaded(modelHash) do
        Wait(100)
    end
    return modelHash
end

-- Cria o prop do boombox e o anexa ao osso da mão direita do jogador
local function CreateBoombox()
    if boomboxProp then return end

    local playerPed = PlayerPedId()
    local modelHash = LoadModel(Config.Boombox.Model)
    local coords    = GetEntityCoords(playerPed)

    boomboxProp  = CreateObject(modelHash, coords.x, coords.y, coords.z, true, true, false)
    boomboxNetId = GetEntityNetId(boomboxProp)

    AttachEntityToEntity(
        boomboxProp, playerPed,
        GetPedBoneIndex(playerPed, Config.Boombox.Bone),
        Config.Boombox.Offset.x, Config.Boombox.Offset.y, Config.Boombox.Offset.z,
        Config.Boombox.Offset.xRot, Config.Boombox.Offset.yRot, Config.Boombox.Offset.zRot,
        true, true, false, true, 1, true
    )

    SetModelAsNoLongerNeeded(modelHash)
    boomboxOnGround = false

    if Config.Debug.Enabled then
        print('[rodz-som] Boombox criado e anexado ao jogador')
    end
end

local function RemoveBoombox()
    if boomboxProp then
        DeleteEntity(boomboxProp)
        boomboxProp  = nil
        boomboxNetId = nil
    end
end

-- ── Posição de origem do áudio ───────────────────────────────
-- Retorna as coordenadas de onde o som deve vir.
-- Prioridade: chão > veículo > mão > posição do jogador.
local function GetBoomboxAudioCoords()
    if boomboxOnGround and boomboxGroundObject and DoesEntityExist(boomboxGroundObject) then
        boomboxGroundCoords = GetEntityCoords(boomboxGroundObject)
        return boomboxGroundCoords
    end
    if boomboxOnGround and boomboxGroundCoords then
        return boomboxGroundCoords
    end
    if boomboxInVehicle and boomboxVehicle and DoesEntityExist(boomboxVehicle) then
        return GetEntityCoords(boomboxVehicle)
    end
    if boomboxProp and DoesEntityExist(boomboxProp) then
        return GetPedBoneCoords(PlayerPedId(), Config.Boombox.Bone,
            Config.Boombox.Offset.x, Config.Boombox.Offset.y, Config.Boombox.Offset.z)
    end
    return GetEntityCoords(PlayerPedId())
end

-- Retorna o tipo de origem e o NetId correspondente
-- (usado pelo servidor para que clientes remotos rastreiem a entidade)
local function GetBoomboxOrigin()
    if boomboxOnGround  then return "ground",  boomboxGroundNetId  end
    if boomboxInVehicle then return "vehicle", boomboxVehicleNetId end
    if boomboxProp and DoesEntityExist(boomboxProp) then return "hand", boomboxNetId end
    return "player", nil
end

-- ── Sincronização com o servidor ─────────────────────────────

local function SyncCurrentMusic(isPlayingOverride)
    if not currentMusicData then return end
    local playing = isPlayingOverride
    if playing == nil then playing = isPlaying end

    local origin, netId = GetBoomboxOrigin()

    TriggerServerEvent('rodz-som:server:syncMusic', {
        coords      = GetBoomboxAudioCoords(),
        origin      = origin,
        originNetId = netId,
        musicData   = currentMusicData,
        isPlaying   = playing,
        maxDistance = currentMaxDistance,
        volume      = currentSourceVolume
    })
end

-- Para sessões de outros jogadores: tenta usar a entidade pelo NetId
-- para ter posição atualizada; cai de volta nas coords salvas se a entidade
-- não existir localmente.
local function GetRemoteSessionCoords(session)
    if session.originNetId and NetworkDoesNetworkIdExist(session.originNetId) then
        local entity = NetworkGetEntityFromNetworkId(session.originNetId)
        if entity and entity ~= 0 and DoesEntityExist(entity) then
            return GetEntityCoords(entity)
        end
    end
    return session.coords
end

-- ── Colocar/pegar boombox ────────────────────────────────────

function IsNearBoombox()
    if not boomboxOnGround or not boomboxGroundCoords then return false end
    return #(GetEntityCoords(PlayerPedId()) - boomboxGroundCoords) <= Config.Boombox.PlaceDistance
end

-- Tecla G: remove prop da mão, cria prop fixo no chão (congelado)
function PlaceBoomboxOnGround()
    if not boomboxProp or boomboxOnGround then return end

    local playerPed = PlayerPedId()
    local coords    = GetEntityCoords(playerPed)
    local heading   = GetEntityHeading(playerPed)

    DeleteEntity(boomboxProp)
    boomboxProp  = nil
    boomboxNetId = nil

    local modelHash = LoadModel(Config.Boombox.Model)
    local groundZ   = coords.z - 1.0 + Config.Boombox.GroundOffset

    boomboxGroundObject = CreateObject(modelHash, coords.x, coords.y, groundZ, true, true, false)
    boomboxGroundNetId  = GetEntityNetId(boomboxGroundObject)
    PlaceObjectOnGroundProperly(boomboxGroundObject)
    SetEntityHeading(boomboxGroundObject, heading)
    FreezeEntityPosition(boomboxGroundObject, true)

    boomboxGroundCoords = GetEntityCoords(boomboxGroundObject)
    boomboxOnGround     = true

    SetModelAsNoLongerNeeded(modelHash)
    Wait(0)
    SyncCurrentMusic(true)

    if Config.UI.ShowNotifications then
        exports.qbx_core:Notify('Boombox colocado no chão. Pressione G para pegar.', 'success')
    end
    if Config.Debug.Enabled then print('[rodz-som] Boombox colocado no chão') end
end

-- Tecla G (quando próximo do boombox): remove prop do chão, volta para a mão
function PickupBoomboxFromGround()
    if not boomboxOnGround or not boomboxGroundObject then return end

    DeleteEntity(boomboxGroundObject)
    boomboxGroundObject = nil
    boomboxGroundNetId  = nil
    boomboxGroundCoords = nil
    boomboxOnGround     = false

    CreateBoombox()
    Wait(0)
    SyncCurrentMusic(true)

    if Config.UI.ShowNotifications then
        exports.qbx_core:Notify('Boombox pegado. Pressione G para colocar no chão.', 'success')
    end
    if Config.Debug.Enabled then print('[rodz-som] Boombox pegado do chão') end
end

-- Tecla B: esconde o prop e usa o veículo como origem do som 3D (Bluetooth)
function PlaceBoomboxInVehicle()
    if not boomboxProp or boomboxInVehicle then return end

    local playerPed = PlayerPedId()
    local vehicle   = GetVehiclePedIsIn(playerPed, false)

    if vehicle == 0 then
        if Config.UI.ShowNotifications then
            exports.qbx_core:Notify('Você precisa estar dentro de um veículo!', 'error')
        end
        return
    end

    DeleteEntity(boomboxProp)
    boomboxProp  = nil
    boomboxNetId = nil

    boomboxInVehicle    = true
    boomboxVehicle      = vehicle
    boomboxVehicleNetId = GetEntityNetId(vehicle)
    Wait(0)
    SyncCurrentMusic(true)

    if Config.UI.ShowNotifications then
        exports.qbx_core:Notify('Boombox conectado via Bluetooth no veículo!', 'success')
    end
    if Config.Debug.Enabled then print('[rodz-som] Boombox conectado ao veículo') end
end

-- Tecla B (dentro do veículo onde o boombox está): volta para a mão
function PickupBoomboxFromVehicle()
    if not boomboxInVehicle then return end

    local playerPed = PlayerPedId()
    local vehicle   = GetVehiclePedIsIn(playerPed, false)

    if vehicle ~= boomboxVehicle then
        if Config.UI.ShowNotifications then
            exports.qbx_core:Notify('Você precisa estar no veículo onde o boombox está!', 'error')
        end
        return
    end

    boomboxVehicle      = nil
    boomboxVehicleNetId = nil
    boomboxInVehicle    = false

    CreateBoombox()
    Wait(0)
    SyncCurrentMusic(true)

    if Config.UI.ShowNotifications then
        exports.qbx_core:Notify('Boombox desconectado do veículo!', 'success')
    end
    if Config.Debug.Enabled then print('[rodz-som] Boombox desconectado e voltou para a mão') end
end

-- ── Interface NUI ─────────────────────────────────────────────

local function OpenSpotify()
    -- Se RequireItem = true, exige que o jogador tenha o item boombox
    if Config.Permissions.RequireItem and not hasBoombox then
        if Config.UI.ShowNotifications then
            exports.qbx_core:Notify('Você precisa de um Boombox para usar o rodz-som!', 'error')
        end
        return
    end

    if not isSpotifyOpen then
        isSpotifyOpen = true
        SetNuiFocus(true, true)
        SendNUIMessage({ action = "open", data = {} })
        if Config.Debug.Enabled then print('[rodz-som] Interface aberta') end
    else
        isSpotifyOpen = false
        SetNuiFocus(false, false)
        SendNUIMessage({ action = "close" })
        if Config.Debug.Enabled then print('[rodz-som] Interface fechada') end
    end
end

exports('OpenSpotify', OpenSpotify)

-- Comando configurável (padrão: /som). Não exige item.
if Config.Permissions.EnableCommand then
    RegisterCommand(Config.Permissions.CommandName, function()
        if not isSpotifyOpen then
            isSpotifyOpen = true
            SetNuiFocus(true, true)
            SendNUIMessage({ action = "open", data = {} })
            if Config.Debug.Enabled then print('[rodz-som] Interface aberta via /' .. Config.Permissions.CommandName) end
        else
            isSpotifyOpen = false
            SetNuiFocus(false, false)
            SendNUIMessage({ action = "close" })
            if Config.Debug.Enabled then print('[rodz-som] Interface fechada via /' .. Config.Permissions.CommandName) end
        end
    end, false)
end

-- ── Callbacks NUI ─────────────────────────────────────────────

RegisterNuiCallback('closeSpotify', function(data, cb)
    isSpotifyOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "close" })
    if Config.Debug.Enabled then print('[rodz-som] Interface fechada via NUI') end
    cb('ok')
end)

RegisterNuiCallback('setDistance', function(data, cb)
    currentMaxDistance = Clamp(data.maxDistance, 0.0, Config.Audio.MaxDistance, Config.Audio.MaxDistance)
    cb('ok')
end)

-- Disparado toda vez que uma música começa, pausa ou é trocada.
-- Cria/remove o prop do boombox conforme o estado de reprodução.
RegisterNuiCallback('trackChange', function(data, cb)
    currentMusicData    = data
    isPlaying           = data.isPlaying or false
    currentMaxDistance  = Clamp(data.maxDistance, 0.0, Config.Audio.MaxDistance, currentMaxDistance)
    currentSourceVolume = Clamp(data.volume, 0.0, 1.0, currentSourceVolume)

    if isPlaying then
        if not boomboxOnGround and not boomboxInVehicle then
            CreateBoombox()
            Wait(0)
        end
    else
        -- Para de tocar: remove prop e limpa estado de posicionamento
        RemoveBoombox()
        if boomboxGroundObject then
            DeleteEntity(boomboxGroundObject)
            boomboxGroundObject = nil
            boomboxGroundCoords = nil
            boomboxGroundNetId  = nil
            boomboxOnGround     = false
        end
        if boomboxInVehicle then
            boomboxVehicle      = nil
            boomboxVehicleNetId = nil
            boomboxInVehicle    = false
        end
    end

    SyncCurrentMusic(isPlaying)
    cb('ok')
end)

-- ── Busca de músicas ──────────────────────────────────────────
-- O NUI envia a query; o cliente repassa ao servidor; o servidor
-- retorna os resultados via evento de rede. O requestId evita que
-- respostas atrasadas sobrescrevam resultados mais recentes.
local searchCallbacks = {}
local searchRequestId = 0

RegisterNuiCallback('searchMusic', function(data, cb)
    searchRequestId = searchRequestId + 1
    local reqId = searchRequestId
    searchCallbacks[reqId] = cb
    TriggerServerEvent('rodz-som:server:searchMusic', reqId, data.query)
end)

RegisterNetEvent('rodz-som:client:searchMusicResult', function(requestId, results)
    if searchCallbacks[requestId] then
        searchCallbacks[requestId](results or {})
        searchCallbacks[requestId] = nil
    end
end)

-- ── Sessões 3D de outros jogadores ───────────────────────────

-- Recebe broadcast de outro jogador tocando música.
-- Ignora a própria sessão (que veio refletida pelo servidor).
RegisterNetEvent('rodz-som:client:updateMusic', function(source, data)
    local ownSource = GetPlayerServerId(PlayerId())
    if source == ownSource then
        activeSessions[source] = nil
        SendNUIMessage({ action = "remove3DSession", source = source })
        return
    end

    if not data or not data.isPlaying or not data.coords or not data.musicData or not data.musicData.videoId then
        activeSessions[source] = nil
        SendNUIMessage({ action = "remove3DSession", source = source })
        return
    end

    activeSessions[source] = {
        coords      = data.coords,
        origin      = data.origin or "coords",
        originNetId = tonumber(data.originNetId),
        musicData   = data.musicData,
        isPlaying   = data.isPlaying,
        maxDistance = Clamp(data.maxDistance, 0.0, Config.Audio.MaxDistance, Config.Audio.MaxDistance),
        volume      = Clamp(data.volume, 0.0, 1.0, 1.0),
        timestamp   = GetGameTimer()
    }
end)

RegisterNetEvent('rodz-som:client:removeSession', function(source)
    activeSessions[source] = nil
    SendNUIMessage({ action = "remove3DSession", source = source })
end)

-- ── Eventos do item boombox ───────────────────────────────────

RegisterNetEvent('rodz-som:client:useBoombox', function()
    hasBoombox = true
    OpenSpotify()
end)

RegisterNetEvent('rodz-som:client:removeBoombox', function()
    hasBoombox = false
    RemoveBoombox()
    if isSpotifyOpen then OpenSpotify() end
end)

-- ── Threads ───────────────────────────────────────────────────

-- Heartbeat: reenvia posição e estado a cada 3 s para manter
-- a sessão ativa para outros jogadores que entram na área.
CreateThread(function()
    while true do
        Wait(3000)
        if isPlaying and currentMusicData then
            SyncCurrentMusic(true)
        end
    end
end)

-- Controle de teclas (G = chão, B = Bluetooth)
CreateThread(function()
    while true do
        Wait(0)
        if isPlaying then
            if IsControlJustReleased(0, Config.Boombox.PlaceKey) then
                if boomboxOnGround then
                    if IsNearBoombox() then
                        PickupBoomboxFromGround()
                    elseif Config.UI.ShowNotifications then
                        exports.qbx_core:Notify('Você está muito longe do boombox!', 'error')
                    end
                elseif not boomboxInVehicle then
                    PlaceBoomboxOnGround()
                end
            end

            if IsControlJustReleased(0, Config.Boombox.BluetoothKey) then
                if boomboxInVehicle then
                    PickupBoomboxFromVehicle()
                elseif not boomboxOnGround then
                    PlaceBoomboxInVehicle()
                end
            end

            -- Mostra dica 3D quando o boombox está no chão e o jogador está perto
            if boomboxOnGround and IsNearBoombox() and boomboxGroundCoords then
                local c = boomboxGroundCoords
                DrawText3D(c.x, c.y, c.z + 0.5, '[G] Pegar Boombox')
            end
        end
    end
end)

function DrawText3D(x, y, z, text)
    local onScreen, _x, _y = World3dToScreen2d(x, y, z)
    SetTextScale(0.35, 0.35)
    SetTextFont(4)
    SetTextProportional(1)
    SetTextColour(255, 255, 255, 215)
    SetTextEntry("STRING")
    SetTextCentre(1)
    AddTextComponentString(text)
    DrawText(_x, _y)
    local factor = (string.len(text)) / 370
    DrawRect(_x, _y + 0.0125, 0.015 + factor, 0.03, 0, 0, 0, 75)
end

-- Calcula e envia volume 3D para o NUI a cada UpdateInterval ms.
-- Usa curva quadrática para fade suave (ratio^2).
CreateThread(function()
    while true do
        Wait(Config.Audio.UpdateInterval)

        local playerCoords = GetEntityCoords(PlayerPedId())

        -- Ajusta volume do próprio boombox quando não está na mão
        if isPlaying then
            if boomboxOnGround and boomboxGroundCoords then
                local distance = #(playerCoords - boomboxGroundCoords)
                local ratio    = distance <= currentMaxDistance and (1.0 - distance / currentMaxDistance) or 0.0
                SendNUIMessage({ action = 'updateOwnVolume', multiplier = ratio * ratio })

            elseif boomboxInVehicle and boomboxVehicle and DoesEntityExist(boomboxVehicle) then
                local distance = #(playerCoords - GetEntityCoords(boomboxVehicle))
                local ratio    = distance <= currentMaxDistance and (1.0 - distance / currentMaxDistance) or 0.0
                SendNUIMessage({ action = 'updateOwnVolume', multiplier = ratio * ratio })

            else
                -- Boombox na mão: volume máximo
                SendNUIMessage({ action = 'updateOwnVolume', multiplier = 1.0 })
            end
        end

        -- Calcula volume para cada sessão 3D de outro jogador
        local ownSource = GetPlayerServerId(PlayerId())
        for source, session in pairs(activeSessions) do
            if source == ownSource then
                activeSessions[source] = nil
                SendNUIMessage({ action = "remove3DSession", source = source })
            elseif session.isPlaying then
                local sessionCoords = GetRemoteSessionCoords(session)
                local distance      = #(playerCoords - sessionCoords)
                local maxDist       = Clamp(session.maxDistance, 0.0, Config.Audio.MaxDistance, Config.Audio.MaxDistance)

                if maxDist > 0.0 and distance <= maxDist then
                    local ratio  = 1.0 - (distance / maxDist)
                    local volume = ratio * ratio * (session.volume or 1.0) * Config.Audio.VolumeMultiplier
                    SendNUIMessage({
                        action    = "update3DVolume",
                        source    = source,
                        volume    = volume * local3DVolume,
                        musicData = session.musicData
                    })
                else
                    SendNUIMessage({ action = "remove3DSession", source = source })
                end
            end
        end

        -- Remove sessões que não recebem heartbeat há muito tempo
        local currentTime = GetGameTimer()
        for source, session in pairs(activeSessions) do
            if currentTime - session.timestamp > Config.Sync.SessionTimeout then
                activeSessions[source] = nil
                SendNUIMessage({ action = "remove3DSession", source = source })
                if Config.Debug.Enabled then
                    print('[rodz-som] Sessão ' .. source .. ' removida por timeout')
                end
            end
        end
    end
end)
