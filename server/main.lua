-- ============================================================
--  rodz-som | server/main.lua
--  Gerencia busca de músicas e sincronização 3D entre jogadores
-- ============================================================

if not Config then
    print('[rodz-som] ERRO: Config não foi carregado! Verifique o fxmanifest.lua')
    return
end

-- ── Busca YouTube via Innertube ──────────────────────────────
-- Usa a API interna que o próprio site do YouTube usa.
-- Vantagens: sem API key de desenvolvedor, sem cota diária,
-- mesmo domínio (youtube.com) acessível de qualquer servidor.
local INNERTUBE_KEY = 'AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8'
local INNERTUBE_URL = 'https://www.youtube.com/youtubei/v1/search?key=' .. INNERTUBE_KEY .. '&prettyPrint=false'

print('[rodz-som] Config carregado com sucesso')
print('[rodz-som] Comando: ' .. (Config.Permissions.EnableCommand and '/' .. Config.Permissions.CommandName or 'Desabilitado'))

-- Guarda estado de reprodução de cada jogador para broadcast 3D
local activeMusicSessions = {}

-- Converte "3:45" ou "1:02:30" em segundos (usado para auto-avanço de faixa)
local function parseDuration(text)
    if not text then return 0 end
    local parts = {}
    for p in text:gmatch('%d+') do parts[#parts + 1] = tonumber(p) end
    if #parts == 2 then return parts[1] * 60 + parts[2] end
    if #parts == 3 then return parts[1] * 3600 + parts[2] * 60 + parts[3] end
    return 0
end

-- Realiza busca no YouTube via Innertube (POST para youtube.com)
-- O corpo segue o protocolo do cliente web do YouTube (clientName = 'WEB').
-- params = 'EgIQAQ==' é o filtro base64 que restringe resultados a vídeos.
local function SearchMusic(query, callback)
    local body = json.encode({
        context = {
            client = {
                clientName    = 'WEB',
                clientVersion = '2.20240101.00.00',
                hl = 'pt', gl = 'BR'
            }
        },
        query  = query,
        params = 'EgIQAQ=='
    })

    if Config.Debug.Enabled then
        print('[rodz-som] Buscando via YouTube Innertube: ' .. query)
    end

    PerformHttpRequest(INNERTUBE_URL, function(statusCode, response)
        if statusCode ~= 200 then
            print('[rodz-som] YouTube Innertube falhou (HTTP ' .. statusCode .. ')')
            callback({})
            return
        end

        local ok, data = pcall(json.decode, response)
        if not ok or type(data) ~= 'table' then
            print('[rodz-som] YouTube Innertube retornou JSON inválido')
            callback({})
            return
        end

        local results = {}
        local limit   = Config.YouTube.MaxSearchResults or 50

        -- O Innertube retorna uma estrutura profundamente aninhada.
        -- O caminho até os itens de vídeo é:
        -- contents > twoColumnSearchResultsRenderer > primaryContents >
        -- sectionListRenderer > contents[] > itemSectionRenderer > contents[] > videoRenderer
        local primary = data.contents
            and data.contents.twoColumnSearchResultsRenderer
            and data.contents.twoColumnSearchResultsRenderer.primaryContents
            and data.contents.twoColumnSearchResultsRenderer.primaryContents.sectionListRenderer
            and data.contents.twoColumnSearchResultsRenderer.primaryContents.sectionListRenderer.contents

        if primary then
            for _, section in ipairs(primary) do
                local items = section.itemSectionRenderer and section.itemSectionRenderer.contents
                if items then
                    for _, item in ipairs(items) do
                        if #results >= limit then break end
                        local vr = item.videoRenderer
                        if vr and vr.videoId then
                            -- Extrai título, canal, thumbnail e duração do videoRenderer
                            local title    = vr.title and vr.title.runs and vr.title.runs[1] and vr.title.runs[1].text or ''
                            local channel  = vr.ownerText and vr.ownerText.runs and vr.ownerText.runs[1] and vr.ownerText.runs[1].text or ''
                            local thumbs   = vr.thumbnail and vr.thumbnail.thumbnails
                            local thumb    = thumbs and (thumbs[2] or thumbs[1]) -- prefere resolução média
                            local duration = parseDuration(vr.lengthText and vr.lengthText.simpleText)

                            table.insert(results, {
                                title     = title,
                                artist    = channel,
                                videoId   = vr.videoId,
                                thumbnail = thumb and thumb.url or 'img/default_album.png',
                                duration  = duration, -- segundos; usado pelo cliente para auto-avanço
                                url       = 'https://www.youtube.com/watch?v=' .. vr.videoId
                            })
                        end
                    end
                end
                if #results >= limit then break end
            end
        end

        if Config.Debug.Enabled then
            print('[rodz-som] Innertube encontrou ' .. #results .. ' músicas')
        end
        callback(results)
    end, 'POST', body, {
        ['Content-Type']             = 'application/json',
        -- User-Agent de browser real para evitar bloqueios do YouTube
        ['User-Agent']               = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        ['X-YouTube-Client-Name']    = '1',
        ['X-YouTube-Client-Version'] = '2.20240101.00.00'
    })
end

-- ── Eventos de rede ──────────────────────────────────────────

-- Cliente solicita busca; o servidor executa e devolve os resultados.
-- requestId garante que respostas atrasadas não colidam entre si.
RegisterNetEvent('rodz-som:server:searchMusic', function(requestId, query)
    local src = source
    if not query or query == '' then
        TriggerClientEvent('rodz-som:client:searchMusicResult', src, requestId, {})
        return
    end
    SearchMusic(query, function(results)
        TriggerClientEvent('rodz-som:client:searchMusicResult', src, requestId, results)
    end)
end)

-- Cliente envia sua posição e dados da música atual.
-- O servidor valida, armazena e re-transmite para todos os outros jogadores
-- para que possam calcular volume 3D baseado na distância.
RegisterNetEvent('rodz-som:server:syncMusic', function(data)
    local src = source

    -- Se parou de tocar, remove sessão e avisa os outros
    if not data or not data.isPlaying then
        activeMusicSessions[src] = nil
        TriggerClientEvent('rodz-som:client:removeSession', -1, src)
        return
    end

    -- Dados incompletos não são repassados
    if not data.coords or not data.musicData or not data.musicData.videoId then
        activeMusicSessions[src] = nil
        TriggerClientEvent('rodz-som:client:removeSession', -1, src)
        return
    end

    -- Sanitiza valores recebidos do cliente para evitar cheating
    data.maxDistance = math.max(0.0, math.min(Config.Audio.MaxDistance, tonumber(data.maxDistance) or Config.Audio.MaxDistance))
    data.volume      = math.max(0.0, math.min(1.0, tonumber(data.volume) or 1.0))
    data.originNetId = tonumber(data.originNetId)

    activeMusicSessions[src] = {
        coords     = data.coords,
        musicData  = data.musicData,
        isPlaying  = data.isPlaying,
        origin     = data.origin,
        originNetId = data.originNetId,
        maxDistance = data.maxDistance,
        volume     = data.volume
    }

    -- Broadcast para todos; cada cliente calcula o próprio volume pela distância
    TriggerClientEvent('rodz-som:client:updateMusic', -1, src, data)
end)

-- Limpa a sessão quando o jogador sai do servidor
AddEventHandler('playerDropped', function()
    local src = source
    if activeMusicSessions[src] then
        activeMusicSessions[src] = nil
        TriggerClientEvent('rodz-som:client:removeSession', -1, src)
    end
end)

-- ── Item Boombox (ox_inventory) ──────────────────────────────
-- Só ativo quando Config.Permissions.RequireItem = true.
-- ox_inventory não tem export RegisterUsableItem; usa o evento
-- 'ox_inventory:usedItem' que dispara após a animação de uso.
if Config.Permissions.RequireItem then
    AddEventHandler('ox_inventory:usedItem', function(src, itemName)
        if itemName ~= Config.Permissions.ItemName then return end

        local Player = exports.qbx_core:GetPlayer(src)
        if not Player then return end

        -- Verifica se o cargo do jogador está na lista de permitidos
        if #Config.Permissions.AllowedJobs > 0 then
            local hasPermission = false
            for _, job in ipairs(Config.Permissions.AllowedJobs) do
                if Player.PlayerData.job.name == job then
                    hasPermission = true
                    break
                end
            end

            if not hasPermission then
                exports.qbx_core:Notify(src, 'Você não tem permissão para usar o Boombox!', 'error')
                return
            end
        end

        TriggerClientEvent('rodz-som:client:useBoombox', src)

        if Config.Debug.Enabled then
            print('[rodz-som] Jogador ' .. src .. ' usou o boombox')
        end
    end)

    print('[rodz-som] Item "' .. Config.Permissions.ItemName .. '" registrado com sucesso')
end
