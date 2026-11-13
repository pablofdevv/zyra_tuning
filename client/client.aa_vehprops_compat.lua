--[[
    zyra_tuning - Vehicle properties compatibility shim.

    qbx_core (Qbox) removed QBCore.Functions.Get/SetVehicleProperties and some
    ox_lib installs ship a broken vehicleProperties file (missing
    lib.setVehicleProperties). These self-contained native implementations let
    zyra_tuning work regardless of framework/ox_lib state.

    Property keys match the ox_lib format so the data round-trips with the
    persistence bridge and the server.

    Loaded first (client.aa_*) so the globals exist before any caller runs.
]]

--- Read every relevant property off a vehicle (ox_lib-compatible shape).
function ZYRA_GetVehicleProperties(vehicle)
    if not DoesEntityExist(vehicle) then return end

    local pearlescentColor, wheelColor = GetVehicleExtraColours(vehicle)
    local colorPrimary, colorSecondary = GetVehicleColours(vehicle)

    if GetIsVehiclePrimaryColourCustom(vehicle) then
        local r, g, b = GetVehicleCustomPrimaryColour(vehicle)
        colorPrimary = { r, g, b }
    end
    if GetIsVehicleSecondaryColourCustom(vehicle) then
        local r, g, b = GetVehicleCustomSecondaryColour(vehicle)
        colorSecondary = { r, g, b }
    end

    local paintTypePrimary   = GetVehicleModColor_1(vehicle)
    local paintTypeSecondary = GetVehicleModColor_2(vehicle)

    local hasCustomXenon, xr, xg, xb = GetVehicleXenonLightsCustomColor(vehicle)
    local customXenonColor = hasCustomXenon and { xr, xg, xb } or nil

    local extras = {}
    for extraId = 0, 20 do
        if DoesExtraExist(vehicle, extraId) then
            extras[tostring(extraId)] = IsVehicleExtraTurnedOn(vehicle, extraId)
        end
    end

    local tireHealth = {}
    for i = 0, 3 do tireHealth[tostring(i)] = GetVehicleWheelHealth(vehicle, i) end

    local tireBurstState = {}
    for i = 0, 5 do tireBurstState[tostring(i)] = IsVehicleTyreBurst(vehicle, i, false) end

    local tireBurstCompletely = {}
    for i = 0, 5 do tireBurstCompletely[tostring(i)] = IsVehicleTyreBurst(vehicle, i, true) end

    local windowStatus, windows = {}, 0
    for i = 0, 7 do
        RollUpWindow(vehicle, i)
        if not IsVehicleWindowIntact(vehicle, i) then
            windows = windows + 1
            windowStatus[windows] = i
        end
    end

    local doorStatus = {}
    for i = 0, 5 do doorStatus[tostring(i)] = IsVehicleDoorDamaged(vehicle, i) == 1 end

    return {
        model              = GetEntityModel(vehicle),
        plate              = GetVehicleNumberPlateText(vehicle),
        plateIndex         = GetVehicleNumberPlateTextIndex(vehicle),
        bodyHealth         = math.floor(GetVehicleBodyHealth(vehicle)) + 0.0,
        engineHealth       = math.floor(GetVehicleEngineHealth(vehicle)) + 0.0,
        tankHealth         = math.floor(GetVehiclePetrolTankHealth(vehicle)) + 0.0,
        fuelLevel          = math.floor(GetVehicleFuelLevel(vehicle)) + 0.0,
        dirtLevel          = math.floor(GetVehicleDirtLevel(vehicle)) + 0.0,
        oilLevel           = math.floor(GetVehicleOilLevel(vehicle)) + 0.0,
        color1             = colorPrimary,
        color2             = colorSecondary,
        paintTypePrimary   = paintTypePrimary,
        paintTypeSecondary = paintTypeSecondary,
        pearlescentColor   = pearlescentColor,
        dashboardColor     = GetVehicleDashboardColour(vehicle),
        wheelColor         = wheelColor,
        wheels             = GetVehicleWheelType(vehicle),
        suspensionHeight   = GetVehicleSuspensionHeight(vehicle),
        wheelSize          = GetVehicleWheelSize(vehicle),
        wheelWidth         = GetVehicleWheelWidth(vehicle),
        windowTint         = GetVehicleWindowTint(vehicle),
        xenonColor         = GetVehicleXenonLightsColour(vehicle),
        customXenonColor   = customXenonColor,
        neonEnabled        = {
            IsVehicleNeonLightEnabled(vehicle, 0),
            IsVehicleNeonLightEnabled(vehicle, 1),
            IsVehicleNeonLightEnabled(vehicle, 2),
            IsVehicleNeonLightEnabled(vehicle, 3),
        },
        neonColor          = table.pack(GetVehicleNeonLightsColour(vehicle)),
        headlightColor     = GetVehicleHeadlightsColour(vehicle),
        interiorColor      = GetVehicleInteriorColour(vehicle),
        extras             = extras,
        tyreSmokeColor     = table.pack(GetVehicleTyreSmokeColor(vehicle)),
        tireHealth         = tireHealth,
        tireBurstState     = tireBurstState,
        tireBurstCompletely = tireBurstCompletely,
        windowStatus       = windowStatus,
        doorStatus         = doorStatus,
        modSpoilers        = GetVehicleMod(vehicle, 0),
        modFrontBumper     = GetVehicleMod(vehicle, 1),
        modRearBumper      = GetVehicleMod(vehicle, 2),
        modSideSkirt       = GetVehicleMod(vehicle, 3),
        modExhaust         = GetVehicleMod(vehicle, 4),
        modFrame           = GetVehicleMod(vehicle, 5),
        modGrille          = GetVehicleMod(vehicle, 6),
        modHood            = GetVehicleMod(vehicle, 7),
        modFender          = GetVehicleMod(vehicle, 8),
        modRightFender     = GetVehicleMod(vehicle, 9),
        modRoof            = GetVehicleMod(vehicle, 10),
        modEngine          = GetVehicleMod(vehicle, 11),
        modBrakes          = GetVehicleMod(vehicle, 12),
        modTransmission    = GetVehicleMod(vehicle, 13),
        modHorns           = GetVehicleMod(vehicle, 14),
        modSuspension      = GetVehicleMod(vehicle, 15),
        modArmor           = GetVehicleMod(vehicle, 16),
        modKit17           = GetVehicleMod(vehicle, 17),
        modTurbo           = IsToggleModOn(vehicle, 18),
        modKit19           = GetVehicleMod(vehicle, 19),
        modSmokeEnabled    = IsToggleModOn(vehicle, 20),
        modKit21           = GetVehicleMod(vehicle, 21),
        modXenon           = IsToggleModOn(vehicle, 22),
        modFrontWheels     = GetVehicleMod(vehicle, 23),
        modBackWheels      = GetVehicleMod(vehicle, 24),
        modCustomTiresF    = GetVehicleModVariation(vehicle, 23),
        modCustomTiresR    = GetVehicleModVariation(vehicle, 24),
        modPlateHolder     = GetVehicleMod(vehicle, 25),
        modVanityPlate     = GetVehicleMod(vehicle, 26),
        modTrimA           = GetVehicleMod(vehicle, 27),
        modOrnaments       = GetVehicleMod(vehicle, 28),
        modDashboard       = GetVehicleMod(vehicle, 29),
        modDial            = GetVehicleMod(vehicle, 30),
        modDoorSpeaker     = GetVehicleMod(vehicle, 31),
        modSeats           = GetVehicleMod(vehicle, 32),
        modSteeringWheel   = GetVehicleMod(vehicle, 33),
        modShifterLeavers  = GetVehicleMod(vehicle, 34),
        modAPlate          = GetVehicleMod(vehicle, 35),
        modSpeakers        = GetVehicleMod(vehicle, 36),
        modTrunk           = GetVehicleMod(vehicle, 37),
        modHydrolic        = GetVehicleMod(vehicle, 38),
        modEngineBlock     = GetVehicleMod(vehicle, 39),
        modAirFilter       = GetVehicleMod(vehicle, 40),
        modStruts          = GetVehicleMod(vehicle, 41),
        modArchCover       = GetVehicleMod(vehicle, 42),
        modAerials         = GetVehicleMod(vehicle, 43),
        modTrimB           = GetVehicleMod(vehicle, 44),
        modTank            = GetVehicleMod(vehicle, 45),
        modWindows         = GetVehicleMod(vehicle, 46),
        modKit47           = GetVehicleMod(vehicle, 47),
        modLivery          = GetVehicleLiveryCount(vehicle) > 0 and GetVehicleLivery(vehicle) or GetVehicleMod(vehicle, 48),
        modKit49           = GetVehicleMod(vehicle, 49),
        liveryRoof         = GetVehicleRoofLivery(vehicle),
    }
end

--- Apply an ox_lib-shaped property table back onto a vehicle.
function ZYRA_SetVehicleProperties(vehicle, props)
    if not DoesEntityExist(vehicle) then return false end
    if type(props) ~= "table" then return false end

    local colorPrimary, colorSecondary = GetVehicleColours(vehicle)
    SetVehicleModKit(vehicle, 0)

    if props.plate              then SetVehicleNumberPlateText(vehicle, props.plate) end
    if props.plateIndex         then SetVehicleNumberPlateTextIndex(vehicle, props.plateIndex) end
    if props.bodyHealth         then SetVehicleBodyHealth(vehicle, props.bodyHealth + 0.0) end
    if props.engineHealth       then SetVehicleEngineHealth(vehicle, props.engineHealth + 0.0) end
    if props.tankHealth         then SetVehiclePetrolTankHealth(vehicle, props.tankHealth + 0.0) end
    if props.fuelLevel          then SetVehicleFuelLevel(vehicle, props.fuelLevel + 0.0) end
    if props.dirtLevel          then SetVehicleDirtLevel(vehicle, props.dirtLevel + 0.0) end
    if props.oilLevel           then SetVehicleOilLevel(vehicle, props.oilLevel + 0.0) end

    if props.color1 ~= nil then
        if type(props.color1) == "table" then
            SetVehicleCustomPrimaryColour(vehicle, props.color1[1], props.color1[2], props.color1[3])
        else
            ClearVehicleCustomPrimaryColour(vehicle)
            SetVehicleColours(vehicle, props.color1, type(colorSecondary) == "number" and colorSecondary or 0)
        end
    end
    if props.color2 ~= nil then
        if type(props.color2) == "table" then
            SetVehicleCustomSecondaryColour(vehicle, props.color2[1], props.color2[2], props.color2[3])
        else
            ClearVehicleCustomSecondaryColour(vehicle)
            local p = select(1, GetVehicleColours(vehicle))
            SetVehicleColours(vehicle, p, props.color2)
        end
    end

    if props.paintTypePrimary then
        local _, p2, p3 = GetVehicleModColor_1(vehicle)
        SetVehicleModColor_1(vehicle, props.paintTypePrimary, p2 or 0, p3 or 0)
    end
    if props.paintTypeSecondary then
        local _, s2 = GetVehicleModColor_2(vehicle)
        SetVehicleModColor_2(vehicle, props.paintTypeSecondary, s2 or 0)
    end

    if props.pearlescentColor ~= nil or props.wheelColor ~= nil then
        local pc, wc = GetVehicleExtraColours(vehicle)
        SetVehicleExtraColours(vehicle, props.pearlescentColor or pc, props.wheelColor or wc)
    end
    if props.interiorColor  then SetVehicleInteriorColour(vehicle, props.interiorColor) end
    if props.dashboardColor then SetVehicleDashboardColour(vehicle, props.dashboardColor) end

    if props.wheels      then SetVehicleWheelType(vehicle, props.wheels) end
    if props.windowTint  then SetVehicleWindowTint(vehicle, props.windowTint) end

    if props.neonEnabled then
        for i = 0, 3 do
            SetVehicleNeonLightEnabled(vehicle, i, props.neonEnabled[i + 1])
        end
    end
    if props.neonColor then
        SetVehicleNeonLightsColour(vehicle, props.neonColor[1], props.neonColor[2], props.neonColor[3])
    end
    if props.headlightColor then SetVehicleHeadlightsColour(vehicle, props.headlightColor) end

    if props.xenonColor then SetVehicleXenonLightsColor(vehicle, props.xenonColor) end
    if props.customXenonColor then
        SetVehicleXenonLightsCustomColor(vehicle, props.customXenonColor[1], props.customXenonColor[2], props.customXenonColor[3])
    end

    if props.extras then
        for extraId, enabled in pairs(props.extras) do
            SetVehicleExtra(vehicle, tonumber(extraId), enabled and 0 or 1)
        end
    end

    if props.tyreSmokeColor then
        SetVehicleTyreSmokeColor(vehicle, props.tyreSmokeColor[1], props.tyreSmokeColor[2], props.tyreSmokeColor[3])
    end

    if props.modSmokeEnabled  ~= nil then ToggleVehicleMod(vehicle, 20, props.modSmokeEnabled) end
    if props.modTurbo         ~= nil then ToggleVehicleMod(vehicle, 18, props.modTurbo) end
    if props.modXenon         ~= nil then ToggleVehicleMod(vehicle, 22, props.modXenon) end

    local simpleMods = {
        modSpoilers = 0, modFrontBumper = 1, modRearBumper = 2, modSideSkirt = 3,
        modExhaust = 4, modFrame = 5, modGrille = 6, modHood = 7, modFender = 8,
        modRightFender = 9, modRoof = 10, modEngine = 11, modBrakes = 12,
        modTransmission = 13, modHorns = 14, modSuspension = 15, modArmor = 16,
        modKit17 = 17, modKit19 = 19, modKit21 = 21, modPlateHolder = 25,
        modVanityPlate = 26, modTrimA = 27, modOrnaments = 28, modDashboard = 29,
        modDial = 30, modDoorSpeaker = 31, modSeats = 32, modSteeringWheel = 33,
        modShifterLeavers = 34, modAPlate = 35, modSpeakers = 36, modTrunk = 37,
        modHydrolic = 38, modEngineBlock = 39, modAirFilter = 40, modStruts = 41,
        modArchCover = 42, modAerials = 43, modTrimB = 44, modTank = 45,
        modWindows = 46, modKit47 = 47, modKit49 = 49,
    }
    for key, modIndex in pairs(simpleMods) do
        local value = props[key]
        if value then SetVehicleMod(vehicle, modIndex, value, false) end
    end

    if props.modFrontWheels then
        SetVehicleMod(vehicle, 23, props.modFrontWheels, props.modCustomTiresF or false)
    end
    if props.modBackWheels then
        SetVehicleMod(vehicle, 24, props.modBackWheels, props.modCustomTiresR or false)
    end

    if props.wheelSize        then SetVehicleWheelSize(vehicle, props.wheelSize) end
    if props.wheelWidth       then SetVehicleWheelWidth(vehicle, props.wheelWidth) end
    if props.suspensionHeight then SetVehicleSuspensionHeight(vehicle, props.suspensionHeight) end

    if props.modLivery then
        if GetVehicleLiveryCount(vehicle) > 0 then
            SetVehicleLivery(vehicle, props.modLivery)
        else
            SetVehicleMod(vehicle, 48, props.modLivery, false)
        end
    end
    if props.liveryRoof then SetVehicleRoofLivery(vehicle, props.liveryRoof) end

    if props.windowStatus then
        for _, windowIndex in pairs(props.windowStatus) do
            SmashVehicleWindow(vehicle, windowIndex)
        end
    end
    if props.doorStatus then
        for doorIndex, broken in pairs(props.doorStatus) do
            if broken then SetVehicleDoorBroken(vehicle, tonumber(doorIndex), true) end
        end
    end
    if props.tireHealth then
        for wheelIndex, health in pairs(props.tireHealth) do
            SetVehicleWheelHealth(vehicle, tonumber(wheelIndex), health)
        end
    end
    if props.tireBurstState then
        for wheelIndex, burst in pairs(props.tireBurstState) do
            if burst then
                local completely = props.tireBurstCompletely and props.tireBurstCompletely[wheelIndex] or false
                SetVehicleTyreBurst(vehicle, tonumber(wheelIndex), completely, 1000.0)
            end
        end
    end

    return true
end
