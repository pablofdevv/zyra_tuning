-- =====================================================
--  zyra_tuning · mod.engine_swap.lua
-- =====================================================

if not Config.UseEngineSwaps then return end


-- ============================================================
--  EVENT: zyra_tuning:reloadEngineSwapped
-- ============================================================

RegisterNetEvent("zyra_tuning:reloadEngineSwapped", function(newEngineSwap)
    local playerId = source
    local ped      = GetPlayerPed(playerId)
    local vehicle  = GetVehiclePedIsIn(ped, false)

    if not vehicle then return end

    local rawPlate     = GetVehicleNumberPlateText(vehicle)
    local cleanedPlate = rawPlate:match("^%s*(.-)%s*$")

    local isESX = Config.Core == "ESX"
    local query = ("SELECT %s FROM %s WHERE (`%s` LIKE @cleanedPlate OR `%s` LIKE @plate)")
        :format(
            SV.Database[isESX and "esx-column:tuning_data"   or "qb-column:tuning_data"],
            SV.Database[isESX and "esx-table:owned_vehicles" or "qb-table:player_vehicles"],
            SV.Database[isESX and "esx-column:plate"         or "qb-column:plate"],
            SV.Database[isESX and "esx-column:plate"         or "qb-column:plate"]
        )

    local rows = MySQL.query.await(query, {
        ["@cleanedPlate"] = cleanedPlate,
        ["@plate"]        = rawPlate,
    })

    -- Reset cached swap before re-evaluating
    engineSwaps[cleanedPlate] = nil

    if rows[1] then
        if not rows[1].tuning_data then
            engineSwaps[cleanedPlate] = newEngineSwap
        else
            local tuningData = json.decode(rows[1].tuning_data)

            if tuningData.engineSwap then
                engineSwaps[cleanedPlate] = tuningData.engineSwap
            else
                engineSwaps[cleanedPlate] = newEngineSwap
            end
        end
    else
        engineSwaps[cleanedPlate] = newEngineSwap
    end

    Entity(vehicle).state:set("EngineSwap", engineSwaps[cleanedPlate], true)
end)