
-- Vehicles near the player, refreshed periodically by the scan thread.
local nearbyVehicles = {}

-- Vehicle classes that never receive stance/extra tuning.
local EXCLUDED_CLASSES = {
    [14] = true, [15] = true, [16] = true, [21] = true, [22] = true,
}

-- Stance values are stored as integers (value/100, 2 decimals).
local function formatStanceValue(value)
    return string.format("%.2f", value / 100)
end

--- Read the current X offset of the front/rear wheels (as a stance integer).
function GetStanceWheelOffset(vehicle, side)
    local wheel = (side == "front") and 0 or 2
    return math.floor(math.abs(GetVehicleWheelXOffset(vehicle, wheel)) * 100 + 0.5)
end

--- Apply an X offset to the front (0,1) or rear (2-5) wheels.
-- Left wheels (0,2,4) get the negative offset, right wheels the positive.
function SetStanceWheelOffset(vehicle, side, value)
    if not value then return end
    local first, last = 0, 1
    if side ~= "front" then first, last = 2, 5 end
    for wheel = first, last do
        local offset
        if wheel == 0 or wheel == 2 or wheel == 4 then
            offset = -formatStanceValue(value)
        else
            offset = math.abs(formatStanceValue(value))
        end
        SetVehicleWheelXOffset(vehicle, wheel, offset)
    end
    return value
end

--- Read the current Y rotation (camber) of the front/rear wheels.
function GetStanceWheelRotation(vehicle, side)
    local wheel = (side == "front") and 0 or 2
    return math.floor(math.abs(GetVehicleWheelYRotation(vehicle, wheel)) * 100 + 0.5)
end

--- Apply a Y rotation (camber) to the front/rear wheels.
function SetStanceWheelRotation(vehicle, side, value)
    if not value then return end
    local first, last = 0, 1
    if side ~= "front" then first, last = 2, 5 end
    for wheel = first, last do
        local rotation
        if wheel == 0 or wheel == 2 or wheel == 4 then
            rotation = -formatStanceValue(value)
        else
            rotation = math.abs(formatStanceValue(value))
        end
        SetVehicleWheelYRotation(vehicle, wheel, rotation)
    end
    return value
end

--- Re-apply suspension height / wheel size+width from the props statebag for
--- every nearby (non-tuning, non-excluded) vehicle.
function LoadAdditionalTuning()
    for i = 1, #nearbyVehicles do
        local vehicle = nearbyVehicles[i]
        if DoesEntityExist(vehicle) then
            local state = Entity(vehicle).state
            if not state.tuningVehicle then
                local props = state[Config.VehiclePropertiesStateBag]
                if props and not EXCLUDED_CLASSES[GetVehicleClass(vehicle)] then
                    if props.suspensionHeight ~= nil and props.suspensionHeight ~= 0.0 then
                        SetVehicleSuspensionHeight(vehicle, props.suspensionHeight)
                    end
                    if props.modFrontWheels ~= nil and props.modFrontWheels ~= -1 then
                        if props.wheelSize ~= nil then
                            SetVehicleWheelSize(vehicle, props.wheelSize)
                        end
                        if props.wheelWidth ~= nil then
                            SetVehicleWheelWidth(vehicle, props.wheelWidth)
                        end
                    end
                end
            end
        end
    end
end

--- Apply the WheelsStance statebag to one vehicle. Returns whether anything
--- was applied.
function LoadVehicleStance(vehicle, state)
    local applied = false
    if state then
        if state.tuningVehicle or not state.WheelsStance then
            return false
        end
        local stance = state.WheelsStance
        if stance.offsetF then SetStanceWheelOffset(vehicle, "front", stance.offsetF) applied = true end
        if stance.offsetR then SetStanceWheelOffset(vehicle, "rear", stance.offsetR)  applied = true end
        if stance.rotF then SetStanceWheelRotation(vehicle, "front", stance.rotF)     applied = true end
        if stance.rotR then SetStanceWheelRotation(vehicle, "rear", stance.rotR)      applied = true end
    end
    return applied
end

-- Vehicles within range + on screen that have stance/props data worth applying.
local function getNearbyStanceVehicles(pool, playerCoords, maxDist)
    local result = {}
    for _, vehicle in pairs(pool) do
        local dist = #(playerCoords - GetEntityCoords(vehicle))
        if maxDist >= dist and IsEntityOnScreen(vehicle) then
            local state = Entity(vehicle).state
            if state and (state.WheelsStance or state[Config.VehiclePropertiesStateBag]) then
                result[#result + 1] = vehicle
            end
        end
    end
    return result
end

-- Refresh the nearby-vehicle list + re-apply additional tuning.
Citizen.CreateThread(function()
    while true do
        Citizen.Wait(900)
        local playerCoords = GetEntityCoords(PlayerPedId())
        nearbyVehicles = getNearbyStanceVehicles(GetGamePool("CVehicle"), playerCoords, 50.0)
        LoadAdditionalTuning()
    end
end)

-- Continuously apply stance to nearby vehicles (faster tick when active).
Citizen.CreateThread(function()
    while true do
        if not Config.UseStanceSystem then break end
        local applied = false
        for i = 1, #nearbyVehicles do
            local vehicle = nearbyVehicles[i]
            if DoesEntityExist(vehicle) then
                applied = LoadVehicleStance(vehicle, Entity(vehicle).state)
            end
        end
        Citizen.Wait(applied and 5 or 500)
    end
end)
