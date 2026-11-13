

if not Config.UseEngineSwaps then return end

-- plate -> last engine swap applied (from the statebag)
local plateEngineSwaps = {}

--- The engine swap sound model currently set on a vehicle (or nil).
function getCurrentEngineSwap(entity)
    return Entity(entity).state.EngineSwap
end

AddStateBagChangeHandler("EngineSwap", nil, function(bagName, _, value)
    Wait(0)
    if not value then return end
    local entity = GetEntityFromStateBagName(bagName)
    if not DoesEntityExist(entity) then return end
    local plate = GetVehicleNumberPlateText(entity):match("^%s*(.-)%s*$")
    plateEngineSwaps[plate] = value
    ForceUseAudioGameObject(entity, plateEngineSwaps[plate])
end)
