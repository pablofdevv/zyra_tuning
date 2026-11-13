

--- Open the business management ("boss") menu for a tuning point.
function openBossMenu(storeId)
    if waitingForLoadAfterRestart then return end

    local point = Config.TuningPoints[storeId]

    -- Build + send the NUI management payload.
    local function sendManagementMenu(employees, resumes, taxes, withCityhall)
        currentTuningManagement = storeId
        local payload = {
            action         = "openManagementMenu",
            storeData      = stores[storeId],
            storeCfg       = point,
            employees      = employees,
            employeesCount = #employees,
            isEmployee     = CL.IsEmployee(point.job),
            isManager      = CL.IsManager(point.job, storeId),
            isBoss         = CL.IsBoss(point.job, storeId),
        }
        if withCityhall then
            payload.cityhallGrades   = CL.IsAllowedCityhall(point.job, storeId)
            payload.isResumesAllowed = (Config.UseCityHallResumes
                and exports[Config.ZYRACityHallResource]:isResumesAllowed(point.job)) or false
            payload.resumes          = resumes
            payload.isTaxesAllowed   = Config.UseCityHallTaxes
            payload.taxes            = taxes
        end
        SendNUIMessage(payload)
    end

    if Config.UseZYRACityHall then
        local function onBusinessData(resumes, taxes)
            CL.GetEmployees(function(employees)
                sendManagementMenu(employees, resumes, taxes, true)
            end, point.job)
        end
        if Config.Core == "ESX" then
            ESX.TriggerServerCallback("zyra_cityhall:getBusinessData", onBusinessData,
                Config.UseCityHallResumes, Config.UseCityHallTaxes)
        else
            QBCore.Functions.TriggerCallback("zyra_cityhall:getBusinessData", onBusinessData,
                Config.UseCityHallResumes, Config.UseCityHallTaxes)
        end
    else
        CL.GetEmployees(function(employees)
            sendManagementMenu(employees, nil, nil, false)
        end, point.job)
    end

    isManagementOpened = true
    SetNuiFocus(true, true)

    if not Config.UseBuildInCompanyBalance then
        Citizen.Wait(300)
        TriggerServerEvent(Config.ESXSocietyEvents.check, point.job)
    end
end

--- Close the management menu.
function closeManagementMenu()
    SendNUIMessage({ action = "closeManagementMenu" })
    currentTuningManagement = nil
    isManagementOpened = false
    SetNuiFocus(false, false)
end

-- Register ox_target zones for the boss menu (when target mode is enabled).
Citizen.CreateThread(function()
    if not (Config.UseTargetSystemForBossMenu and Config.UseTarget) then return end
    for storeId, point in pairs(Config.TuningPoints) do
        if point.markerBossMenu and point.job then
            CL.Target("bossmenu", {
                coords = point.markerBossMenu.coords.xyz,
                job    = point.job,
                label  = Config.Translate[Config.Language]["target.bossmenu"].label,
                icon   = Config.Translate[Config.Language]["target.bossmenu"].icon,
            }, function()
                openBossMenu(storeId)
            end)
        end
    end
end)

-- Marker + keypress fallback for opening the boss menu.
Citizen.CreateThread(function()
    local helpShown = false
    while true do
        if not Config.UseTuningPoints then break end
        if Config.UseTargetSystemForBossMenu then break end

        local helpText     = false
        local idle         = true
        local playerCoords = GetEntityCoords(PlayerPedId())

        for storeId, point in pairs(Config.TuningPoints) do
            local marker = point.markerBossMenu
            if point.job and marker and marker.enabled and marker.coords then
                local dist = #(playerCoords - marker.coords)
                if dist < marker.distanceToSee and point.job then
                    marker.hasAccessToThis = false
                    if PlayerData and CL.getPlayerJob("table")
                        and CL.getPlayerJob("name") == point.job
                    then
                        idle = false
                        DrawMarker(marker.id,
                            marker.coords.x, marker.coords.y, marker.coords.z + (marker.zOffset or 0.2),
                            0, 0, 0, 0, 0, 0,
                            marker.size,
                            marker.color.r, marker.color.g, marker.color.b, marker.color.a,
                            marker.bobUpAndDown or false, false, false, marker.rotate, false, false, false)

                        if dist < (marker.distanceToAccess * 3.5) then
                            if Config.Interact.Enabled then
                                helpText = TRANSLATE("help.open_bossmenu")
                            elseif Config.Core == "ESX" then
                                ESX.ShowHelpNotification(TRANSLATE("help.open_bossmenu"))
                            end
                            if dist < marker.distanceToAccess and IsControlJustPressed(0, Config.KeyToAccess) then
                                helpText = false
                                openBossMenu(storeId)
                            end
                        end
                    end
                end
            end
        end

        if helpText and not helpShown then
            helpShown = true
            Config.Interact.Open(helpText)
        elseif not helpText and helpShown then
            helpShown = false
            Config.Interact.Close()
        end

        Citizen.Wait(idle and 2000 or 1)
    end
end)