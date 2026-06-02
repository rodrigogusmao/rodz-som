fx_version 'cerulean'
game 'gta5'

name 'rodz-som'
description 'Sistema de Spotify 3D com Boombox para qb-core FiveM'
author 'Manus'
version '2.0.0'

-- Arquivos NUI (Interface do Usuário)
ui_page 'web/index.html'

files {
    'web/index.html',
    'web/css/*.css',
    'web/js/*.js',
    'web/img/*.png',
}

-- Arquivos compartilhados
shared_scripts {
    'config.lua'
}

-- Scripts do lado do cliente
client_scripts {
    'client/main.lua',
}

-- Scripts do lado do servidor
server_scripts {
    'server/main.lua',
}

-- Configurações de exportação para comunicação entre scripts
exports {
    'OpenSpotify',
}

-- Stream files (modelo 3D do boombox)
data_file 'DLC_ITYP_REQUEST' 'stream/rojo_jblboombox.ytyp'

lua54 'yes'
