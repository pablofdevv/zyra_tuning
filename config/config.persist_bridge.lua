-- Puente persistencia zyra_tuning (engine swap, wheel width/size, stance)
-- Cargar DESPUES de config.client.lua

local ZYRA_TUNING_STANCE_KEYS = {
    "offset-front",
    "offset-rear",
    "rotation-front",
    "rotation-rear",
}

local STANCE_KEY_ALIASES = {
    ["offsetFront"] = "offset-front",
    ["offset_front"] = "offset-front",
    ["offsetRear"] = "offset-rear",
    ["offset_rear"] = "offset-rear",
    ["rotationFront"] = "rotation-front",
    ["rotation_front"] = "rotation-front",
    ["rotationRear"] = "rotation-rear",
    ["rotation_rear"] = "rotation-rear",
}

local function canonicalStanceKey(key)
    if type(key) ~= "string" then return nil end
    if STANCE_KEY_ALIASES[key] then return STANCE_KEY_ALIASES[key] end
    for _, stanceKey in ipairs(ZYRA_TUNING_STANCE_KEYS) do
        if key == stanceKey then return stanceKey end
    end
    local lower = string.lower(key)
    if lower:find("offset") and lower:find("front") then return "offset-front" end
    if lower:find("offset") and lower:find("rear") then return "offset-rear" end
    if lower:find("rotation") and lower:find("front") then return "rotation-front" end
    if lower:find("rotation") and lower:find("rear") then return "rotation-rear" end
    return nil
end

local lastTuningSession = { vehicle = nil, plate = nil }
local pendingEngineSwapByPlate = {}
local pendingStanceByPlate = {}
local lastPersistFingerprint = {}
local persistDebounce = {}
local tuningWatchdogFingerprints = {}
local awaitingPersistOnEnter = nil

local function formatPersistTimestamp()
    local ts = GetCloudTimeAsInt and GetCloudTimeAsInt() or 0
    if not ts or ts <= 0 then
        return tostring(GetGameTimer())
    end
    local h = math.floor(ts / 3600) % 24
    local m = math.floor(ts / 60) % 60
    local s = ts % 60
    return string.format("%02d:%02d:%02d", h, m, s)
end

local function TuningPersistLog(msg, verboseOnly)
    if not Config.DebugPersistTuning and not Config.Debug then return end
    if verboseOnly and not Config.DebugPersistVerbose then return end
    print(string.format("[%s] [zyra_tuning:persist] %s", formatPersistTimestamp(), msg))
end

local function normalizePlate(plate)
    if not plate then return nil end
    return string.upper(string.gsub(plate, "%s+", ""))
end

local function mergeStateBagProps(vehicle, properties)
    if not properties or type(properties) ~= "table" then
        properties = {}
    end
    if vehicle and vehicle ~= 0 and DoesEntityExist(vehicle) then
        local bagName = Config.VehiclePropertiesStateBag or "VehicleProperties"
        local stateBag = Entity(vehicle).state
        if stateBag and stateBag[bagName] then
            local sbProps = stateBag[bagName]
            if sbProps and type(sbProps) == "table" then
                for k, v in pairs(sbProps) do
                    properties[k] = v
                end
            end
        end
        if not properties.plate then
            properties.plate = GetVehicleNumberPlateText(vehicle)
        end
    end
    return properties
end

local function isDefaultWheelValue(value)
    local n = tonumber(value)
    return n == nil or math.abs(n - 1.0) < 0.001
end

local function normalizeStanceValue(value, depth)
    if value == nil then return nil end
    depth = depth or 0
    if depth > 4 then return nil end
    local valueType = type(value)
    if valueType == "number" then return value end
    if valueType == "string" then return tonumber(value) end
    if valueType ~= "table" then return nil end

    for _, field in ipairs({ "value", "val", "current", "selected", "amount", "slider", "final", "offset", "rotation" }) do
        if value[field] ~= nil then
            local n = normalizeStanceValue(value[field], depth + 1)
            if n ~= nil then return n end
        end
    end

    if value.type or value.part or value.modType or value.key then
        local stanceKey = canonicalStanceKey(value.type or value.part or value.modType or value.key)
        if stanceKey then
            local n = normalizeStanceValue(value.value or value.val or value.current or value.amount, depth + 1)
            if n ~= nil then return n end
        end
    end

    for k, v in pairs(value) do
        if k ~= "min" and k ~= "max" and k ~= "default" then
            local n = normalizeStanceValue(v, depth + 1)
            if n ~= nil then return n end
        end
    end

    return nil
end

local function summarizeTuningProps(props)
    if not props or type(props) ~= "table" then return "props=nil" end
    return string.format(
        "engineSwap=%s wheelSize=%s wheelWidth=%s modEngine=%s",
        tostring(props.engineSwap),
        tostring(props.wheelSize),
        tostring(props.wheelWidth),
        tostring(props.modEngine)
    )
end

local function summarizeStanceProps(props)
    if not props or type(props) ~= "table" then return "stance=none" end
    local chunks = {}
    for _, key in ipairs(ZYRA_TUNING_STANCE_KEYS) do
        if props[key] ~= nil then
            local n = normalizeStanceValue(props[key])
            chunks[#chunks + 1] = key .. "=" .. tostring(n or props[key])
        end
    end
    if props.wheelsStance and type(props.wheelsStance) == "table" then
        for k, v in pairs(props.wheelsStance) do
            local stanceKey = canonicalStanceKey(k) or k
            if props[stanceKey] == nil then
                local n = normalizeStanceValue(v)
                if n ~= nil then
                    chunks[#chunks + 1] = tostring(stanceKey) .. "=" .. tostring(n)
                end
            end
        end
    end
    if #chunks == 0 then return "stance=none" end
    return table.concat(chunks, " ")
end

local function hasZyraStanceData(props)
    if not props or type(props) ~= "table" then return false end
    for _, key in ipairs(ZYRA_TUNING_STANCE_KEYS) do
        if props[key] ~= nil then return true end
    end
    if props.wheelsStance and type(props.wheelsStance) == "table" then return true end
    return false
end

local function hasZyraTuningExtras(props)
    if not props or type(props) ~= "table" then return false end
    if props.engineSwap and props.engineSwap ~= "" then return true end
    if props.wheelSize and not isDefaultWheelValue(props.wheelSize) then return true end
    if props.wheelWidth and not isDefaultWheelValue(props.wheelWidth) then return true end
    if hasZyraStanceData(props) then return true end
    return false
end

local function storeStanceValue(into, rawKey, rawValue)
    local stanceKey = canonicalStanceKey(rawKey)
    if not stanceKey then return false end
    local n = normalizeStanceValue(rawValue)
    if n == nil then return false end
    into[stanceKey] = n
    return true
end

local function applyStancePayloadToProperties(properties, stance)
    if not properties or type(properties) ~= "table" or not stance or not next(stance) then return end
    local wheelsStance = {}
    for k, v in pairs(stance) do
        local stanceKey = canonicalStanceKey(k) or k
        properties[stanceKey] = v
        wheelsStance[stanceKey] = v
    end
    properties.wheelsStance = wheelsStance
end

local function extractStanceInto(data, into)
    if not data or type(data) ~= "table" or not into then return false end
    local found = false

    for rawKey, rawValue in pairs(data) do
        if storeStanceValue(into, rawKey, rawValue) then
            found = true
        end
    end

    if data.wheelsStance and type(data.wheelsStance) == "table" then
        for k, v in pairs(data.wheelsStance) do
            if storeStanceValue(into, k, v) then
                found = true
            end
        end
    end

    if (data.modType == "wheelsStance" or data.type == "wheelsstance" or data.part == "wheelsStance") then
        for _, field in ipairs({ "value", "values", "stance", "wheelsStance", "currentProperties", "newProperties" }) do
            if data[field] and type(data[field]) == "table" and extractStanceInto(data[field], into) then
                found = true
            end
        end
    end

    local index = 1
    while data[index] ~= nil do
        local entry = data[index]
        if type(entry) == "table" then
            local entryKey = entry.type or entry.part or entry.modType or entry.key or entry.name
            local entryValue = entry.value or entry.val or entry.current or entry.amount
            if entryKey and entryValue ~= nil and storeStanceValue(into, entryKey, entryValue) then
                found = true
            elseif extractStanceInto(entry, into) then
                found = true
            end
        end
        index = index + 1
    end

    return found
end

local function deepFindStance(data, depth, into)
    if not data or type(data) ~= "table" or (depth or 0) > 8 then return false end
    into = into or {}
    local found = extractStanceInto(data, into)
    for _, value in pairs(data) do
        if type(value) == "table" then
            if deepFindStance(value, (depth or 0) + 1, into) then
                found = true
            end
        end
    end
    return found
end

local function deepFindEngineSwap(data, depth)
    if not data or type(data) ~= "table" or (depth or 0) > 8 then return nil end
    depth = depth or 0
    if type(data.engineSwap) == "string" and data.engineSwap ~= "" then
        return data.engineSwap
    end
    if data.modType == "engineSwap" or data.type == "engineSwap" or data.part == "engineSwap" then
        if type(data.soundModel) == "string" and data.soundModel ~= "" then return data.soundModel end
        if type(data.value) == "string" and data.value ~= "" then return data.value end
        if type(data.model) == "string" and data.model ~= "" then return data.model end
    end
    for _, value in pairs(data) do
        if type(value) == "table" then
            local found = deepFindEngineSwap(value, depth + 1)
            if found then return found end
        end
    end
    return nil
end

local function mergePendingExtrasInto(plate, properties)
    if not properties or type(properties) ~= "table" then properties = {} end
    plate = normalizePlate(plate)
    if not plate or plate == "" then return properties end
    local pendingStance = pendingStanceByPlate[plate]
    if pendingStance then
        applyStancePayloadToProperties(properties, pendingStance)
    end
    local pendingSwap = pendingEngineSwapByPlate[plate]
    if pendingSwap and pendingSwap ~= "" then
        properties.engineSwap = pendingSwap
    end
    return properties
end

local function hasInstantTuningPending(plate, properties, merged)
    plate = normalizePlate(plate)
    if plate and pendingStanceByPlate[plate] and next(pendingStanceByPlate[plate]) then
        return true
    end
    if hasZyraStanceData(properties) or hasZyraStanceData(merged) then return true end
    if properties and properties.wheelWidth and not isDefaultWheelValue(properties.wheelWidth) then return true end
    if properties and properties.wheelSize and not isDefaultWheelValue(properties.wheelSize) then return true end
    if merged and merged.wheelWidth and not isDefaultWheelValue(merged.wheelWidth) then return true end
    if merged and merged.wheelSize and not isDefaultWheelValue(merged.wheelSize) then return true end
    return false
end

local function hasManualCranePartPending(plate, properties, merged)
    plate = normalizePlate(plate)
    if plate and pendingEngineSwapByPlate[plate] and pendingEngineSwapByPlate[plate] ~= "" then
        return true
    end
    local swapInProps = properties and properties.engineSwap and properties.engineSwap ~= ""
    local swapInBag = merged and merged.engineSwap and merged.engineSwap ~= ""
    if swapInProps and not swapInBag then return true end
    return false
end

local function shouldDeferManualPersist(vehicle, properties)
    if not Config.UseManualPartInstallation then return false end
    local plate = normalizePlate(properties and properties.plate)
    if not plate and vehicle and vehicle ~= 0 and DoesEntityExist(vehicle) then
        plate = normalizePlate(GetVehicleNumberPlateText(vehicle))
    end
    local merged = mergeStateBagProps(vehicle, properties)
    if hasInstantTuningPending(plate, properties, merged) then
        return false
    end
    if hasManualCranePartPending(plate, properties, merged) then
        return true
    end
    return not hasZyraTuningExtras(merged)
end

local function buildPersistFingerprint(plate, props)
    if not props or type(props) ~= "table" then return plate .. "|empty" end
    return plate
        .. "|" .. tostring(props.engineSwap)
        .. "|" .. tostring(props.wheelSize)
        .. "|" .. tostring(props.wheelWidth)
        .. "|" .. tostring(props.modEngine)
        .. "|" .. summarizeStanceProps(props)
end

local function persistZyraTuningToDb(vehicle, properties)
    properties = mergeStateBagProps(vehicle, properties)
    local plate = normalizePlate(properties.plate)
    if not plate or plate == "" then return end
    properties.plate = plate
    properties = mergePendingExtrasInto(plate, properties)

    local fingerprint = buildPersistFingerprint(plate, properties)
    if lastPersistFingerprint[plate] == fingerprint then return end
    lastPersistFingerprint[plate] = fingerprint

    TuningPersistLog("persist ENVIO plate=" .. plate .. " " .. summarizeTuningProps(properties) .. " " .. summarizeStanceProps(properties))
    TriggerServerEvent("zyra_tuning:server:syncVehicleTuningData", plate, properties)

    if hasZyraStanceData(properties) then
        pendingStanceByPlate[plate] = nil
    end
end

local function findVehicleByPlate(plate)
    plate = normalizePlate(plate)
    if not plate or plate == "" then return nil end
    if lastTuningSession.plate == plate and lastTuningSession.vehicle and lastTuningSession.vehicle ~= 0 and DoesEntityExist(lastTuningSession.vehicle) then
        if normalizePlate(GetVehicleNumberPlateText(lastTuningSession.vehicle)) == plate then
            return lastTuningSession.vehicle
        end
    end
    for _, veh in ipairs(GetGamePool("CVehicle")) do
        if DoesEntityExist(veh) and normalizePlate(GetVehicleNumberPlateText(veh)) == plate then
            return veh
        end
    end
    return nil
end

local function resolveTunedVehicle(preferredVehicle, plate)
    if preferredVehicle and preferredVehicle ~= 0 and DoesEntityExist(preferredVehicle) then
        return preferredVehicle
    end
    if plate then
        local byPlate = findVehicleByPlate(plate)
        if byPlate then return byPlate end
    end
    if lastTuningSession.vehicle and lastTuningSession.vehicle ~= 0 and DoesEntityExist(lastTuningSession.vehicle) then
        return lastTuningSession.vehicle
    end
    local vehicle = GetVehiclePedIsIn(PlayerPedId(), false)
    if vehicle and vehicle ~= 0 then return vehicle end
    local coords = GetEntityCoords(PlayerPedId())
    return GetClosestVehicle(coords.x, coords.y, coords.z, 25.0, 0, 71)
end

local function rememberTuningSession(vehicle, plate, cache)
    if vehicle and vehicle ~= 0 and DoesEntityExist(vehicle) then
        lastTuningSession.vehicle = vehicle
    end
    plate = normalizePlate(plate)
    if plate and plate ~= "" then
        lastTuningSession.plate = plate
    end
    if not cache then return end

    local swap = deepFindEngineSwap(cache, 0)
    if not swap and cache.currentProperties then swap = deepFindEngineSwap(cache.currentProperties, 0) end
    if not swap and cache.newProperties then swap = deepFindEngineSwap(cache.newProperties, 0) end
    if swap and plate and plate ~= "" then
        pendingEngineSwapByPlate[plate] = swap
        TuningPersistLog("pending engineSwap plate=" .. plate .. " swap=" .. tostring(swap))
    end

    local stance = {}
    deepFindStance(cache, 0, stance)
    if cache.currentProperties then deepFindStance(cache.currentProperties, 0, stance) end
    if cache.newProperties then deepFindStance(cache.newProperties, 0, stance) end
    if next(stance) and plate and plate ~= "" then
        pendingStanceByPlate[plate] = stance
        TuningPersistLog("pending stance plate=" .. plate .. " " .. summarizeStanceProps(stance))
    end
end

local function captureStanceFromProperties(properties, plate, sourceLabel)
    plate = normalizePlate(plate)
    if not plate or not properties then return false end
    local stance = {}
    deepFindStance(properties, 0, stance)
    if not next(stance) then
        if sourceLabel then
            TuningPersistLog("stance sin datos zyra=" .. tostring(sourceLabel) .. " plate=" .. plate .. " " .. summarizeStanceProps(properties), true)
        end
        return false
    end
    pendingStanceByPlate[plate] = stance
    TuningPersistLog("pending stance plate=" .. plate .. " zyra=" .. tostring(sourceLabel or "props") .. " " .. summarizeStanceProps(stance))
    return true
end

local function captureStanceFromStateBag(vehicle, plate)
    plate = normalizePlate(plate)
    if not plate or not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then return false end
    local bagName = Config.VehiclePropertiesStateBag or "VehicleProperties"
    local sbProps = Entity(vehicle).state[bagName]
    if not sbProps or type(sbProps) ~= "table" then return false end
    return captureStanceFromProperties(sbProps, plate, "statebag")
end

local function buildPropsAfterPayment(vehicle, plate, savedProps)
    local props = {}
    if QBCore and QBCore.Functions and QBCore.Functions.GetVehicleProperties then
        local qbProps = QBCore.Functions.GetVehicleProperties(vehicle)
        if qbProps and type(qbProps) == "table" then
            for k, v in pairs(qbProps) do props[k] = v end
        end
    end
    if savedProps and type(savedProps) == "table" then
        for k, v in pairs(savedProps) do props[k] = v end
    end
    props = mergeStateBagProps(vehicle, props)
    captureStanceFromStateBag(vehicle, plate)
    props = mergePendingExtrasInto(plate, props)
    props.plate = plate
    return props
end

local function schedulePersistAfterPayment(vehicle, plate, properties)
    plate = normalizePlate(plate)
    if not plate or plate == "" then return end
    local savedProps = {}
    if properties and type(properties) == "table" then
        for k, v in pairs(properties) do savedProps[k] = v end
    end
    captureStanceFromProperties(properties, plate, "pago-inmediato")

    local delays = { 1500, 3500, 5500, 8000 }
    for _, delayMs in ipairs(delays) do
        SetTimeout(delayMs, function()
            local veh = resolveTunedVehicle(vehicle, plate)
            if not veh or veh == 0 or not DoesEntityExist(veh) then
                if delayMs == delays[#delays] then
                    TuningPersistLog("persist pago diferido sin vehiculo plate=" .. plate)
                end
                return
            end
            local props = buildPropsAfterPayment(veh, plate, savedProps)
            captureStanceFromProperties(props, plate, "pago+" .. tostring(delayMs) .. "ms")
            props = mergePendingExtrasInto(plate, props)
            if not hasZyraStanceData(props) and delayMs ~= delays[#delays] then
                return
            end
            lastPersistFingerprint[plate] = nil
            TuningPersistLog("persist pago diferido plate=" .. plate .. " delay=" .. tostring(delayMs) .. "ms " .. summarizeStanceProps(props))
            persistZyraTuningToDb(veh, props)
        end)
    end
end

local function schedulePersistOnVehicleEnter(plate, reason)
    plate = normalizePlate(plate)
    if not plate or plate == "" then return end
    awaitingPersistOnEnter = {
        plate = plate,
        reason = reason or "enter",
        untilMs = GetGameTimer() + 45000,
    }
    TuningPersistLog("persist al subir coche programado plate=" .. plate .. " motivo=" .. tostring(reason))
end

local function applyTuningStateBag(vehicle, props)
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) or type(props) ~= "table" then return end
    props = mergeStateBagProps(vehicle, props)
    if NetworkGetEntityIsNetworked(vehicle) then
        TriggerServerEvent("JGxZYRA:ApplyTuning", NetworkGetNetworkIdFromEntity(vehicle), props)
    else
        local bagName = Config.VehiclePropertiesStateBag or "VehicleProperties"
        Entity(vehicle).state:set(bagName, props, true)
    end
end

local function buildPropsWithPendingExtras(vehicle, plate)
    plate = normalizePlate(plate)
    if not plate or plate == "" then return nil end
    local pendingSwap = pendingEngineSwapByPlate[plate]
    local pendingStance = pendingStanceByPlate[plate]
    if (not pendingSwap or pendingSwap == "") and (not pendingStance or not next(pendingStance)) then
        return nil
    end
    local props = mergeStateBagProps(vehicle, {})
    if QBCore and QBCore.Functions and QBCore.Functions.GetVehicleProperties and vehicle and DoesEntityExist(vehicle) then
        local qbProps = QBCore.Functions.GetVehicleProperties(vehicle)
        if qbProps and type(qbProps) == "table" then
            for k, v in pairs(qbProps) do props[k] = v end
        end
    end
    if pendingSwap and pendingSwap ~= "" then props.engineSwap = pendingSwap end
    if pendingStance then
        applyStancePayloadToProperties(props, pendingStance)
    end
    props.plate = plate
    return props
end

local function dumpStateBagKeys(vehicle, label)
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then return end
    local bagName = Config.VehiclePropertiesStateBag or "VehicleProperties"
    local sbProps = Entity(vehicle).state[bagName]
    if not sbProps or type(sbProps) ~= "table" then
        TuningPersistLog(label .. " state bag vacio")
        return
    end
    TuningPersistLog(label .. " state bag " .. summarizeTuningProps(sbProps) .. " " .. summarizeStanceProps(sbProps))
end

local function tryPersistTuningComplete(vehicle, plate, reason)
    plate = normalizePlate(plate)
    if not plate or plate == "" then return false end
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then
        vehicle = findVehicleByPlate(plate)
    end
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then
        TuningPersistLog((reason or "persist") .. " sin vehiculo plate=" .. plate)
        return false
    end

    local bagName = Config.VehiclePropertiesStateBag or "VehicleProperties"
    local sbProps = Entity(vehicle).state[bagName]
    local props = nil

    if sbProps and type(sbProps) == "table" then
        local copy = {}
        for k, v in pairs(sbProps) do copy[k] = v end
        if (copy.engineSwap and copy.engineSwap ~= "") or hasZyraTuningExtras(copy) or hasZyraStanceData(copy) then
            props = copy
            TuningPersistLog((reason or "persist") .. " OK state bag " .. summarizeTuningProps(props) .. " " .. summarizeStanceProps(props))
        end
    end

    if not props then
        props = buildPropsWithPendingExtras(vehicle, plate)
        if props then
            TuningPersistLog((reason or "persist") .. " OK pending " .. summarizeTuningProps(props) .. " " .. summarizeStanceProps(props))
        end
    end

    if not props then
        TuningPersistLog((reason or "persist") .. " SIN datos plate=" .. plate)
        dumpStateBagKeys(vehicle, reason or "persist")
        return false
    end

    props.plate = plate
    applyTuningStateBag(vehicle, props)
    persistZyraTuningToDb(vehicle, props)
    if props.engineSwap and props.engineSwap ~= "" then
        pendingEngineSwapByPlate[plate] = nil
    end
    if hasZyraStanceData(props) then
        pendingStanceByPlate[plate] = nil
    end
    return true
end

local function schedulePersistFromStateBag(entity, props)
    if not entity or entity == 0 or not DoesEntityExist(entity) then return end
    if not props or type(props) ~= "table" then return end
    local plate = normalizePlate(props.plate or GetVehicleNumberPlateText(entity))
    if not plate or plate == "" then return end
    if persistDebounce[plate] then return end
    persistDebounce[plate] = true
    SetTimeout(750, function()
        persistDebounce[plate] = nil
        if DoesEntityExist(entity) then
            persistZyraTuningToDb(entity, props)
        end
    end)
end

local function persistAfterPartInstallation(part, attempt)
    attempt = attempt or 1
    local plate = lastTuningSession.plate
    local vehicle = resolveTunedVehicle(lastTuningSession.vehicle, plate)
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then
        if attempt < 8 then
            SetTimeout(500, function() persistAfterPartInstallation(part, attempt + 1) end)
        elseif plate then
            schedulePersistOnVehicleEnter(plate, "install-" .. tostring(part))
        end
        return
    end
    plate = normalizePlate(plate or GetVehicleNumberPlateText(vehicle))
    if tryPersistTuningComplete(vehicle, plate, "post-install:" .. tostring(part)) then
        return
    end
    if attempt >= 8 then
        schedulePersistOnVehicleEnter(plate, "install-" .. tostring(part))
        return
    end
    SetTimeout(500, function()
        persistAfterPartInstallation(part, attempt + 1)
    end)
end

local _origUpdatedVehicle = CL.UpdatedVehicle
CL.UpdatedVehicle = function(vehicle, lastProperties, newProperties)
    if newProperties then
        local plate = normalizePlate(newProperties.plate)
        rememberTuningSession(vehicle, plate, { currentProperties = newProperties })
        captureStanceFromProperties(newProperties, plate)
        local tunedVehicle = resolveTunedVehicle(vehicle, plate)

        if shouldDeferManualPersist(tunedVehicle, newProperties) then
            TuningPersistLog("persist OMITIDO manual install pendiente (grua)")
            schedulePersistOnVehicleEnter(plate, "pago")
        else
            persistZyraTuningToDb(tunedVehicle, newProperties)
        end

        schedulePersistAfterPayment(vehicle, plate, newProperties)
    end

    if _origUpdatedVehicle then
        _origUpdatedVehicle(vehicle, lastProperties, newProperties)
    end
end

RegisterNetEvent("zyra_tuning:updatedVehicle", function(cache)
    if not cache then return end
    local props = cache.currentProperties or cache.newProperties
    if not props then return end
    local plate = normalizePlate(props.plate)
    rememberTuningSession(cache.vehicle, plate, cache)
    captureStanceFromProperties(props, plate)
    local tunedVehicle = resolveTunedVehicle(cache.vehicle, plate)
    if shouldDeferManualPersist(tunedVehicle, props) then
        TuningPersistLog("persist OMITIDO updatedVehicle manual install pendiente")
        schedulePersistOnVehicleEnter(plate, "pago")
        return
    end
    persistZyraTuningToDb(tunedVehicle, props)
    schedulePersistAfterPayment(cache.vehicle, plate, props)
end)

RegisterNetEvent("zyra_tuning:client:requestPersistTuning", function(properties)
    if not properties then return end
    local plate = normalizePlate(properties.plate)
    rememberTuningSession(nil, plate, { currentProperties = properties })
    captureStanceFromProperties(properties, plate)
    local tunedVehicle = resolveTunedVehicle(nil, plate)
    if shouldDeferManualPersist(tunedVehicle, properties) then
        TuningPersistLog("persist OMITIDO requestPersistTuning manual install pendiente")
        schedulePersistOnVehicleEnter(plate, "pago")
        return
    end
    persistZyraTuningToDb(tunedVehicle, properties)
    schedulePersistAfterPayment(nil, plate, properties)
end)

CreateThread(function()
    local wasInVehicle = false
    while true do
        Wait(300)
        local ped = PlayerPedId()
        local veh = GetVehiclePedIsIn(ped, false)
        local inVehicle = veh ~= 0
        if inVehicle and not wasInVehicle and awaitingPersistOnEnter then
            local plate = normalizePlate(GetVehicleNumberPlateText(veh))
            if plate == awaitingPersistOnEnter.plate and GetGameTimer() <= awaitingPersistOnEnter.untilMs then
                local targetPlate = awaitingPersistOnEnter.plate
                local targetReason = awaitingPersistOnEnter.reason
                awaitingPersistOnEnter = nil
                SetTimeout(2000, function()
                    tryPersistTuningComplete(veh, targetPlate, "enter:" .. tostring(targetReason))
                end)
            end
        end
        if awaitingPersistOnEnter and GetGameTimer() > awaitingPersistOnEnter.untilMs then
            awaitingPersistOnEnter = nil
        end
        wasInVehicle = inVehicle
    end
end)

CreateThread(function()
    while true do
        Wait(1500)
        local ped = PlayerPedId()
        local vehicle = GetVehiclePedIsIn(ped, false)
        if vehicle == 0 then
            local coords = GetEntityCoords(ped)
            vehicle = GetClosestVehicle(coords.x, coords.y, coords.z, 12.0, 0, 71)
        end
        if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then goto continue end
        local bagName = Config.VehiclePropertiesStateBag or "VehicleProperties"
        local sbProps = Entity(vehicle).state[bagName]
        if not sbProps or type(sbProps) ~= "table" or not hasZyraTuningExtras(sbProps) then goto continue end
        local plate = normalizePlate(sbProps.plate or GetVehicleNumberPlateText(vehicle))
        if not plate or plate == "" then goto continue end
        local fingerprint = plate .. "|" .. tostring(sbProps.engineSwap) .. "|" .. tostring(sbProps.wheelSize) .. "|" .. tostring(sbProps.wheelWidth) .. "|" .. summarizeStanceProps(sbProps)
        if tuningWatchdogFingerprints[plate] == fingerprint then goto continue end
        tuningWatchdogFingerprints[plate] = fingerprint
        TuningPersistLog("watchdog detecto cambio " .. summarizeTuningProps(sbProps) .. " " .. summarizeStanceProps(sbProps), true)
        persistZyraTuningToDb(vehicle, sbProps)
        ::continue::
    end
end)

AddStateBagChangeHandler(Config.VehiclePropertiesStateBag or "VehicleProperties", nil, function(bagName, _key, value, _reserved, _replicated)
    if not value or type(value) ~= "table" or not hasZyraTuningExtras(value) then return end
    local entity = GetEntityFromStateBagName(bagName)
    if entity and entity ~= 0 then
        schedulePersistFromStateBag(entity, value)
    end
end)

local _origPlayInstallationSoundEffect = CL.PlayInstallationSoundEffect
CL.PlayInstallationSoundEffect = function(part, fileName)
    if _origPlayInstallationSoundEffect then
        _origPlayInstallationSoundEffect(part, fileName)
    end
    local plate = lastTuningSession.plate
    if plate then
        schedulePersistOnVehicleEnter(plate, "install-" .. tostring(part))
    end
    TuningPersistLog("post-install INICIO parte=" .. tostring(part))
    SetTimeout(1500, function()
        persistAfterPartInstallation(part, 1)
    end)
end

print(string.format("[%s] [zyra_tuning:persist] bridge cargado (stance+width+engine)", formatPersistTimestamp()))
