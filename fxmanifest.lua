fx_version 'cerulean'
game 'gta5'

author 'Polak'
description 'Garagescript'
version '1'

shared_scripts {
    'config.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server.lua',
}

client_scripts {
    '@NativeUI/src/NativeUIReloaded.lua',
    'client.lua',
}

dependencies {
    'es_extended',
    'oxmysql',
    'NativeUI',
}
