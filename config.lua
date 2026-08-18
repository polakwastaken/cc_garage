Config = {}

Config.SpawnCooldown = 3 -- Sekunden
Config.RequireClearSpawn = true
Config.SpawnClearRadius = 3.0

Config.AllowDVCommand = true
Config.DVRadius = 5.0 -- Radius fuer /dv ohne Argument
Config.DVMaxRadius = 100.0 -- max. Radius fuer /dv <radius>; ESX-Admins sind davon ausgenommen
Config.UntrackMaxDistance = 120.0 -- max. Abstand, in dem ein Fahrzeug aus der Persistenz genommen werden darf

-- ESX-Gruppen fuer "/vstore all", "/vstore <id>" und den unbegrenzten /dv-Radius
Config.AdminGroups = {
    ['admin'] = true,
    ['moderator'] = true,
}

Config.PreviewVehicle = true
Config.PreviewToggleKey = 'F6'
Config.PreviewScreenX = 0.5
Config.PreviewScreenY = 0.5
Config.PreviewDepth = 9.0
Config.PreviewRotationSpeed = 25.0

Config.DrawDistance = 20.0
Config.MarkerType = 1
Config.MarkerScale = vector3(1.5, 1.5, 1.0)
Config.Garages = {
    {
        name = 'Garage',
        blip = true,
        blipSprite = 357,
        blipColor = 3,
        blipScale = 0.7,
        blipName = 'Oleg Brechstange',

        menuCoords = vector3(214.5193, -806.4205, 30.8150),
        storeCoords = vector3(215.8280, -787.9207, 30.8293),
        spawnCoords = vector4(232.1140, -794.0580, 30.5802, 159.4393),

        menuRadius = 3.0,
        storeRadius = 5.0,
    },
}

Config.StoreMarker = {
    type = 1,
    scale = vector3(6.0, 6.0, 0.8),
    color = { r = 255, g = 255, b = 255, a = 120 },
}

-- Wird nur genutzt, falls der Vehicleshop nicht läuft.
Config.CategoryLabels = {
    { key = 'zivil_street', label = 'Zivil Street' },
    { key = 'zivil_offroader', label = 'Zivil Offroader' },
    { key = 'zivil_hyper', label = 'Zivil Hyper' },
    { key = 'cop_street', label = 'Cop Street' },
    { key = 'cop_offroader', label = 'Cop Offroader' },
    { key = 'cop_hyper', label = 'Cop Hyper' },
    { key = 'other', label = 'Sonstige' },
}

Config.VehicleLabels = {
    adder = 'Bugatti Veyron',
}
