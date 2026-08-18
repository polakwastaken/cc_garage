local ESX = exports['es_extended']:getSharedObject()

local STORE_BATCH_LIMIT = 25
local STORE_THROTTLE_MS = 200

local vehicleMetaByHashCache = nil
local storeThrottle = {}

local function normalizePlate(plate)
    if type(plate) ~= 'string' then
        return nil
    end

    local normalized = string.upper((plate:gsub('^%s*(.-)%s*$', '%1')))

    return normalized ~= '' and normalized or nil
end

local function getIdentifier(src)
    local xPlayer = ESX.GetPlayerFromId(src)

    return xPlayer and xPlayer.identifier or nil
end

local function isAdmin(src)
    if src == 0 then
        return true
    end

    local xPlayer = ESX.GetPlayerFromId(src)
    if not xPlayer then
        return false
    end

    return Config.AdminGroups[xPlayer.getGroup()] == true
end

local function worldPersistReady()
    return GetResourceState('cc_worldpersist') == 'started'
end

local function untrackAndDeleteVehicles(plates)
    if not worldPersistReady() then
        return
    end

    local netIdsByPlate = {}

    for _, plate in ipairs(plates) do
        netIdsByPlate[plate] = exports.cc_worldpersist:GetNetIdByPlate(plate)
        exports.cc_worldpersist:Untrack(plate)
    end

    TriggerClientEvent('cc_garage:deleteVehiclesInWorld', -1, plates)

    SetTimeout(2500, function()
        for _, plate in ipairs(plates) do
            local netId = netIdsByPlate[plate]
            local entity = netId and NetworkGetEntityFromNetworkId(netId)

            if entity and entity ~= 0 and DoesEntityExist(entity) then
                DeleteEntity(entity)
            end
        end
    end)
end

local function vehicleshopReady()
    return GetResourceState('cc_vehicleshop') == 'started'
end

local function getCategoryLabels()
    if vehicleshopReady() then
        local ok, categories = pcall(function()
            return exports.cc_vehicleshop:GetCategories()
        end)

        if ok and type(categories) == 'table' and #categories > 0 then
            return categories
        end
    end

    return Config.CategoryLabels
end

local function loadVehicleMetaByHash()
    if vehicleMetaByHashCache then
        return vehicleMetaByHashCache
    end

    local map = {}
    local rows = MySQL.query.await('SELECT model, name, category FROM vehicles') or {}

    for _, row in ipairs(rows) do
        if row.model then
            map[tostring(GetHashKey(row.model))] = {
                name = row.name or row.model,
                category = row.category or 'other',
            }
        end
    end

    if vehicleshopReady() then
        local shopRows = MySQL.query.await('SELECT model, label, category FROM cc_vehicleshop_vehicles') or {}

        for _, row in ipairs(shopRows) do
            if row.model then
                local existing = map[row.model]

                map[row.model] = {
                    name = row.label or (existing and existing.name),
                    category = row.category or (existing and existing.category) or 'other',
                }
            end
        end
    end

    vehicleMetaByHashCache = map

    return vehicleMetaByHashCache
end

ESX.RegisterServerCallback('cc_garage:getGarageData', function(source, cb)
    local identifier = getIdentifier(source)

    if not identifier then
        cb({})
        return
    end

    local rows = MySQL.query.await(
        'SELECT vehicle, plate FROM owned_vehicles WHERE owner = ? AND stored = 1',
        { identifier }
    ) or {}

    local vehicleMetaByHash = loadVehicleMetaByHash()
    local vehicles = {}

    for _, row in ipairs(rows) do
        if type(row.vehicle) == 'string' and row.vehicle ~= '' then
            local ok, props = pcall(json.decode, row.vehicle)

            if ok and type(props) == 'table' then
                props.plate = normalizePlate(props.plate or row.plate)

                if props.plate and props.model then
                    local meta = vehicleMetaByHash[tostring(props.model)]

                    props.garageName = meta and meta.name or nil
                    props.garageCategory = meta and meta.category or 'other'

                    vehicles[#vehicles + 1] = props
                end
            end
        end
    end

    cb(vehicles, getCategoryLabels())
end)

local function storeVehicleProps(identifier, props)
    local plate = normalizePlate(props.plate)
    if not plate then
        return
    end

    props.plate = plate

    local owned = identifier
        and MySQL.scalar.await(
            'SELECT 1 FROM owned_vehicles WHERE plate = ? AND owner = ? LIMIT 1',
            { plate, identifier }
        )

    if owned then
        MySQL.update.await(
            'UPDATE owned_vehicles SET vehicle = ?, stored = 1 WHERE plate = ? AND owner = ?',
            { json.encode(props), plate, identifier }
        )
    else
        MySQL.update.await('UPDATE owned_vehicles SET stored = 1 WHERE plate = ?', { plate })
    end

    if worldPersistReady() then
        exports.cc_worldpersist:Untrack(plate)
    end
end

RegisterNetEvent('cc_garage:requestSpawn', function(plate, coords, heading)
    local src = source
    local identifier = getIdentifier(src)
    local normalizedPlate = normalizePlate(plate)

    if not identifier or not normalizedPlate or type(coords) ~= 'vector3' then
        TriggerClientEvent('cc_garage:spawnedOut', src, nil)
        return
    end

    local rawVehicle = MySQL.scalar.await(
        'SELECT vehicle FROM owned_vehicles WHERE plate = ? AND owner = ? AND stored = 1 LIMIT 1',
        { normalizedPlate, identifier }
    )

    if not rawVehicle or not worldPersistReady() then
        TriggerClientEvent('cc_garage:spawnedOut', src, nil)
        return
    end

    local claimed = MySQL.update.await(
        'UPDATE owned_vehicles SET stored = 0 WHERE plate = ? AND owner = ? AND stored = 1',
        { normalizedPlate, identifier }
    )

    if not claimed or claimed == 0 then
        TriggerClientEvent('cc_garage:spawnedOut', src, nil)
        return
    end

    local ok, props = pcall(json.decode, rawVehicle)

    if not ok or type(props) ~= 'table' or not props.model then
        MySQL.update.await(
            'UPDATE owned_vehicles SET stored = 1 WHERE plate = ? AND owner = ?',
            { normalizedPlate, identifier }
        )
        TriggerClientEvent('cc_garage:spawnedOut', src, nil)
        return
    end

    props.fuelLevel = 100

    local okSpawn, spawned = pcall(function()
        return exports.cc_worldpersist:SpawnVehicle(tonumber(props.model) or props.model, coords, heading, props, {
            source = 'garage',
            plate = normalizedPlate,
            owner = identifier,
            nearbySource = src,
        })
    end)

    if not okSpawn or not spawned or not spawned.netId then
        MySQL.update.await(
            'UPDATE owned_vehicles SET stored = 1 WHERE plate = ? AND owner = ?',
            { normalizedPlate, identifier }
        )
        TriggerClientEvent('cc_garage:spawnedOut', src, nil)
        return
    end

    TriggerClientEvent('cc_garage:spawnedOut', src, spawned.netId, props)
end)

RegisterNetEvent('cc_garage:requestRespawn', function(plate, coords, heading)
    local src = source
    local identifier = getIdentifier(src)
    local normalizedPlate = normalizePlate(plate)

    if not identifier or not normalizedPlate or type(coords) ~= 'vector3' then
        TriggerClientEvent('cc_garage:spawnedOut', src, nil, nil, true)
        return
    end

    local rawVehicle = MySQL.scalar.await(
        'SELECT vehicle FROM owned_vehicles WHERE plate = ? AND owner = ? AND stored = 0 LIMIT 1',
        { normalizedPlate, identifier }
    )

    if not rawVehicle or not worldPersistReady() then
        TriggerClientEvent('cc_garage:spawnedOut', src, nil, nil, true)
        return
    end

    local ok, props = pcall(json.decode, rawVehicle)

    if not ok or type(props) ~= 'table' or not props.model then
        TriggerClientEvent('cc_garage:spawnedOut', src, nil, nil, true)
        return
    end

    props.fuelLevel = 100

    local okSpawn, spawned = pcall(function()
        return exports.cc_worldpersist:SpawnVehicle(tonumber(props.model) or props.model, coords, heading, props, {
            source = 'garage',
            plate = normalizedPlate,
            owner = identifier,
            nearbySource = src,
        })
    end)

    if not okSpawn or not spawned or not spawned.netId then
        TriggerClientEvent('cc_garage:spawnedOut', src, nil, nil, true)
        return
    end

    TriggerClientEvent('cc_garage:spawnedOut', src, spawned.netId, props, true)
end)

RegisterNetEvent('cc_garage:untrackVehicle', function(netId)
    local src = source

    netId = tonumber(netId)
    if not netId or not worldPersistReady() then
        return
    end

    local entity = NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) then
        return
    end

    local ped = GetPlayerPed(src)
    if ped == 0 then
        return
    end

    if #(GetEntityCoords(ped) - GetEntityCoords(entity)) > (Config.UntrackMaxDistance or 120.0) then
        return
    end

    exports.cc_worldpersist:UntrackByNetId(netId)
end)

RegisterNetEvent('cc_garage:storeVehicle', function(props)
    local src = source
    local now = GetGameTimer()

    if storeThrottle[src] and now - storeThrottle[src] < STORE_THROTTLE_MS then
        return
    end
    storeThrottle[src] = now

    if type(props) ~= 'table' then
        return
    end

    local identifier = getIdentifier(src)
    if not identifier then
        return
    end

    storeVehicleProps(identifier, props)
end)

RegisterNetEvent('cc_garage:storeVehicles', function(propsList)
    local src = source

    if type(propsList) ~= 'table' or #propsList > STORE_BATCH_LIMIT then
        return
    end

    local identifier = getIdentifier(src)
    if not identifier then
        return
    end

    for _, props in ipairs(propsList) do
        if type(props) == 'table' then
            storeVehicleProps(identifier, props)
        end
    end
end)

ESX.RegisterServerCallback('cc_garage:getDvLimit', function(source, cb)
    cb(isAdmin(source) and 0 or (Config.DVMaxRadius or 100.0))
end)

RegisterNetEvent('cc_garage:storeAllVehicles', function(targetId)
    local src = source
    local identifier

    local wantsAll = type(targetId) == 'string' and string.lower(targetId) == 'all'

    if wantsAll or (targetId ~= nil and targetId ~= src) then
        if not isAdmin(src) then
            return
        end
    end

    if wantsAll then
        local rows = MySQL.query.await('SELECT plate FROM owned_vehicles WHERE stored = 0') or {}

        if #rows == 0 then
            TriggerClientEvent('esx:showNotification', src, 'Keine Fahrzeuge außerhalb der Garage.')
            return
        end

        local plates = {}

        for _, row in ipairs(rows) do
            local plate = normalizePlate(row.plate)
            if plate then
                plates[#plates + 1] = plate
            end
        end

        local changed = MySQL.update.await('UPDATE owned_vehicles SET stored = 1 WHERE stored = 0')

        untrackAndDeleteVehicles(plates)

        TriggerClientEvent('esx:showNotification', src, (changed or #plates) .. ' Fahrzeug(e) serverweit eingelagert.')
        return
    end

    if targetId ~= nil and targetId ~= src then
        local targetPlayer = ESX.GetPlayerFromId(targetId)
        if not targetPlayer then
            return
        end

        identifier = targetPlayer.identifier
    else
        identifier = getIdentifier(src)
        if not identifier then
            return
        end
    end

    local rows = MySQL.query.await('SELECT plate FROM owned_vehicles WHERE owner = ? AND stored = 0', { identifier })
        or {}

    if #rows == 0 then
        TriggerClientEvent('esx:showNotification', src, 'Keine Fahrzeuge außerhalb der Garage.')
        return
    end

    local plates = {}

    for _, row in ipairs(rows) do
        local plate = normalizePlate(row.plate)
        if plate then
            plates[#plates + 1] = plate
        end
    end

    local changed =
        MySQL.update.await('UPDATE owned_vehicles SET stored = 1 WHERE owner = ? AND stored = 0', { identifier })

    untrackAndDeleteVehicles(plates)

    TriggerClientEvent('esx:showNotification', src, (changed or #plates) .. ' Fahrzeug(e) eingelagert.')
end)

AddEventHandler('playerDropped', function()
    storeThrottle[source] = nil
end)
