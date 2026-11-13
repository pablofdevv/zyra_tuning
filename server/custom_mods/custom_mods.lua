-- =====================================================
--  zyra_tuning · custom_mods.lua
-- =====================================================


-- ============================================================
--  MODULE GLOBALS
-- ============================================================

locators     = {}
engineSwaps  = {}
wheelsStances = {}


-- ============================================================
--  HELPERS
-- ============================================================

-- Returns the correct DB value from SV.Database, picking ESX or QB-Core key.
local function getDbValue(esxKey, qbKey)
    if Config.Core == "ESX" then
        local val = SV.Database[esxKey]
        if val then return val end
    end
    local val = SV.Database[qbKey]
    if val then return val end
    -- last-resort: strip the prefix (e.g. "qb-column:plate" -> "plate")
    return qbKey:match(":(.+)$")
end

-- Shorthand accessors used repeatedly throughout this file.
local function dbTable()    return getDbValue("esx-table:owned_vehicles", "qb-table:player_vehicles") or "player_vehicles" end
local function dbColData()  return getDbValue("esx-column:tuning_data",   "qb-column:tuning_data")   or "tuning_data"     end
local function dbColPlate() return getDbValue("esx-column:plate",         "qb-column:plate")         or "plate"           end

local function trimPlate(plate)
    return plate:match("^%s*(.-)%s*$")
end

local function buildSelectQuery()
    return ("SELECT %s FROM %s WHERE (`%s` LIKE @cleanedPlate OR `%s` LIKE @plate)")
        :format(dbColData(), dbTable(), dbColPlate(), dbColPlate())
end

local function buildUpdateQuery()
    return ("UPDATE %s SET %s = @tuning_data WHERE (`%s` LIKE @cleanedPlate OR `%s` LIKE @plate)")
        :format(dbTable(), dbColData(), dbColPlate(), dbColPlate())
end

local function hasAnyStance(mods)
    return mods.stanceOffsetFront   ~= nil
        or mods.stanceOffsetRear    ~= nil
        or mods.stanceRotationFront ~= nil
        or mods.stanceRotationRear  ~= nil
end

-- Write stance fields from `mods` into wheelsStances[plate].
local function applyStanceToCache(plate, mods)
    if not wheelsStances[plate] then
        wheelsStances[plate] = {}
    end
    local s = wheelsStances[plate]
    if mods.stanceOffsetFront   ~= nil then s.offsetF = mods.stanceOffsetFront   end
    if mods.stanceOffsetRear    ~= nil then s.offsetR = mods.stanceOffsetRear    end
    if mods.stanceRotationFront ~= nil then s.rotF    = mods.stanceRotationFront end
    if mods.stanceRotationRear  ~= nil then s.rotR    = mods.stanceRotationRear  end
end


-- ============================================================
--  saveCustomMods  (server-side, called from event handlers)
-- ============================================================

-- A0_2 = playerId, A1_2 = mods table, A2_2 = optional netId
function saveCustomMods(playerId, mods, netId)
    local ped     = GetPlayerPed(playerId)
    local vehicle = netId and NetworkGetEntityFromNetworkId(netId)
                           or GetVehiclePedIsIn(ped, false)

    local rawPlate     = GetVehicleNumberPlateText(vehicle)
    local cleanedPlate = trimPlate(rawPlate)

    -- Update in-memory caches
    if Config.UseStanceSystem then
        applyStanceToCache(cleanedPlate, mods)
    end

    if mods.locator ~= nil then
        locators[cleanedPlate] = mods.locator
    end

    if Config.UseEngineSwaps and mods.engineSwap ~= nil then
        engineSwaps[cleanedPlate] = mods.engineSwap
    end

    -- Fetch existing DB row
    local rows = MySQL.query.await(buildSelectQuery(), {
        ["@cleanedPlate"] = cleanedPlate,
        ["@plate"]        = rawPlate,
    })

    if rows[1] then
        if not rows[1].tuning_data then
            -- No tuning_data column yet — INSERT initial record
            local tuningData = {
                locator      = locators[cleanedPlate],
                engineSwap   = Config.UseEngineSwaps and engineSwaps[cleanedPlate] or nil,
                wheelsStances = Config.UseStanceSystem and wheelsStances[cleanedPlate] or nil,
            }

            MySQL.Async.execute(buildUpdateQuery(), {
                ["@tuning_data"]  = json.encode(tuningData),
                ["@cleanedPlate"] = cleanedPlate,
                ["@plate"]        = rawPlate,
            })
        else
            -- Existing record — merge and update
            local existing = json.decode(rows[1].tuning_data)

            if mods.locator ~= nil then
                existing.locator = locators[cleanedPlate]
            end

            if Config.UseEngineSwaps and mods.engineSwap ~= nil then
                existing.engineSwap = engineSwaps[cleanedPlate]
            end

            if Config.UseStanceSystem and hasAnyStance(mods) then
                existing.wheelsStances = wheelsStances[cleanedPlate]
            end

            MySQL.Async.execute(buildUpdateQuery(), {
                ["@tuning_data"]  = json.encode(existing),
                ["@cleanedPlate"] = cleanedPlate,
                ["@plate"]        = rawPlate,
            })
        end
    end

    -- Push entity state bags
    if mods.locator ~= nil then
        Entity(vehicle).state:set("Locator", locators[cleanedPlate], true)
    end

    if Config.UseEngineSwaps and mods.engineSwap ~= nil then
        Entity(vehicle).state:set("EngineSwap", engineSwaps[cleanedPlate], true)
    end

    if Config.UseStanceSystem and hasAnyStance(mods) then
        Entity(vehicle).state:set("WheelsStance", wheelsStances[cleanedPlate], true)
    end
end


-- ============================================================
--  applyCustomMods  (applies cached mods to a spawned vehicle)
-- ============================================================

local function applyCustomMods(vehicle)
    CreateThread(function()
        Wait(1000)

        if not DoesEntityExist(vehicle) then return end

        local rawPlate     = GetVehicleNumberPlateText(vehicle)
        local cleanedPlate = trimPlate(rawPlate)

        if locators[cleanedPlate] then
            Entity(vehicle).state:set("Locator", locators[cleanedPlate], true)
            Debug(("[^2CUSTOM TUNING^7] Loaded Locator (%s) for ^3%s^7")
                :format(locators[cleanedPlate], cleanedPlate))
        end

        if Config.UseEngineSwaps and engineSwaps[cleanedPlate] then
            Entity(vehicle).state:set("EngineSwap", engineSwaps[cleanedPlate], true)
            Debug(("[^2CUSTOM TUNING^7] Loaded Engine Swap (%s) for ^3%s^7")
                :format(engineSwaps[cleanedPlate], cleanedPlate))
        end

        if Config.UseStanceSystem and wheelsStances[cleanedPlate] then
            Entity(vehicle).state.WheelsStance = wheelsStances[cleanedPlate]
            Debug(("[^2CUSTOM TUNING^7] Loaded Wheels Stance (%s) for ^3%s^7")
                :format(Dump(wheelsStances[cleanedPlate]), cleanedPlate))
        end
    end)
end

exports("applyCustomMods", applyCustomMods)

AddEventHandler("entityCreated", function(entity)
    if DoesEntityExist(entity)
        and GetEntityPopulationType(entity) == 7
        and GetEntityType(entity) == 2
    then
        applyCustomMods(entity)
    end
end)


-- ============================================================
--  customModsLoad  (called on resource start with all vehicles)
-- ============================================================

function customModsLoad(vehicles)
    -- Populate in-memory caches from DB rows
    for _, row in pairs(vehicles) do
        local tuningData = row.tuning_data and json.decode(row.tuning_data)

        if tuningData then
            if Config.UseEngineSwaps and tuningData.engineSwap then
                engineSwaps[row.plate] = tuningData.engineSwap
            end

            if tuningData.locator then
                locators[row.plate] = tuningData.locator
            end

            if Config.UseStanceSystem and tuningData.wheelsStances then
                wheelsStances[row.plate] = tuningData.wheelsStances
            end
        end
    end

    -- Apply cached state to any vehicles already spawned
    Citizen.CreateThread(function()
        Citizen.Wait(200)

        for _, vehicle in ipairs(GetAllVehicles()) do
            local rawPlate     = GetVehicleNumberPlateText(vehicle)
            local cleanedPlate = trimPlate(rawPlate)

            if Config.UseEngineSwaps and engineSwaps[cleanedPlate] then
                Entity(vehicle).state:set("EngineSwap", engineSwaps[cleanedPlate], true)
            end

            if locators[cleanedPlate] then
                Entity(vehicle).state:set("Locator", locators[cleanedPlate], true)
            end

            if Config.UseStanceSystem and wheelsStances[cleanedPlate] then
                Entity(vehicle).state:set("WheelsStance", wheelsStances[cleanedPlate], true)
            end
        end
    end)
end


-- ============================================================
--  isHaveLocator  (export — checks if a plate has a locator)
-- ============================================================

exports("isHaveLocator", function(plate)
    local v = locators[plate]
    if v then
        return v == 1 or v == "1"
    end
    return false
end)