

--========================================================================
-- Shared / module state
--========================================================================

cacheTune = {}   -- snapshot of the vehicle currently being tuned
target    = {}   -- target/raycast helper state

-- Effect flags + shared countdown used by the horn and burnout threads.
local isHornActive    = false   -- horn effect thread running
local isBurnoutActive = false   -- burnout effect thread running
local effectTimer     = 0       -- shared frame countdown for the above effects

--========================================================================
-- Small helpers
--========================================================================

--- Block until an animation dictionary is loaded.
function loadAnimDict(dict)
    while not HasAnimDictLoaded(dict) do
        RequestAnimDict(dict)
        Citizen.Wait(5)
    end
end

-- Mod types grouped by the price bucket they belong to.
local MOD_PRICE_CATEGORIES = {
    mechanicals = {
        ["11"] = true, ["12"] = true, ["13"] = true,
        ["15"] = true, ["16"] = true, ["18"] = true,
    },
    extras = {
        paintTypePrimary   = true,
        paintTypeSecondary = true,
        xenonColor         = true,
        ["14"]             = true,
        modLivery          = true,
    },
}

--- Return the price table that applies to a given mod type.
-- vehiclePrice may be a flat number or a table split into
-- mechanicals / extras / cosmetics buckets.
local function getModPriceTable(modType)
    local key = tostring(modType)
    if type(cacheTune.vehiclePrice) == "table" then
        if MOD_PRICE_CATEGORIES.mechanicals[key] then
            return cacheTune.vehiclePrice.mechanicals
        end
        if MOD_PRICE_CATEGORIES.extras[key] then
            return cacheTune.vehiclePrice.extras
        end
        return cacheTune.vehiclePrice.cosmetics
    end
    return cacheTune.vehiclePrice
end

--- Compute final price (and tax, when the City Hall integration is active).
-- @param basePrice    number  price before quantity/discounts
-- @param quantity     number? optional multiplier (nil = single unit)
-- @param taxCategory  any     tax bucket key passed to the City Hall export
-- @return table { price, priceWithTax, taxAmount }
local function calculatePrice(basePrice, quantity, taxCategory)
    -- Insured-vehicle discount (only relevant when City Hall is in use).
    local function applyInsuredDiscount()
        if cacheTune.isInsured
            and Config.ApplyDiscountForInsuredVehicles
            and Config.InsuredVehicleDiscount
            and Config.InsuredVehicleDiscount >= 1
        then
            basePrice = basePrice - basePrice * (Config.InsuredVehicleDiscount / 100)
        end
    end

    if Config.UseZYRACityHall then
        if Config.UseCityHallTaxes then
            applyInsuredDiscount()

            local cityHall = exports[Config.ZYRACityHallResource]
            if quantity then
                local price = math.floor(basePrice * quantity)
                local priceWithTax, taxAmount = cityHall:getTaxAmount(price, taxCategory)
                return {
                    price        = math.floor(price),
                    priceWithTax = math.floor(priceWithTax),
                    taxAmount    = math.floor(taxAmount),
                }
            else
                local priceWithTax, taxAmount = cityHall:getTaxAmount(basePrice, taxCategory)
                return {
                    price        = basePrice,
                    priceWithTax = math.floor(priceWithTax),
                    taxAmount    = math.floor(taxAmount),
                }
            end
        end
    else
        -- City Hall disabled: no tax, no insured discount.
        if quantity then
            return { price = math.floor(basePrice * quantity), priceWithTax = nil, taxAmount = nil }
        else
            return { price = math.floor(basePrice), priceWithTax = nil, taxAmount = nil }
        end
    end
end

--========================================================================
-- Tuning menu lifecycle
--========================================================================

--- Open the tuning menu for the vehicle the player is currently in.
-- @param tuningId  any   id of the tuning point (nil for personal/admin)
-- @param isAdmin   bool  bypass the open-permission check
-- @param pointId   any   point identifier stored on the cache
function openTuning(tuningId, isAdmin, pointId)
    local ped     = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    isSendRequest = false

    if vehicle == 0 then
        return
    end

    if not isAdmin and not CL.AllowOpenTuningMenu(ped, vehicle) then
        return
    end

    if GetVehicleNumberOfPassengers(vehicle) > 0 then
        return Config.Notification(TRANSLATE("notify.vehicle_must_be_empty"), 4500, "info")
    end

    cacheTune.vehicle = vehicle
    Entity(cacheTune.vehicle).state:set("tuningVehicle", true, true)

    -- Reset the working snapshot for this session.
    cacheTune.optionsList   = {}
    cacheTune.totalPrice    = 0
    cacheTune.totalTax      = 0
    cacheTune.tuningId      = tuningId
    cacheTune.pointId       = pointId
    cacheTune.isAdmin       = isAdmin
    cacheTune.vehicleClass  = GetVehicleClass(cacheTune.vehicle)
    cacheTune.coords        = GetEntityCoords(cacheTune.vehicle)
    cacheTune.heading       = GetEntityHeading(cacheTune.vehicle)
    cacheTune.wheelsNumber  = GetVehicleNumberOfWheels(cacheTune.vehicle)
    cacheTune.model         = joaat(GetEntityModel(cacheTune.vehicle))

    -- Snapshot vehicle properties through the active framework.
    if Config.Core == "ESX" then
        cacheTune.lastProperties    = ESX.Game.GetVehicleProperties(cacheTune.vehicle)
        cacheTune.currentProperties = ESX.Game.GetVehicleProperties(cacheTune.vehicle)
    elseif Config.Core == "QB-Core" then
        cacheTune.lastProperties    = QBCore.Functions.GetVehicleProperties(cacheTune.vehicle)
        cacheTune.currentProperties = QBCore.Functions.GetVehicleProperties(cacheTune.vehicle)
    end

    cacheTune.addOnMods = {}
    cacheTune.isInsured = false

    -- Ask the server whether this vehicle is insured (for discounts).
    if not cacheTune.isAdmin
        and Config.UseZYRACityHall
        and Config.ApplyDiscountForInsuredVehicles
        and Config.InsuredVehicleDiscount
        and Config.InsuredVehicleDiscount >= 1
    then
        local waited      = 0
        local gotResponse = false

        local function onInsurance(isInsured)
            cacheTune.isInsured = isInsured
            gotResponse = true
        end

        if Config.Core == "ESX" then
            ESX.TriggerServerCallback("zyra_tuning:getInsurance", onInsurance, cacheTune.currentProperties.plate)
        else
            QBCore.Functions.TriggerCallback("zyra_tuning:getInsurance", onInsurance, cacheTune.currentProperties.plate)
        end

        -- Wait up to ~1000ms for the callback.
        while waited < 1000 do
            Citizen.Wait(1)
            waited = waited + 1
            if gotResponse then break end
        end

        if not gotResponse then
            Debug("The waiting time for server insurance information has been exceeded.", "warn")
        end
    end

    -- Re-apply the captured properties so the live vehicle matches the snapshot.
    if Config.Core == "ESX" then
        ESX.Game.SetVehicleProperties(cacheTune.vehicle, cacheTune.lastProperties)
    elseif Config.Core == "QB-Core" then
        QBCore.Functions.SetVehicleProperties(cacheTune.vehicle, cacheTune.lastProperties)
    end

    Entity(cacheTune.vehicle).state:set(
        Config.VehiclePropertiesStateBag or "VehicleProperties",
        cacheTune.lastProperties,
        true
    )

    cacheTune.vehiclePrice = CL.getVehiclePrice(cacheTune.vehicle, cacheTune.vehicleClass)
        or Config.DefaultVehiclePrice
    cacheTune.vehicleName  = GetDisplayNameFromVehicleModel(cacheTune.currentProperties.model)

    -- Tuning-point specific flags (society payment, billing, client access).
    local point = cacheTune.tuningId and Config.TuningPoints[cacheTune.tuningId]
    if point then
        if point.pay_from_society_money then
            cacheTune.payFromSociety = point.pay_from_society_money
        end
        if point.send_bill_to_player then
            cacheTune.sendBill = true
        end
        if point.client_can_select_tuning then
            cacheTune.isClient = true
            -- A matching job/grade downgrades the client to full access.
            if point.job and PlayerData and CL.getPlayerJob("table") then
                if CL.getPlayerJob("name") == point.job then
                    if point.grades_access then
                        if type(point.grades_access) == "table" then
                            for _, grade in ipairs(point.grades_access) do
                                if CL.getPlayerJob("grade_name") == grade then
                                    cacheTune.isClient = false
                                end
                            end
                        elseif CL.getPlayerJob("grade_name") == point.grades_access then
                            cacheTune.isClient = false
                        end
                    else
                        cacheTune.isClient = false
                    end
                end
            end
        end
    end

    cacheTune.isEngineOnBack = Config.VehiclesEnginesBack[GetEntityModel(cacheTune.vehicle)]
    cacheTune.dirtyLevel     = GetVehicleDirtLevel(cacheTune.vehicle)
    cacheTune.damageLevel    = GetVehicleBodyHealth(cacheTune.vehicle)
    cacheTune.netId          = NetworkGetNetworkIdFromEntity(cacheTune.vehicle)

    -- Stance system snapshot.
    if Config.UseStanceSystem then
        -- Original packs 6 entries: front/rear offset, front rotation (1st
        -- return), and the rear rotation call (which yields 3 values).
        local offFront = GetStanceWheelOffset(cacheTune.vehicle, "front")
        local offRear  = GetStanceWheelOffset(cacheTune.vehicle, "rear")
        local rotFront = GetStanceWheelRotation(cacheTune.vehicle, "front")
        local rotRear1, rotRear2, rotRear3 = GetStanceWheelRotation(cacheTune.vehicle, "rear")
        cacheTune.currentStanceValues = { offFront, offRear, rotFront, rotRear1, rotRear2, rotRear3 }

        cacheTune.stanceValues = Config.DefaultStanceValues

        local byClass = Config.StanceCustomValues.byClasses[cacheTune.vehicleClass]
        if byClass then
            cacheTune.stanceValues = byClass
        end
        local byModel = Config.StanceCustomValues.byModels[cacheTune.model]
        if byModel then
            cacheTune.stanceValues = byModel
        end

        if Config.StanceCustomValues.byClasses[cacheTune.vehicleClass] == false
            and not Config.StanceCustomValues.byModels[cacheTune.model]
        then
            cacheTune.stanceValues = nil
        end
        if Config.StanceCustomValues.byModels[cacheTune.model] == false then
            cacheTune.stanceValues = nil
        end
    end

    TriggerServerEvent("zyra_tuning:statusOpen", cacheTune)
    Config.Hud.Disable()
    isMenuOpened = true
    createCamera()
    SetNuiFocus(true, true)

    SendNUIMessage({
        action           = "open",
        useDiscountCodes = Config.UseDiscountCodes,
        payFromSociety   = cacheTune.payFromSociety,
        sendBill         = cacheTune.sendBill,
        isClient         = cacheTune.isClient,
    })

    updateMenu("mainmenu")
    FreezeEntityPosition(cacheTune.vehicle, true)
end
exports("openTuning", openTuning)

-- Maps a color modType to the sub-key used inside each color's `price` table.
local COLOR_PRICE_KEYS = {
    color1           = "primary",
    color2           = "secondary",
    pearlescentColor = "pearlescent",
    dashboardColor   = "dashboard",
    interiorColor    = "interior",
    wheelColor       = "wheel",
}
local COLOR_MULT_KEYS = {
    color1           = "primaryMultiplier",
    color2           = "secondaryMultiplier",
    pearlescentColor = "pearlescentMultiplier",
    dashboardColor   = "dashboardMultiplier",
    interiorColor    = "interiorMultiplier",
    wheelColor       = "wheelMultiplier",
}

--- Build the color submenu for a given color modType and open it.
-- @param modType  string  e.g. "color1", "wheelColor", ...
-- @param data     table   { previousMenuName, optionId }
function openModTypeColors(modType, data)
    local previousMenu = Config.TuningMenu[data.previousMenuName]
    local parentOption = previousMenu.options[tonumber(data.optionId) + 1]
    local indexKey     = ("indexes_%s"):format(modType)

    Config.TuningMenu[indexKey] = {
        label        = parentOption.label,
        onReturnOpen = data.previousMenuName,
        options      = {},
    }

    local priceKey = COLOR_PRICE_KEYS[modType] or modType
    local multKey  = COLOR_MULT_KEYS[modType] or modType

    for _, color in pairs(Config.ColorsList) do
        local price      = color.price[priceKey]
        local multiplier = color.price[multKey]

        local result
        if price then
            result = calculatePrice(price, nil, color.tax)
        end
        if not result then
            result = calculatePrice(getModPriceTable(modType), multiplier, color.tax)
        end

        local options = Config.TuningMenu[indexKey].options
        options[#options + 1] = {
            label             = color.label,
            modType           = modType,
            type              = color.name,
            priceColor        = result.price,
            priceColorWithTax = result.priceWithTax,
            taxAmount         = result.taxAmount,
        }
    end

    updateMenu(indexKey)
end

--========================================================================
-- Mod submenu builder
--========================================================================

-- Returns the `options` array of a mod submenu, creating nothing.
local function modMenuOptions(modKey)
    return Config.TuningMenu[("mod_%s"):format(modKey)].options
end

-- Append an option entry to a mod submenu.
local function addOption(modKey, entry)
    local options = modMenuOptions(modKey)
    options[#options + 1] = entry
end

--- Build (and open) the submenu listing every option of a given mod type.
-- @param modType  any    mod identifier ("11", "color1", "engineSwap", ...)
-- @param data     table  { previousMenuName, optionId }
function openModTypeMenu(modType, data)
    local previousMenu = Config.TuningMenu[data.previousMenuName]
    local parentOption = previousMenu.options[(tonumber(data.optionId) or 0) + 1]
    local current      = getCurrentModId(modType)        -- current value (display)
    local currentRaw   = getCurrentModId(modType, true)  -- raw value ("free if equipped")

    FreezeEntityPosition(cacheTune.vehicle, true)

    Config.TuningMenu[("mod_%s"):format(modType)] = {
        label        = parentOption.label,
        onReturnOpen = data.previousMenuName,
        options      = {},
    }

    -- Camera / door staging declared on the parent option.
    if parentOption.cameraOnBone and parentOption.cameraOffset then
        switchCamera("bone", parentOption.cameraOnBone, parentOption.cameraOffset)
    end
    if parentOption.cameraDirection and parentOption.cameraPointOffset
        and parentOption.cameraOffset and parentOption.cameraPointDirection
    then
        switchCamera("direction", nil, parentOption.cameraOffset,
            parentOption.cameraPointOffset, parentOption.cameraDirection, parentOption.cameraPointDirection)
    end
    if parentOption.wheelType then
        updateVehicle({ wheelType = parentOption.wheelType })
    end
    if parentOption.openDoors then
        setDoorsState(true, parentOption.openDoors)
        cacheTune.hasDoorsOpened = true
    end

    local lang = Config.Translate[Config.Language]

    if modType == "color1" or modType == "color2" or modType == "pearlescentColor"
        or modType == "wheelColor" or modType == "dashboardColor" or modType == "interiorColor"
    then
        -- Indexed colors: price was precomputed on the parent option.
        local colors = Config.IndexedColors[parentOption.type]
        if not colors then return end
        for _, color in pairs(colors) do
            addOption(modType, {
                label        = color.label,
                colorIcon    = color.colorIcon,
                modType      = modType,
                modId        = color.index,
                price        = parentOption.priceColor,
                priceWithTax = parentOption.priceColorWithTax,
                taxAmount    = parentOption.taxAmount,
                isCurrent    = current == color.index,
            })
        end

    elseif modType == "paintTypePrimary" or modType == "paintTypeSecondary" then
        for paintType = 0, 5 do
            local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
            addOption(modType, {
                label        = lang.paint_type[paintType] or "UNKNOWN",
                modType      = modType,
                modId        = paintType,
                price        = result.price,
                priceWithTax = result.priceWithTax,
                taxAmount    = result.taxAmount,
                isCurrent    = current == paintType,
            })
        end

    elseif modType == "xenonColor" then
        for _, color in pairs(Config.IndexedXenonsColors) do
            local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
            addOption(modType, {
                label        = color.label,
                colorIcon    = color.colorIcon,
                modType      = modType,
                modId        = color.index,
                price        = result.price,
                priceWithTax = result.priceWithTax,
                taxAmount    = result.taxAmount,
                isCurrent    = current == color.index,
            })
        end

    elseif modType == "windowTint" then
        if current == false or current == -1 then current = 0 end
        addOption(modType, {
            label = TRANSLATE("option.default"), modType = modType, modId = 0,
            price = 0, isCurrent = current == 0,
        })
        for tint = 1, 5 do
            local label = lang.windows_tints[tint]
            if label then
                local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
                local free   = (tint == currentRaw)
                addOption(modType, {
                    label        = label,
                    modType      = modType,
                    modId        = tint,
                    price        = free and 0 or result.price,
                    priceWithTax = free and 0 or result.priceWithTax,
                    taxAmount    = free and 0 or result.taxAmount,
                    isCurrent    = tint == current,
                })
            end
        end

    elseif modType == "plateIndex" then
        for i = 0, #lang.plate_index do
            local label = lang.plate_index[i]
            if label then
                local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
                local free   = (i == currentRaw)
                addOption(modType, {
                    label        = label,
                    modType      = modType,
                    modId        = i,
                    price        = free and 0 or result.price,
                    priceWithTax = free and 0 or result.priceWithTax,
                    taxAmount    = free and 0 or result.taxAmount,
                    isCurrent    = i == current,
                })
            end
        end

    elseif modType == "18" then
        -- Turbo (on/off).
        local modNum = tonumber(modType)
        if current == true then current = 1 elseif current == false then current = 0 end
        addOption(modNum, {
            label = TRANSLATE("option.turbo"), description = TRANSLATE("option.disabled"),
            icon = "lvl0.webp", price = 0, modType = modNum, modId = 0,
            isCurrent = not current or current == 0,
        })
        local result = calculatePrice(getModPriceTable(modNum), parentOption.priceMultiplier[1], parentOption.tax)
        local free   = (currentRaw == 1)
        addOption(modNum, {
            label = TRANSLATE("option.turbo"), description = TRANSLATE("option.enabled"),
            icon = "lvl1.webp", modType = modNum, modId = 1,
            price        = free and 0 or result.price,
            priceWithTax = free and 0 or result.priceWithTax,
            taxAmount    = free and 0 or result.taxAmount,
            isCurrent    = current == 1,
        })

    elseif modType == "22" then
        -- Xenon headlights (on/off).
        if current == true then current = 1 elseif current == false then current = 0 end
        local modNum = tonumber(modType)
        addOption(modNum, {
            label = TRANSLATE("option.xenon"), description = TRANSLATE("option.disabled"),
            price = 0, modType = modNum, modId = 0, isCurrent = current == 0,
        })
        local result = calculatePrice(getModPriceTable(modNum), parentOption.priceMultiplier[1], parentOption.tax)
        local free   = (currentRaw == 1)
        addOption(modNum, {
            label = TRANSLATE("option.xenon"), description = TRANSLATE("option.enabled"),
            icon = "lvl1.webp", modType = modNum, modId = 1,
            price        = free and 0 or result.price,
            priceWithTax = free and 0 or result.priceWithTax,
            taxAmount    = free and 0 or result.taxAmount,
            isCurrent    = current == 1,
        })

    elseif modType == "11" or modType == "12" or modType == "13"
        or modType == "15" or modType == "16"
    then
        -- Mechanical upgrade levels.
        local modNum  = tonumber(modType)
        local maxMods = GetNumVehicleMods(cacheTune.vehicle, modNum)
        if Config.TuningMaxValues
            and Config.TuningMaxValues[cacheTune.model]
            and Config.TuningMaxValues[cacheTune.model][modNum]
        then
            maxMods = Config.TuningMaxValues[cacheTune.model][modNum]
        end
        for i = 0, maxMods do
            local modId  = i - 1
            local result = calculatePrice(getModPriceTable(modNum), parentOption.priceMultiplier[modId + 2], parentOption.tax)
            local free   = (modId == currentRaw)
            addOption(modNum, {
                label        = (lang["option.level"]):format(modId + 1),
                icon         = ("lvl%s.webp"):format(modId + 1),
                modType      = modNum,
                modId        = modId,
                price        = free and 0 or result.price,
                priceWithTax = free and 0 or result.priceWithTax,
                taxAmount    = free and 0 or result.taxAmount,
                isCurrent    = modId == current,
            })
        end

    elseif modType == "14" then
        -- Horns. -1 is the "no horn" entry, then 0..51.
        do
            local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
            local free   = (currentRaw == -1)
            addOption(modType, {
                label = lang.horns[-1] or "NULL", icon = "horn.webp",
                modType = modType, modId = -1,
                price        = free and 0 or result.price,
                priceWithTax = free and 0 or result.priceWithTax,
                taxAmount    = free and 0 or result.taxAmount,
                isCurrent    = current == -1,
            })
        end
        for i = 0, 51 do
            local hornName = lang.horns[i]
            if hornName then
                local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
                local free   = (i == currentRaw)
                addOption(modType, {
                    label = hornName, icon = "horn.webp", modType = modType, modId = i,
                    price        = free and 0 or result.price,
                    priceWithTax = free and 0 or result.priceWithTax,
                    taxAmount    = free and 0 or result.taxAmount,
                    isCurrent    = i == current,
                })
            end
        end

    elseif modType == "modLivery" then
        local modCount = GetNumVehicleMods(cacheTune.vehicle, 48)
        if modCount > 0 then
            addOption(modType, {
                label = TRANSLATE("option.none"), modType = modType, modId = -1,
                price = 0, isCurrent = current == -1,
            })
            for i = 0, modCount - 1 do
                local label
                if Config.LiveriesUseCustomNames then
                    label = GetLabelText(GetModTextLabel(cacheTune.vehicle, 48, i))
                end
                if not label then
                    label = TRANSLATE("option.livery", i)
                end

                local textLabel = GetModTextLabel(cacheTune.vehicle, 48, i)
                if not (textLabel and isModBlacklisted(textLabel)) then
                    local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
                    local free   = (i == currentRaw)
                    addOption(modType, {
                        label = label, modType = modType, modId = i,
                        price        = free and 0 or result.price,
                        priceWithTax = free and 0 or result.priceWithTax,
                        taxAmount    = free and 0 or result.taxAmount,
                        isCurrent    = i == current,
                    })
                end
            end
        else
            local liveryCount = GetVehicleLiveryCount(cacheTune.vehicle) - 1
            addOption(modType, {
                label = TRANSLATE("option.none"), modType = modType, modId = 0,
                price = 0, isCurrent = current == 0,
            })
            for i = 1, liveryCount do
                local label
                if Config.LiveriesUseCustomNames then
                    label = GetLabelText(GetLiveryName(cacheTune.vehicle, i))
                end
                if not label then label = TRANSLATE("option.livery", i) end
                if label == "NULL" then label = TRANSLATE("option.livery", i) end

                local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
                local free   = (i == currentRaw)
                addOption(modType, {
                    label = label, modType = modType, modId = i,
                    price        = free and 0 or result.price,
                    priceWithTax = free and 0 or result.priceWithTax,
                    taxAmount    = free and 0 or result.taxAmount,
                    isCurrent    = i == current,
                })
            end
        end

    elseif modType == "extras" then
        for i = 0, 20 do
            if DoesExtraExist(cacheTune.vehicle, i) then
                addOption(modType, {
                    label   = TRANSLATE("option.extra_with_id", i),
                    modType = "extra",
                    modId   = i,
                })
            end
        end

    elseif modType == "extra" then
        addOption(modType, {
            label = TRANSLATE("option.extra"), description = TRANSLATE("option.disabled"),
            icon = "lvl0.webp", price = 0, modType = modType,
            extraId = parentOption.modId, modId = false,
            isCurrent = not IsVehicleExtraTurnedOn(cacheTune.vehicle, parentOption.modId),
        })
        addOption(modType, {
            label = TRANSLATE("option.extra"), description = TRANSLATE("option.enabled"),
            icon = "lvl1.webp", price = 0, modType = modType,
            extraId = parentOption.modId, modId = true,
            isCurrent = IsVehicleExtraTurnedOn(cacheTune.vehicle, parentOption.modId),
        })

    elseif Config.UseEngineSwaps and modType == "engineSwap" then
        local currentSwap = getCurrentEngineSwap(cacheTune.vehicle)
        addOption(modType, {
            label = TRANSLATE("option.default"), price = 0, modType = modType,
            modId = cacheTune.vehicleName, isCurrent = not currentSwap,
        })

        -- Build the set of allowed engine sound models for this vehicle.
        local allowed    = {}
        local restricted = false
        for swapVehicle, soundList in pairs(Config.VehiclesSwaps) do
            if GetEntityModel(cacheTune.vehicle) == GetHashKey(swapVehicle) then
                for _, sound in ipairs(soundList) do allowed[sound] = true end
                restricted = true
                break
            end
        end
        if not restricted then
            local byClass = Config.VehiclesSwapsByClass[cacheTune.vehicleClass]
            if byClass then
                for _, sound in ipairs(byClass) do allowed[sound] = true end
                restricted = true
            end
        end

        for _, swap in pairs(Config.EngineSwaps) do
            if (not restricted) or allowed[swap.soundModel] then
                local result   = calculatePrice(swap.price, nil, swap.tax)
                local notOwned = (currentSwap ~= swap.soundModel)
                addOption(modType, {
                    label        = swap.label,
                    modType      = modType,
                    modId        = swap.soundModel,
                    price        = (notOwned and result.price) or 0,
                    priceWithTax = notOwned and swap.soundModel,  -- preserved from source
                    taxAmount    = notOwned and swap.soundModel,  -- preserved from source
                    isCurrent    = currentSwap == swap.soundModel,
                })
            end
        end

    elseif modType == "locator" then
        local hasLocator = vehicleHasLocator(cacheTune.vehicle)
        addOption(modType, {
            label = TRANSLATE("option.locator"), icon = "lvl0.webp", price = 0,
            modType = modType, modId = 0,
            isCurrent = not hasLocator or hasLocator == 0,
        })
        local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier, parentOption.tax)
        local price  = (not hasLocator and result.price) or 0
        addOption(modType, {
            label = TRANSLATE("option.locator"), icon = "lvl1.webp",
            modType = modType, modId = 1,
            price        = price,
            priceWithTax = not hasLocator and price,
            taxAmount    = not hasLocator and price,
            isCurrent    = hasLocator,
        })

    elseif modType == "driftTyres" then
        addOption(modType, {
            label = TRANSLATE("option.drift_tyres"), description = TRANSLATE("option.disabled"),
            icon = "lvl0.webp", price = 0, modType = modType, modId = 0,
            isCurrent = not current or current == 0,
        })
        local result = calculatePrice(getModPriceTable(modType), parentOption.priceMultiplier[1], parentOption.tax)
        local free   = (currentRaw == 1)
        addOption(modType, {
            label = TRANSLATE("option.drift_tyres"), description = TRANSLATE("option.enabled"),
            icon = "lvl1.webp", modType = modType, modId = 1,
            price        = free and 0 or result.price,
            priceWithTax = free and 0 or result.priceWithTax,
            taxAmount    = free and 0 or result.taxAmount,
            isCurrent    = current == 1,
        })

    else
        -- Generic numeric mods (and wheels, which are wheelType-aware).
        local modNum  = tonumber(modType) or modType
        local maxMods = GetNumVehicleMods(cacheTune.vehicle, modNum)
        addOption(modNum, {
            label = TRANSLATE("option.default"), modType = modNum, modId = -1,
            price = 0, isCurrent = current == -1,
        })
        for i = 0, maxMods do
            local textLabel = GetModTextLabel(cacheTune.vehicle, modNum, i)
            if textLabel and not isModBlacklisted(textLabel) then
                local result = calculatePrice(getModPriceTable(modNum), parentOption.priceMultiplier, parentOption.tax)
                local label  = GetLabelText(textLabel)
                if label == "NULL" then
                    label = TRANSLATE("null_replacement." .. getCurrentModId(tostring(modNum), false, true), i)
                end

                -- Wheels price/selection depend on the chosen wheelType.
                local free
                if parentOption.wheelType then
                    free = (i == current and cacheTune.lastProperties.wheels == parentOption.wheelType)
                else
                    free = (i == currentRaw)
                end

                local isCurrent
                if parentOption.wheelType and i == current
                    and cacheTune.currentProperties.wheels == parentOption.wheelType
                then
                    isCurrent = true
                else
                    isCurrent = (not parentOption.wheelType) and i == current
                end

                addOption(modNum, {
                    label        = label,
                    modType      = modNum,
                    modId        = i,
                    price        = free and 0 or result.price,
                    priceWithTax = free and 0 or result.priceWithTax,
                    taxAmount    = free and 0 or result.taxAmount,
                    isCurrent    = isCurrent,
                })
            end
        end
    end

    updateMenu(("mod_%s"):format(modType))
end

--- Re-send a menu's processed options to the NUI.
function updateMenu(menuName)
    local menu = Config.TuningMenu[menuName]
    if not menu then return end
    SendNUIMessage({
        action       = "update",
        menuName     = menuName,
        menuLabel    = menu.label,
        onReturnOpen = menu.onReturnOpen,
        menuOptions  = getOptions(menu),
    })
end

--- Turn a menu's raw options into the trimmed list the NUI consumes,
--- applying visibility filters (whitelist / blacklist / mod-type) and tax.
function getOptions(menu)
    local result = {}

    for _, option in pairs(menu.options) do
        local show = true

        if option.modType and not filterMenuModType(option.modType) then
            show = false
        end

        -- Motorcycles may be restricted to motorcycle wheels (type 6).
        if Config.ForMotorcyclesOnlyMotoWheels and cacheTune.vehicleClass == 8
            and option.modType == 23 and option.wheelType and option.wheelType ~= 6
        then
            show = false
        end

        if option.dependence == false then
            show = false
        end

        -- Per tuning-point whitelist / blacklist rules.
        if cacheTune.tuningId then
            local point = Config.TuningPoints[cacheTune.tuningId]

            local wl = point.whitelist
            if wl then
                if wl.menus and option.selectOpen then
                    show = filterWhitelist("menus", option.selectOpen)
                end
                if wl.parts and option.modType then
                    show = filterWhitelist("parts", option.modType)
                end
                if wl.actions and option.action then
                    show = filterWhitelist("action", option.action)
                end
                if wl.indexedColors and option.type and Config.IndexedColors[option.type] then
                    show = filterWhitelist("indexedColors", option.type)
                end
            end

            local bl = point.blacklist
            if bl then
                if bl.menus and option.selectOpen then
                    show = filterBlacklist("menus", option.selectOpen)
                end
                if bl.parts and option.modType then
                    show = filterBlacklist("parts", option.modType)
                end
                if bl.actions and option.action then
                    show = filterBlacklist("action", option.action)
                end
                if bl.indexedColors and option.type and Config.IndexedColors[option.type] then
                    show = filterBlacklist("indexedColors", option.type)
                end
            end
        end

        -- Resolve tax on-the-fly for options that carry a raw price + tax.
        if option.price and option.tax then
            local priced = calculatePrice(option.price, nil, option.tax)
            option.priceWithTax = priced.priceWithTax
            option.taxAmount    = priced.taxAmount
        end

        local entry = {
            label        = option.label,
            description  = option.description or nil,
            icon         = option.icon,
            selectOpen   = (type(option.selectOpen) == "string" and option.selectOpen) or nil,
            action       = option.action,
            modType      = option.modType or nil,
            colorIcon    = option.colorIcon,
            modId        = option.modId or nil,
            extraId      = option.extraId or nil,
            price        = option.price,
            priceWithTax = option.priceWithTax,
            taxAmount    = option.taxAmount,
            isCurrent    = option.isCurrent or false,
            type         = option.type or nil,
            show         = show,
        }
        result[#result + 1] = entry

        -- An action option reflects whether it is already queued.
        if option.action then
            entry.isCurrent = cacheTune.optionsList[option.action] and true or false
        end
    end

    return result
end

--========================================================================
-- Whitelist / blacklist filters
--========================================================================

-- Maps a filter category to the field name inside whitelist/blacklist tables.
local FILTER_FIELDS = {
    menus         = "menus",
    parts         = "parts",
    action        = "actions",
    indexedColors = "indexedColors",
}

--- True when `key` is whitelisted for the current tuning point.
function filterWhitelist(category, key)
    local field = FILTER_FIELDS[category]
    if not field then return end
    return Config.TuningPoints[cacheTune.tuningId].whitelist[field][key]
end

--- True when `key` is NOT blacklisted for the current tuning point.
function filterBlacklist(category, key)
    local field = FILTER_FIELDS[category]
    if not field then return end
    return not Config.TuningPoints[cacheTune.tuningId].blacklist[field][key]
end

--- Decide whether a given mod type should be offered in the menu.
function filterMenuModType(modType)
    if modType == "modLivery" then
        if GetNumVehicleMods(cacheTune.vehicle, 48) - 1 < 0
            and GetVehicleLiveryCount(cacheTune.vehicle) - 1 < 0
        then
            return false
        end
    elseif modType == "plateIndex" or modType == "color1" or modType == "modType2"
        or modType == "pearlescentColor" or modType == "dashboardColor" or modType == "interiorColor"
    then
        return true
    elseif tonumber(modType) then
        -- All numeric mod types are allowed. The source nested further checks
        -- for ids 17-22 and GetNumVehicleMods inside a dead `else` branch that
        -- the bytecode never reaches, so they are intentionally omitted here.
        return true
    elseif modType == "wheelsStance" then
        if not cacheTune.stanceValues then
            return false
        end
    else
        -- Cycles (class 16) cannot use these tuning categories.
        if cacheTune.vehicleClass == 16
            and (modType == "wheelSize" or modType == "wheelWidth"
                or modType == "driftTyres" or modType == "suspensionHeight")
        then
            return false
        end
    end
    return true
end

--- True if a mod's text label matches a blacklisted (armed) mod name.
function isModBlacklisted(label)
    if Config.DebugModsNames then
        print("[^3DebugModsNames^7] => ", tostring(GetLabelText(label)):upper())
    end
    if not Config.RemoveGunsTuningMods then
        return false
    end
    for _, banned in pairs(Config.BlacklistArmedMods) do
        local haystack = tostring(GetLabelText(label)):upper()
        if haystack:find(banned:upper()) then
            return true
        end
    end
    return false
end

--========================================================================
-- Closing the menu / effects
--========================================================================

--- Close the tuning menu and restore HUD / camera / focus.
function closeTuning()
    PlaySoundFrontend(-1, "BACK", "HUD_FRONTEND_DEFAULT_SOUNDSET", true)
    if isHornActive or isBurnoutActive then
        effectTimer = 0
    end
    Config.Hud.Enable()
    isMenuOpened = false
    removeCameras()
    SetNuiFocus(false, false)
end

--- Spray/paint particle burst in front of the player.
-- @param soundKey  any    key for the installation sound effect
-- @param color     table  { r, g, b } in 0-255
function SprayEffects(soundKey, color)
    local ASSET    = "scr_recartheft"
    local FX_NAME  = "scr_wheel_burnout"
    local ped      = PlayerPedId()
    local forward  = GetEntityForwardVector(ped)
    local coords   = GetEntityCoords(ped) + forward * 0.5 + vector3(0.0, 0.0, -0.5)

    CL.PlayInstallationSoundEffect(soundKey)

    RequestNamedPtfxAsset(ASSET)
    while not HasNamedPtfxAssetLoaded(ASSET) do
        Citizen.Wait(0)
    end

    local heading = GetEntityHeading(ped)
    UseParticleFxAssetNextCall(ASSET)
    SetParticleFxNonLoopedColour(color[1] / 255, color[2] / 255, color[3] / 255)
    SetParticleFxNonLoopedAlpha(1.0)
    StartNetworkedParticleFxNonLoopedAtCoord(
        FX_NAME, coords.x, coords.y, coords.z + 2.0,
        0.0, 0.0, heading, 0.7, 0.0, 0.0, 0.0
    )
    RemoveNamedPtfxAsset(ASSET)
end

--========================================================================
-- Cameras
--========================================================================

-- Orbit angles for the free-look camera (degrees-ish, fed straight to Sin/Cos).
local freeCamYaw   = 0.0
local freeCamPitch = 0.0

--- Create the two scripted cameras used by the tuning view.
function createCamera()
    local ped       = PlayerPedId()
    local vehicle   = GetVehiclePedIsIn(ped, false)
    local vehCoords = GetEntityCoords(vehicle)
    local camCoords = GetOffsetFromEntityInWorldCoords(vehicle, -3.25, 3.5, 0.75)
    local fov       = GetGameplayCamFov()

    cam1 = CreateCamWithParams("DEFAULT_SCRIPTED_CAMERA",
        camCoords.x, camCoords.y, camCoords.z, 0.0, 0.0, 0.0, fov, false, 2)
    SetCamActive(cam1, true)
    PointCamAtCoord(cam1, vehCoords.x, vehCoords.y, vehCoords.z)

    cam2 = CreateCamWithParams("DEFAULT_SCRIPTED_CAMERA",
        camCoords.x, camCoords.y, camCoords.z, 0.0, 0.0, 0.0, GetGameplayCamFov(), false, 2)
    SetCamActive(cam2, false)

    RenderScriptCams(true, true, 450, true, true)
end

--- Switch the focus camera (cam2) to a bone or a computed install position,
--- or (when mode is nil) interpolate back to the default camera (cam1).
-- @param mode            string?  "bone", "direction", or nil to reset
-- @param boneName        string   bone name (bone mode)
-- @param offset          table    offset vector (bone/direction mode)
-- @param pointOffset     table    look-at offset (direction mode)
-- @param direction       any      camera direction (direction mode)
-- @param pointDirection  any      look-at direction (direction mode)
function switchCamera(mode, boneName, offset, pointOffset, direction, pointDirection)
    if not mode then
        if IsCamActive(cam2) then
            PlaySoundFrontend(-1, "Zoom_In", "DLC_HEIST_PLANNING_BOARD_SOUNDS", true)
            SetCamActive(cam1, true)
            SetCamFov(cam2, 50.0)
            SetCamActive(cam2, false)
            SetCamActiveWithInterp(cam1, cam2, 450, true, true)
        end
        return
    end

    local vehCoords = GetEntityCoords(cacheTune.vehicle)
    local lookAt, camPos

    if mode == "bone" then
        local boneIndex = GetEntityBoneIndexByName(cacheTune.vehicle, boneName)
        if boneIndex == -1 then
            return 0
        end
        local bonePos = GetWorldPositionOfEntityBone(cacheTune.vehicle, boneIndex)
        lookAt = bonePos
        local worldOffset = vehCoords - GetOffsetFromEntityInWorldCoords(
            cacheTune.vehicle, offset[1], offset[2], offset[3])
        camPos = {
            x = bonePos.x - worldOffset.x,
            y = bonePos.y - worldOffset.y,
            z = bonePos.z - worldOffset.z,
        }
    else
        lookAt = calculateInstallPosition(cacheTune.vehicle, pointDirection, pointOffset)
        camPos = calculateInstallPosition(cacheTune.vehicle, direction, offset)
    end

    PointCamAtCoord(cam2, lookAt.x, lookAt.y, lookAt.z)
    SetCamCoord(cam2, camPos.x, camPos.y, camPos.z)
    SetCamActive(cam1, false)
    SetCamActiveWithInterp(cam2, cam1, 450, true, true)
    PlaySoundFrontend(-1, "Zoom_In", "DLC_HEIST_PLANNING_BOARD_SOUNDS", true)
end

--- Orbit the free-look camera by a mouse/stick delta and re-aim it.
-- @param delta table { x, y } look delta
function FreeCamNewPosition(delta)
    freeCamYaw   = freeCamYaw - delta.x
    freeCamPitch = freeCamPitch + delta.y
    if freeCamPitch > 89.0 then
        freeCamPitch = 89.0
    elseif freeCamPitch < -89.0 then
        freeCamPitch = -89.0
    end

    local center = cacheTune.coords

    -- Direction on the orbit sphere. (Source wrote each horizontal term as
    -- (a + a) / 2, i.e. plain a; simplified here, bit-identical.)
    local dirX = Cos(freeCamYaw) * Cos(freeCamPitch)
    local dirY = Sin(freeCamYaw) * Cos(freeCamPitch)
    local dirZ = Sin(freeCamPitch)

    -- Probe how far we can pull the camera back before hitting geometry.
    local lookAt = { x = center.x + dirX * 6.0, y = center.y + dirY * 6.0, z = center.z + dirZ * 6.0 }
    local ray = StartShapeTestRay(center.x, center.y, center.z + 0.5,
        lookAt.x, lookAt.y, lookAt.z, -1, PlayerPedId(), 0)
    local _, hit, hitCoords = GetShapeTestResult(ray)

    local distance = 5.0
    if hit then
        local d = Vdist(center.x, center.y, center.z + 0.5, hitCoords)
        if d < 6.0 then
            distance = d
        end
    end

    local camPos = {
        x = center.x + dirX * distance,
        y = center.y + dirY * distance,
        z = center.z + dirZ * distance,
    }

    if IsCamActive(cam1) then
        SetCamCoord(cam1, camPos.x, camPos.y, camPos.z)
        PointCamAtCoord(cam1, center.x, center.y, center.z)
    elseif IsCamActive(cam2) then
        SetCamCoord(cam2, camPos.x, camPos.y, camPos.z)
        PointCamAtCoord(cam2, center.x, center.y, center.z)
    end
end

--- Destroy both cameras and return to gameplay rendering.
function removeCameras()
    DestroyCam(cam1, false)
    SetCamActive(cam1, false)
    cam1 = nil
    SetCamActive(cam2, false)
    DestroyCam(cam2)
    cam2 = nil
    RenderScriptCams(false, true, 450, true, true)
end

--========================================================================
-- Vehicle property helpers
--========================================================================

-- Maps a numeric mod type (as string) to its vehicle-properties field.
local MOD_PROPERTY_KEYS = {
    ["0"]  = "modSpoilers",      ["1"]  = "modFrontBumper",   ["2"]  = "modRearBumper",
    ["3"]  = "modSideSkirt",     ["4"]  = "modExhaust",       ["5"]  = "modFrame",
    ["6"]  = "modGrille",        ["7"]  = "modHood",          ["8"]  = "modFender",
    ["9"]  = "modRightFender",   ["10"] = "modRoof",          ["11"] = "modEngine",
    ["12"] = "modBrakes",        ["13"] = "modTransmission",  ["14"] = "modHorns",
    ["15"] = "modSuspension",    ["16"] = "modArmor",         ["18"] = "modTurbo",
    ["22"] = "modXenon",         ["23"] = "modFrontWheels",   ["24"] = "modBackWheels",
    ["25"] = "modPlateHolder",   ["26"] = "modVanityPlate",   ["27"] = "modTrimA",
    ["28"] = "modOrnaments",     ["29"] = "modDashboard",     ["30"] = "modDial",
    ["31"] = "modDoorSpeaker",   ["32"] = "modSeats",         ["33"] = "modSteeringWheel",
    ["34"] = "modShifterLeavers",["35"] = "modAPlate",        ["36"] = "modSpeakers",
    ["37"] = "modTrunk",         ["38"] = "modHydrolic",      ["39"] = "modEngineBlock",
    ["40"] = "modAirFilter",     ["41"] = "modStruts",        ["42"] = "modArchCover",
    ["43"] = "modAerials",       ["44"] = "modTrimB",         ["45"] = "modTank",
    ["46"] = "modWindows",       ["49"] = "modKit49",
}

--- Resolve the current value (or property key) for a mod type.
-- @param modType    any   numeric-string mod type or a property key
-- @param useLast    bool  read from lastProperties instead of currentProperties
-- @param returnKey  bool  return the resolved property key instead of its value
function getCurrentModId(modType, useLast, returnKey)
    local key = MOD_PROPERTY_KEYS[modType] or modType
    if returnKey then
        return key
    end
    if useLast then
        return cacheTune.lastProperties[key]
    end
    return cacheTune.currentProperties[key]
end

--- Whether a given extra is enabled in the snapshot.
function getCurrentExtraStatus(extraId, useLast)
    local props = useLast and cacheTune.lastProperties or cacheTune.currentProperties
    return props.extras[tostring(extraId)]
end

--- Open the listed doors, or shut every door.
-- @param open   bool    true to open, false to shut all
-- @param doors  table?  door indices to open (open mode)
function setDoorsState(open, doors)
    if open then
        if doors then
            for _, doorIndex in ipairs(doors) do
                SetVehicleDoorOpen(cacheTune.vehicle, doorIndex, false, false)
            end
        end
    else
        for i = 0, GetNumberOfVehicleDoors(cacheTune.vehicle) do
            SetVehicleDoorShut(cacheTune.vehicle, i, false)
        end
    end
end

--- Disable sprint / jump controls unless explicitly allowed.
function deactivateKeys(allowSprint, allowJump)
    if not allowSprint then
        DisableControlAction(0, 21, true)
    end
    if not allowJump then
        DisableControlAction(0, 22, true)
    end
end

--- Compute a world position offset from a vehicle for installing/aiming.
-- @param entity            number  vehicle entity
-- @param side              string  "front", "front-left", "rear-right", ...
-- @param offset            table   { x, y, z } local offset
-- @param engineBackFlag    any?    only used for rear-engine vehicles
-- @param engineBackOffset  table?  offset for rear-engine vehicles
function calculateInstallPosition(entity, side, offset, engineBackFlag, engineBackOffset)
    local modelMin = GetModelDimensions(GetEntityModel(entity))  -- minimum corner
    local pos = { x = 0.0, y = 0.0, z = 0.0 }

    if cacheTune.isEngineOnBack and engineBackFlag and engineBackOffset then
        pos.x = 0.0
        pos.y = modelMin.y + engineBackOffset.y
    elseif side == "front" then
        pos.x = 0.0
        pos.y = math.abs(modelMin.y) + offset.y
    elseif side == "front-left" then
        pos.x = math.abs(modelMin.x) + offset.x
        pos.y = math.abs(modelMin.y) + offset.y
    elseif side == "front-right" then
        pos.x = modelMin.x + offset.x
        pos.y = math.abs(modelMin.y) + offset.y
    elseif side == "rear" then
        pos.x = 0.0
        pos.y = modelMin.y + offset.y
    elseif side == "rear-left" then
        pos.x = math.abs(modelMin.x) + offset.x
        pos.y = modelMin.y + offset.y
    elseif side == "rear-right" then
        pos.x = modelMin.x + offset.x
        pos.y = modelMin.y + offset.y
    else
        if offset.x > 0.0 then
            pos.x = math.abs(modelMin.x) + offset.x
        elseif offset.x < 0.0 then
            pos.x = modelMin.x - offset.x
        end
        if offset.y > 0.0 then
            pos.y = math.abs(modelMin.y) + offset.y
        elseif offset.y < 0.0 then
            pos.y = modelMin.y - offset.y
        end
    end

    pos.z = offset.z
    return GetOffsetFromEntityInWorldCoords(entity, pos.x, pos.y, pos.z)
end

--========================================================================
-- Installation flow (animated part fitting)
--========================================================================

-- Draw a configured marker (Config.Markers.part / .installation) at a point.
local function drawInstallMarker(marker, coords)
    local zOffset = (marker.zOffset or 0.2)
    DrawMarker(marker.id, coords.x, coords.y, coords.z + zOffset,
        0.0, 0.0, 0.0,
        marker.rotation[1], marker.rotation[2], marker.rotation[3],
        marker.size.x, marker.size.y, marker.size.z,
        marker.color.r, marker.color.g, marker.color.b, marker.color.a,
        marker.bobUpAndDown, false, false, marker.rotate, nil, nil, nil)
end

-- Advanced engine install: spawn the stand + part props on the player and play
-- the "carry" animation.
local function grabStandAndPart(option, advConf)
    local coords = GetEntityCoords(PlayerPedId())
    option.getPart = true

    option.prop = CreateObject(advConf.standHash, coords.x, coords.y, coords.z, true, false, true)
    AttachEntityToEntity(option.prop, PlayerPedId(),
        GetPedBoneIndex(PlayerPedId(), advConf.standBone),
        advConf.standOffset[1], advConf.standOffset[2], advConf.standOffset[3],
        advConf.standOffset[4], advConf.standOffset[5], advConf.standOffset[6],
        true, true, false, true, 1, true)

    option.prop2 = CreateObject(advConf.partHash, coords.x, coords.y, coords.z, true, false, true)
    AttachEntityToEntity(option.prop2, option.prop, 0,
        advConf.partOffsetToStand[1], advConf.partOffsetToStand[2], advConf.partOffsetToStand[3],
        advConf.partOffsetToStand[4], advConf.partOffsetToStand[5], advConf.partOffsetToStand[6],
        true, true, false, true, 1, true)

    if advConf.helpUI then
        HelpUI.Open(advConf.helpUI.installEngine or nil)
    end

    loadAnimDict(advConf.standAnimation[1])
    TaskPlayAnim(PlayerPedId(), advConf.standAnimation[1], advConf.standAnimation[2],
        1.5, 1.5, -1, 51, 0, false, false, false)
end

-- Advanced engine install finish: lower the part into place, swap to the real
-- vehicle mod, optionally teleport the player back into the vehicle.
local function finishAdvancedInstall(option, installPos, useTarget)
    HelpUI.Close()
    local playerCoords = GetEntityCoords(PlayerPedId())
    local heading      = GetEntityHeading(cacheTune.vehicle)

    DetachEntity(option.prop)
    FreezeEntityPosition(option.prop, true)
    SetEntityCoords(option.prop, installPos.x, installPos.y, playerCoords.z - 1.1)

    if cacheTune.isEngineOnBack then
        SetEntityHeading(option.prop, heading - 180.0)
        SetEntityHeading(option.prop2, heading)
    else
        SetEntityHeading(option.prop, heading)
        SetEntityHeading(option.prop2, heading - 180.0)
    end

    Citizen.Wait(200)
    local prop2Coords = GetEntityCoords(option.prop2)
    local z = prop2Coords.z

    ClearPedTasks(PlayerPedId())
    SetEntityCollision(option.prop2, false, true)
    FreezeEntityPosition(option.prop2, true)
    DetachEntity(option.prop2)

    if useTarget then
        CL.Target("remove-zone", target.currentId)
    end
    CL.PlayInstallationSoundEffect(option.modType)

    while prop2Coords.z - z < 1.0 do
        z = z - 0.001
        SetEntityCoords(option.prop2, prop2Coords.x, prop2Coords.y, z)
        Citizen.Wait(5)
    end

    if option.prop  then DeleteObject(option.prop)  end
    if option.prop2 then DeleteObject(option.prop2) end

    if Config.TeleportToVehicleAfterInstallForMS then
        local pc = GetEntityCoords(PlayerPedId())
        local ph = GetEntityHeading(PlayerPedId())
        TaskEnterVehicle(PlayerPedId(), cacheTune.vehicle, 1, -1, 2.0, 16)
        updateVehicle(cacheTune.optionsList[option.modType])
        Citizen.Wait(1)
        SetEntityCoords(PlayerPedId(), pc.x, pc.y, pc.z - 0.9)
        SetEntityHeading(PlayerPedId(), ph)
    else
        updateVehicle(cacheTune.optionsList[option.modType])
    end

    option.installedPart = true
    target.currentId = nil
end

-- Advanced jacks/wheels: spawn two stand props on the player's bones.
local function grabJackStands(option, advConf)
    local coords = GetEntityCoords(PlayerPedId())
    option.getPart = true

    option.prop = CreateObject(advConf.standHash, coords.x, coords.y, coords.z, true, false, true)
    AttachEntityToEntity(option.prop, PlayerPedId(),
        GetPedBoneIndex(PlayerPedId(), advConf.standBone),
        advConf.standOffset[1], advConf.standOffset[2], advConf.standOffset[3],
        advConf.standOffset[4], advConf.standOffset[5], advConf.standOffset[6],
        true, true, false, true, 1, true)

    option.prop2 = CreateObject(advConf.standHash, coords.x, coords.y, coords.z, true, false, true)
    AttachEntityToEntity(option.prop2, PlayerPedId(),
        GetPedBoneIndex(PlayerPedId(), advConf.standBone2),
        advConf.standOffset2[1], advConf.standOffset2[2], advConf.standOffset2[3],
        advConf.standOffset2[4], advConf.standOffset2[5], advConf.standOffset2[6],
        true, true, false, true, 1, true)

    if advConf.helpUI then
        HelpUI.Open(advConf.helpUI.installStand or nil)
    end
end

-- Place the jack stands, raise the vehicle and prompt for the next step.
-- @param nextHint  string  helpUI key to open afterwards ("installPart"/"getWheel")
local function installJackStand(option, advConf, nextHint)
    HelpUI.Close()
    loadAnimDict(advConf.standAnimation[1])
    TaskPlayAnim(PlayerPedId(), advConf.standAnimation[1], advConf.standAnimation[2],
        1.5, 1.5, -1, 1, 0, false, false, false)
    if Config.UseProgressBar then
        CL.ProgressBar(TRANSLATE("progressbar.installation_jack"), advConf.time)
    end
    Citizen.Wait(advConf.time)
    if option.prop  then DeleteObject(option.prop)  end
    if option.prop2 then DeleteObject(option.prop2) end
    ClearPedTasks(PlayerPedId())
    carJack("up", advConf)
    option.installedStand = true
    if advConf.helpUI then
        HelpUI.Open(advConf.helpUI[nextHint] or nil)
    end
end

-- Install one jack-mounted part (installation[partIndex]).
local function installJackPart(option, advConf, partIndex, isPart2, useTarget)
    HelpUI.Close()
    local playerCoords = GetEntityCoords(PlayerPedId())
    local vehHeading   = GetEntityHeading(cacheTune.vehicle)
    local inst         = advConf.installation[partIndex]

    if inst.pedDirection == "front" then
        SetEntityHeading(PlayerPedId(), vehHeading - 180.0)
    elseif inst.pedDirection == "rear" then
        SetEntityHeading(PlayerPedId(), vehHeading)
    end

    SetEntityCoordsNoOffset(PlayerPedId(),
        inst.installationPosition.x, inst.installationPosition.y, playerCoords.z)

    loadAnimDict(inst.animation[1])
    TaskPlayAnim(PlayerPedId(), inst.animation[1], inst.animation[2],
        8.0, 8.0, -1, 1, 0, false, false, false)

    local skillFailed = false
    if Config.UseSkillbar then
        CL.Skillbar(function(success) skillFailed = not success end)
    end

    if not skillFailed then
        FreezeEntityPosition(PlayerPedId(), true)
        if Config.UseProgressBar then
            CL.ProgressBar(TRANSLATE("progressbar.installation_part", option.modLabel), inst.time)
        end
        CL.PlayInstallationSoundEffect(option.modType)
        Citizen.Wait(inst.time)
        FreezeEntityPosition(PlayerPedId(), false)
        ClearPedTasks(PlayerPedId())

        if isPart2 then option.installedPart2 = true else option.installedPart = true end

        if advConf.helpUI and not (option.installedPart2 and option.installedPart) then
            HelpUI.Open(advConf.helpUI.installPart or nil)
        end

        if useTarget then
            if isPart2 then
                CL.Target("remove-zone", target.currentId2)
                target.currentId2 = nil
            else
                CL.Target("remove-zone", target.currentId)
                target.currentId = nil
            end
        end
    else
        if advConf.helpUI then HelpUI.Open(advConf.helpUI.installPart or nil) end
        ClearPedTasks(PlayerPedId())
    end
end

-- Advanced wheels: spawn the wheel prop in the player's hand and play the
-- carry animation.
local function getWheelProp(option, advConf, useTarget)
    local coords = GetEntityCoords(PlayerPedId())
    option.getWheel = true

    option.prop = CreateObject(advConf.hash, coords.x, coords.y, coords.z, true, false, true)
    local bone = (advConf.boneAttach and GetPedBoneIndex(PlayerPedId(), advConf.boneAttach))
        or GetPedBoneIndex(PlayerPedId(), 60309)
    local pp = Config.InstallationPartsPropsList[option.modType].propPlacement
    AttachEntityToEntity(option.prop, PlayerPedId(), bone,
        pp[1], pp[2], pp[3], pp[4], pp[5], pp[6], true, true, false, true, 1, true)

    if advConf.animation and advConf.animation[1] and advConf.animation[2]
        and not advConf.startAnimAtInstallation
    then
        loadAnimDict(advConf.animation[1])
        TaskPlayAnim(PlayerPedId(), advConf.animation[1], advConf.animation[2],
            1.5, 1.5, -1, 51, 0, false, false, false)
    end

    if advConf.helpUI then HelpUI.Open(advConf.helpUI.installWheel or nil) end
    if useTarget then CL.Target("remove-zone", target.currentId) target.currentId = nil end
end

-- Install the wheel at `counter` (bolt minigame or skillbar+anim). Returns the
-- possibly-advanced counter.
local function installOneWheel(option, advConf, counter, wheelOrder, useTarget)
    if Config.UseBoltMinigame then
        local ok = exports.ls_bolt_minigame:BoltMinigame(cacheTune.vehicle, wheelOrder[counter], true, true)
        if ok then
            ClearPedTasks(PlayerPedId())
            if option.prop then
                DetachEntity(option.prop)
                DeleteObject(option.prop)
                ClearPedTasks(PlayerPedId())
            end
            option.installedPart[counter] = true
            if counter < cacheTune.wheelsNumber then counter = counter + 1 end
            option.getWheel = false
            option.uninstalledWheel = false
            if useTarget then CL.Target("remove-zone", target.currentId) target.currentId = nil end
        end
        return counter
    end

    local inst = advConf.installation[counter]
    loadAnimDict(inst.animation[1])
    TaskPlayAnim(PlayerPedId(), inst.animation[1], inst.animation[2],
        8.0, 8.0, -1, 1, 0, false, false, false)

    local skillFailed = false
    if Config.UseSkillbar then
        CL.Skillbar(function(success) skillFailed = not success end)
    end

    if not skillFailed then
        HelpUI.Close()
        FreezeEntityPosition(PlayerPedId(), true)
        if Config.UseProgressBar then
            CL.ProgressBar(TRANSLATE("progressbar.installation_part", option.modLabel), inst.time)
        end
        CL.PlayInstallationSoundEffect(option.modType)
        Citizen.Wait(inst.time)
        FreezeEntityPosition(PlayerPedId(), false)
        ClearPedTasks(PlayerPedId())
        if option.prop then
            DetachEntity(option.prop)
            DeleteObject(option.prop)
            ClearPedTasks(PlayerPedId())
        end
        option.installedPart[counter] = true
        if counter < cacheTune.wheelsNumber then counter = counter + 1 end
        option.getWheel = false
        option.uninstalledWheel = false
        if advConf.helpUI then
            for _, done in pairs(option.installedPart) do
                if not done then
                    HelpUI.Open(advConf.helpUI.getWheel or nil)
                    break
                end
            end
        end
        if useTarget then CL.Target("remove-zone", target.currentId) target.currentId = nil end
    else
        ClearPedTasks(PlayerPedId())
    end
    return counter
end

-- True once every wheel slot is installed.
local function allWheelsDone(option)
    if not option.installedPart then return false end
    return option.getPart and option.installedPart[cacheTune.wheelsNumber]
end

-- Regular (non-advanced) part: spawn the part prop in the player's hand and
-- play the carry animation. The prop comes from InstallationPartsPropsList for
-- the option's modType (paint-booth colors have no prop, so nothing spawns).
local function grabRegularPart(option)
    local coords = GetEntityCoords(PlayerPedId())
    option.getPart = true

    local prop = Config.InstallationPartsPropsList[option.modType]
    if not prop then return end

    option.prop = CreateObject(prop.hash, coords.x, coords.y, coords.z, true, false, true)
    local bone = (prop.boneAttach and GetPedBoneIndex(PlayerPedId(), prop.boneAttach))
        or GetPedBoneIndex(PlayerPedId(), 60309)
    local pp = prop.propPlacement
    AttachEntityToEntity(option.prop, PlayerPedId(), bone,
        pp[1], pp[2], pp[3], pp[4], pp[5], pp[6], true, true, false, true, 1, true)

    if prop.animation and prop.animation[1] and prop.animation[2]
        and not prop.startAnimAtInstallation
    then
        loadAnimDict(prop.animation[1])
        TaskPlayAnim(PlayerPedId(), prop.animation[1], prop.animation[2],
            1.5, 1.5, -1, 51, 0, false, false, false)
    end
end

-- Paint/spray visuals for the color mod types during a regular install.
-- When installing in a paint booth (installedInBooth) colors are sprayed with
-- looped particles; otherwise the lighter SprayEffects is used. Non-color mods
-- produce no visual here.
local function applyPaintEffect(option, propModel, installedInBooth)
    local mt = option.modType

    local function particlesOrSpray(color)
        if installedInBooth then
            createPaintParticles(cacheTune.vehicle, mt, color, propModel.installationTime or 3000)
        else
            SprayEffects(mt, color)
        end
    end

    if mt == "color1" then
        if Config.Core == "ESX" then
            particlesOrSpray(cacheTune.currentProperties.customPrimaryColor or { 255, 255, 255 })
        elseif Config.Core == "QB-Core" then
            local c = cacheTune.currentProperties.color1
            if c then
                if type(c) == "table" then particlesOrSpray(c) end
            else
                particlesOrSpray({ 255, 255, 255 })
            end
        end
    elseif mt == "color2" then
        if Config.Core == "ESX" then
            particlesOrSpray(cacheTune.currentProperties.customSecondaryColor or { 255, 255, 255 })
        elseif Config.Core == "QB-Core" then
            local c = cacheTune.currentProperties.color2
            if c then
                if type(c) == "table" then particlesOrSpray(c) end
            else
                particlesOrSpray({ 255, 255, 255 })
            end
        end
    elseif mt == "pearlescentColor" then
        particlesOrSpray({ 255, 255, 255 })
    elseif mt == "wheelColor" then
        SprayEffects(mt, { 255, 255, 255 })
    end
end

-- Regular part install action: play the install animation, optional skillbar,
-- progressbar, paint visuals, then swap to the real mod and clean up. Mirrors
-- finishAdvancedInstall but for parts carried in hand.
local function installRegularPart(option, propModel, installedInBooth, useTarget)
    local skillFailed = false

    if propModel.installationAnimation then
        ClearPedTasksImmediately(PlayerPedId())
        loadAnimDict(propModel.installationAnimation[1])
        TaskPlayAnim(PlayerPedId(), propModel.installationAnimation[1], propModel.installationAnimation[2],
            1.5, 1.5, -1, 1, 0, false, false, false)
        if propModel.installationAnimation[3] and tonumber(propModel.installationAnimation[3]) then
            Citizen.CreateThread(function()
                Citizen.Wait(propModel.installationAnimation[3])
                ClearPedTasks(PlayerPedId())
                ClearPedTasksImmediately(PlayerPedId())
            end)
        end
    end

    if Config.UseSkillbar then
        CL.Skillbar(function(success) skillFailed = not success end)
    end

    if skillFailed then
        ClearPedTasks(PlayerPedId())
        return
    end

    if propModel.installationTime then
        FreezeEntityPosition(PlayerPedId(), true)
        if Config.UseProgressBar then
            local mt = option.modType
            if mt == "color1" or mt == "color2" or mt == "pearlescentColor"
                or mt == "wheelColor" or mt == "dashboardColor" or mt == "interiorColor"
            then
                CL.ProgressBar(TRANSLATE("progressbar.painting", option.label), propModel.installationTime)
            elseif mt == "clean" or mt == "repair" then
                CL.ProgressBar(TRANSLATE("progressbar." .. mt), propModel.installationTime)
            else
                CL.ProgressBar(TRANSLATE("progressbar.installation_part", option.modLabel), propModel.installationTime)
            end
        end
        applyPaintEffect(option, propModel, installedInBooth)
        Citizen.Wait(propModel.installationTime)
    end

    if option.prop then
        DetachEntity(option.prop)
        DeleteObject(option.prop)
        ClearPedTasks(PlayerPedId())
    end
    FreezeEntityPosition(PlayerPedId(), false)

    if Config.TeleportToVehicleAfterInstallForMS then
        local pc = GetEntityCoords(PlayerPedId())
        local ph = GetEntityHeading(PlayerPedId())
        TaskEnterVehicle(PlayerPedId(), cacheTune.vehicle, 1, -1, 2.0, 16)
        updateVehicle(cacheTune.optionsList[option.modType])
        Citizen.Wait(1)
        SetEntityCoords(PlayerPedId(), pc.x, pc.y, pc.z - 0.9)
        SetEntityHeading(PlayerPedId(), ph)
    else
        updateVehicle(cacheTune.optionsList[option.modType])
    end

    setDoorsState(false)
    option.installedPart = true

    if useTarget then
        CL.Target("remove-zone", target.currentId)
        target.currentId = nil
    end
end

--- Apply every queued mod. If the tuning point has no installation points
--- configured the mods are applied instantly; otherwise the player exits the
--- vehicle and an animated "install each part" sequence plays.
function installationParts()
    if not cacheTune.optionsList then return end
    if not cacheTune.tuningId then return end

    local installPoints = Config.InstallationPartsPoints[cacheTune.tuningId]

    -- No installation points -> apply everything immediately, no animation.
    if not installPoints then
        for _, option in pairs(cacheTune.optionsList) do
            if option.modType then
                updateVehicle(cacheTune.optionsList[option.modType])
            end
        end

        if Config.Core == "ESX" then
            ESX.Game.SetVehicleProperties(cacheTune.vehicle, cacheTune.currentProperties)
        elseif Config.Core == "QB-Core" then
            QBCore.Functions.SetVehicleProperties(cacheTune.vehicle, cacheTune.currentProperties)
        end

        Entity(cacheTune.vehicle).state:set(
            Config.VehiclePropertiesStateBag or "VehicleProperties",
            cacheTune.currentProperties, true)
        TriggerServerEvent("zyra_tuning:updateVehicle", cacheTune)
        FreezeEntityPosition(cacheTune.vehicle, false)
        Entity(cacheTune.vehicle).state:set("tuningVehicle", false, true)
        Citizen.Wait(1000)
        cacheTune = {}
        return
    end

    -- Animated installation: announce parts, restore base props, exit vehicle.
    local partsLeft = 0
    for _, option in pairs(cacheTune.optionsList) do
        SendNUIMessage({
            action   = "updateInstallation",
            status   = "add",
            modType  = option.modType,
            modLabel = option.modLabel,
            label    = option.label,
        })
        partsLeft = partsLeft + 1
    end

    if Config.Core == "ESX" then
        ESX.Game.SetVehicleProperties(cacheTune.vehicle, cacheTune.lastProperties)
    elseif Config.Core == "QB-Core" then
        QBCore.Functions.SetVehicleProperties(cacheTune.vehicle, cacheTune.lastProperties)
    end
    Entity(cacheTune.vehicle).state:set(
        Config.VehiclePropertiesStateBag or "VehicleProperties",
        cacheTune.lastProperties, true)

    Wait(200)
    if not cacheTune.lastProperties.customPrimaryColor then
        ClearVehicleCustomPrimaryColour(cacheTune.vehicle)
    end
    if not cacheTune.lastProperties.customSecondaryColor then
        ClearVehicleCustomSecondaryColour(cacheTune.vehicle)
    end
    if cacheTune.lastProperties.windowTint ~= cacheTune.currentProperties.windowTint then
        if cacheTune.lastProperties.windowTint == -1 then
            cacheTune.lastProperties.windowTint = 0
        end
        SetVehicleWindowTint(cacheTune.vehicle, cacheTune.lastProperties.windowTint)
    end
    if cacheTune.dirtyLevel then
        SetVehicleDirtLevel(cacheTune.vehicle, cacheTune.dirtyLevel)
    end
    Wait(300)

    SendNUIMessage({ action = "openInstallation", partsLeft = partsLeft })
    TaskLeaveVehicle(PlayerPedId(), cacheTune.vehicle, 0)

    for _, option in pairs(cacheTune.optionsList) do
        if option.modType then
            local lang = Config.Translate[Config.Language]

            SendNUIMessage({ action = "updateInstallation", status = "current", modType = option.modType })

            -- Resolve where this part is picked up / installed.
            local pointCoords = Config.InstallationPartsPoints[cacheTune.tuningId][option.modType]
            if type(pointCoords) == "table" then
                pointCoords = Config.InstallationPartsPoints[cacheTune.tuningId][option.modType][cacheTune.pointId]
            end

            -- Prop config for the (regular) manual part install.
            local propModel        = Config.InstallationPartsPropsList[option.modType]
            local installedSomething = false

            -- Paint booth: colors use the booth prop instead of a carried part.
            if Config.TuningPoints[cacheTune.tuningId].isPaintBooth
                and Config.InstallationPartsPropsList.paint_booth
                and (option.modType == "color1" or option.modType == "color2"
                    or option.modType == "pearlescentColor")
            then
                propModel = Config.InstallationPartsPropsList.paint_booth
                installedSomething = true
                option.getPart = true
            end

            local advConf       = Config.AdvancedInstallationsProps[option.modType]
            local advancedClass = Config.ClassesOfVehiclesWithAdvancedInstallations[cacheTune.vehicleClass]

            local useAdvancedEngine = advancedClass and (
                (option.modType == 11 and Config.UseAdvancedEngineInstallation)
                or (option.modType == "engineSwap" and Config.UseAdvancedEngineSwapInstallation))
            local useAdvancedJacks = advancedClass and (
                (option.modType == 12 and Config.UseAdvancedBrakesInstallation)
                or (option.modType == 15 and Config.UseAdvancedSuspensionInstallation)
                or (option.modType == 13 and Config.UseAdvancedTransmissionInstallation))
            local useAdvancedWheels = advancedClass
                and option.modType == 23 and Config.UseAdvancedWheelsInstallation

            if useAdvancedEngine then
                local installOffset = (advConf.installationOffsetsByModel
                    and advConf.installationOffsetsByModel[cacheTune.model])
                    or advConf.installationOffset
                local backOffset = (advConf.installationOffsetsBackEngineByModel
                    and advConf.installationOffsetsBackEngineByModel[cacheTune.model])
                    or advConf.installationOffsetBackEngine
                local installPos = calculateInstallPosition(cacheTune.vehicle,
                    advConf.installationPointDirection, installOffset,
                    advConf.installationPointDirectionBackEngine, backOffset)

                setDoorsState(true, advConf.openDoors)

                if Config.UseTargetForPartInstallation then
                    if advConf.helpUI then HelpUI.Open(advConf.helpUI.getStand or nil) end
                    while true do
                        if option.getPart and option.installedPart then break end
                        if not pointCoords then HelpUI.Close() break end
                        if not advConf then HelpUI.Close() break end

                        if not option.getPart then
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords = pointCoords,
                                    label  = lang["target.get_stand"].label,
                                    icon   = lang["target.get_stand"].icon,
                                }, function()
                                    grabStandAndPart(option, advConf)
                                    CL.Target("remove-zone", target.currentId)
                                    target.currentId = nil
                                end)
                            end
                        elseif not option.installedPart then
                            deactivateKeys(advConf.allowPlayerRun, advConf.allowPlayerJump)
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords         = installPos,
                                    vehicleHeading = GetEntityHeading(cacheTune.vehicle),
                                    label          = lang["target.install_stand"].label,
                                    icon           = lang["target.install_stand"].icon,
                                }, function()
                                    finishAdvancedInstall(option, installPos, true)
                                end)
                            end
                        end
                        Citizen.Wait(1)
                    end
                else
                    if advConf.helpUI then HelpUI.Open(advConf.helpUI.getStand or nil) end
                    while true do
                        if option.getPart and option.installedPart then break end
                        if not pointCoords then HelpUI.Close() break end
                        if not advConf then HelpUI.Close() break end

                        local playerCoords = GetEntityCoords(PlayerPedId())
                        if not option.getPart then
                            local dist = #(playerCoords - pointCoords)
                            if dist < Config.Markers.part.distanceToSee then
                                if dist < Config.Markers.part.distanceToAccess and IsControlJustPressed(0, 38) then
                                    grabStandAndPart(option, advConf)
                                end
                                drawInstallMarker(Config.Markers.part, pointCoords)
                            end
                        elseif not option.installedPart then
                            deactivateKeys(advConf.allowPlayerRun, advConf.allowPlayerJump)
                            local dist = #(playerCoords - installPos)
                            if dist < Config.Markers.installation.distanceToSee then
                                if dist < Config.Markers.installation.distanceToAccess and IsControlJustPressed(0, 38) then
                                    finishAdvancedInstall(option, installPos, false)
                                end
                                drawInstallMarker(Config.Markers.installation, installPos)
                            end
                        end
                        Citizen.Wait(1)
                    end
                end

            elseif useAdvancedJacks then
                local standOffset = (advConf.standInstallationOffsetByModel
                    and advConf.standInstallationOffsetByModel[cacheTune.model])
                    or advConf.standInstallationOffset
                local standInstallPos = calculateInstallPosition(cacheTune.vehicle,
                    advConf.standInstallationPointDirection, standOffset)

                for _, inst in pairs(advConf.installation) do
                    local off = (inst.offsetByModel and inst.offsetByModel[cacheTune.model]) or inst.offset
                    inst.installationPosition = calculateInstallPosition(cacheTune.vehicle, inst.pointDirection, off)
                end

                setDoorsState(true, advConf.openDoors)
                local standInstallStarted = false

                if Config.UseTargetForPartInstallation then
                    if advConf.helpUI then HelpUI.Open(advConf.helpUI.getStand or nil) end
                    while true do
                        if option.getPart and option.installedPart
                            and (not advConf.installation[2] or option.installedPart2) then break end
                        if not pointCoords then HelpUI.Close() break end
                        if not advConf then HelpUI.Close() break end

                        if not option.getPart then
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords = pointCoords,
                                    label  = lang["target.get_jacks"].label,
                                    icon   = lang["target.get_jacks"].icon,
                                }, function()
                                    grabJackStands(option, advConf)
                                    CL.Target("remove-zone", target.currentId)
                                    target.currentId = nil
                                end)
                            end
                        elseif not option.installedStand then
                            deactivateKeys(Config.AllowRunWithJacks, Config.AllowJumpWithJacks)
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords         = vec(standInstallPos.x, standInstallPos.y, standInstallPos.z),
                                    vehicleHeading = GetEntityHeading(cacheTune.vehicle),
                                    label          = lang["target.install_jacks"].label,
                                    icon           = lang["target.install_jacks"].icon,
                                }, function()
                                    if not standInstallStarted then
                                        standInstallStarted = true
                                        installJackStand(option, advConf, "installPart")
                                        CL.Target("remove-zone", target.currentId)
                                        target.currentId = nil
                                    end
                                end)
                            end
                        else
                            if advConf.installation[1] and not option.installedPart and not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords         = vec(advConf.installation[1].installationPosition.x,
                                                         advConf.installation[1].installationPosition.y,
                                                         advConf.installation[1].installationPosition.z),
                                    vehicleHeading = GetEntityHeading(cacheTune.vehicle),
                                    label          = lang["target.install_part"].label,
                                    icon           = lang["target.install_part"].icon,
                                }, function()
                                    installJackPart(option, advConf, 1, false, true)
                                end)
                            end
                            if advConf.installation[2] and not option.installedPart2 and not target.currentId2 then
                                target.currentId2 = CL.Target("part", {
                                    coords         = vec(advConf.installation[2].installationPosition.x,
                                                         advConf.installation[2].installationPosition.y,
                                                         advConf.installation[2].installationPosition.z),
                                    vehicleHeading = GetEntityHeading(cacheTune.vehicle),
                                    label          = lang["target.install_part"].label,
                                    icon           = lang["target.install_part"].icon,
                                }, function()
                                    installJackPart(option, advConf, 2, true, true)
                                end)
                            end
                        end
                        Citizen.Wait(1)
                    end
                else
                    if advConf.helpUI then HelpUI.Open(advConf.helpUI.getStand or nil) end
                    while true do
                        if option.getPart and option.installedPart
                            and (not advConf.installation[2] or option.installedPart2) then break end
                        if not pointCoords then HelpUI.Close() break end
                        if not advConf then HelpUI.Close() break end

                        local playerCoords = GetEntityCoords(PlayerPedId())
                        if not option.getPart then
                            local dist = #(playerCoords - pointCoords)
                            if dist < Config.Markers.part.distanceToSee then
                                if dist < Config.Markers.part.distanceToAccess and IsControlJustPressed(0, 38) then
                                    grabJackStands(option, advConf)
                                end
                                drawInstallMarker(Config.Markers.part, pointCoords)
                            end
                        elseif not option.installedStand then
                            deactivateKeys(Config.AllowRunWithJacks, Config.AllowJumpWithJacks)
                            local dist = #(playerCoords - standInstallPos)
                            if dist < Config.Markers.installation.distanceToSee then
                                if dist < Config.Markers.installation.distanceToAccess
                                    and IsControlJustPressed(0, 38) and not standInstallStarted
                                then
                                    standInstallStarted = true
                                    installJackStand(option, advConf, "installPart")
                                end
                                drawInstallMarker(Config.Markers.installation, standInstallPos)
                            end
                        else
                            if advConf.installation[1] and not option.installedPart then
                                local dist = #(playerCoords - advConf.installation[1].installationPosition)
                                if dist < Config.Markers.installation.distanceToSee then
                                    if dist < Config.Markers.installation.distanceToAccess and IsControlJustPressed(0, 38) then
                                        installJackPart(option, advConf, 1, false, false)
                                    end
                                    drawInstallMarker(Config.Markers.installation, advConf.installation[1].installationPosition)
                                end
                            end
                            if advConf.installation[2] and not option.installedPart2 then
                                local dist = #(playerCoords - advConf.installation[2].installationPosition)
                                if dist < Config.Markers.installation.distanceToSee then
                                    if dist < Config.Markers.installation.distanceToAccess and IsControlJustPressed(0, 38) then
                                        installJackPart(option, advConf, 2, true, false)
                                    end
                                    drawInstallMarker(Config.Markers.installation, advConf.installation[2].installationPosition)
                                end
                            end
                        end
                        Citizen.Wait(1)
                    end
                end

                HelpUI.Close()
                carJack("down")
                if Config.TeleportToVehicleAfterInstallForMS then
                    local pc = GetEntityCoords(PlayerPedId())
                    local ph = GetEntityHeading(PlayerPedId())
                    TaskEnterVehicle(PlayerPedId(), cacheTune.vehicle, 1, -1, 2.0, 16)
                    updateVehicle(cacheTune.optionsList[option.modType])
                    Citizen.Wait(1)
                    SetEntityCoords(PlayerPedId(), pc.x, pc.y, pc.z - 0.9)
                    SetEntityHeading(PlayerPedId(), ph)
                else
                    updateVehicle(cacheTune.optionsList[option.modType])
                end

            elseif useAdvancedWheels then
                local standOffset = (advConf.standInstallationOffsetByModel
                    and advConf.standInstallationOffsetByModel[cacheTune.model])
                    or advConf.standInstallationOffset
                local standInstallPos = calculateInstallPosition(cacheTune.vehicle,
                    advConf.standInstallationPointDirection, standOffset)

                -- Each wheel's world install position comes from a vehicle bone.
                for _, inst in pairs(advConf.installation) do
                    local boneIndex = GetEntityBoneIndexByName(cacheTune.vehicle, inst.bone)
                    local bonePos   = GetWorldPositionOfEntityBone(cacheTune.vehicle, boneIndex)
                    inst.installationPosition = vec(bonePos.x, bonePos.y, bonePos.z)
                end

                setDoorsState(true, advConf.openDoors)

                -- Order in which wheels are (un)bolted, and the per-wheel flags.
                local wheelOrder = { 0, 2, 1, 3 }
                local counter    = 1
                option.installedPart = {}
                if Config.UseBoltMinigame then
                    cacheTune.wheelsNumber = 4
                end
                if cacheTune.wheelsNumber == 6 then
                    for i = 1, 6 do option.installedPart[i] = false end
                else
                    for i = 1, 4 do option.installedPart[i] = false end
                end

                local standInstallStarted = false

                if Config.UseTargetForPartInstallation then
                    if advConf.helpUI then HelpUI.Open(advConf.helpUI.getStand or nil) end
                    while true do
                        if allWheelsDone(option) then break end
                        if not pointCoords then HelpUI.Close() break end

                        if not option.getPart then
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords = pointCoords,
                                    label  = lang["target.get_jacks"].label,
                                    icon   = lang["target.get_jacks"].icon,
                                }, function()
                                    grabJackStands(option, advConf)
                                    CL.Target("remove-zone", target.currentId)
                                    target.currentId = nil
                                end)
                            end
                        elseif not option.installedStand then
                            deactivateKeys(Config.AllowRunWithJacks, Config.AllowJumpWithJacks)
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords         = vec(standInstallPos.x, standInstallPos.y, standInstallPos.z),
                                    vehicleHeading = GetEntityHeading(cacheTune.vehicle),
                                    label          = lang["target.install_jacks"].label,
                                    icon           = lang["target.install_jacks"].icon,
                                }, function()
                                    if not standInstallStarted then
                                        standInstallStarted = true
                                        installJackStand(option, advConf, "getWheel")
                                        CL.Target("remove-zone", target.currentId)
                                        target.currentId = nil
                                    end
                                end)
                            end
                        elseif Config.UseBoltMinigame and not option.uninstalledWheel then
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords         = advConf.installation[counter].installationPosition,
                                    vehicleHeading = GetEntityHeading(cacheTune.vehicle),
                                    label          = lang["target.uninstall_part"].label,
                                    icon           = lang["target.uninstall_part"].icon,
                                }, function()
                                    local ok = exports.ls_bolt_minigame:BoltMinigame(cacheTune.vehicle, wheelOrder[counter], false, true)
                                    if ok then
                                        option.uninstalledWheel = true
                                        CL.Target("remove-zone", target.currentId)
                                        target.currentId = nil
                                    end
                                end)
                            end
                        elseif not option.getWheel then
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords = pointCoords,
                                    label  = lang["target.get_part"].label,
                                    icon   = lang["target.get_part"].icon,
                                }, function()
                                    getWheelProp(option, advConf, true)
                                    CL.Target("remove-zone", target.currentId)
                                    target.currentId = nil
                                end)
                            end
                        else
                            if counter <= cacheTune.wheelsNumber and advConf.installation[counter]
                                and option.installedPart[counter] == false and option.getWheel
                            then
                                deactivateKeys(advConf.allowPlayerRun, advConf.allowPlayerJump)
                                if not target.currentId then
                                    target.currentId = CL.Target("part", {
                                        coords         = advConf.installation[counter].installationPosition,
                                        vehicleHeading = GetEntityHeading(cacheTune.vehicle),
                                        label          = lang["target.install_part"].label,
                                        icon           = lang["target.install_part"].icon,
                                    }, function()
                                        counter = installOneWheel(option, advConf, counter, wheelOrder, true)
                                    end)
                                end
                            end
                        end
                        Citizen.Wait(1)
                    end
                else
                    if advConf.helpUI then HelpUI.Open(advConf.helpUI.getStand or nil) end
                    while true do
                        if allWheelsDone(option) then break end
                        if not pointCoords then HelpUI.Close() break end

                        local playerCoords = GetEntityCoords(PlayerPedId())
                        if not option.getPart then
                            local dist = #(playerCoords - pointCoords)
                            if dist < Config.Markers.part.distanceToSee then
                                if dist < Config.Markers.part.distanceToAccess and IsControlJustPressed(0, 38) then
                                    grabJackStands(option, advConf)
                                end
                                drawInstallMarker(Config.Markers.part, pointCoords)
                            end
                        elseif not option.installedStand then
                            deactivateKeys(Config.AllowRunWithJacks, Config.AllowJumpWithJacks)
                            local dist = #(playerCoords - standInstallPos)
                            if dist < Config.Markers.installation.distanceToSee then
                                if dist < Config.Markers.installation.distanceToAccess
                                    and IsControlJustPressed(0, 38) and not standInstallStarted
                                then
                                    standInstallStarted = true
                                    installJackStand(option, advConf, "getWheel")
                                end
                                drawInstallMarker(Config.Markers.installation, standInstallPos)
                            end
                        elseif Config.UseBoltMinigame and not option.uninstalledWheel then
                            local pos  = advConf.installation[counter].installationPosition
                            local dist = #(playerCoords - pos)
                            if dist < Config.Markers.installation.distanceToSee then
                                if dist < Config.Markers.installation.distanceToAccess and IsControlJustPressed(0, 38) then
                                    local ok = exports.ls_bolt_minigame:BoltMinigame(cacheTune.vehicle, wheelOrder[counter], false, true)
                                    if ok then option.uninstalledWheel = true end
                                end
                                drawInstallMarker(Config.Markers.installation, pos)
                            end
                        elseif not option.getWheel then
                            local dist = #(playerCoords - pointCoords)
                            if dist < Config.Markers.part.distanceToSee then
                                if dist < Config.Markers.part.distanceToAccess and IsControlJustPressed(0, 38) then
                                    getWheelProp(option, advConf, false)
                                end
                                drawInstallMarker(Config.Markers.part, pointCoords)
                            end
                        else
                            if counter <= cacheTune.wheelsNumber and advConf.installation[counter]
                                and option.installedPart[counter] == false and option.getWheel
                            then
                                deactivateKeys(advConf.allowPlayerRun, advConf.allowPlayerJump)
                                local pos  = advConf.installation[counter].installationPosition
                                local dist = #(playerCoords - pos)
                                if dist < Config.Markers.installation.distanceToSee then
                                    if dist < Config.Markers.installation.distanceToAccess and IsControlJustPressed(0, 38) then
                                        counter = installOneWheel(option, advConf, counter, wheelOrder, false)
                                    end
                                    drawInstallMarker(Config.Markers.installation, pos)
                                end
                            end
                        end
                        Citizen.Wait(1)
                    end
                end

                HelpUI.Close()
                carJack("down")
                if Config.TeleportToVehicleAfterInstallForMS then
                    local pc = GetEntityCoords(PlayerPedId())
                    local ph = GetEntityHeading(PlayerPedId())
                    TaskEnterVehicle(PlayerPedId(), cacheTune.vehicle, 1, -1, 2.0, 16)
                    updateVehicle(cacheTune.optionsList[option.modType])
                    Citizen.Wait(1)
                    SetEntityCoords(PlayerPedId(), pc.x, pc.y, pc.z - 0.9)
                    SetEntityHeading(PlayerPedId(), ph)
                else
                    updateVehicle(cacheTune.optionsList[option.modType])
                end

            elseif propModel then
                -- Regular manual install: walk to the pickup point, grab the
                -- part prop, carry it to the install point and fit it. Colors in
                -- a paint booth (installedSomething) install at the point itself.
                local installPos
                if installedSomething then
                    installPos = pointCoords
                else
                    local installOffset = (propModel.installationOffsetsByModel
                        and propModel.installationOffsetsByModel[cacheTune.model])
                        or propModel.installationOffset
                    local backOffset = (propModel.installationOffsetsBackEngineByModel
                        and propModel.installationOffsetsBackEngineByModel[cacheTune.model])
                        or propModel.installationOffsetBackEngine
                    installPos = calculateInstallPosition(cacheTune.vehicle,
                        propModel.installationPointDirection, installOffset,
                        propModel.installationPointDirectionBackEngine, backOffset)
                end

                setDoorsState(true, propModel.openDoors)

                if Config.UseTargetForPartInstallation then
                    while true do
                        if option.getPart and option.installedPart then break end

                        if not option.getPart then
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords = pointCoords,
                                    label  = lang["target.get_part"].label,
                                    icon   = lang["target.get_part"].icon,
                                }, function()
                                    grabRegularPart(option)
                                    CL.Target("remove-zone", target.currentId)
                                    target.currentId = nil
                                end)
                            end
                        elseif not option.installedPart then
                            deactivateKeys(propModel.allowPlayerRun, propModel.allowPlayerJump)
                            if not target.currentId then
                                target.currentId = CL.Target("part", {
                                    coords         = installPos,
                                    vehicleHeading = GetEntityHeading(cacheTune.vehicle),
                                    label          = lang["target.install_part"].label,
                                    icon           = lang["target.install_part"].icon,
                                }, function()
                                    installRegularPart(option, propModel, installedSomething, true)
                                end)
                            end
                        end
                        Citizen.Wait(1)
                    end
                else
                    while true do
                        if option.getPart and option.installedPart then
                            HelpUI.Close()
                            break
                        end

                        local playerCoords = GetEntityCoords(PlayerPedId())
                        if not option.getPart then
                            local dist = #(playerCoords - pointCoords)
                            if dist < Config.Markers.part.distanceToSee then
                                drawInstallMarker(Config.Markers.part, pointCoords)
                            end
                            if dist < (Config.Markers.part.distanceToAccess * 2.0) then
                                HelpUI.Open("[E] Cojer pieza")
                                if dist < Config.Markers.part.distanceToAccess and IsControlJustPressed(0, 38) then
                                    grabRegularPart(option)
                                    HelpUI.Close()
                                end
                            else
                                if currentHelpText == "[E] Cojer pieza" then
                                    HelpUI.Close()
                                end
                            end
                        elseif not option.installedPart then
                            deactivateKeys(propModel.allowPlayerRun, propModel.allowPlayerJump)
                            local dist = #(playerCoords - installPos)
                            if dist < Config.Markers.installation.distanceToSee then
                                drawInstallMarker(Config.Markers.installation, installPos)
                            end
                            if dist < (Config.Markers.installation.distanceToAccess * 2.0) then
                                HelpUI.Open("[E] Instalar pieza")
                                if dist < Config.Markers.installation.distanceToAccess and IsControlJustPressed(0, 38) then
                                    installRegularPart(option, propModel, installedSomething, false)
                                    HelpUI.Close()
                                end
                            else
                                if currentHelpText == "[E] Instalar pieza" then
                                    HelpUI.Close()
                                end
                            end
                        end
                        Citizen.Wait(1)
                    end
                    HelpUI.Close()
                end

            else
                -- No prop and not advanced: apply the mod directly (still honors
                -- the post-install teleport option).
                if cacheTune.optionsList[option.modType] then
                    if Config.TeleportToVehicleAfterInstallForMS then
                        local pc = GetEntityCoords(PlayerPedId())
                        local ph = GetEntityHeading(PlayerPedId())
                        TaskEnterVehicle(PlayerPedId(), cacheTune.vehicle, 1, -1, 2.0, 16)
                        updateVehicle(cacheTune.optionsList[option.modType])
                        Citizen.Wait(1)
                        SetEntityCoords(PlayerPedId(), pc.x, pc.y, pc.z - 0.9)
                        SetEntityHeading(PlayerPedId(), ph)
                    else
                        updateVehicle(cacheTune.optionsList[option.modType])
                    end
                end
            end

            SendNUIMessage({
                action  = "updateInstallation",
                status  = "installed",
                modType = option.modType,
            })
            setDoorsState(false)
        end
    end

    -- All parts done: close the UI, re-enter, persist and broadcast props.
    SendNUIMessage({ action = "closeInstallation" })
    Citizen.Wait(200)

    if Config.TeleportToVehicleAfterFullInstallation then
        TaskEnterVehicle(PlayerPedId(), cacheTune.vehicle, 1, -1, 2.0, 16)
    end

    if Config.Core == "ESX" then
        ESX.Game.SetVehicleProperties(cacheTune.vehicle, cacheTune.currentProperties)
    elseif Config.Core == "QB-Core" then
        QBCore.Functions.SetVehicleProperties(cacheTune.vehicle, cacheTune.currentProperties)
    end

    Entity(cacheTune.vehicle).state:set(
        Config.VehiclePropertiesStateBag or "VehicleProperties",
        cacheTune.currentProperties, true)
    TriggerServerEvent("zyra_tuning:updateVehicle", cacheTune)
    Citizen.Wait(200)
    FreezeEntityPosition(cacheTune.vehicle, false)
    Entity(cacheTune.vehicle).state:set("tuningVehicle", false, true)
    Citizen.Wait(1000)
    cacheTune = {}
end

--========================================================================
-- Paint booth + car jacks
--========================================================================

--- Tell the server to spawn paint-booth particles on a vehicle.
-- @param entity  number  vehicle entity
-- @param _       any     (unused)
-- @param color   any     paint color
-- @param time    number  effect duration
function createPaintParticles(entity, _, color, time)
    TriggerServerEvent("zyra_tuning:sv:paintBooth", {
        tuningId = cacheTune.tuningId,
        pointId  = cacheTune.pointId,
        coords   = GetEntityCoords(entity),
        entity   = NetworkGetNetworkIdFromEntity(entity),
        color    = color,
        time     = time,
    })
end

-- Paint booth: spawn looped colored steam at the configured points for a while.
RegisterNetEvent("zyra_tuning:cl:paintBooth", function(data)
    local playerCoords = GetEntityCoords(PlayerPedId())
    local entity = data.entity and NetworkGetEntityFromNetworkId(data.entity)

    if not (data.tuningId and data.pointId and data.coords and entity) then return end
    if not DoesEntityExist(entity) then return end
    if #(playerCoords - data.coords) >= 60.0 then return end

    local boothSettings = Config.TuningPoints[data.tuningId].paintBoothSettings
    if not boothSettings then return end
    local settings = boothSettings[data.pointId]
    if not settings then return end

    Citizen.CreateThread(function()
        local DICT, FX = "core", "ent_amb_steam"

        local function spawnSteamParticle(entityOffset, atCoord, rotation, scale)
            RequestNamedPtfxAsset(DICT)
            while not HasNamedPtfxAssetLoaded(DICT) do
                Citizen.Wait(0)
            end
            UseParticleFxAsset(DICT)

            local fx
            if entityOffset then
                fx = StartParticleFxLoopedOnEntity(FX, entity,
                    entityOffset.x, entityOffset.y, entityOffset.z,
                    rotation.x, rotation.y, rotation.z, scale, 0.0, 0.0, 0.0)
            elseif atCoord then
                fx = StartParticleFxLoopedAtCoord(FX,
                    atCoord.x, atCoord.y, atCoord.z,
                    rotation.x, rotation.y, rotation.z, scale, 0.0, 0.0, 0.0)
            else
                return
            end
            SetParticleFxLoopedAlpha(fx, 100.0)
            SetParticleFxLoopedColour(fx,
                data.color[1] / 255.0, data.color[2] / 255.0, data.color[3] / 255.0)
            return fx
        end

        local activeFx = {}
        for i = 1, 4 do
            local s = settings[i]
            if s and (s.offset or s.coords) and s.rotation then
                table.insert(activeFx, spawnSteamParticle(s.offset, s.coords, s.rotation, s.scale))
            end
        end

        Citizen.Wait(data.time)
        for _, fx in ipairs(activeFx) do
            StopParticleFxLooped(fx, 0)
        end
    end)
end)

-- Car-jack state (4 corner jack props + the vehicle's resting position).
local jackProps      = {}
local jackBaseCoords = nil
local jackZ          = nil

--- Raise ("up") or lower ("down") the vehicle on four corner jacks.
-- @param direction  string  "up" or "down"
-- @param advConf    table   advanced-install config (provides standHash)
function carJack(direction, advConf)
    if direction == "up" then
        local playerCoords = GetEntityCoords(PlayerPedId())
        jackBaseCoords = GetEntityCoords(cacheTune.vehicle)
        jackZ          = jackBaseCoords.z
        local heading  = GetEntityHeading(cacheTune.vehicle)

        jackProps = {
            CreateObject(advConf.standHash, jackBaseCoords.x, jackBaseCoords.y, jackBaseCoords.z, true, true, false),
            CreateObject(advConf.standHash, jackBaseCoords.x, jackBaseCoords.y, jackBaseCoords.z, true, true, false),
            CreateObject(advConf.standHash, jackBaseCoords.x, jackBaseCoords.y, jackBaseCoords.z, true, true, false),
            CreateObject(advConf.standHash, jackBaseCoords.x, jackBaseCoords.y, jackBaseCoords.z, true, true, false),
        }

        CL.PlayInstallationSoundEffect("carJacks")

        -- Place a jack at each corner, on the ground under the player.
        local corners = {
            GetOffsetFromEntityInWorldCoords(cacheTune.vehicle, 0.5, 1.0, 0.0),
            GetOffsetFromEntityInWorldCoords(cacheTune.vehicle, -0.5, 1.0, 0.0),
            GetOffsetFromEntityInWorldCoords(cacheTune.vehicle, 0.5, -1.0, -0.0),
            GetOffsetFromEntityInWorldCoords(cacheTune.vehicle, -0.5, -1.0, 0.0),
        }
        for i = 1, 4 do
            FreezeEntityPosition(jackProps[i], true)
            SetEntityHeading(jackProps[i], heading)
            SetEntityCoordsNoOffset(jackProps[i], corners[i].x, corners[i].y, playerCoords.z - 1.0)
        end

        -- Lift the vehicle by 0.2.
        while jackZ - jackBaseCoords.z < 0.2 do
            jackZ = jackZ + 0.001
            SetEntityCoordsNoOffset(cacheTune.vehicle, jackBaseCoords.x, jackBaseCoords.y, jackZ)
            Citizen.Wait(5)
        end
    else
        CL.PlayInstallationSoundEffect("carJacks")

        -- Lower the vehicle back down.
        while jackBaseCoords.z - jackZ < 0.0 do
            jackZ = jackZ - 0.001
            SetEntityCoordsNoOffset(cacheTune.vehicle, jackBaseCoords.x, jackBaseCoords.y, jackZ)
            Citizen.Wait(5)
        end

        for i = 1, 4 do
            DeleteEntity(jackProps[i])
        end
        jackProps      = {}
        jackBaseCoords = nil
        jackZ          = nil
    end
end

--========================================================================
-- Apply a single mod/option to the live vehicle
--========================================================================

--- Apply one queued option to the vehicle and update cacheTune.currentProperties.
-- @param option      table   the option to apply ({ modType, modId, ... })
-- @param onComplete  func?   optional callback (used by "repair")
function updateVehicle(option, onComplete)
    option.modType = tonumber(option.modType) or option.modType
    if option.modId == false then
        option.modId = 0
    end

    -- Per-mod hook from the config.
    if Config.OnInstallationPart[option.modType] then
        Config.OnInstallationPart[option.modType](cacheTune.vehicle, cacheTune.currentProperties)
    end

    if option.modType == "clean" then
        cacheTune.currentProperties.dirtLevel = 0.0
        SetVehicleDirtLevel(cacheTune.vehicle, 0.0)
    end

    if option.modType == "repair" then
        local wheelsKey  = tostring(GetVehicleNumberOfWheels(cacheTune.vehicle))
        local doorsCount = GetNumberOfVehicleDoors(cacheTune.vehicle)
        -- Wheel indices present for a given wheel count (used to reset tyre burst).
        local wheelIndicesByCount = {
            ["2"] = { 0, 4 },
            ["3"] = { 0, 1, 4, 5 },
            ["4"] = { 0, 1, 4, 5 },
            ["6"] = { 0, 1, 2, 3, 4, 5 },
        }

        cacheTune.currentProperties.bodyHealth   = 1000.0
        cacheTune.currentProperties.engineHealth = 1000.0
        cacheTune.currentProperties.oilLevel     = 1000.0

        if Config.Core == "ESX" then
            local doorsBroken, windowsBroken, tyreBurst = {}, {}, {}
            for _, wheelIndex in pairs(wheelIndicesByCount[wheelsKey]) do
                tyreBurst[tostring(wheelIndex)] = false
            end
            for i = 0, 7 do
                windowsBroken[tostring(i)] = false
            end
            if doorsCount and doorsCount > 0 then
                for i = 0, doorsCount do
                    doorsBroken[tostring(i)] = false
                end
            end
            cacheTune.currentProperties.tyreBurst     = tyreBurst
            cacheTune.currentProperties.windowsBroken = windowsBroken
            cacheTune.currentProperties.doorsBroken   = doorsBroken
        elseif Config.Core == "QB-Core" then
            local tireHealth, tireBurstState, tireBurstCompletely, windowStatus, doorStatus = {}, {}, {}, {}, {}
            for i = 0, 3 do tireHealth[tostring(i)] = 1000.0 end
            for i = 0, 5 do tireBurstState[tostring(i)] = false end
            for i = 0, 5 do tireBurstCompletely[tostring(i)] = false end
            for i = 0, 7 do windowStatus[tostring(i)] = true end
            for i = 0, 5 do doorStatus[tostring(i)] = false end
            cacheTune.currentProperties.tireHealth          = tireHealth
            cacheTune.currentProperties.tireBurstState      = tireBurstState
            cacheTune.currentProperties.tireBurstCompletely = tireBurstCompletely
            cacheTune.currentProperties.windowStatus        = windowStatus
            cacheTune.currentProperties.doorStatus          = doorStatus
        end

        SetVehicleBodyHealth(cacheTune.vehicle, 1000.0)
        SetVehicleEngineHealth(cacheTune.vehicle, 1000.0)
        SetVehicleFixed(cacheTune.vehicle)
        SetVehicleDeformationFixed(cacheTune.vehicle)

        if onComplete then onComplete() end
    end

    if option.wheelType then
        SetVehicleWheelType(cacheTune.vehicle, option.wheelType)
    end

    if option.modType == "extra" then
        cacheTune.currentProperties.extras[tostring(option.extraId)] = option.modId and true or false
        SetVehicleExtra(cacheTune.vehicle, tonumber(option.extraId), option.modId and 0 or 1)
    end

    if option.modType == "customPlateNumbers" then
        if option.modId then
            cacheTune.currentProperties.plate = option.modId
            SetVehicleNumberPlateText(cacheTune.vehicle, option.modId)
        else
            cacheTune.currentProperties.plate = cacheTune.lastProperties.plate
            SetVehicleNumberPlateText(cacheTune.vehicle, cacheTune.lastProperties.plate)
        end
    end

    -- Everything below requires a concrete modId.
    if not option.modId then return end

    if option.modType == "neonColor" then
        local c = option.modId
        local enabled = not (c.r == 0 and c.g == 0 and c.b == 0)
        for i = 0, 3 do
            SetVehicleNeonLightEnabled(cacheTune.vehicle, i, enabled)
        end
        SetVehicleNeonLightsColour(cacheTune.vehicle, c.r, c.g, c.b)
        cacheTune.currentProperties.neonColor   = { c.r, c.g, c.b }
        cacheTune.currentProperties.neonEnabled = { enabled, enabled, enabled, enabled }
    end

    if option.modType == "xenonColor" then
        local _, lightsOn = GetVehicleLightsState(cacheTune.vehicle)
        if lightsOn == 0 then
            SetVehicleLights(cacheTune.vehicle, 2)
        end
        if type(option.modId) == "number" then
            ClearVehicleXenonLightsCustomColor(cacheTune.vehicle)
            SetVehicleXenonLightsColor(cacheTune.vehicle, option.modId)
            cacheTune.currentProperties.xenonColor       = option.modId
            cacheTune.currentProperties.customXenonColor = nil
        else
            local c = option.modId
            SetVehicleXenonLightsCustomColor(cacheTune.vehicle, c.r, c.g, c.b)
            cacheTune.currentProperties.xenonColor       = nil
            cacheTune.currentProperties.customXenonColor = { c.r, c.g, c.b }
        end
    end

    if option.modType == "plateIndex" then
        cacheTune.currentProperties.plateIndex = option.modId
        SetVehicleNumberPlateTextIndex(cacheTune.vehicle, option.modId)
    end

    if option.modType == "modLivery" then
        cacheTune.currentProperties.modLivery = option.modId
        SetVehicleMod(cacheTune.vehicle, 48, option.modId, false)
        SetVehicleLivery(cacheTune.vehicle, option.modId)

        -- Liveries can reset wheel mods; re-apply wheel size/width next frame.
        if cacheTune.currentProperties.modFrontWheels ~= nil
            and cacheTune.currentProperties.modFrontWheels ~= -1
        then
            if cacheTune.currentProperties.wheelSize ~= nil then
                Citizen.CreateThread(function()
                    Citizen.Wait(30)
                    SetVehicleWheelSize(cacheTune.vehicle, cacheTune.currentProperties.wheelSize)
                end)
            end
            if cacheTune.currentProperties.wheelWidth ~= nil then
                Citizen.CreateThread(function()
                    Citizen.Wait(30)
                    SetVehicleWheelWidth(cacheTune.vehicle, cacheTune.currentProperties.wheelWidth)
                end)
            end
        end
    end

    if option.modType == "windowTint" then
        if option.modId == -1 then option.modId = 0 end
        cacheTune.currentProperties.windowTint = option.modId
        SetVehicleWindowTint(cacheTune.vehicle, option.modId)
    end

    if option.modType == "tyreSmokeColor" then
        local c = option.modId
        cacheTune.currentProperties.tyreSmokeColor  = { c.r, c.g, c.b }
        cacheTune.currentProperties.modSmokeEnabled = 1
        ToggleVehicleMod(cacheTune.vehicle, 20, true)
        SetVehicleTyreSmokeColor(cacheTune.vehicle, c.r, c.g, c.b)

        Citizen.CreateThread(function()
            if isBurnoutActive then return end
            effectTimer     = 500
            isBurnoutActive = true
            FreezeEntityPosition(cacheTune.vehicle, false)
            SetVehicleBurnout(cacheTune.vehicle, true)
            TaskVehicleTempAction(PlayerPedId(), cacheTune.vehicle, 30, 5000)
            while effectTimer > 1 do
                Wait(1)
                effectTimer = effectTimer - 1
            end
            SetVehicleBurnout(cacheTune.vehicle, false)
            isBurnoutActive = false
            FreezeEntityPosition(cacheTune.vehicle, true)
        end)
    end

    if option.modType == "color1" then
        local color2        = cacheTune.currentProperties.color2
        local secondaryIndex = (type(color2) == "number" and color2) or 0

        if type(option.modId) == "number" then
            if GetIsVehiclePrimaryColourCustom(cacheTune.vehicle) then
                ClearVehicleCustomPrimaryColour(cacheTune.vehicle)
            end
            SetVehicleColours(cacheTune.vehicle, option.modId, secondaryIndex)
            cacheTune.currentProperties.color1 = option.modId
            if Config.Core == "ESX" then
                cacheTune.currentProperties.customPrimaryColor = nil
                SetVehicleModColor_2(cacheTune.vehicle, cacheTune.currentProperties.paintTypeSecondary, secondaryIndex)
            elseif Config.Core == "QB-Core" and type(color2) ~= "number" then
                SetVehicleModColor_2(cacheTune.vehicle, cacheTune.currentProperties.paintTypeSecondary, secondaryIndex)
            end
        else
            local c = option.modId
            SetVehicleCustomPrimaryColour(cacheTune.vehicle, c.r, c.g, c.b)
            if Config.Core == "ESX" then
                cacheTune.currentProperties.color1 = nil
            end
            SetVehicleColours(cacheTune.vehicle, 0, secondaryIndex)
            cacheTune.currentProperties[Config.Core == "ESX" and "customPrimaryColor" or "color1"] = { c.r, c.g, c.b }
            cacheTune.optionsList.color1.modId = { r = c.r, g = c.g, b = c.b }
            SetVehicleModColor_1(cacheTune.vehicle, cacheTune.currentProperties.paintTypePrimary, 0, cacheTune.currentProperties.pearlescentColor)
            if Config.Core == "ESX" then
                if not cacheTune.currentProperties.color2 then
                    SetVehicleModColor_2(cacheTune.vehicle, cacheTune.currentProperties.paintTypeSecondary, 0)
                end
            elseif Config.Core == "QB-Core" then
                if type(cacheTune.currentProperties.color2) ~= "number" then
                    SetVehicleModColor_2(cacheTune.vehicle, cacheTune.currentProperties.paintTypeSecondary, 0)
                end
            end
        end
    end

    if option.modType == "color2" then
        local color1       = cacheTune.currentProperties.color1
        local primaryIndex = (type(color1) == "number" and color1) or 0

        if type(option.modId) == "number" then
            if GetIsVehicleSecondaryColourCustom(cacheTune.vehicle) then
                ClearVehicleCustomSecondaryColour(cacheTune.vehicle)
            end
            SetVehicleColours(cacheTune.vehicle, primaryIndex, option.modId)
            cacheTune.currentProperties.color2 = option.modId
            if Config.Core == "ESX" then
                cacheTune.currentProperties.customSecondaryColor = nil
                SetVehicleModColor_1(cacheTune.vehicle, cacheTune.currentProperties.paintTypePrimary, primaryIndex, cacheTune.currentProperties.pearlescentColor)
            elseif Config.Core == "QB-Core" and type(cacheTune.currentProperties.color1) ~= "number" then
                SetVehicleModColor_1(cacheTune.vehicle, cacheTune.currentProperties.paintTypePrimary, primaryIndex, cacheTune.currentProperties.pearlescentColor)
            end
        else
            local c = option.modId
            SetVehicleCustomSecondaryColour(cacheTune.vehicle, c.r, c.g, c.b)
            if Config.Core == "ESX" then
                cacheTune.currentProperties.color2 = nil
            end
            SetVehicleColours(cacheTune.vehicle, primaryIndex, 0)
            cacheTune.currentProperties[Config.Core == "ESX" and "customSecondaryColor" or "color2"] = { c.r, c.g, c.b }
            cacheTune.optionsList.color2.modId = { r = c.r, g = c.g, b = c.b }
            if Config.Core == "ESX" then
                if not cacheTune.currentProperties.color1 then
                    SetVehicleModColor_1(cacheTune.vehicle, cacheTune.currentProperties.paintTypePrimary, 0, cacheTune.currentProperties.pearlescentColor)
                end
            elseif Config.Core == "QB-Core" then
                if type(cacheTune.currentProperties.color1) ~= "number" then
                    SetVehicleModColor_1(cacheTune.vehicle, cacheTune.currentProperties.paintTypePrimary, 0, cacheTune.currentProperties.pearlescentColor)
                end
            end
            SetVehicleModColor_2(cacheTune.vehicle, cacheTune.currentProperties.paintTypeSecondary, 0)
        end
    end

    if option.modType == "paintTypePrimary" then
        if not (cacheTune.currentProperties.color1 and type(cacheTune.currentProperties.color1) == "number") then
            cacheTune.currentProperties.paintTypePrimary = option.modId
            SetVehicleModColor_1(cacheTune.vehicle, option.modId, 0, cacheTune.currentProperties.pearlescentColor)
        end
    end

    if option.modType == "paintTypeSecondary" then
        if not (cacheTune.currentProperties.color2 and type(cacheTune.currentProperties.color2) == "number") then
            cacheTune.currentProperties.paintTypeSecondary = option.modId
            SetVehicleModColor_2(cacheTune.vehicle, option.modId, 0)
        end
    end

    if option.modType == "pearlescentColor" then
        cacheTune.currentProperties.pearlescentColor = option.modId
        SetVehicleExtraColours(cacheTune.vehicle, option.modId, cacheTune.currentProperties.wheelColor)
    end

    if option.modType == "dashboardColor" then
        cacheTune.currentProperties.dashboardColor = option.modId
        SetVehicleDashboardColour(cacheTune.vehicle, cacheTune.currentProperties.dashboardColor)
    end

    if option.modType == "interiorColor" then
        cacheTune.currentProperties.interiorColor = option.modId
        SetVehicleInteriorColor(cacheTune.vehicle, cacheTune.currentProperties.interiorColor)
    end

    if option.modType == "wheelColor" then
        cacheTune.currentProperties.wheelColor = option.modId
        SetVehicleExtraColours(cacheTune.vehicle, cacheTune.currentProperties.pearlescentColor, option.modId)
    end

    -- Numeric mods. Most are a plain SetVehicleMod keyed by MOD_PROPERTY_KEYS;
    -- the handful below (11/14/18/22/23) need extra behaviour.
    local mt = option.modType
    local numericKey = type(mt) == "number" and MOD_PROPERTY_KEYS[tostring(mt)]
    if numericKey and mt ~= 11 and mt ~= 14 and mt ~= 18 and mt ~= 22 and mt ~= 23 and mt ~= 24 then
        cacheTune.currentProperties[numericKey] = option.modId
        SetVehicleMod(cacheTune.vehicle, mt, option.modId, false)
    end

    if mt == 11 then -- engine: rev it if the player is inside
        cacheTune.currentProperties.modEngine = option.modId
        SetVehicleMod(cacheTune.vehicle, 11, option.modId, false)
        if IsPedSittingInVehicle(PlayerPedId(), cacheTune.vehicle) then
            TaskVehicleTempAction(PlayerPedId(), cacheTune.vehicle, 31, 1000)
        end
    elseif mt == 14 then -- horns: preview the horn
        cacheTune.currentProperties.modHorns = option.modId
        SetVehicleMod(cacheTune.vehicle, 14, option.modId, false)
        Citizen.CreateThread(function()
            if isHornActive then return end
            effectTimer  = 200
            isHornActive = true
            while effectTimer > 1 do
                SetControlNormal(0, 86, 1.0)
                isHornActive = false
                Wait(1)
                effectTimer = effectTimer - 1
            end
            StartVehicleHorn(cacheTune.vehicle, 4000, "HELDDOWN", true)
        end)
    elseif mt == 18 then -- turbo (toggle): rev if inside
        cacheTune.currentProperties.modTurbo = option.modId
        ToggleVehicleMod(cacheTune.vehicle, 18, option.modId)
        if IsPedSittingInVehicle(PlayerPedId(), cacheTune.vehicle) then
            TaskVehicleTempAction(PlayerPedId(), cacheTune.vehicle, 31, 1500)
        end
    elseif mt == 22 then -- xenon (toggle)
        cacheTune.currentProperties.modXenon = option.modId
        ToggleVehicleMod(cacheTune.vehicle, 22, option.modId)
    elseif mt == 23 then -- wheels: apply to both front (23) and back (24)
        cacheTune.currentProperties.modFrontWheels = option.modId
        cacheTune.currentProperties.modBackWheels  = option.modId
        SetVehicleMod(cacheTune.vehicle, 23, option.modId, false)
        SetVehicleMod(cacheTune.vehicle, 24, option.modId, false)
        if cacheTune.currentProperties.modFrontWheels ~= nil
            and cacheTune.currentProperties.modFrontWheels ~= -1
        then
            if cacheTune.currentProperties.wheelSize ~= nil then
                Citizen.CreateThread(function()
                    Citizen.Wait(30)
                    cacheTune.currentProperties.wheelSize = GetVehicleWheelSize(cacheTune.vehicle)
                    SetVehicleWheelSize(cacheTune.vehicle, cacheTune.currentProperties.wheelSize)
                end)
            end
            if cacheTune.currentProperties.wheelWidth ~= nil then
                Citizen.CreateThread(function()
                    Citizen.Wait(30)
                    cacheTune.currentProperties.wheelWidth = GetVehicleWheelWidth(cacheTune.vehicle)
                end)
            end
        end
    end

    if Config.UseEngineSwaps and mt == "engineSwap" then
        cacheTune.addOnMods.engineSwap = option.modId
        ForceUseAudioGameObject(cacheTune.vehicle, option.modId)
        Citizen.CreateThread(function()
            Citizen.Wait(50)
            if IsPedSittingInVehicle(PlayerPedId(), cacheTune.vehicle) then
                TaskVehicleTempAction(PlayerPedId(), cacheTune.vehicle, 31, 2500)
            end
        end)
        Citizen.Wait(10)
        SetVehRadioStation(cacheTune.vehicle, "OFF")
    end

    if mt == "locator" then
        cacheTune.addOnMods.locator = option.modId
    end

    if Config.UseStanceSystem then
        if mt == "offset-front" then
            cacheTune.addOnMods.stanceOffsetFront = SetStanceWheelOffset(cacheTune.vehicle, "front", option.modId)
        end
        if mt == "offset-rear" then
            cacheTune.addOnMods.stanceOffsetRear = SetStanceWheelOffset(cacheTune.vehicle, "rear", option.modId)
        end
        if mt == "rotation-front" then
            cacheTune.addOnMods.stanceRotationFront = SetStanceWheelRotation(cacheTune.vehicle, "front", option.modId)
        end
        if mt == "rotation-rear" then
            cacheTune.addOnMods.stanceRotationRear = SetStanceWheelRotation(cacheTune.vehicle, "rear", option.modId)
        end
    end

    if mt == "suspensionHeight" and Config.UseSuspensionHeight then
        -- Keep a single decimal so whole numbers read as e.g. 1.0.
        if math.floor(option.modId) == option.modId then
            option.modId = tonumber(string.format("%.1f", option.modId))
        end
        cacheTune.currentProperties[mt] = option.modId
        SetVehicleSuspensionHeight(cacheTune.vehicle, cacheTune.currentProperties[mt])
    end

    if cacheTune.currentProperties.modFrontWheels ~= nil
        and cacheTune.currentProperties.modFrontWheels ~= -1
    then
        if mt == "wheelSize" and Config.UseWheelsSize then
            if math.floor(option.modId) == option.modId then
                option.modId = tonumber(string.format("%.1f", option.modId))
            end
            cacheTune.currentProperties[mt] = option.modId
            SetVehicleWheelSize(cacheTune.vehicle, cacheTune.currentProperties[mt])
        end
        if mt == "wheelWidth" and Config.UseWheelsWidth then
            if math.floor(option.modId) == option.modId then
                option.modId = tonumber(string.format("%.1f", option.modId))
            end
            cacheTune.currentProperties[mt] = option.modId
            SetVehicleWheelWidth(cacheTune.vehicle, cacheTune.currentProperties[mt])
        end
    end

    if mt == "driftTyres" then
        cacheTune.currentProperties[mt] = tonumber(option.modId)
        SetDriftTyresEnabled(cacheTune.vehicle, cacheTune.currentProperties[mt])
    end
end

--========================================================================
-- Help UI
--========================================================================

HelpUI = {}
local currentHelpText = nil

--- Show (or, with no text, hide) the on-screen help prompt.
function HelpUI.Open(text)
    if not text then
        HelpUI.Close()
        return
    end
    if currentHelpText == text then return end
    currentHelpText = text

    if Config.UseHelpUI then
        SendNUIMessage({ action = "helpui", type = "open", text = text })
    end
    if Config.Interact and Config.Interact.Enabled and Config.Interact.Open then
        Config.Interact.Open(text)
    end
end

--- Hide the on-screen help prompt.
function HelpUI.Close()
    if not currentHelpText then return end
    currentHelpText = nil

    if Config.UseHelpUI then
        SendNUIMessage({ action = "helpui", type = "close" })
    end
    if Config.Interact and Config.Interact.Enabled and Config.Interact.Close then
        Config.Interact.Close()
    end
end
