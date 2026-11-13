

-- plate -> last locator state seen on the statebag
local plateLocators = {}

--- Whether a vehicle has the locator add-on enabled.
-- @return true/false when the Locator statebag is set, nil when absent.
function vehicleHasLocator(entity)
    local locator = Entity(entity).state.Locator
    if locator then
        return locator == "1" or locator == 1
    end
    return nil
end
exports("vehicleHasLocator", vehicleHasLocator)

AddStateBagChangeHandler("Locator", nil, function(bagName, _, value)
    Wait(0)
    local entity = GetEntityFromStateBagName(bagName)
    if not DoesEntityExist(entity) then return end
    plateLocators[GetVehicleNumberPlateText(entity)] = value
end)
