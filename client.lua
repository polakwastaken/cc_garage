local ESX = exports['es_extended']:getSharedObject()

local menuPool = NativeUI.CreatePool()
local garageMenuOpen = false
local lastSpawnTime = 0
local DV_STORE_CHUNK_SIZE = 25

local previewEnabled = false
local previewVehicle = nil
local previewPlate = nil
local previewThreadRunning = false
local activeVehicleMenu = nil
local activeVehicleList = nil

local function notify(title, subtitle, msg, kind, duration)
    if GetResourceState('cc_hud') == 'started' then
        local ok = pcall(function()
            exports['cc_hud']:Notify(title, subtitle, msg, kind or 'info', duration or 4000)
        end)

        if ok then
            return
        end
    end

    SetNotificationTextEntry('STRING')
    AddTextComponentSubstringPlayerName(('%s~n~%s'):format(subtitle, msg))
    DrawNotification(false, true)
end

local closePreviewVehicle, updateVehiclePreview, openGarage, spawnVehicle, doSpawn, storeVehicle
RegisterKeyMapping('garage', 'Garagenmenu öffnen', 'keyboard', 'F5')
RegisterKeyMapping('+garagepreview', 'Garage-Fahrzeugvorschau an/aus', 'keyboard', Config.PreviewToggleKey)

local function normalizePlate(plate)
    if type(plate) ~= 'string' then
        return nil
    end

    local normalized = string.upper((plate:gsub('^%s*(.-)%s*$', '%1')))
    if normalized == '' then
        return nil
    end

    return normalized
end

local function fixVehicleBeforeStore(vehicle)
    if not DoesEntityExist(vehicle) then
        return
    end

    SetVehicleFixed(vehicle)
    SetVehicleDeformationFixed(vehicle)
end

local function acquireEntityControl(entity)
    if not DoesEntityExist(entity) then
        return false
    end

    if NetworkHasControlOfEntity(entity) then
        return true
    end

    NetworkRequestControlOfEntity(entity)

    local attempts = 0
    while attempts < 15 do
        if NetworkHasControlOfEntity(entity) then
            return true
        end

        Wait(0)
        NetworkRequestControlOfEntity(entity)
        attempts = attempts + 1
    end

    return NetworkHasControlOfEntity(entity)
end

local function loadModel(model)
    local hash = type(model) == 'string' and joaat(model) or model

    if not IsModelValid(hash) then
        return nil
    end

    RequestModel(hash)

    local attempts = 0
    while not HasModelLoaded(hash) and attempts < 200 do
        Wait(0)
        attempts = attempts + 1
    end

    return HasModelLoaded(hash) and hash or nil
end

function closePreviewVehicle()
    if previewVehicle and DoesEntityExist(previewVehicle) then
        DeleteEntity(previewVehicle)
    end

    previewVehicle = nil
    previewPlate = nil
end

local function startPreviewVehicle(props)
    local hash = loadModel(props.model)
    if not hash then
        return
    end

    closePreviewVehicle()

    local world, normal = GetWorldCoordFromScreenCoord(Config.PreviewScreenX, Config.PreviewScreenY)
    local anchor = world + normal * Config.PreviewDepth

    previewVehicle = CreateVehicle(hash, anchor.x, anchor.y, anchor.z, 0.0, false, false)
    previewPlate = props.plate

    SetEntityInvincible(previewVehicle, true)
    SetEntityLocallyVisible(previewVehicle)
    NetworkSetEntityInvisibleToNetwork(previewVehicle, true)
    SetEntityCollision(previewVehicle, false, false)
    SetVehicleDoorsLocked(previewVehicle, 2)
    SetEntityAlpha(previewVehicle, 255, false)
    SetModelAsNoLongerNeeded(hash)

    ESX.Game.SetVehicleProperties(previewVehicle, props)

    if previewThreadRunning then
        return
    end

    previewThreadRunning = true

    CreateThread(function()
        local rotation = 0.0
        local lastAnchorUpdate = 0
        local anchor = GetEntityCoords(previewVehicle)
        local currentPos = anchor

        while previewVehicle and DoesEntityExist(previewVehicle) do
            local now = GetGameTimer()

            if now - lastAnchorUpdate >= 150 then
                lastAnchorUpdate = now

                local world, normal = GetWorldCoordFromScreenCoord(Config.PreviewScreenX, Config.PreviewScreenY)
                anchor = world + normal * Config.PreviewDepth
            end

            currentPos = currentPos + (anchor - currentPos) * 0.2
            rotation = (rotation + Config.PreviewRotationSpeed * GetFrameTime()) % 360.0

            SetEntityCoords(previewVehicle, currentPos.x, currentPos.y, currentPos.z, false, false, false, false)
            SetEntityRotation(previewVehicle, 0.0, 0.0, rotation, 2, false)

            Wait(0)
        end

        previewThreadRunning = false
    end)
end

local previewSwitchToken = 0

function updateVehiclePreview(props)
    previewSwitchToken = previewSwitchToken + 1
    local token = previewSwitchToken

    if not previewEnabled or not props or IsPedInAnyVehicle(PlayerPedId(), false) then
        closePreviewVehicle()
        return
    end

    if previewPlate == props.plate and previewVehicle and DoesEntityExist(previewVehicle) then
        return
    end

    SetTimeout(200, function()
        if token == previewSwitchToken then
            startPreviewVehicle(props)
        end
    end)
end

RegisterCommand('+garagepreview', function()
    if not activeVehicleMenu then
        return
    end

    if IsPedInAnyVehicle(PlayerPedId(), false) then
        notify(
            'Chase City System',
            'Garage',
            'Die Fahrzeug-Vorschau geht nur außerhalb eines Fahrzeugs.',
            'error',
            4000
        )
        return
    end

    previewEnabled = not previewEnabled

    if not previewEnabled then
        closePreviewVehicle()
    elseif activeVehicleList then
        updateVehiclePreview(activeVehicleList[activeVehicleMenu:CurrentSelection()])
    end
end, false)

CreateThread(function()
    while true do
        if garageMenuOpen and menuPool:IsAnyMenuOpen() then
            menuPool:ProcessMenus()
            Wait(0)
        else
            Wait(250)
        end
    end
end)

CreateThread(function()
    for _, g in pairs(Config.Garages) do
        if g.blip then
            local blip = AddBlipForCoord(g.menuCoords)
            SetBlipSprite(blip, g.blipSprite)
            SetBlipScale(blip, g.blipScale)
            SetBlipColour(blip, g.blipColor)
            SetBlipAsShortRange(blip, true)
            BeginTextCommandSetBlipName('STRING')
            AddTextComponentString(g.blipName)
            EndTextCommandSetBlipName(blip)
        end
    end
end)

CreateThread(function()
    while true do
        local sleep = 1500

        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)

        for _, g in pairs(Config.Garages) do
            local dist = #(coords - g.menuCoords)
            local sdist = #(coords - g.storeCoords)

            if dist < Config.DrawDistance then
                sleep = 0

                DrawMarker(
                    Config.MarkerType,
                    g.menuCoords.x,
                    g.menuCoords.y,
                    g.menuCoords.z - 1.0,
                    0.0,
                    0.0,
                    0.0,
                    0.0,
                    0.0,
                    0.0,
                    Config.MarkerScale.x,
                    Config.MarkerScale.y,
                    Config.MarkerScale.z,
                    255,
                    255,
                    255,
                    150,
                    false,
                    true,
                    2,
                    false,
                    nil,
                    nil,
                    false
                )

                if dist < g.menuRadius then
                    ESX.ShowHelpNotification('Drücke ~INPUT_CONTEXT~ für Garage')

                    if IsControlJustPressed(0, 38) and not menuPool:IsAnyMenuOpen() then
                        openGarage(g.spawnCoords)
                    end
                end
            end

            if sdist < Config.DrawDistance then
                sleep = 0

                DrawMarker(
                    Config.StoreMarker.type,
                    g.storeCoords.x,
                    g.storeCoords.y,
                    g.storeCoords.z - 1.0,
                    0.0,
                    0.0,
                    0.0,
                    0.0,
                    0.0,
                    0.0,
                    Config.StoreMarker.scale.x,
                    Config.StoreMarker.scale.y,
                    Config.StoreMarker.scale.z,
                    Config.StoreMarker.color.r,
                    Config.StoreMarker.color.g,
                    Config.StoreMarker.color.b,
                    Config.StoreMarker.color.a,
                    false,
                    true,
                    2,
                    false,
                    nil,
                    nil,
                    false
                )

                if sdist < g.storeRadius and IsPedInAnyVehicle(ped, false) then
                    ESX.ShowHelpNotification('Drücke ~INPUT_CONTEXT~ zum Einparken')

                    if IsControlJustPressed(0, 38) then
                        storeVehicle()
                    end
                end
            end
        end

        Wait(sleep)
    end
end)

RegisterCommand('garage', function()
    if menuPool:IsAnyMenuOpen() then
        return
    end

    openGarage(nil)
end, false)

TriggerEvent('chat:addSuggestion', '/garage', 'Öffnet das Garagenmenu')

local function storeAndDeleteVehicles(vehicles)
    local allProps = {}

    for _, veh in pairs(vehicles) do
        if DoesEntityExist(veh) then
            fixVehicleBeforeStore(veh)

            local props = ESX.Game.GetVehicleProperties(veh)

            if props and props.plate then
                allProps[#allProps + 1] = props
            end
        end
    end

    for i = 1, #allProps, DV_STORE_CHUNK_SIZE do
        local chunk = {}

        for j = i, math.min(i + DV_STORE_CHUNK_SIZE - 1, #allProps) do
            chunk[#chunk + 1] = allProps[j]
        end

        TriggerServerEvent('cc_garage:storeVehicles', chunk)
    end

    for _, veh in pairs(vehicles) do
        if DoesEntityExist(veh) then
            TriggerServerEvent('cc_garage:untrackVehicle', NetworkGetNetworkIdFromEntity(veh))
            SetEntityAsMissionEntity(veh, true, true)

            if acquireEntityControl(veh) then
                DeleteEntity(veh)
            end
        end
    end

    return #allProps
end

if Config.AllowDVCommand then
    RegisterCommand('dv', function(_, args)
        local requestedRadius = tonumber(args[1])
        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)

        if not requestedRadius then
            local vehicle = ESX.Game.GetClosestVehicle(coords)

            if vehicle == 0 or not DoesEntityExist(vehicle) then
                ESX.ShowNotification('Kein Fahrzeug in der Nähe.')
                return
            end

            if #(coords - GetEntityCoords(vehicle)) > Config.DVRadius then
                ESX.ShowNotification(('Kein Fahrzeug innerhalb von %.0f Metern.'):format(Config.DVRadius))
                return
            end

            storeAndDeleteVehicles({ vehicle })
            ESX.ShowNotification('Fahrzeug gelöscht.')
            return
        end

        ESX.TriggerServerCallback('cc_garage:getDvLimit', function(maxRadius)
            local radius = requestedRadius

            if maxRadius > 0 and radius > maxRadius then
                radius = maxRadius
                ESX.ShowNotification(('Radius auf %.0f Meter begrenzt.'):format(maxRadius))
            end

            local deleted = storeAndDeleteVehicles(ESX.Game.GetVehiclesInArea(GetEntityCoords(PlayerPedId()), radius))
            ESX.ShowNotification(('%d Fahrzeug(e) gelöscht.'):format(deleted))
        end)
    end, false)

    TriggerEvent('chat:addSuggestion', '/dv', 'Löscht Fahrzeuge.', {
        {
            name = 'radius',
            help = ('Optionaler Radius in Metern (max. %.0f, Admins unbegrenzt)'):format(Config.DVMaxRadius),
        },
    })
end

RegisterCommand('vstore', function(_, args)
    local rawArg = args[1]
    if rawArg and string.lower(rawArg) == 'all' then
        TriggerServerEvent('cc_garage:storeAllVehicles', 'all')
        return
    end

    local targetId = tonumber(rawArg)
    TriggerServerEvent('cc_garage:storeAllVehicles', targetId)
end, false)

TriggerEvent('chat:addSuggestion', '/vstore', 'Lagert alle eigenen Fahrzeuge ein.')

RegisterNetEvent('cc_garage:deleteVehiclesInWorld')
AddEventHandler('cc_garage:deleteVehiclesInWorld', function(plates)
    if type(plates) ~= 'table' or #plates == 0 then
        return
    end

    CreateThread(function()
        local plateSet = {}
        for _, p in ipairs(plates) do
            if p then
                plateSet[p] = true
            end
        end

        local ped = PlayerPedId()

        local vehicles = GetGamePool('CVehicle')

        for _, veh in ipairs(vehicles) do
            if DoesEntityExist(veh) then
                local plate = normalizePlate(GetVehicleNumberPlateText(veh))
                if plate and plateSet[plate] then
                    if IsPedInVehicle(ped, veh, false) then
                        TaskLeaveVehicle(ped, veh, 0)
                        Wait(1500)
                    end

                    SetEntityAsMissionEntity(veh, true, true)
                    if GetPedInVehicleSeat(veh, -1) == ped or acquireEntityControl(veh) then
                        DeleteEntity(veh)
                    end
                end
            end
        end
    end)
end)

function openGarage(spawnOverride)
    if garageMenuOpen or menuPool:IsAnyMenuOpen() then
        return
    end

    garageMenuOpen = true
    menuPool = NativeUI.CreatePool()
    previewEnabled = false
    activeVehicleMenu = nil
    activeVehicleList = nil
    closePreviewVehicle()

    ESX.TriggerServerCallback('cc_garage:getGarageData', function(vehicles, categoryLabels)
        local grouped = {}

        for i = 1, #vehicles do
            local props = vehicles[i]
            local cat = props.garageCategory or 'other'

            if not grouped[cat] then
                grouped[cat] = {}
            end

            table.insert(grouped[cat], props)
        end

        local mainMenu = NativeUI.CreateMenu('Garage', 'Fahrzeugklassen')
        menuPool:Add(mainMenu)

        local submenuVehicleLists = {}

        mainMenu.OnMenuChanged = function(_, newmenu, forward)
            if not forward then
                activeVehicleMenu = nil
                activeVehicleList = nil
                closePreviewVehicle()
                return
            end

            local vlist = submenuVehicleLists[newmenu]
            activeVehicleMenu = newmenu
            activeVehicleList = vlist
            updateVehiclePreview(vlist and vlist[newmenu:CurrentSelection()])
        end

        local categories = {}
        local added = {}

        if categoryLabels then
            for _, entry in ipairs(categoryLabels) do
                local cat = entry.key
                local list = grouped[cat]

                if cat and list and #list > 0 then
                    table.insert(categories, {
                        label = entry.label or cat,
                        list = list,
                    })
                    added[cat] = true
                end
            end
        end

        for cat, list in pairs(grouped) do
            if not added[cat] and list and #list > 0 then
                table.insert(categories, {
                    label = cat,
                    list = list,
                })
            end
        end

        for _, categoryData in ipairs(categories) do
            local list = categoryData.list
            local label = categoryData.label

            local catSubMenu = menuPool:AddSubMenu(mainMenu, label, 'Fahrzeuge')
            catSubMenu.Item:RightLabel('>>>')

            submenuVehicleLists[catSubMenu.SubMenu] = list

            if Config.PreviewVehicle then
                local previewIcon = GetControlInstructionalButton(2, GetHashKey('+garagepreview') | 0x80000000, 0)
                catSubMenu.SubMenu:AddInstructionButton({ previewIcon, 'Vorschau' })
            end

            catSubMenu.SubMenu.OnIndexChange = function(menu, newindex)
                activeVehicleMenu = menu
                activeVehicleList = list
                updateVehiclePreview(list[newindex])
            end

            catSubMenu.SubMenu.OnMenuChanged = function(_, _, forward)
                if not forward then
                    activeVehicleMenu = nil
                    activeVehicleList = nil
                    closePreviewVehicle()
                end
            end

            local function trySpawnVehicle(props)
                if (GetGameTimer() - lastSpawnTime) / 1000 < Config.SpawnCooldown then
                    ESX.ShowNotification('Cooldown aktiv.')
                    return
                end

                lastSpawnTime = GetGameTimer()
                garageMenuOpen = false
                mainMenu:Visible(false)
                catSubMenu.SubMenu:Visible(false)
                closePreviewVehicle()

                activeVehicleMenu = nil
                activeVehicleList = nil

                spawnVehicle(props, spawnOverride)
            end

            for _, props in ipairs(list) do
                local spawnLabel = GetDisplayNameFromVehicleModel(props.model)
                local spawnName = string.lower(spawnLabel)
                local labelText = GetLabelText(spawnLabel)
                local niceName = props.garageName
                    or ((labelText ~= 'NULL' and labelText ~= '') and labelText or spawnName)

                if Config.VehicleLabels and Config.VehicleLabels[spawnName] then
                    niceName = Config.VehicleLabels[spawnName]
                end

                local plate = normalizePlate(props.plate) or 'UNKNOWN'
                local text = string.format('%s | %s | %s', plate, niceName, spawnName)
                local vitem = NativeUI.CreateItem(text, 'Ausparken')
                catSubMenu.SubMenu:AddItem(vitem)

                vitem.Activated = function()
                    trySpawnVehicle(props)
                end
            end

            local randomItem =
                NativeUI.CreateItem('Zufälliges Fahrzeug', 'Wählt zufällig eines deiner Fahrzeuge dieser Kategorie')
            catSubMenu.SubMenu:AddItem(randomItem)

            randomItem.Activated = function()
                trySpawnVehicle(list[math.random(#list)])
            end
        end

        if #categories == 0 then
            ESX.ShowNotification('Keine gekauften Fahrzeuge gefunden.')
            garageMenuOpen = false
            return
        end

        mainMenu:Visible(true)
        menuPool:RefreshIndex()

        CreateThread(function()
            while garageMenuOpen do
                Wait(200)
                if not menuPool:IsAnyMenuOpen() then
                    garageMenuOpen = false
                    closePreviewVehicle()
                    break
                end
            end
        end)
    end)
end

function spawnVehicle(props, spawnOverride)
    local ped = PlayerPedId()

    if IsPedInAnyVehicle(ped, false) and GetPedInVehicleSeat(GetVehiclePedIsIn(ped, false), -1) == ped then
        local current = GetVehiclePedIsIn(ped, false)

        if IsEntityAMissionEntity(current) then
            fixVehicleBeforeStore(current)
            local currentProps = ESX.Game.GetVehicleProperties(current)
            TriggerServerEvent('cc_garage:storeVehicle', currentProps)
        end
        SetEntityAsMissionEntity(current, true, true)
        DeleteVehicle(current)
        Wait(0)
        doSpawn(props, spawnOverride)

        return
    end

    doSpawn(props, spawnOverride)
end

function doSpawn(props, spawnOverride)
    local ped = PlayerPedId()
    local coords
    local heading

    if spawnOverride then
        coords = vector3(spawnOverride.x, spawnOverride.y, spawnOverride.z)
        heading = spawnOverride.w
    else
        coords = GetEntityCoords(ped)
        heading = GetEntityHeading(ped)
    end

    if Config.RequireClearSpawn and not ESX.Game.IsSpawnPointClear(coords, Config.SpawnClearRadius) then
        ESX.ShowNotification('Spawnpunkt ist blockiert.')
        return
    end

    TriggerServerEvent('cc_garage:requestSpawn', props.plate, coords, heading)
end

local function normalizePlateForCompare(p)
    return (type(p) == 'string' and p or ''):gsub('%s+', ''):upper()
end

RegisterNetEvent('cc_garage:spawnedOut')
AddEventHandler('cc_garage:spawnedOut', function(netId, props, isRetry)
    if not netId then
        ESX.ShowNotification('Fahrzeug konnte nicht gespawnt werden.')
        return
    end

    local ped = PlayerPedId()
    local attempts = 0

    while not NetworkDoesEntityExistWithNetworkId(netId) and attempts < 100 do
        Wait(50)
        attempts = attempts + 1
    end

    local vehicle = NetworkGetEntityFromNetworkId(netId)

    if not DoesEntityExist(vehicle) then
        ESX.ShowNotification('Fahrzeug konnte nicht geladen werden.')
        return
    end

    local verified = true

    if type(props) == 'table' and props.plate then
        verified = false
        local expectedPlate = normalizePlateForCompare(props.plate)

        for _ = 1, 5 do
            acquireEntityControl(vehicle)
            ESX.Game.SetVehicleProperties(vehicle, props)
            Wait(150)

            if normalizePlateForCompare(GetVehicleNumberPlateText(vehicle)) == expectedPlate then
                verified = true
                break
            end
        end
    end

    if not verified then
        if isRetry then
            ESX.ShowNotification('Fahrzeug konnte nicht korrekt geladen werden.')
        else
            ESX.ShowNotification('Fahrzeug wurde falsch geladen, wird neu erzeugt...')

            if acquireEntityControl(vehicle) then
                DeleteEntity(vehicle)
            end

            TriggerServerEvent('cc_garage:requestRespawn', props.plate, GetEntityCoords(ped), GetEntityHeading(ped))
            return
        end
    end

    SetVehicleOnGroundProperly(vehicle)
    TaskWarpPedIntoVehicle(ped, vehicle, -1)
end)

function storeVehicle()
    local ped = PlayerPedId()

    if not IsPedInAnyVehicle(ped, false) then
        return
    end

    local vehicle = GetVehiclePedIsIn(ped, false)
    if GetPedInVehicleSeat(vehicle, -1) ~= ped then
        ESX.ShowNotification('Du musst Fahrer sein.')
        return
    end

    fixVehicleBeforeStore(vehicle)
    local props = ESX.Game.GetVehicleProperties(vehicle)
    TriggerServerEvent('cc_garage:storeVehicle', props)
    SetEntityAsMissionEntity(vehicle, true, true)
    DeleteVehicle(vehicle)
end
