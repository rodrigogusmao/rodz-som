# rodz-som

Player de música 3D com Boombox para servidores FiveM (QBX/Qbx_core + ox_inventory).  
Busca músicas diretamente no YouTube e toca com som posicional 3D — sem API key, sem cota.

---

## Funcionalidades

- Busca de músicas no YouTube sem precisar de API key
- Som 3D posicional — volume diminui com a distância entre jogadores
- Boombox visível na mão do jogador (modelo JBL) durante a reprodução
- Colocar e pegar o boombox no chão
- Conectar o boombox ao veículo via "Bluetooth"
- Playlist, fila, favoritos e histórico na interface
- Sincronização em tempo real entre todos os jogadores do servidor

---

## Dependências

| Recurso | Obrigatório | Observação |
|---------|:-----------:|-----------|
| `qbx_core` | Sim | Framework principal |
| `ox_lib` | Sim | Notificações |
| `ox_inventory` | Condicional | Só necessário se `RequireItem = true` |

---

## Instalação

### 1. Download e posicionamento

Copie a pasta `rodz-som` para dentro de `resources/[rodz]/` no seu servidor.  
A estrutura final deve ficar assim:

```
resources/
└── [rodz]/
    └── rodz-som/
        ├── client/
        ├── server/
        ├── web/
        ├── stream/
        ├── config.lua
        └── fxmanifest.lua
```

> Crie a pasta `[rodz]` caso não exista.

---

### 2. Registrar o recurso no server.cfg

Abra o arquivo `server.cfg` e adicione a linha abaixo **após** os recursos de dependência (`qbx_core`, `ox_lib`, `ox_inventory`):

```cfg
ensure rodz-som
```

Exemplo de ordem correta:

```cfg
ensure qbx_core
ensure ox_lib
ensure ox_inventory

ensure rodz-som
```

---

### 3. (Opcional) Adicionar o item boombox ao ox_inventory

Se você quiser que o jogador precise ter o item no inventário para usar o boombox, adicione o item ao seu `ox_inventory/data/items.lua`:

```lua
['boombox'] = {
    label = 'Boombox',
    weight = 2000,
    stack = false,
    close = true,
    description = 'Um boombox portátil com som 3D.'
},
```

Em seguida, ative o modo de item no `config.lua`:

```lua
Config.Permissions.RequireItem = true
Config.Permissions.ItemName    = 'boombox'  -- deve ser igual à chave acima
```

---

### 4. Configurar o config.lua

Abra `config.lua` e ajuste conforme a necessidade do seu servidor:

```lua
-- Permissões
Config.Permissions = {
    RequireItem   = false,   -- true = exige item "boombox" no inventário
    ItemName      = 'boombox',
    AllowedJobs   = {},      -- restringe por cargo; vazio = todos podem usar
    EnableCommand = true,    -- habilita o comando /som no chat
    CommandName   = 'som'    -- nome do comando (padrão: /som)
}

-- Áudio 3D
Config.Audio = {
    MaxDistance      = 20.0,       -- raio máximo de escuta em metros
    VolumeMultiplier = 1.0,        -- multiplicador global de volume (0.0–1.0)
    UpdateInterval   = 200,        -- frequência de atualização do volume em ms
    FadeType         = 'quadratic' -- curva de fade: 'linear' ou 'quadratic'
}

-- Interface
Config.UI = {
    DefaultVolume    = 50,   -- volume inicial ao abrir (0–100)
    AutoPlayOnOpen   = false,
    CloseOnPause     = false,
    ShowNotifications = true
}

-- Debug (apenas para desenvolvimento)
Config.Debug = {
    Enabled      = false,
    ShowCoords   = false,
    ShowSessions = false
}
```

---

### 5. Reiniciar o servidor

Salve todas as alterações e reinicie o servidor FiveM. Ao inicializar, o console deve exibir:

```
[rodz-som] Config carregado com sucesso
[rodz-som] Comando: /som
```

---

## Comandos

| Comando | Onde usar | Descrição |
|---------|:---------:|-----------|
| `/som` | Chat | Abre ou fecha a interface do player |
| `/volumesom [0–100]` | Chat | Ajusta o volume das músicas de outros jogadores |

> O nome do comando `/som` pode ser alterado em `config.lua` → `Config.Permissions.CommandName`.

---

## Teclas

| Tecla | Contexto | Ação |
|-------|----------|------|
| `G` | Durante reprodução | Coloca o boombox no chão / pega do chão quando próximo |
| `B` | Durante reprodução | Conecta o boombox ao veículo (Bluetooth) / desconecta |
| `Escape` | Interface aberta | Fecha a interface |

---

## Exportações (para outros scripts)

```lua
-- Abre a interface do rodz-som a partir de outro resource
exports['rodz-som']:OpenSpotify()
```

---

## Estrutura de arquivos

```
rodz-som/
├── config.lua            # Todas as configurações do resource
├── fxmanifest.lua        # Manifesto FiveM (versão, dependências, arquivos)
│
├── client/
│   └── main.lua          # Lógica do cliente: boombox 3D, NUI, teclas, volume 3D
│
├── server/
│   └── main.lua          # Busca YouTube Innertube, sincronização de sessões
│
├── web/
│   ├── index.html        # Interface NUI (estilo Spotify)
│   ├── css/
│   │   └── style.css     # Tema escuro responsivo
│   ├── js/
│   │   └── script.js     # Player YouTube iframe, busca, filas, histórico
│   └── img/              # Imagens da interface
│
└── stream/               # Assets 3D do boombox (modelo JBL)
    ├── rojo_jblboombox.ydr   # Modelo (drawable)
    ├── rojo_jblboombox.ytd   # Textura
    ├── rojo_jblboombox.ycd   # Animação
    └── rojo_jblboombox.ytyp  # Tipo (carregado automaticamente pelo manifesto)
```

---

## Como a busca funciona

O resource usa a **API Innertube do YouTube** — a mesma API interna que o próprio site do YouTube utiliza no navegador.

- Nenhuma API key de desenvolvedor necessária
- Sem limite de cota diária
- A busca é feita pelo servidor (Lua) e os resultados são enviados ao cliente via eventos de rede
- Dados retornados: título, canal, videoId, thumbnail e duração

---

## Notas técnicas

- **Áudio no CEF do FiveM:** iframes do YouTube precisam ter dimensões reais (`320×180px`) e estarem anexados ao DOM para reproduzir áudio. Iframes com `width:0` ou `display:none` são silenciados pelo Chromium.
- **Auto-avanço de faixa:** usa a duração retornada pela busca (em segundos) para detectar o fim da música, contornando a restrição de `postMessage` cross-origin do CEF.
- **Sessão 3D:** cada jogador envia um heartbeat a cada 3 segundos. Sessões sem heartbeat por mais de `SessionTimeout` ms (padrão: 10.000 ms) são removidas automaticamente.
- **Volume 3D:** calculado no cliente receptor com fade quadrático — `volume = (1 - distância / maxDistância)²` — resultando em atenuação mais natural que o fade linear.
- **Segurança:** o servidor sanitiza os valores de `volume` e `maxDistance` recebidos do cliente para evitar manipulação.

---

## Versão

`2.0.0` — Autor: Manus
