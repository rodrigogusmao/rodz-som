Config = {}

-- Configurações do Boombox 3D
Config.Boombox = {
    Model = 'rojo_jblboombox',
    Bone = 57005, -- Bone da mão direita (BONETAG_R_PH_HAND)
    -- Offset para mão direita (ajustado para posição correta)
    Offset = {
        x = 0.30,  -- Frente/Trás (0 = centralizado) 0.30, 0, 0, 0, 260.0,
        y = 0, -- Esquerda/Direita (negativo = mais para dentro)
        z = 0,  -- Cima/Baixo (positivo = mais para cima)
        xRot = 0,   -- Rotação X (pitch)
        yRot = 260.0,   -- Rotação Y (yaw) - 0 = normal
        zRot = 60.0  -- Rotação Z (roll) - 180 = inverte
    },

    -- Tecla para colocar/pegar do chão
    PlaceKey = 47, -- Tecla G (47 = G)
    PlaceDistance = 1.5, -- Distância para pegar do chão
    GroundOffset = 0.0, -- Altura do chão
    -- Tecla para Bluetooth (colocar/pegar do veículo)
    BluetoothKey = 29 -- Tecla B (29 = B)
}

-- Configurações de Áudio 3D
Config.Audio = {
    MaxDistance = 20.0, -- Distância máxima em metros para ouvir a música
    VolumeMultiplier = 1.0, -- Multiplicador de volume (0.0 - 1.0)
    UpdateInterval = 200, -- Intervalo de atualização do volume 3D em ms (mais rápido = mais suave)
    FadeType = 'quadratic' -- Tipo de fade: 'linear' ou 'quadratic' (quadrático é mais suave)
}

-- Configurações de Sincronização
Config.Sync = {
    SessionTimeout = 10000, -- Tempo em ms para considerar uma sessão inativa
    BroadcastToAll = true -- Se true, transmite para todos; se false, apenas para jogadores próximos
}

-- Configurações de Permissões
Config.Permissions = {
    RequireItem = false, -- Se true, requer o item "boombox" para usar
    ItemName = 'boombox',
    AllowedJobs = {}, -- Lista de trabalhos permitidos (vazio = todos)
    -- Exemplo: AllowedJobs = {'police', 'ambulance', 'mechanic'}
    EnableCommand = true, -- Se true, habilita o comando /som (não requer item)
    CommandName = 'som' -- Nome do comando
}

-- Configurações da API do YouTube (APIKey definida apenas no server/main.lua)
Config.YouTube = {
    Enabled = true, -- Habilita/desabilita a busca do YouTube
    MaxSearchResults = 50, -- Número de resultados por busca (1-50)
}

-- Configurações da Interface
Config.UI = {
    DefaultVolume = 50, -- Volume padrão (0-100)
    AutoPlayOnOpen = false, -- Toca automaticamente ao abrir
    CloseOnPause = false, -- Fecha a interface ao pausar
    ShowNotifications = true -- Mostra notificações de eventos
}

-- Configurações de Debug
Config.Debug = {
    Enabled = false, -- Ativa logs de debug
    ShowCoords = false, -- Mostra coordenadas no console
    ShowSessions = false -- Mostra sessões ativas no console
}
