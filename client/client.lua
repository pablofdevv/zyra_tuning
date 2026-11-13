--====================================================================
-- ZYRA Tuning - Client Script (refactorizado)
--====================================================================

-- ===== Variables globales =====
currentTuningManagement = nil
waitingForLoadAfterRestart = false
stores = {}
PlayerData = {}
isMenuOpened = false
billFrom = nil
billCache = {}
isSendRequest = false
cam1 = nil
cam2 = nil

-- ===== Generador de caracteres aleatorios =====
local randomCharsPool = {}

for i = 48, 57 do -- 0-9
  table.insert(randomCharsPool, string.char(i))
end

for i = 65, 90 do -- A-Z
  table.insert(randomCharsPool, string.char(i))
end

for i = 97, 122 do -- a-z
  table.insert(randomCharsPool, string.char(i))
end

--- Genera una cadena aleatoria de caracteres alfanuméricos.
--- @param length number Cantidad de caracteres a generar
--- @return string
function GetRandomChar(length)
  Citizen.Wait(1)
  math.randomseed(GetGameTimer())

  if length > 0 then
    local randomChar = randomCharsPool[math.random(1, #randomCharsPool)]
    return GetRandomChar(length - 1) .. randomChar
  else
    return ""
  end
end

-- ===== Inicialización del framework (ESX / QB-Core) =====
if Config.Core == "ESX" then
  ESX = Config.CoreExport()
elseif Config.Core == "QB-Core" then
  QBCore = Config.CoreExport()

  -- Compatibilidad qbx_core (Qbox): deprecó QBCore.Functions.Get/SetVehicleProperties.
  -- Además algunos ox_lib vienen con setVehicleProperties roto/ausente.
  -- Se usan implementaciones nativas propias (ZYRA_*) que NO dependen de QBCore ni ox_lib.
  if QBCore and QBCore.Functions then
    if not QBCore.Functions.GetVehicleProperties then
      QBCore.Functions.GetVehicleProperties = function(vehicle)
        if lib and lib.getVehicleProperties then
          return lib.getVehicleProperties(vehicle)
        end
        return ZYRA_GetVehicleProperties(vehicle)
      end
    end
    if not QBCore.Functions.SetVehicleProperties then
      QBCore.Functions.SetVehicleProperties = function(vehicle, props)
        if lib and type(lib.setVehicleProperties) == "function" then
          return lib.setVehicleProperties(vehicle, props)
        end
        return ZYRA_SetVehicleProperties(vehicle, props)
      end
    end
  end
end

-- ===== Evento: jugador cargado =====
RegisterNetEvent(Config.PlayerLoaded)
AddEventHandler(Config.PlayerLoaded, function(playerData)
  if Config.Core == "ESX" and playerData then
    PlayerData = playerData
  elseif Config.Core == "QB-Core" then
    PlayerData = QBCore.Functions.GetPlayerData()  -- FIX: added () to call the function
  end

  waitingForLoadAfterRestart = true
  TriggerServerEvent("zyra_tuning:fetchData")
end)

-- ===== Evento: recurso iniciado (recarga de datos tras restart) =====
AddEventHandler("onResourceStart", function(resourceName)
  if resourceName ~= GetCurrentResourceName() then
    return
  end

  if Config.Core == "ESX" then
    while not ESX do
      Citizen.Wait(200)
    end

    if ESX.IsPlayerLoaded() then
      PlayerData = ESX.GetPlayerData()
      waitingForLoadAfterRestart = true

      Citizen.Wait(2500)
      TriggerServerEvent("zyra_tuning:fetchData")
      waitingForLoadAfterRestart = false
    end
  elseif Config.Core == "QB-Core" then
    while not QBCore do
      Citizen.Wait(200)
    end

    if QBCore.Functions.GetPlayerData() and QBCore.Functions.GetPlayerData().job then
      PlayerData = QBCore.Functions.GetPlayerData()
      waitingForLoadAfterRestart = true

      Citizen.Wait(2500)
      TriggerServerEvent("zyra_tuning:fetchData")
      waitingForLoadAfterRestart = false
    end
  end
end)

-- ===== Evento: actualización de resumes (Ayuntamiento) =====
RegisterNetEvent("zyra_cityhall:updatedStatusResume")
AddEventHandler("zyra_cityhall:updatedStatusResume", function(job, isResumesAllowed)
  if not Config.UseCityHallResumes then
    return
  end

  if currentTuningManagement and Config.TuningPoints[currentTuningManagement].job == job then
    SendNUIMessage({
      action = "updateManagementMenu",
      isResumesAllowed = isResumesAllowed
    })
  end
end)

-- ===== Evento: actualización de impuestos de negocio (Ayuntamiento) =====
RegisterNetEvent("zyra_cityhall:updatedBusinessTaxes")
AddEventHandler("zyra_cityhall:updatedBusinessTaxes", function(job, taxes)
  if not Config.UseCityHallTaxes then
    return
  end

  if currentTuningManagement and Config.TuningPoints[currentTuningManagement].job == job then
    SendNUIMessage({
      action = "updateManagementMenu",
      taxes = taxes
    })
  end
end)

-- ===== Evento: datos recibidos del servidor =====
RegisterNetEvent("zyra_tuning:fetchedData")
AddEventHandler("zyra_tuning:fetchedData", function(receivedStores, sharedVehicles)
  stores = receivedStores
  waitingForLoadAfterRestart = false

  if next(sharedVehicles) then
    for vehicleModel, vehicleData in pairs(sharedVehicles) do
      Config.Vehicles[vehicleModel] = vehicleData
    end
  end

  if Config.UseSharedVehiclesFromQB then
    for _, vehicleData in pairs(QBCore.Shared.Vehicles) do
      Config.Vehicles[vehicleData.model] = vehicleData.price
    end
  end
end)

-- ===== Thread: cargar ox_lib si es necesario =====
Citizen.CreateThread(function()
  Citizen.Wait(250)

  local menu = Config.Menu

  if Config.UseTarget and Config.TargetResource == "ox_target" then
    menu = "ox_lib"
  end

  if menu == "ox_lib" then
    local oxLibInit = LoadResourceFile("ox_lib", "init.lua")
    if not oxLibInit then
      -- ox_lib is not available or not started — skip silently.
      -- This avoids a 'bad argument #1 to load (function expected, got nil)' crash
      -- when ox_lib is listed as TargetResource/Menu but the resource isn't running.
      return
    end
    local oxLibChunk = assert(load(oxLibInit, "@@ox_lib/init.lua"))
    oxLibChunk()
  end
end)

-- ===== Thread: crear blips de los puntos de tuning =====
Citizen.CreateThread(function()
  for _, tuningPoint in pairs(Config.TuningPoints) do
    if tuningPoint.blip and tuningPoint.blip.enabled then
      local blip = AddBlipForCoord(tuningPoint.blip.coords)
      tuningPoint._createdBlip = blip

      SetBlipSprite(blip, tuningPoint.blip.sprite)
      SetBlipDisplay(blip, tuningPoint.blip.display)
      SetBlipScale(blip, tuningPoint.blip.scale)
      SetBlipColour(blip, tuningPoint.blip.color)
      SetBlipAsShortRange(blip, true)

      BeginTextCommandSetBlipName("STRING")
      AddTextComponentString(tuningPoint.blip.name)
      EndTextCommandSetBlipName(blip)
    end
  end
end)

--- Comprueba si el jugador tiene acceso a un punto de tuning según su
--- trabajo (job) y, si aplica, su rango (grade).
--- Actualiza tuningPoint.hasAccessToThis con el resultado.
--- @param tuningPoint table Configuración del punto de tuning
local function CheckTuningPointAccess(tuningPoint)
  if not tuningPoint.job or tuningPoint.client_can_select_tuning then
    tuningPoint.hasAccessToThis = true
    return
  end

  tuningPoint.hasAccessToThis = false

  if not PlayerData then
    return
  end

  if type(CL.getPlayerJob("table")) ~= "table" then
    return
  end

  if CL.getPlayerJob("name") ~= tuningPoint.job then
    return
  end

  if not CL.IsPlayerOnDuty() then
    return
  end

  if not tuningPoint.grades_access then
    tuningPoint.hasAccessToThis = true
    return
  end

  if type(tuningPoint.grades_access) == "table" then
    for _, allowedGrade in ipairs(tuningPoint.grades_access) do
      if CL.getPlayerJob("grade_name") == allowedGrade then
        tuningPoint.hasAccessToThis = true
      end
    end

    if not tuningPoint.hasAccessToThis then
      Debug(
        "[^1NO ACCESS^7] You don't have access to ^3%s^7, your grade: ^5%s^7 - required: ^4%s^7",
        CL.getPlayerJob("grade_name"),
        Dump(tuningPoint.grades_access, true)
      )
    end
  else
    if CL.getPlayerJob("grade_name") == tuningPoint.grades_access then
      tuningPoint.hasAccessToThis = true
    else
      Debug(
        "[^1NO ACCESS^7] You don't have access to ^3%s^7, your grade: ^5%s^7 - required: ^4%s^7",
        CL.getPlayerJob("grade_name"),
        tuningPoint.grades_access
      )
    end
  end
end

--- Comprueba si el vehículo en el que está el jugador es válido para
--- el punto de tuning indicado (clase de vehículo, lista blanca/negra,
--- conductor en el asiento del piloto).
--- @param tuningPoint table Configuración del punto de tuning
--- @param playerPed number Ped del jugador
--- @return number|nil vehicle El vehículo válido, o nil si no aplica
local function GetValidVehicleForTuningPoint(tuningPoint, playerPed)
  local vehicle = GetVehiclePedIsIn(playerPed, false)
  if not vehicle then
    return nil
  end

  local vehicleClass = GetVehicleClass(vehicle)
  local isWhitelisted = tuningPoint.whitelist and tuningPoint.whitelist.vehicleClasses
    and tuningPoint.whitelist.vehicleClasses[vehicleClass]
  local isBlacklisted = tuningPoint.blacklist and tuningPoint.blacklist.vehicleClasses
    and tuningPoint.blacklist.vehicleClasses[vehicleClass]

  if not DoesEntityExist(vehicle) then
    return nil
  end

  if GetPedInVehicleSeat(vehicle, -1) ~= playerPed then
    return nil
  end

  if (isWhitelisted or isWhitelisted == nil) and not isBlacklisted then
    return vehicle
  end

  return nil
end

-- ===== Thread: registrar puntos de tuning en el sistema de Target =====
Citizen.CreateThread(function()
  if not (Config.UseTargetSystemForTuningPoints and Config.UseTarget) then
    return
  end

  for pointKey, tuningPoint in pairs(Config.TuningPoints) do
    for pointIndex, pointCoords in ipairs(tuningPoint.points) do
      CL.Target("point", {
        coords = pointCoords.xyz,
        job = (not (tuningPoint.client_can_select_tuning or tuningPoint.job)) and tuningPoint.job or nil,
        label = Config.Translate[Config.Language]
          and Config.Translate[Config.Language]["target.tuning_point"]
          and Config.Translate[Config.Language]["target.tuning_point"].label,
        icon = Config.Translate[Config.Language]
          and Config.Translate[Config.Language]["target.tuning_point"]
          and Config.Translate[Config.Language]["target.tuning_point"].icon,

        canInteract = function()
          CheckTuningPointAccess(tuningPoint)

          if not tuningPoint.hasAccessToThis then
            return false
          end

          local playerPed = PlayerPedId()
          local vehicle = GetValidVehicleForTuningPoint(tuningPoint, playerPed)

          return vehicle ~= nil and not isMenuOpened
        end,

        function()
          CheckTuningPointAccess(tuningPoint)

          if not tuningPoint.hasAccessToThis then
            return
          end

          local playerPed = PlayerPedId()
          local vehicle = GetValidVehicleForTuningPoint(tuningPoint, playerPed)

          if vehicle and not isMenuOpened then
            openTuning(pointKey, false, pointIndex)
          end
        end
      })
    end
  end
end)

-- ===== NUI Callback: cerrar el menú de tuning =====
RegisterNuiCallback("close", function(data)
  if not cacheTune.vehicle then
    return
  end

  SetVehicleLights(cacheTune.vehicle, 0)

  if not cacheTune.paid then
    -- El jugador NO ha pagado: revertir el vehículo a sus propiedades anteriores
    if not cacheTune.lastProperties.customPrimaryColor then
      ClearVehicleCustomPrimaryColour(cacheTune.vehicle)
    end

    if not cacheTune.lastProperties.customSecondaryColor then
      ClearVehicleCustomSecondaryColour(cacheTune.vehicle)
    end

    local color1 = cacheTune.lastProperties.color1
    if type(color1) ~= "number" or not color1 then
      color1 = 0
    end
    SetVehicleModColor_1(cacheTune.vehicle, cacheTune.lastProperties.paintTypePrimary, color1, cacheTune.lastProperties.pearlescentColor)

    local color2 = cacheTune.lastProperties.color2
    if type(color2) ~= "number" or not color2 then
      color2 = 0
    end
    SetVehicleModColor_2(cacheTune.vehicle, cacheTune.lastProperties.paintTypeSecondary, color2)

    if Config.Core == "ESX" then
      ESX.Game.SetVehicleProperties(cacheTune.vehicle, cacheTune.lastProperties)
    elseif Config.Core == "QB-Core" then
      QBCore.Functions.SetVehicleProperties(cacheTune.vehicle, cacheTune.lastProperties)
    end

    Entity(cacheTune.vehicle).state:set(Config.VehiclePropertiesStateBag or "VehicleProperties", cacheTune.lastProperties, true)

    if cacheTune.lastProperties.windowTint ~= cacheTune.currentProperties.windowTint then
      if cacheTune.lastProperties.windowTint == -1 then
        cacheTune.lastProperties.windowTint = 0
      end
      SetVehicleWindowTint(cacheTune.vehicle, cacheTune.lastProperties.windowTint)
    end

    if cacheTune.appliedDiscountCode then
      TriggerServerEvent("zyra_tuning:setDiscountCodeUsable", cacheTune.appliedDiscountCode)
    end

    FreezeEntityPosition(cacheTune.vehicle, false)

    if Config.UseEngineSwaps then
      TriggerServerEvent("zyra_tuning:reloadEngineSwapped", cacheTune.lastProperties.plate, cacheTune.vehicleName)

      local currentEngineSwap = getCurrentEngineSwap(cacheTune.vehicle)
      if currentEngineSwap ~= nil and currentEngineSwap ~= cacheTune.vehicleName then
        ForceUseAudioGameObject(cacheTune.vehicle, getCurrentEngineSwap(cacheTune.vehicle))
      else
        ForceUseAudioGameObject(cacheTune.vehicle, cacheTune.vehicleName)
      end
    end

    Entity(cacheTune.vehicle).state:set("tuningVehicle", false, true)

    if Config.UseStanceSystem then
      SetStanceWheelOffset(cacheTune.vehicle, "front", cacheTune.currentStanceValues[1])
      SetStanceWheelOffset(cacheTune.vehicle, "rear", cacheTune.currentStanceValues[2])
      SetStanceWheelRotation(cacheTune.vehicle, "front", cacheTune.currentStanceValues[3])
      SetStanceWheelRotation(cacheTune.vehicle, "rear", cacheTune.currentStanceValues[4])

      if Entity(cacheTune.vehicle).state.WheelsStance then
        Entity(cacheTune.vehicle).state:set("WheelsStance", {
          offsetF = cacheTune.currentStanceValues[1],
          offsetR = cacheTune.currentStanceValues[2],
          rotF = cacheTune.currentStanceValues[3],
          rotR = cacheTune.currentStanceValues[4]
        }, true)
      end
    end

    Citizen.Wait(20)
    SetVehRadioStation(cacheTune.vehicle, "OFF")
    Citizen.Wait(20)

    cacheTune = {}
  else
    -- El jugador HA pagado: aplicar los cambios definitivos
    if cacheTune.isClient then
      Entity(cacheTune.vehicle).state:set("tuningVehicle", false, true)
      Citizen.Wait(20)
      SetVehRadioStation(cacheTune.vehicle, "OFF")
      Citizen.Wait(20)

      cacheTune = {}
    else
      if cacheTune.tuningId then
        -- Instalación manual de piezas (tuner)
        if Config.UseManualPartInstallation then
          Citizen.CreateThread(function()
            installationParts()
          end)
        end
      else
        if cacheTune.optionsList.clean then
          updateVehicle(cacheTune.optionsList.clean)
        end

        local finishUp = function()
          TriggerServerEvent("zyra_tuning:updateVehicle", cacheTune)
          FreezeEntityPosition(cacheTune.vehicle, false)
          Entity(cacheTune.vehicle).state:set("tuningVehicle", false, true)

          Citizen.Wait(20)
          SetVehRadioStation(cacheTune.vehicle, "OFF")
          Citizen.Wait(20)

          cacheTune = {}
        end

        if cacheTune.optionsList.repair then
          updateVehicle(cacheTune.optionsList.repair, finishUp)
        else
          finishUp()
        end
      end
    end
  end

  closeTuning()
end)

-- ===== NUI Callbacks: cerrar menús =====
RegisterNUICallback("closeMenu", function(data, cb)
  closeManagementMenu()
end)

RegisterNUICallback("closeManagementMenu", function(data, cb)
  closeManagementMenu()
end)

--- Aplica las propiedades actuales del vehículo (framework-agnóstico) y
--- avisa a la NUI que cierre el menú tras un pago confirmado.
local function ApplyPaidVehicleProperties()
  cacheTune.paid = true
  cacheTune.currentProperties.wheels = GetVehicleWheelType(cacheTune.vehicle)

  if Config.Core == "ESX" then
    ESX.Game.SetVehicleProperties(cacheTune.vehicle, cacheTune.currentProperties)
  else
    QBCore.Functions.SetVehicleProperties(cacheTune.vehicle, cacheTune.currentProperties)
  end

  Entity(cacheTune.vehicle).state:set(Config.VehiclePropertiesStateBag or "VehicleProperties", cacheTune.currentProperties, true)
  SendNUIMessage({ action = "close" })
end

--- Muestra la notificación de "no hay suficiente dinero" tras un pago fallido.
local function NotifyNotEnoughMoney()
  local message = cacheTune.payFromSociety and "notify.society_enought_money" or "notify.enought_money"
  Config.Notification(TRANSLATE(message), 4500, "error")
end

-- ===== NUI Callback: pagar el tuning =====
RegisterNuiCallback("pay", function(data)
  if not cacheTune.currentProperties then
    return
  end

  if GetVehicleNumberOfPassengers(cacheTune.vehicle) > 0 then
    return Config.Notification(TRANSLATE("notify.vehicle_must_be_empty"), 4500, "info")
  end

  if cacheTune.isClient then
    -- El cliente solicita que un tuner cercano realice y pague el trabajo
    if isSendRequest then
      return Config.Notification(TRANSLATE("notify.you_already_sent_request"), 4000, "info")
    end

    local closestPlayer, closestDistance = CL.GetClosestPlayer()
    if not closestPlayer or closestPlayer == -1 or closestDistance > 6.0 then
      return Config.Notification(TRANSLATE("notify.no_tuners_nearby"), 3000, "error")
    end

    cacheTune.moneyType = data.moneyType
    TriggerServerEvent("zyra_tuning:sendTuneRequest", GetPlayerServerId(closestPlayer), cacheTune)
    return
  end

  if data.moneyType == "bill" then
    -- Cobrar la factura a un jugador cercano
    if isSendRequest then
      return
    end

    local closestPlayer, closestDistance = CL.GetClosestPlayer()
    if not closestPlayer or closestPlayer == -1 or closestDistance > 6.0 then
      return Config.Notification(TRANSLATE("notify.no_players_nearby"), 3000, "error")
    end

    local onPlateVerified = function(plateIsFree)
      if plateIsFree then
        TriggerServerEvent("zyra_tuning:sendBill", GetPlayerServerId(closestPlayer), cacheTune)
      end
    end

    if Config.Core == "ESX" then
      ESX.TriggerServerCallback("zyra_tuning:verifyPlateNotExist", onPlateVerified, cacheTune)
    else
      QBCore.Functions.TriggerCallback("zyra_tuning:verifyPlateNotExist", onPlateVerified, cacheTune)
    end

    return
  end

  -- Pago directo (efectivo / banco / sociedad)
  local onPlateVerified = function(plateIsFree)
    if not plateIsFree then
      return
    end

    local onPaymentResult = function(paymentSuccess)
      if paymentSuccess then
        ApplyPaidVehicleProperties()
      else
        NotifyNotEnoughMoney()
      end
    end

    if Config.Core == "ESX" then
      ESX.TriggerServerCallback("zyra_tuning:payForSelected", onPaymentResult, data.moneyType, cacheTune)
    else
      QBCore.Functions.TriggerCallback("zyra_tuning:payForSelected", onPaymentResult, data.moneyType, cacheTune)
    end
  end

  if Config.Core == "ESX" then
    ESX.TriggerServerCallback("zyra_tuning:verifyPlateNotExist", onPlateVerified, cacheTune)
  else
    QBCore.Functions.TriggerCallback("zyra_tuning:verifyPlateNotExist", onPlateVerified, cacheTune)
  end
end)

-- ===== NUI Callback: abrir el selector de color =====
RegisterNuiCallback("openColorPicker", function(data)
  -- El campo "color2" usa directamente currentProperties.color2 como tabla RGB.
  -- Cualquier otro colorType (ej. "color1") usa currentProperties[colorType].
  local colorValue = cacheTune.currentProperties[data.colorType]

  if type(colorValue) == "table" then
    SendNUIMessage({
      action = "openColorPicker",
      isRGB = true,
      r = colorValue[1],
      g = colorValue[2],
      b = colorValue[3]
    })
  else
    SendNUIMessage({
      action = "openColorPicker",
      isRGB = false
    })
  end
end)

-- ===== NUI Callback: navegación / selección dentro del menú de tuning =====
RegisterNuiCallback("enter", function(data)
  PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true)

  if cacheTune.hasDoorsOpened then
    setDoorsState(false)
    cacheTune.hasDoorsOpened = false
  end

  if data.type == "colorpicker" then
    -- Volver al menú anterior y restaurar la cámara según la opción seleccionada
    local previousMenu = Config.TuningMenu[data.previousMenuName]
    local option = previousMenu.options[(tonumber(data.optionId) or 0) + 1]

    if option.cameraOnBone and option.cameraOffset then
      switchCamera("bone", option.cameraOnBone, option.cameraOffset)
    end

    if option.cameraDirection and option.cameraPointOffset and option.cameraOffset and option.cameraPointDirection then
      switchCamera("direction", nil, option.cameraOffset, option.cameraPointOffset, option.cameraDirection, option.cameraPointDirection)
    end
  elseif data.action then
    -- Seleccionar/deseleccionar una opción del menú (afecta al precio total)
    local selectedMod = json.decode(data.selectmod)
    selectedMod.price        = tonumber(selectedMod.price)
    selectedMod.priceWithTax = tonumber(selectedMod.priceWithTax)
    selectedMod.taxAmount    = tonumber(selectedMod.taxAmount)

    if not cacheTune.isAdmin then
      local previousOption = cacheTune.optionsList[data.action]

      if previousOption then
        local previousPrice = (not Config.UseCityHallIncludedTaxes and previousOption.priceWithTax)
          or previousOption.price or 0

        cacheTune.totalPrice = cacheTune.totalPrice - previousPrice

        if Config.UseCityHallTaxes and previousOption.taxAmount then
          cacheTune.totalTax = cacheTune.totalTax - previousOption.taxAmount
        end
      end
    end

    cacheTune.optionsList[data.action] = {
      modType = data.action,
      label = selectedMod.label,
      price = selectedMod.price,
      priceWithTax = selectedMod.priceWithTax
    }

    if not cacheTune.isAdmin then
      local newPrice = (not Config.UseCityHallIncludedTaxes and selectedMod.priceWithTax) or selectedMod.price or 0
      cacheTune.totalPrice = cacheTune.totalPrice + newPrice

      if Config.UseCityHallTaxes and selectedMod.taxAmount then
        cacheTune.totalTax = cacheTune.totalTax + selectedMod.taxAmount
      end
    end

    updateMenu(data.menuName)
  elseif data.type == "indexes" then
    openModTypeColors(data.modType, data)
  elseif data.modType then
    openModTypeMenu(data.modType, data)
  else
    if IsCamActive(cam2) then
      switchCamera()
    end
    updateMenu(data.menuName)
  end
end)

--- Maneja la respuesta del servidor al comprobar un código de descuento.
--- @param result table|false Datos del código si es válido, o false si no
--- @param requestedCode string Código que el jugador escribió
local function HandleDiscountCodeCheckResult(result, requestedCode)
  if result then
    if cacheTune.appliedDiscountCode then
      TriggerServerEvent("zyra_tuning:setDiscountCodeUsable", cacheTune.appliedDiscountCode)
    end

    -- Si el código está restringido a un punto de mecánico concreto,
    -- debe coincidir con el punto actual (o estar marcado como "all").
    -- Fix: cuando hay mismatch hay que liberar el currently_using=1 que el servidor
    -- ya fijó, de lo contrario el código queda bloqueado indefinidamente.
    if result.mechanic_point and result.mechanic_point ~= "all"
        and tostring(result.mechanic_point) ~= tostring(cacheTune.tuningId)
    then
      TriggerServerEvent("zyra_tuning:setDiscountCodeUsable", result.code)
      cacheTune.checkedDiscountCode = requestedCode
      cacheTune.checkedDiscountCodePercentage = nil
      SendNUIMessage({ action = "updateDiscountCode", isValid = false })
      return
    end

    cacheTune.checkedDiscountCode = result.code
    cacheTune.checkedDiscountCodePercentage = result.percentage
    cacheTune.appliedDiscountCode = cacheTune.checkedDiscountCode
    cacheTune.appliedDiscountCodePercentage = cacheTune.checkedDiscountCodePercentage

    SendNUIMessage({
      action = "updateDiscountCode",
      isValid = true,
      percentage = cacheTune.checkedDiscountCodePercentage
    })
  else
    cacheTune.checkedDiscountCode = requestedCode
    cacheTune.checkedDiscountCodePercentage = nil
    SendNUIMessage({ action = "updateDiscountCode", isValid = false })
  end
end

-- ===== NUI Callback: gestión de códigos de descuento =====
RegisterNuiCallback("discountCode", function(data, cb)
  if not Config.UseDiscountCodes then
    return
  end

  if data.type == "copied" then
    Config.Notification(TRANSLATE("notify.discounts:copied_code"), 4500, "info")
  elseif data.type == "generate" then
    TriggerEvent("zyra_tuning:generateDiscountCode", currentTuningManagement, data.percentage, data.count)
  elseif data.type == "remove" then
    if cacheTune.appliedDiscountCode then
      TriggerServerEvent("zyra_tuning:setDiscountCodeUsable", cacheTune.appliedDiscountCode)
    end

    cacheTune.appliedDiscountCode = nil
    cacheTune.appliedDiscountCodePercentage = nil
    cacheTune.checkedDiscountCode = nil
    cacheTune.checkedDiscountCodePercentage = nil

    if cacheTune.optionsList then
      SendNUIMessage({
        action = "openListOptions",
        optionsList = cacheTune.optionsList,
        totalPrice = cacheTune.totalPrice or 0,
        discount = nil
      })
    end
  elseif data.type == "check" then
    if cacheTune.checkedDiscountCode == data.code then
      return
    end

    local onCheckResult = function(result)
      HandleDiscountCodeCheckResult(result, data.code)
    end

    if Config.Core == "ESX" then
      ESX.TriggerServerCallback("zyra_tuning:checkDiscountCode", onCheckResult, data.code)
    elseif Config.Core == "QB-Core" then
      QBCore.Functions.TriggerCallback("zyra_tuning:checkDiscountCode", onCheckResult, data.code)
    end
  end
end)

-- ===== NUI Callback: abrir la lista de opciones/piezas seleccionadas =====
-- ===== NUI Callback: eliminar una modificación/pieza seleccionada =====
RegisterNuiCallback("removeMod", function(data)
  data.modType = tonumber(data.modType) or data.modType

  -- Restar el precio/impuesto de la opción eliminada (si existía y no es admin)
  if not cacheTune.isAdmin then
    local option = cacheTune.optionsList[data.modType]

    if option then
      local price = (not Config.UseCityHallIncludedTaxes and option.priceWithTax) or option.price or 0
      cacheTune.totalPrice = cacheTune.totalPrice - price

      if Config.UseCityHallTaxes and option.taxAmount then
        cacheTune.totalTax = cacheTune.totalTax - option.taxAmount
      end
    end
  end

  if data.modType == "extra" then
    cacheTune.optionsList[data.modType .. data.extraId] = nil
  else
    cacheTune.optionsList[data.modType] = nil
  end

  PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true)

  -- Restaurar el ítem en el vehículo según el tipo de modificación eliminado
  if tonumber(data.modType) == 23 then
    updateVehicle({ wheelType = cacheTune.lastProperties.wheels })
  end

  if data.modType == "customPlateNumbers" then
    updateVehicle({ modType = "customPlateNumbers" })
  elseif data.modType == "extra" then
    updateVehicle({
      modType = data.modType,
      extraId = data.extraId,
      modId = getCurrentExtraStatus(data.extraId, true)
    })
  elseif data.modType == "repair" or data.modType == "clean" then
    cacheTune.optionsList[data.modType] = nil
  elseif data.modType == "wheelsStance" then
    updateVehicle({ modType = "offset-front", modId = cacheTune.currentStanceValues[1] })
    updateVehicle({ modType = "offset-rear", modId = cacheTune.currentStanceValues[2] })
    updateVehicle({ modType = "rotation-front", modId = cacheTune.currentStanceValues[3] })
    updateVehicle({ modType = "rotation-rear", modId = cacheTune.currentStanceValues[4] })
  elseif data.modType == "engineSwap" then
    updateVehicle({ modType = "engineSwap", modId = getCurrentEngineSwap(cacheTune.vehicle) })
  else
    updateVehicle({
      modType = data.modType,
      modId = getCurrentModId(tostring(data.modType), true)
    })
  end

  SendNUIMessage({
    action = "updateListOptions",
    totalPrice = cacheTune.totalPrice or 0,
    discount = cacheTune.appliedDiscountCodePercentage
  })
end)

-- ===== NUI Callback: actualizar una modificación (color, stance, suspensión, etc.) =====
-- ===== NUI Callback: obtener los valores actuales de stance de las ruedas =====
RegisterNUICallback("getWheelsStance", function(data, cb)
  if Config.UseStanceSystem then
    cb({
      allowedModification = true,
      values = cacheTune.stanceValues,
      ["offset-front"] = GetStanceWheelOffset(cacheTune.vehicle, "front"),
      ["offset-rear"] = GetStanceWheelOffset(cacheTune.vehicle, "rear"),
      ["rotation-front"] = GetStanceWheelRotation(cacheTune.vehicle, "front"),
      ["rotation-rear"] = GetStanceWheelRotation(cacheTune.vehicle, "rear")
    })
  else
    cb({ allowedModification = false })
  end
end)

-- ===== NUI Callback: obtener el valor actual y límites de una modificación =====
RegisterNUICallback("getValue", function(data, cb)
  if not data.modType then
    return
  end

  local currentValue = cacheTune.currentProperties[data.modType]
  if currentValue == nil then
    return
  end

  local allowedModification = true
  local minValue, maxValue = 0, 0

  if data.modType == "suspensionHeight" then
    if not Config.UseSuspensionHeight then
      allowedModification = false
    else
      minValue = Config.SuspensionHeightMin
      maxValue = Config.SuspensionHeightMax
    end
  end

  if data.modType == "wheelSize" then
    if not Config.UseWheelsSize then
      allowedModification = false
    else
      minValue = Config.WheelsSizeMin
      maxValue = Config.WheelsSizeMax
    end
  end

  if data.modType == "wheelWidth" then
    if not Config.UseWheelsWidth then
      allowedModification = false
    else
      minValue = Config.WheelsWidthMin
      maxValue = Config.WheelsWidthMax
    end
  end

  cb({
    allowedModification = allowedModification,
    value = cacheTune.currentProperties[data.modType],
    min = minValue,
    max = maxValue
  })
end)

-- ===== NUI Callback: mover la cámara libre durante la inspección =====
RegisterNUICallback("update_camera", function(data, cb)
  FreeCamNewPosition({
    x = data.deltaX / 2,
    y = data.deltaY / 2
  })
end)

-- ===== NUI Callback: zoom de la cámara durante la inspección =====
RegisterNUICallback("update_camera_zoom", function(data, cb)
  if not data.type then
    return
  end

  local activeCam = nil
  if IsCamActive(cam1) then
    activeCam = cam1
  elseif IsCamActive(cam2) then
    activeCam = cam2
  end

  if not activeCam then
    return
  end

  local currentFov = GetCamFov(activeCam)

  if data.type == "plus" and (currentFov - 1.5) > 1.0 then
    SetCamFov(activeCam, currentFov - 1.5)
  elseif data.type == "minus" and (currentFov + 1.5) < 100.0 then
    SetCamFov(activeCam, currentFov + 1.5)
  end
end)

-- ===== NUI Callback: pagar o cancelar una factura recibida =====
RegisterNUICallback("bill", function(data, cb)
  if data.action == "pay" then
    TriggerServerEvent("zyra_tuning:payBill", "pay", data.type, billFrom, billCache)
  else
    TriggerServerEvent("zyra_tuning:payBill", "cancel", nil, billFrom, billCache)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeReceipt" })
    billFrom = nil
  end
end)

-- ===== NUI Callback: enviar un anuncio desde el menú de gestión =====
RegisterNUICallback("sendAnnouncement", function(data, cb)
  if data.text then
    TriggerServerEvent("zyra_tuning:sendAnnouncement", currentTuningManagement, data.text)
  end
end)

-- ===== NUI Callback: actualizar una modificación (color, stance, suspensión, etc.) =====
RegisterNuiCallback("updateMod", function(data)
  PlaySoundFrontend(-1, "NAV_UP_DOWN", "HUD_FRONTEND_DEFAULT_SOUNDSET", true)

  if data.mod == "color1" then
    updateVehicle({ modType = "color1", modId = data })
  elseif data.mod == "color2" then
    updateVehicle({ modType = "color2", modId = data })
  elseif data.mod == "tyreSmokeColor" then
    updateVehicle({ modType = "tyreSmokeColor", modId = data })
  elseif data.mod == "xenonColor" then
    updateVehicle({ modType = "xenonColor", modId = data })
  elseif data.mod == "neonColor" then
    updateVehicle({ modType = "neonColor", modId = data })
  elseif data.type == "stance" or data.mod == "suspensionHeight" or data.mod == "wheelSize" or data.mod == "wheelWidth" then
    updateVehicle({ modType = data.mod, modId = data.value })
  end
end)

-- ===== NUI Callback: abrir la lista de opciones/piezas seleccionadas =====
RegisterNuiCallback("openListOptions", function(data)
  if cacheTune.optionsList then
    PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true)

    SendNUIMessage({
      action = "openListOptions",
      optionsList = cacheTune.optionsList,
      totalPrice = cacheTune.totalPrice or 0,
      discount = cacheTune.appliedDiscountCodePercentage
    })
  end
end)

-- ===== NUI Callback: seleccionar una modificación/pieza =====
RegisterNuiCallback("selectMod", function(data)
  -- Normalizar campos numéricos que pueden llegar como string desde el NUI
  data.price        = tonumber(data.price)
  data.priceWithTax = tonumber(data.priceWithTax)
  data.taxAmount    = tonumber(data.taxAmount)

  -- Si ya había una opción seleccionada para este modType, restar su precio/impuesto antes de aplicar la nueva
  if not cacheTune.isAdmin then
    local previousOption = cacheTune.optionsList[data.modType]

    if previousOption then
      local previousPrice = (not Config.UseCityHallIncludedTaxes and previousOption.priceWithTax) or previousOption.price or 0
      cacheTune.totalPrice = cacheTune.totalPrice - previousPrice

      if Config.UseCityHallTaxes and previousOption.taxAmount then
        cacheTune.totalTax = cacheTune.totalTax - previousOption.taxAmount
      end
    end
  end

  if data.modType == "extra" then
    cacheTune.optionsList[data.modType .. data.extraId] = {
      modLabel = data.modLabel,
      modType = data.modType,
      modId = data.modId or nil,
      extraId = data.extraId or nil,
      label = data.label,
      price = data.price,
      priceWithTax = data.priceWithTax
    }
  else
    cacheTune.optionsList[data.modType] = {
      modLabel = data.modLabel,
      modType = data.modType,
      modId = data.modId or nil,
      label = data.label,
      price = data.price,
      priceWithTax = data.priceWithTax
    }
  end

  -- Sumar el precio/impuesto de la nueva opción seleccionada
  if not cacheTune.isAdmin then
    local newPrice = (not Config.UseCityHallIncludedTaxes and data.priceWithTax) or data.price or 0
    cacheTune.totalPrice = cacheTune.totalPrice + newPrice

    if Config.UseCityHallTaxes and data.taxAmount then
      cacheTune.totalTax = cacheTune.totalTax + data.taxAmount
    end
  end

  PlaySoundFrontend(-1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true)

  if data.modType == "extra" then
    updateVehicle(cacheTune.optionsList[data.modType .. data.extraId])
  else
    updateVehicle(cacheTune.optionsList[data.modType])
  end
end)

-- ===== Thread: dibujar markers/Text3D y gestionar interacción (sin Target) =====
Citizen.CreateThread(function()
  local showInteractHelp = false
  local interactHelpOpen = false

  while Config.UseTuningPoints and not Config.UseTargetSystemForTuningPoints do
    showInteractHelp = false
    local sleepTime = 2000

    local playerPed = PlayerPedId()
    local playerCoords = GetEntityCoords(playerPed)

    for pointKey, tuningPoint in pairs(Config.TuningPoints) do
      -- Distancia al punto más cercano (para decidir el sleep del loop)
      local nearestDistance = 10000.0

      if tuningPoint.points then
        for _, pointCoords in pairs(tuningPoint.points) do
          local distance = #(playerCoords - pointCoords)
          if distance < tuningPoint.marker.distanceToSee then
            nearestDistance = distance
          end
        end
      end

      if not isMenuOpened and tuningPoint.marker and tuningPoint.marker.enabled
          and not cacheTune.vehicle and nearestDistance < tuningPoint.marker.distanceToSee then

        CheckTuningPointAccess(tuningPoint)

        if tuningPoint.hasAccessToThis then
          local vehicle = GetValidVehicleForTuningPoint(tuningPoint, playerPed)

          if vehicle then
            sleepTime = 1

            for pointIndex, pointCoords in pairs(tuningPoint.points) do
              local distance = #(playerCoords - pointCoords)

              if Config.UseMarkers and distance < tuningPoint.marker.distanceToSee then
                DrawMarker(
                  tuningPoint.marker.id,
                  pointCoords.x, pointCoords.y, pointCoords.z + (tuningPoint.marker.zOffset or 0.2),
                  0, 0, 0,
                  0, 0, 0,
                  tuningPoint.marker.size,
                  tuningPoint.marker.color.r, tuningPoint.marker.color.g, tuningPoint.marker.color.b, tuningPoint.marker.color.a,
                  tuningPoint.marker.bobUpAndDown or false, false, false,
                  tuningPoint.marker.rotate,
                  false, false, false
                )
              end

              if Config.UseText3D and distance < (tuningPoint.marker.distanceToAccess * 6) then
                DrawText3D(pointCoords.x, pointCoords.y, pointCoords.z + 1.8, TRANSLATE("3dtext.open_tuning"))
              end

              if not isMenuOpened and distance < (tuningPoint.marker.distanceToAccess * 3.5) then
                if Config.Interact.Enabled then
                  showInteractHelp = TRANSLATE("help.open_tuning")
                elseif Config.Core == "ESX" and Config.UseHelpNotify then
                  ESX.ShowHelpNotification(TRANSLATE("help.open_tuning"))
                end

                if distance < tuningPoint.marker.distanceToAccess and IsControlJustPressed(0, Config.KeyToAccess) then
                  showInteractHelp = false
                  openTuning(pointKey, false, pointIndex)
                end
              end
            end
          end
        end
      end
    end

    if showInteractHelp and not interactHelpOpen then
      interactHelpOpen = true
      Config.Interact.Open(showInteractHelp)
    elseif not showInteractHelp and interactHelpOpen then
      interactHelpOpen = false
      Config.Interact.Close()
    end

    Citizen.Wait(sleepTime)
  end
end)
-- ===== NUI Callback: obtener jugadores cercanos (para gestión de empleados) =====
RegisterNUICallback("getClosestPlayers", function(data, cb)
  if not currentTuningManagement then
    return
  end

  local nearbyPlayers = CL.GetClosestPlayers()
  local playerIds = {}

  if not nearbyPlayers then
    Config.Notification(TRANSLATE("notify.employees:no_players_around"), 3000, "error")
    return
  end

  for _, player in pairs(nearbyPlayers) do
    table.insert(playerIds, GetPlayerServerId(player))
  end

  SendNUIMessage({
    action  = "updateManagementMenu",
    players = playerIds
  })
end)

-- ===== NUI Callback: contratar empleado =====
RegisterNUICallback("hireEmployee", function(data, cb)
  if not currentTuningManagement then return end
  TriggerServerEvent("zyra_tuning:hireAnEmployee", currentTuningManagement, data.playerId)
end)

-- ===== NUI Callback: dar bono a empleado =====
RegisterNUICallback("bonusEmployee", function(data, cb)
  if not currentTuningManagement then return end
  TriggerServerEvent("zyra_tuning:bonusEmployee", currentTuningManagement, data.identifier, data.bonusMoney)
end)

-- ===== NUI Callback: cambiar rango de empleado =====
RegisterNUICallback("changeGradeEmployee", function(data, cb)
  if not currentTuningManagement then return end
  TriggerServerEvent("zyra_tuning:changeGradeEmployee", currentTuningManagement, data.identifier, data.grade)
end)

-- ===== NUI Callback: despedir empleado =====
RegisterNUICallback("fireEmployee", function(data, cb)
  if not currentTuningManagement then return end
  TriggerServerEvent("zyra_tuning:fireEmployee", currentTuningManagement, data.identifier)
end)

-- ===== NUI Callback: retirar dinero de la cuenta de la empresa =====
RegisterNUICallback("withdraw", function(data, cb)
  if not currentTuningManagement then return end

  local amount = tonumber(data.money)
  if amount and amount >= 1 then
    if not Config.UseBuildInCompanyBalance then
      TriggerServerEvent(
        Config.ESXSocietyEvents.withdraw,
        Config.TuningPoints[currentTuningManagement].job,
        tonumber(data.money)
      )
    else
      TriggerServerEvent("zyra_tuning:withdraw", currentTuningManagement, tonumber(data.money))
    end
  end
end)

-- ===== NUI Callback: depositar dinero en la cuenta de la empresa =====
RegisterNUICallback("deposit", function(data, cb)
  if not currentTuningManagement then return end

  local amount = tonumber(data.money)
  if amount and amount >= 1 then
    if not Config.UseBuildInCompanyBalance then
      TriggerServerEvent(
        Config.ESXSocietyEvents.deposit,
        Config.TuningPoints[currentTuningManagement].job,
        tonumber(data.money)
      )
    else
      TriggerServerEvent("zyra_tuning:deposit", currentTuningManagement, tonumber(data.money))
    end
  end
end)

-- ===== NUI Callback: NUI cargada — enviar configuración inicial =====
RegisterNUICallback("loaded", function(data, cb)
  -- Determinar si se permiten declaraciones fiscales diferidas (CityHall)
  local taxDelayAllowed = nil
  if Config.UseZYRACityHall and Config.UseCityHallTaxes then
    local ch = exports[Config.ZYRACityHallResource]
    taxDelayAllowed = ch:TaxBusinessAllowMakeDelayedDeclarations() or nil
  end

  local taxDelayPct = nil
  if Config.UseZYRACityHall and Config.UseCityHallTaxes then
    local ch = exports[Config.ZYRACityHallResource]
    taxDelayPct = ch:TaxBusinessPercentagePerMonthForDelay() or nil
  end

  SendNUIMessage({
    action                            = "loaded",
    lang                              = Config.Language,
    enableDiscounts                   = Config.EnableDiscountsForWorkshops,
    useMissions                       = Config.UseMissions,
    discountCodesPercentages          = Config.DiscountCodesPercentages,
    discountCodesUsablesCount         = Config.DiscountCodesUsablesCount,
    useBuildInBalance                 = Config.UseBuildInCompanyBalance,
    removeBalanceFromMenu             = Config.RemoveBalanceFromMenu,
    useCityHall                       = Config.UseZYRACityHall,
    useCityHallResumes                = Config.UseZYRACityHall and Config.UseCityHallResumes,
    useCityHallTaxes                  = Config.UseZYRACityHall and Config.UseCityHallTaxes,
    useCityHallIncludedTaxes          = Config.UseZYRACityHall and Config.UseCityHallIncludedTaxes,
    taxBusinessAllowMakeDelayedDeclarations = taxDelayAllowed,
    taxBusinessPercentagePerMonthForDelay   = taxDelayPct,
  })
end)

-- ===== Evento de red: actualizar datos del negocio =====
RegisterNetEvent("zyra_tuning:updateBusiness")
AddEventHandler("zyra_tuning:updateBusiness", function(storeId, storeData, updateData)
  if not stores[storeId] then
    return
  end

  local newBalance = 0

  if updateData then
    if updateData.sub then
      -- Actualización de un único campo
      if updateData.sub == "balance" then
        -- FIX: actualizar la copia local del balance siempre, independientemente del modo
        stores[storeId].data.balance = updateData.value
        if not Config.UseBuildInCompanyBalance then
          newBalance = updateData.value
        end
      elseif updateData.sub == "totalEarned" or updateData.sub == "totalTuned" then
        stores[storeId].data[updateData.sub] = updateData.value
      else
        -- announcements, employees, orders, etc.
        stores[storeId][updateData.sub] = updateData.value
      end
    else
      -- Actualización de múltiples campos (array de cambios)
      for _, change in pairs(updateData) do
        if change.sub == "data" then
          stores[storeId][change.sub] = change.value
        elseif change.sub == "balance" then
          -- FIX: actualizar la copia local del balance siempre
          stores[storeId].data.balance = change.value
          if not Config.UseBuildInCompanyBalance then
            newBalance = change.value
          end
        else
          stores[storeId].data[change.sub] = change.value
        end
      end
    end
  else
    stores[storeId] = storeData
  end

  -- Actualizar la NUI si el menú de gestión de este negocio está abierto
  if currentTuningManagement and currentTuningManagement == storeId then
    if updateData and updateData.sub then
      if updateData.sub == "employees" then
        -- Recargar lista de empleados desde el servidor
        CL.GetEmployees(function(employees)
          SendNUIMessage({
            action         = "updateManagementMenu",
            storeData      = stores[currentTuningManagement],
            employees      = employees,
            employeesCount = #employees
          })
        end, Config.TuningPoints[currentTuningManagement].job)
      else
        -- FIX: para balance, announcements y cualquier otro sub → actualizar la NUI igualmente
        local balanceToSend = nil
        if not Config.UseBuildInCompanyBalance and newBalance ~= 0 then
          balanceToSend = tostring(newBalance)
        end
        SendNUIMessage({
          action         = "updateManagementMenu",
          storeData      = stores[currentTuningManagement],
          societyBalance = balanceToSend
        })
      end
    else
      -- Actualización general del menú (múltiples campos)
      local balanceToSend = nil
      if not Config.UseBuildInCompanyBalance and tonumber(newBalance) and tostring(newBalance) then
        balanceToSend = tostring(newBalance)
      end

      SendNUIMessage({
        action          = "updateManagementMenu",
        storeData       = stores[currentTuningManagement],
        societyBalance  = balanceToSend
      })
    end
  end
end)

-- ===== Evento de red: jugador tuner desconectado durante una sesión =====
RegisterNetEvent("zyra_tuning:playerDisconnected")
AddEventHandler("zyra_tuning:playerDisconnected", function()
  if cacheTune then
    if cacheTune.vehicle then
      if not cacheTune.paid then
        SendNUIMessage({ action = "close" })
        FreezeEntityPosition(cacheTune.vehicle, false)
        Entity(cacheTune.vehicle).state:set("tuningVehicle", false, true)

        if Config.UseStanceSystem then
          SetStanceWheelOffset(cacheTune.vehicle, "front", cacheTune.currentStanceValues[1])
          SetStanceWheelOffset(cacheTune.vehicle, "rear",  cacheTune.currentStanceValues[2])
          SetStanceWheelRotation(cacheTune.vehicle, "front", cacheTune.currentStanceValues[3])
          SetStanceWheelRotation(cacheTune.vehicle, "rear",  cacheTune.currentStanceValues[4])

          if Entity(cacheTune.vehicle).state.WheelsStance then
            Entity(cacheTune.vehicle).state:set("WheelsStance", {
              offsetF = cacheTune.currentStanceValues[1],
              offsetR = cacheTune.currentStanceValues[2],
              rotF    = cacheTune.currentStanceValues[3],
              rotR    = cacheTune.currentStanceValues[4]
            }, true)
          end
        end
      end
    end

    cacheTune = {}
    closeTuning()
  end

  -- Limpiar misión activa si la había
  if missionData then
    if missionData.npcModel and missionData.npc then
      if DoesEntityExist(missionData.npc) then
        DeletePed(missionData.npc)
      end

      if missionData.vehicle and DoesEntityExist(missionData.vehicle) then
        DeleteVehicle(missionData.vehicle)
      end
    end
  end
end)

-- ===== Evento de red: reiniciar propiedades de un vehículo (por matrícula) =====
RegisterNetEvent("zyra_tuning:resetVehicle")
AddEventHandler("zyra_tuning:resetVehicle", function(netId, properties)
  local vehicle = NetworkGetEntityFromNetworkId(netId)

  if properties ~= nil and DoesEntityExist(vehicle) then
    if Config.Core == "ESX" then
      ESX.Game.SetVehicleProperties(vehicle, properties)
    elseif Config.Core == "QB-Core" then
      QBCore.Functions.SetVehicleProperties(vehicle, properties)
    end

    Entity(vehicle).state:set(Config.VehiclePropertiesStateBag or "VehicleProperties", properties, true)
  end
end)

-- ===== Evento de red: generar un código de descuento único =====
RegisterNetEvent("zyra_tuning:generateDiscountCode")
AddEventHandler("zyra_tuning:generateDiscountCode", function(mechanicPoint, percentage, count, isAdmin)
  local generatedCode      = nil
  local codeIsUnique       = false
  local waitingForCallback = false  -- FIX: evita lanzar múltiples callbacks a la vez

  while not codeIsUnique do
    -- Solo genera y lanza el callback si no hay uno pendiente
    if not waitingForCallback then
      math.randomseed(GetGameTimer())
      generatedCode      = GetRandomChar(Config.DiscountCodeLength)
      waitingForCallback = true  -- bloquea nuevas iteraciones hasta recibir respuesta

      -- El servidor devuelve `true` si el código YA EXISTE (colisión) y `false`
      -- cuando estaba libre (en cuyo caso el propio servidor ya lo insertó).
      -- Por tanto paramos al recibir `false` (código creado) y solo reintentamos
      -- en caso de colisión. Antes estaba invertido -> insertaba codigos infinitos.
      local onCheckResult = function(codeAlreadyExists)
        waitingForCallback = false  -- libera el loop cuando el servidor responde
        if codeAlreadyExists then return end  -- colisión: regenerar
        codeIsUnique = true                    -- código libre y ya creado por el server
      end

      if Config.Core == "ESX" then
        ESX.TriggerServerCallback("zyra_tuning:isCodeExist", onCheckResult, {
          code          = generatedCode,
          mechanicPoint = mechanicPoint,
          percentage    = percentage,
          countToUse    = count,
          isAdmin       = isAdmin
        })
      elseif Config.Core == "QB-Core" then
        QBCore.Functions.TriggerCallback("zyra_tuning:isCodeExist", onCheckResult, {
          code          = generatedCode,
          mechanicPoint = mechanicPoint,
          percentage    = percentage,
          countToUse    = count,
          isAdmin       = isAdmin
        })
      end
    end

    Citizen.Wait(100)  -- espera corta para no bloquear el hilo, el callback llega en ~200-500ms
  end
end)

-- ===== Evento: menú qb-menu cerrado (cancelar solicitud pendiente) =====
local pendingTuneRequestTarget = nil
local tuneRequestAccepted      = false

AddEventHandler("qb-menu:client:menuClosed", function()
  if pendingTuneRequestTarget and not tuneRequestAccepted then
    TriggerServerEvent("zyra_tuning:rejectTuneRequest", pendingTuneRequestTarget)
    tuneRequestAccepted       = false
    pendingTuneRequestTarget  = nil
  end
end)

-- ===== Evento de red: marcar solicitud de tuning como enviada =====
RegisterNetEvent("zyra_tuning:setRequestStatus")
AddEventHandler("zyra_tuning:setRequestStatus", function()
  isSendRequest = true
end)

-- ===== Evento de red: recibir solicitud de tuning de un cliente =====
RegisterNetEvent("zyra_tuning:getTuneRequest")
AddEventHandler("zyra_tuning:getTuneRequest", function(fromPlayer, tuneData)
  TriggerServerEvent("zyra_tuning:setRequestStatus", fromPlayer)

  if Config.UseCustomQuestionMenu then
    CL.CustomQuestionMenu(fromPlayer, tuneData)
    return
  end

  local menu = Config.Menu

  if menu == "esx_menu_default" then
    ESX.UI.Menu.Open(
      "default",
      GetCurrentResourceName(),
      "zyra_tuning_menu_tuning_request",
      {
        title = TRANSLATE("menu.title.tune_request", fromPlayer),
        elements = {
          { label = TRANSLATE("menu.element.tune_request_accept"), value = 1 },
          { label = TRANSLATE("menu.element.tune_request_reject"), value = 2 }
        },
        align = Config.ESXMenuDefault_Align
      },
      function(data, menu)
        menu.close()
        if data.current.value == 1 then
          TriggerServerEvent("zyra_tuning:acceptTuneRequest", fromPlayer, tuneData)
        else
          TriggerServerEvent("zyra_tuning:rejectTuneRequest", fromPlayer)
        end
      end,
      function(data, menu)
        TriggerServerEvent("zyra_tuning:rejectTuneRequest", fromPlayer)
        menu.close()
      end
    )

  elseif menu == "esx_context" then
    local contextAccepted = false

    ESX.OpenContext(Config.ESXMenuDefault_Align, {
      { title = TRANSLATE("menu.title.tune_request", fromPlayer), unselectable = true },
      { title = TRANSLATE("menu.element.tune_request_accept"), value = 1 },
      { title = TRANSLATE("menu.element.tune_request_reject"), value = 2 }
    },
    function(data, item)
      if item.value == 1 then
        contextAccepted = true
        TriggerServerEvent("zyra_tuning:acceptTuneRequest", fromPlayer, tuneData)
      else
        TriggerServerEvent("zyra_tuning:rejectTuneRequest", fromPlayer)
      end
      ESX.CloseContext()
    end,
    function()
      if not contextAccepted then
        TriggerServerEvent("zyra_tuning:rejectTuneRequest", fromPlayer)
        contextAccepted = false
      end
    end)

  elseif menu == "qb-menu" then
    pendingTuneRequestTarget = fromPlayer

    exports["qb-menu"]:openMenu({
      { isMenuHeader = true, header = TRANSLATE("menu.title.tune_request", fromPlayer) },
      {
        header = TRANSLATE("menu.element.tune_request_accept"),
        params = {
          isAction = true,
          event = function()
            tuneRequestAccepted = true
            TriggerServerEvent("zyra_tuning:acceptTuneRequest", fromPlayer, tuneData)
          end
        }
      },
      {
        header = TRANSLATE("menu.element.tune_request_reject"),
        params = {
          isAction = true,
          event = function()
            tuneRequestAccepted = false
            TriggerServerEvent("zyra_tuning:rejectTuneRequest", fromPlayer)
          end
        }
      }
    })

  elseif menu == "ox_lib" then
    lib.registerContext({
      id       = "zyra_tuning-requestTune",
      title    = TRANSLATE("menu.title.tune_request", fromPlayer),
      canClose = false,
      onExit   = function() TriggerServerEvent("zyra_tuning:rejectTuneRequest", fromPlayer) end,
      onClose  = function() TriggerServerEvent("zyra_tuning:rejectTuneRequest", fromPlayer) end,
      options  = {
        {
          title    = TRANSLATE("menu.element.tune_request_accept"),
          onSelect = function()
            TriggerServerEvent("zyra_tuning:acceptTuneRequest", fromPlayer, tuneData)
          end
        },
        {
          title    = TRANSLATE("menu.element.tune_request_reject"),
          onSelect = function()
            TriggerServerEvent("zyra_tuning:rejectTuneRequest", fromPlayer)
          end
        }
      }
    })
    lib.showContext("zyra_tuning-requestTune")
  end
end)

-- ===== Evento de red: solicitud de tuning aceptada =====
RegisterNetEvent("zyra_tuning:acceptedTuneRequest")
AddEventHandler("zyra_tuning:acceptedTuneRequest", function(tunerName, tuneData, role)
  if role == "requester" then
    -- Soy el cliente: pagar al tuner
    local onPlateVerified = function(plateIsFree)
      if not plateIsFree then return end

      local onPaymentResult = function(paymentSuccess)
        if paymentSuccess then
          cacheTune.paid = true
          cacheTune.currentProperties.wheels = GetVehicleWheelType(cacheTune.vehicle)

          if Config.Core == "ESX" then
            ESX.Game.SetVehicleProperties(cacheTune.vehicle, cacheTune.lastProperties)
          else
            QBCore.Functions.SetVehicleProperties(cacheTune.vehicle, cacheTune.lastProperties)
          end

          Entity(cacheTune.vehicle).state:set(
            Config.VehiclePropertiesStateBag or "VehicleProperties",
            cacheTune.lastProperties, true
          )

          SendNUIMessage({ action = "close" })
          TriggerServerEvent("zyra_tuning:sendTuneData", tunerName, cacheTune)
          isSendRequest = false
          TaskLeaveVehicle(PlayerPedId(), cacheTune.vehicle, 0)
          Config.Notification(TRANSLATE("notify.tuner_accepted_your_request", tunerName), 4500, "success")
        else
          isSendRequest = false
          Config.Notification(TRANSLATE(cacheTune.payFromSociety and "notify.society_enought_money" or "notify.enought_money"), 4500, "error")
        end
      end

      if Config.Core == "ESX" then
        ESX.TriggerServerCallback("zyra_tuning:payForSelected", onPaymentResult, cacheTune.moneyType, cacheTune, tunerName)
      else
        QBCore.Functions.TriggerCallback("zyra_tuning:payForSelected", onPaymentResult, cacheTune.moneyType, cacheTune, tunerName)
      end
    end

    if Config.Core == "ESX" then
      ESX.TriggerServerCallback("zyra_tuning:verifyPlateNotExist", onPlateVerified, cacheTune)
    else
      QBCore.Functions.TriggerCallback("zyra_tuning:verifyPlateNotExist", onPlateVerified, cacheTune)
    end

  elseif role == "tuner" then
    -- Soy el tuner: recibir el vehículo del cliente
    local vehicle = NetworkGetEntityFromNetworkId(tuneData.netId)
    tuneData.vehicle = vehicle

    Citizen.Wait(2000)
    cacheTune = tuneData

    if cacheTune.tuningId and Config.UseManualPartInstallation then
      Citizen.CreateThread(function()
        installationParts()
      end)
    end
  end
end)

-- ===== Evento de red: solicitud de tuning rechazada =====
RegisterNetEvent("zyra_tuning:rejectedTuneRequest")
AddEventHandler("zyra_tuning:rejectedTuneRequest", function(tunerName)
  isSendRequest = false
  Config.Notification(TRANSLATE("notify.tuner_rejected_your_request", tunerName), 4500, "error")
end)

-- ===== Evento de red: reset del estado de solicitud (ya procesada) =====
RegisterNetEvent("zyra_tuning:setRequestStatus")
AddEventHandler("zyra_tuning:setRequestStatus", function()
  isSendRequest = false
end)

-- ===== Evento de red: recibir factura a pagar =====
RegisterNetEvent("zyra_tuning:getBill")
AddEventHandler("zyra_tuning:getBill", function(fromPlayer, billData)
  billFrom  = fromPlayer
  billCache = billData

  for _, item in pairs(billCache.optionsList) do
    if item then
      SendNUIMessage({
        action       = "updateReceipt",
        modType      = item.modType,
        modLabel     = item.modLabel,
        label        = item.label,
        price        = item.price,
        priceWithTax = item.priceWithTax,
        discount     = billCache.appliedDiscountCodePercentage
      })
    end
  end

  SetNuiFocus(true, true)
  SendNUIMessage({
    action     = "openReceipt",
    totalPrice = billCache.totalPrice,
    discount   = billCache.appliedDiscountCodePercentage
  })
end)

-- ===== Evento de red: respuesta a la factura enviada =====
RegisterNetEvent("zyra_tuning:getBillFeedback")
AddEventHandler("zyra_tuning:getBillFeedback", function(role, billData, status)
  if role == "customer" then
    -- La factura fue cancelada por el tuner
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeReceipt" })
    billFrom  = nil
    billCache = {}
    return
  end

  if status == "wait" then
    -- El cliente aún no ha respondido
    SendNUIMessage({ action = "billFeedback", status = 1 })
    SetNuiFocus(true, false)
    return
  end

  -- El cliente respondió: restaurar foco total y mostrar feedback
  SetNuiFocus(true, true)
  SendNUIMessage({ action = "billFeedback" })

  if status == "paid" then
    cacheTune.paid = true
    cacheTune.currentProperties.wheels = GetVehicleWheelType(cacheTune.vehicle)

    if Config.Core == "ESX" then
      ESX.Game.SetVehicleProperties(cacheTune.vehicle, cacheTune.currentProperties)
    else
      QBCore.Functions.SetVehicleProperties(cacheTune.vehicle, cacheTune.currentProperties)
    end

    Entity(cacheTune.vehicle).state:set(
      Config.VehiclePropertiesStateBag or "VehicleProperties",
      cacheTune.currentProperties, true
    )

    SendNUIMessage({ action = "close" })
  end

  isSendRequest = false
end)

-- ===== Evento de red: vehículo actualizado por el servidor =====
RegisterNetEvent("zyra_tuning:updatedVehicle")
AddEventHandler("zyra_tuning:updatedVehicle", function(data)
  CL.UpdatedVehicle(data.vehicle, data.lastProperties, data.currentProperties)
end)

-- ===== Evento de red: notificación genérica del servidor =====
RegisterNetEvent("zyra_tuning:notification")
AddEventHandler("zyra_tuning:notification", Config.Notification)