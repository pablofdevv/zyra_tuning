missionData = {}

if not Config.UseMissions then
    return
end

-- ============================================================
-- updateMissionBlip(blipType, checkOnly)
--   blipType  : string key into Config.MissionBlips ("mission", "back", nil, etc.)
--   checkOnly : if true, just removes the old blip and returns true without creating a new one
-- ============================================================
local function updateMissionBlip(blipType, checkOnly)
    if missionData.blip then
        RemoveBlip(missionData.blip)
        Citizen.Wait(20)
    end

    if checkOnly then
        return true
    end

    local blip
    if blipType == "mission" then
        blip = AddBlipForCoord(missionData.localization.vehicle.xyz)
        if not blip then
            blip = AddBlipForCoord(missionData.tuningTable.vehicleSpawn.xyz)
        end
    else
        blip = AddBlipForCoord(missionData.tuningTable.vehicleSpawn.xyz)
    end

    missionData.blip = blip

    local cfg = Config.MissionBlips[blipType]
    SetBlipSprite(blip, cfg.sprite)
    SetBlipDisplay(blip, cfg.display)
    SetBlipScale(blip, cfg.scale)
    SetBlipColour(blip, cfg.color)
    SetBlipAsShortRange(blip, true)
    SetBlipRoute(blip, true)
    SetBlipRouteColour(blip, cfg.routeColor)
    BeginTextCommandSetBlipName("STRING")
    AddTextComponentString(cfg)
    EndTextCommandSetBlipName(blip)
end

-- ============================================================
-- spawnMissionNpc()
--   Spawns the NPC and the customer vehicle, then randomly
--   assigns one damage type (missing wheel / no oil / no fuel /
--   faulty battery). Called when the player is close enough.
-- ============================================================
local function spawnMissionNpc()
    missionData.npc = SpawnPed(missionData.npcModel, missionData.localization.ped)

    if missionData.animation then
        PlayAnimation(missionData.npc, missionData.animation[1], missionData.animation[2], -1, 1)
    end

    RequestEntity(missionData.vehicleModel)

    local vehicle = CreateVehicle(
        joaat(missionData.vehicleModel),
        missionData.localization.vehicle.xyz,
        missionData.localization.vehicle.w,
        true, true
    )
    missionData.vehicle = vehicle
    SetEntityHeading(vehicle, missionData.localization.vehicle.w)
    Citizen.Wait(500)
    FreezeEntityPosition(vehicle, true)

    missionData.damages = {}

    -- If a specific damage type was pre-set (used internally), apply it directly
    -- and skip the random rolls below.
    if missionData._forceDamage then
        local forced = missionData._forceDamage
        missionData._forceDamage = nil

        if forced == "noFuel" then
            missionData.damages.noFuel = true
            missionData.installationCoords = calculateInstallPosition(
                vehicle, "rear-left", vec(0.13, 0.73, 0.2)
            )
            missionData.tasks = {
                enterToVehicle  = false,
                diagnoseProblem = false,
                openTrunk       = false,
                getJerryCan     = false,
                refuelVehicle   = false,
                closeTrunk      = false,
            }
            SetVehicleFuelLevel(vehicle, 0.0)
        end
    end

    -- Roll for missing wheel (mutually exclusive, first roll wins)
    if next(missionData.damages) == nil then
        local roll = math.random(1, 100)
        if roll > 1 and roll < 10 then
            missionData.damages.missingFrontLeftWheel = true
            local boneIdx = GetEntityBoneIndexByName(vehicle, "wheel_lf")
            local bonePos = GetWorldPositionOfEntityBone(vehicle, boneIdx)
            missionData.installationCoords = bonePos.xyz
            Citizen.Wait(20)
            BreakOffVehicleWheel(vehicle, 0, false, true, false, false)
            missionData.tasks = { openTrunk = false, getWheel = false, installWheel = false, closeTrunk = false }
        elseif roll > 20 and roll < 30 then
            missionData.damages.missingFrontRightWheel = true
            local boneIdx = GetEntityBoneIndexByName(vehicle, "wheel_rf")
            local bonePos = GetWorldPositionOfEntityBone(vehicle, boneIdx)
            missionData.installationCoords = bonePos.xyz
            BreakOffVehicleWheel(vehicle, 1, false, true, false, false)
            Citizen.Wait(20)
            missionData.tasks = { openTrunk = false, getWheel = false, installWheel = false, closeTrunk = false }
        elseif roll > 40 and roll < 50 then
            missionData.damages.missingRearLeftWheel = true
            local boneIdx = GetEntityBoneIndexByName(vehicle, "wheel_lr")
            local bonePos = GetWorldPositionOfEntityBone(vehicle, boneIdx)
            missionData.installationCoords = bonePos.xyz
            BreakOffVehicleWheel(vehicle, 2, false, true, false, false)
            Citizen.Wait(20)
            missionData.tasks = { openTrunk = false, getWheel = false, installWheel = false, closeTrunk = false }
        elseif roll > 60 and roll < 70 then
            missionData.damages.missingRearRightWheel = true
            local boneIdx = GetEntityBoneIndexByName(vehicle, "wheel_rr")
            local bonePos = GetWorldPositionOfEntityBone(vehicle, boneIdx)
            missionData.installationCoords = bonePos.xyz
            Citizen.Wait(20)
            BreakOffVehicleWheel(vehicle, 3, false, true, false, false)
            missionData.tasks = { openTrunk = false, getWheel = false, installWheel = false, closeTrunk = false }
        end
    end

    -- Roll for missing oil (only if no wheel damage was assigned)
    if next(missionData.damages) == nil then
        local roll = math.random(1, 100)
        if roll > 1 and roll < 30 then
            missionData.damages.missingOil = true
            SetVehicleOilLevel(vehicle, 0.0)
            local offset = Config.UseTarget and vec(0.0, -0.65, 0.2) or vec(0.0, 0.2, 0.2)
            missionData.installationCoords = calculateInstallPosition(vehicle, "front", offset)
            missionData.tasks = {
                openHood = false, diagnoseProblem = false, openTrunk = false,
                getOil = false, addOil = false, closeHood = false, closeTrunk = false
            }
        end
    end

    -- Roll for no fuel (only if still no damage)
    if next(missionData.damages) == nil then
        local roll = math.random(1, 100)
        if roll > 80 and roll < 100 then
            missionData.damages.noFuel = true
            missionData.installationCoords = calculateInstallPosition(
                vehicle, "rear-left", vec(0.13, 0.73, 0.2)
            )
            missionData.tasks = {
                enterToVehicle = false, diagnoseProblem = false, openTrunk = false,
                getJerryCan = false, refuelVehicle = false, closeTrunk = false
            }
            SetVehicleFuelLevel(vehicle, 0.0)
        end
    end

    -- Fallback: faulty battery (if nothing else was assigned)
    if next(missionData.damages) == nil then
        missionData.damages.faultyBattery = true
        local offset = Config.UseTarget and vec(0.0, -0.65, 0.2) or vec(0.0, 0.2, 0.2)
        missionData.installationCoords = calculateInstallPosition(vehicle, "front", offset)
        missionData.tasks = { openHood = false, diagnoseProblem = false, fixBattery = false, closeHood = false }
        SetVehicleEngineHealth(vehicle, 0.0)
        SetVehicleFuelLevel(vehicle, 0.0)
    end

    CL.OnMissionVehicle(vehicle)
end

-- ============================================================
-- Helper: draw a "part" marker at coords using Config.Markers[markerKey]
-- ============================================================
local function drawPartMarker(coords)
    local m = Config.Markers.part
    local zOffset = (m.zOffset or 0.2)
    DrawMarker(m.id, coords.x, coords.y, coords.z + zOffset, 0.0, 0.0, 0.0,
        m.rotation[1], m.rotation[2], m.rotation[3],
        m.size.x, m.size.y, m.size.z,
        m.color.r, m.color.g, m.color.b, m.color.a,
        m.bobUpAndDown, false, false, m.rotate, nil, nil, nil)
end

-- Helper: draw an "installation" marker at coords
local function drawInstallationMarker(coords)
    local m = Config.Markers.installation
    local zOffset = (m.zOffset or 0.2)
    DrawMarker(m.id, coords.x, coords.y, coords.z + zOffset, 0.0, 0.0, 0.0,
        m.rotation[1], m.rotation[2], m.rotation[3],
        m.size.x, m.size.y, m.size.z,
        m.color.r, m.color.g, m.color.b, m.color.a,
        m.bobUpAndDown, false, false, m.rotate, nil, nil, nil)
end

-- Helper: show ESX help notification
local function showESXHelp(key)
    if Config.UseHelpNotify and Config.Core == "ESX" then
        ESX.ShowHelpNotification(TRANSLATE(key))
    end
end

-- Helper: close Interact menu if enabled
local function closeInteract()
    if Config.Interact.Enabled then
        Config.Interact.Close()
    end
end

-- Helper: register a target zone and store the handle in missionData.target
local function registerTarget(zoneType, zoneData, callback)
    missionData.target = CL.Target(zoneType, zoneData, callback)
    Citizen.Wait(20)
end

-- Helper: wait until missionData.target is cleared (target callback sets it to nil)
local function waitForTargetDone()
    while missionData.target do
        Citizen.Wait(200)
    end
end

-- ============================================================
-- Phase helpers called inside runMission()
-- ============================================================

-- Handles the "talk with NPC" interaction (both marker and target paths)
local function handleNpcConversation(ped)
    local function doConversation()
        closeInteract()
        if Config.UseProgressBar then
            CL.ProgressBar(TRANSLATE("progressbar.mission:conversation_with_customer"), 9650)
        end
        PlayAnimation(ped, "rcmjosh1", "idle", 9500, 1)
        Citizen.Wait(120)
        PlayAnimation(missionData.npc, "amb@world_human_hang_out_street@male_c@idle_a", "idle_c", 9500, 1)
        Citizen.Wait(9650)
        Config.Notification(TRANSLATE("notify.mission:start_work"), 4000, "success")
        Citizen.Wait(20)

        if missionData.animation then
            PlayAnimation(missionData.npc, missionData.animation[1], missionData.animation[2], -1, 1)
        end

        local hasMissingWheel = missionData.damages.missingFrontLeftWheel
            or missionData.damages.missingFrontRightWheel
            or missionData.damages.missingRearLeftWheel
            or missionData.damages.missingRearRightWheel

        if hasMissingWheel then
            local offset = vec(0.0, -0.2, 0.2)
            missionData.getPartsCoords = calculateInstallPosition(missionData.mechanicVehicle, "rear", offset)
            Citizen.Wait(5)
        end
    end
    return doConversation
end

-- ============================================================
-- runMission()
--   Main mission coroutine. Runs the full lifecycle:
--   1) Wait for player to reach vehicle (spawns NPC when close)
--   2) Talk to NPC
--   3) Fix the damage (wheel / oil / fuel / battery)
--   4) Collect reward from NPC
--   5) Return mechanic vehicle, complete mission
-- ============================================================
local function runMission()
    updateMissionBlip("mission")

    -- Phase 1: Wait until player is within 125 m of the vehicle spawn
    while true do
        local ped = PlayerPedId()
        local playerPos = GetEntityCoords(ped)
        local dist = #(playerPos - missionData.localization.vehicle.xyz)
        if dist < 125.0 then
            spawnMissionNpc()
            break
        end
        Citizen.Wait(400)
    end

    -- Phase 2: Talk with NPC
    if Config.UseTarget then
        -- Target path: register a target zone on the NPC
        local npcPos = GetEntityCoords(missionData.npc)
        local zoneData = {
            coords = npcPos,
            size = vec(2.0, 2.4, 2.0),
            vehicleHeading = GetEntityHeading(missionData.npc),
            icon = "fa-solid fa-comments",
            label = TRANSLATE("target.mission.conversation_with_customer"),
        }
        local function targetCallback()
            if missionData.usedTarget then return end
            missionData.usedTarget = true
            local localPed = PlayerPedId()

            if Config.UseProgressBar then
                CL.ProgressBar(TRANSLATE("progressbar.mission:conversation_with_customer"), 9650)
            end
            PlayAnimation(localPed, "rcmjosh1", "idle", 9500, 1)
            Citizen.Wait(120)
            PlayAnimation(missionData.npc, "amb@world_human_hang_out_street@male_c@idle_a", "idle_c", 9500, 1)
            Citizen.Wait(9650)
            Config.Notification(TRANSLATE("notify.mission:start_work"), 4000, "success")
            Citizen.Wait(20)

            if missionData.animation then
                PlayAnimation(missionData.npc, missionData.animation[1], missionData.animation[2], -1, 1)
            end

            local hasMissingWheel = missionData.damages.missingFrontLeftWheel
                or missionData.damages.missingFrontRightWheel
                or missionData.damages.missingRearLeftWheel
                or missionData.damages.missingRearRightWheel

            if hasMissingWheel then
                missionData.getPartsCoords = calculateInstallPosition(
                    missionData.mechanicVehicle, "rear", vec(0.0, -0.1, 0.2)
                )
                Citizen.Wait(5)
            end

            CL.Target("remove-zone", missionData.target)
            missionData.target = nil
            missionData.usedTarget = false
        end
        registerTarget("part", zoneData, targetCallback)
        waitForTargetDone()
    else
        -- Marker path: wait for player to approach NPC and press E
        local farFromNpc = true
        local interactOpen = false
        local interactLabel = false

        while true do
            local ped = PlayerPedId()
            local playerPos = GetEntityCoords(ped)
            local npcPos = GetEntityCoords(missionData.npc)
            local dist = #(playerPos - npcPos)
            local cfg = Config.Markers.talkWithNpc

            if dist < cfg.distanceToSee then
                farFromNpc = false
                if Config.UseMarkers then
                    DrawMarker(cfg.id,
                        npcPos.x, npcPos.y, npcPos.z + 1.0,
                        0.0, 0.0, 0.0,
                        cfg.rotation[1], cfg.rotation[2], cfg.rotation[3],
                        cfg.size.xyz,
                        cfg.color.r, cfg.color.g, cfg.color.b, cfg.color.a,
                        cfg.bobUpAndDown, false, false, cfg.rotate, nil, nil, false)
                end
                -- Config.UseText3D block intentionally empty (no-op in original)

                if dist < cfg.distanceToAccess then
                    if Config.Interact.Enabled then
                        interactLabel = true
                    else
                        showESXHelp("help.mission.conversation_with_customer")
                    end

                    if IsControlJustPressed(0, 38) then
                        interactLabel = false
                        closeInteract()
                        if Config.UseProgressBar then
                            CL.ProgressBar(TRANSLATE("progressbar.mission:conversation_with_customer"), 9650)
                        end
                        PlayAnimation(ped, "rcmjosh1", "idle", 9500, 1)
                        Citizen.Wait(120)
                        PlayAnimation(missionData.npc, "amb@world_human_hang_out_street@male_c@idle_a", "idle_c", 9500, 1)
                        Citizen.Wait(9650)
                        Config.Notification(TRANSLATE("notify.mission:start_work"), 4000, "success")
                        Citizen.Wait(20)

                        if missionData.animation then
                            PlayAnimation(missionData.npc, missionData.animation[1], missionData.animation[2], -1, 1)
                        end

                        local hasMissingWheel = missionData.damages.missingFrontLeftWheel
                            or missionData.damages.missingFrontRightWheel
                            or missionData.damages.missingRearLeftWheel
                            or missionData.damages.missingRearRightWheel

                        if hasMissingWheel then
                            missionData.getPartsCoords = calculateInstallPosition(
                                missionData.mechanicVehicle, "rear", vec(0.0, -0.2, 0.2)
                            )
                            Citizen.Wait(5)
                        end
                        break
                    end
                end
            else
                farFromNpc = true
            end

            if interactLabel and not interactOpen then
                interactOpen = true
                Config.Interact.Open(TRANSLATE("help.mission.conversation_with_customer"))
            elseif not interactLabel and interactOpen then
                interactOpen = false
                Config.Interact.Close()
            end

            Citizen.Wait(farFromNpc and 500 or 1)
        end
    end

    -- Phase 3: Fix the damage
    -- This loop runs every frame (Wait(1)) while any damage is active.
    -- It handles all four damage types sequentially via task flags.
    local interactLabel = false
    local interactOpen = false

    while true do
        interactLabel = false
        local ped = PlayerPedId()
        local playerPos = GetEntityCoords(ped)
        local hasDamage = false

        -- ---- Missing Wheel ----
        local hasMissingWheel = missionData.damages.missingFrontLeftWheel
            or missionData.damages.missingFrontRightWheel
            or missionData.damages.missingRearLeftWheel
            or missionData.damages.missingRearRightWheel

        if hasMissingWheel then
            hasDamage = true

            if not missionData.tasks.openTrunk then
                -- Step: open trunk
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:open_trunk_doors"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "rcmepsilonism8", "bag_handler_close_trunk_walk_right", 1200, 1)
                            Citizen.Wait(1100)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 2, false, false)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 3, false, false)
                            Citizen.Wait(110)
                            missionData.tasks.openTrunk = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:open_trunk")
                        else
                            showESXHelp("help.mission:open_trunk")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "rcmepsilonism8", "bag_handler_close_trunk_walk_right", 1200, 1)
                            Citizen.Wait(1100)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 2, false, false)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 3, false, false)
                            Citizen.Wait(110)
                            missionData.tasks.openTrunk = true
                        end
                    end
                end

            elseif not missionData.tasks.getWheel then
                -- Step: get wheel from trunk
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:take_wheel"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "random@domestic", "pickup_low", 500, 1)
                            if Config.UseProgressBar then
                                CL.ProgressBar(TRANSLATE("progressbar.mission:taking_wheel"), 500)
                            end
                            Citizen.Wait(500)
                            PlayAnimation(ped, "anim@heists@box_carry@", "idle", -1, 51, {
                                "prop_tornado_wheel",
                                {
                                    attachTo = ped,
                                    boneIndex = GetPedBoneIndex(ped, 28422),
                                    placement = { 0.0, -0.13, 0.1, 0.0, 280.0, 60.0 }
                                }
                            })
                            Config.Notification(TRANSLATE("notify.mission:you_taken_wheel"), 4000, "success")
                            missionData.tasks.getWheel = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:get_wheel")
                        else
                            showESXHelp("help.mission:get_wheel")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "random@domestic", "pickup_low", 500, 1)
                            if Config.UseProgressBar then
                                CL.ProgressBar(TRANSLATE("progressbar.mission:taking_wheel"), 500)
                            end
                            Citizen.Wait(500)
                            PlayAnimation(ped, "anim@heists@box_carry@", "idle", -1, 51, {
                                "prop_tornado_wheel",
                                {
                                    attachTo = ped,
                                    boneIndex = GetPedBoneIndex(ped, 28422),
                                    placement = { 0.0, -0.13, 0.1, 0.0, 280.0, 60.0 }
                                }
                            })
                            Config.Notification(TRANSLATE("notify.mission:you_taken_wheel"), 4000, "success")
                            missionData.tasks.getWheel = true
                        end
                    end
                end

            elseif not missionData.tasks.installWheel then
                -- Step: install wheel on customer vehicle
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:install_wheel"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "anim@amb@clubhouse@tutorial@bkr_tut_ig3@", "machinic_loop_mechandplayer", 8000, 1)
                            if Config.UseProgressBar then
                                CL.ProgressBar(TRANSLATE("progressbar.mission:installing_wheel"), 8000)
                            end
                            Citizen.Wait(8000)
                            StopAnimation(ped)
                            Config.Notification(TRANSLATE("notify.mission:you_installed_wheel"), 4000, "success")
                            missionData.tasks.installWheel = true
                            SetVehicleFixed(missionData.vehicle)
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    local m = Config.Markers.installation
                    local zOffset = (m.zOffset or 0.2)
                    DrawMarker(m.id or 2, missionData.installationCoords.x, missionData.installationCoords.y, missionData.installationCoords.z + zOffset, 0.0, 0.0, 0.0,
                        m.rotation[1], m.rotation[2], m.rotation[3],
                        0.5, 0.5, 0.5,
                        m.color.r, m.color.g, m.color.b, m.color.a,
                        m.bobUpAndDown, false, false, m.rotate, nil, nil, nil)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:install_wheel")
                        else
                            showESXHelp("help.mission:install_wheel")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "anim@amb@clubhouse@tutorial@bkr_tut_ig3@", "machinic_loop_mechandplayer", 8000, 1)
                            if Config.UseProgressBar then
                                CL.ProgressBar(TRANSLATE("progressbar.mission:installing_wheel"), 8000)
                            end
                            Citizen.Wait(8000)
                            StopAnimation(ped)
                            Config.Notification(TRANSLATE("notify.mission:you_installed_wheel"), 4000, "success")
                            missionData.tasks.installWheel = true
                            SetVehicleFixed(missionData.vehicle)
                        end
                    end
                end

            elseif not missionData.tasks.closeTrunk then
                -- Step: close trunk
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:close_trunk_doors"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "veh@std@ps@enter_exit", "d_close_out", 700, 1)
                            Citizen.Wait(600)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 2, false)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 3, false)
                            Citizen.Wait(110)
                            Config.Notification(TRANSLATE("notify.mission:closed_trunk"), 4000, "success")
                            missionData.tasks.closeTrunk = true
                            missionData.damages.missingFrontLeftWheel = false
                            missionData.damages.missingFrontRightWheel = false
                            missionData.damages.missingRearLeftWheel = false
                            missionData.damages.missingRearRightWheel = false
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:close_trunk")
                        else
                            showESXHelp("help.mission:close_trunk")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "veh@std@ps@enter_exit", "d_close_out", 700, 1)
                            Citizen.Wait(600)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 2, false)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 3, false)
                            Citizen.Wait(110)
                            Config.Notification(TRANSLATE("notify.mission:closed_trunk"), 4000, "success")
                            missionData.tasks.closeTrunk = true
                            missionData.damages.missingFrontLeftWheel = false
                            missionData.damages.missingFrontRightWheel = false
                            missionData.damages.missingRearLeftWheel = false
                            missionData.damages.missingRearRightWheel = false
                        end
                    end
                end
            end
        end

        -- ---- Missing Oil ----
        if missionData.damages.missingOil then
            hasDamage = true

            if not missionData.tasks.openHood then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:open_hood"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "anim@heists@prison_heistig1_p1_guard_checks_bus", "loop", 3500, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:opening_hood"), 3800) end
                            Citizen.Wait(3470)
                            ClearPedTasks(ped)
                            Citizen.Wait(1)
                            PlayAnimation(ped, "mp_action", "thanks_male_06", 455, 1)
                            Citizen.Wait(320)
                            SetVehicleDoorOpen(missionData.vehicle, 4, false, false)
                            Config.Notification(TRANSLATE("notify.mission:opened_hood"), 4000, "success")
                            missionData.tasks.openHood = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:open_hood")
                        else
                            showESXHelp("help.mission:open_hood")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "anim@heists@prison_heistig1_p1_guard_checks_bus", "loop", 3500, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:opening_hood"), 3800) end
                            Citizen.Wait(3470)
                            ClearPedTasks(ped)
                            Citizen.Wait(1)
                            PlayAnimation(ped, "mp_action", "thanks_male_06", 455, 1)
                            Citizen.Wait(320)
                            SetVehicleDoorOpen(missionData.vehicle, 4, false, false)
                            Config.Notification(TRANSLATE("notify.mission:opened_hood"), 4000, "success")
                            missionData.tasks.openHood = true
                        end
                    end
                end

            elseif not missionData.tasks.diagnoseProblem then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:diagnose_problem"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            local offset = Config.UseTarget and vec(0.0, -0.1, 0.2) or vec(0.0, -0.2, 0.2)
                            missionData.getPartsCoords = calculateInstallPosition(missionData.mechanicVehicle, "rear", offset)
                            PlayAnimation(ped, "random@train_tracks", "idle_e", 9500, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:diagnose_problem"), 9500) end
                            Citizen.Wait(9500)
                            Config.Notification(TRANSLATE("notify.mission:diagnosed_oil"), 6000, "info")
                            missionData.tasks.diagnoseProblem = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:diagnose_problem")
                        else
                            showESXHelp("help.mission:diagnose_problem")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            local offset = Config.UseTarget and vec(0.0, -0.1, 0.2) or vec(0.0, -0.2, 0.2)
                            missionData.getPartsCoords = calculateInstallPosition(missionData.mechanicVehicle, "rear", offset)
                            PlayAnimation(ped, "random@train_tracks", "idle_e", 9500, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:diagnose_problem"), 9500) end
                            Citizen.Wait(9500)
                            Config.Notification(TRANSLATE("notify.mission:diagnosed_oil"), 6000, "info")
                            missionData.tasks.diagnoseProblem = true
                        end
                    end
                end

            elseif not missionData.tasks.openTrunk then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:open_trunk_doors"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "rcmepsilonism8", "bag_handler_close_trunk_walk_right", 1200, 1)
                            Citizen.Wait(1100)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 2, false, false)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 3, false, false)
                            Citizen.Wait(110)
                            missionData.tasks.openTrunk = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:open_trunk")
                        else
                            showESXHelp("help.mission:open_trunk")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "rcmepsilonism8", "bag_handler_close_trunk_walk_right", 1200, 1)
                            Citizen.Wait(1100)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 2, false, false)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 3, false, false)
                            Citizen.Wait(110)
                            missionData.tasks.openTrunk = true
                        end
                    end
                end

            elseif not missionData.tasks.getOil then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:get_oil"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "random@domestic", "pickup_low", 500, 1, {
                                "prop_oiltub_05",
                                {
                                    attachTo = ped,
                                    boneIndex = GetPedBoneIndex(ped, 28422),
                                    placement = { 0.15, -0.05, -0.28, 25.0, 18.0, 240.0 }
                                }
                            })
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:taking_oil"), 500) end
                            Citizen.Wait(500)
                            Config.Notification(TRANSLATE("notify.mission:you_taken_oil"), 4000, "success")
                            missionData.tasks.getOil = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:get_oil")  -- original used "help.mission:get_oil" implied
                        else
                            showESXHelp("help.mission:get_oil")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "random@domestic", "pickup_low", 500, 1, {
                                "prop_oiltub_05",
                                {
                                    attachTo = ped,
                                    boneIndex = GetPedBoneIndex(ped, 28422),
                                    placement = { 0.15, -0.05, -0.28, 25.0, 18.0, 240.0 }
                                }
                            })
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:taking_oil"), 500) end
                            Citizen.Wait(500)
                            Config.Notification(TRANSLATE("notify.mission:you_taken_oil"), 4000, "success")
                            missionData.tasks.getOil = true
                        end
                    end
                end

            elseif not missionData.tasks.addOil then
                if Config.UseTarget then
                    -- (target zone for addOil handled inline in original; same coords as installationCoords)
                    if not missionData.target then
                        -- no explicit target zone in original for addOil when UseTarget; falls through to marker path
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:add_oil")
                        else
                            showESXHelp("help.mission:add_oil")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "mini@repair", "fixing_a_ped", 8000, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:refilling_oil"), 8000) end
                            Citizen.Wait(8000)
                            StopAnimation(ped)
                            Config.Notification(TRANSLATE("notify.mission:you_added_oil"), 4000, "success")
                            SetVehicleOilLevel(missionData.vehicle, 100.0)
                            missionData.tasks.addOil = true
                        end
                    end
                end

            elseif not missionData.tasks.closeHood then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:close_hood"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "veh@handler@ds@enter_exit", "d_open_out", 900, 1)
                            Citizen.Wait(840)
                            SetVehicleDoorShut(missionData.vehicle, 4, false)
                            Citizen.Wait(60)
                            Config.Notification(TRANSLATE("notify.mission:closed_hood"), 4000, "success")
                            missionData.tasks.closeHood = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:close_hood")
                        else
                            showESXHelp("help.mission:close_hood")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "veh@handler@ds@enter_exit", "d_open_out", 900, 1)
                            Citizen.Wait(840)
                            SetVehicleDoorShut(missionData.vehicle, 4, false)
                            Citizen.Wait(60)
                            Config.Notification(TRANSLATE("notify.mission:closed_hood"), 4000, "success")
                            missionData.tasks.closeHood = true
                        end
                    end
                end

            elseif not missionData.tasks.closeTrunk then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:close_trunk_doors"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "veh@std@ps@enter_exit", "d_close_out", 700, 1)
                            Citizen.Wait(600)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 2, false)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 3, false)
                            Citizen.Wait(110)
                            Config.Notification(TRANSLATE("notify.mission:closed_trunk"), 4000, "success")
                            missionData.tasks.closeTrunk = true
                            missionData.damages.missingOil = false
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:close_trunk")
                        else
                            showESXHelp("help.mission:close_trunk")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "veh@std@ps@enter_exit", "d_close_out", 700, 1)
                            Citizen.Wait(600)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 2, false)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 3, false)
                            Citizen.Wait(110)
                            Config.Notification(TRANSLATE("notify.mission:closed_trunk"), 4000, "success")
                            missionData.tasks.closeTrunk = true
                            missionData.damages.missingOil = false
                        end
                    end
                end
            end
        end

        -- ---- Faulty Battery ----
        if missionData.damages.faultyBattery then
            hasDamage = true

            if not missionData.tasks.openHood then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:open_hood"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "anim@heists@prison_heistig1_p1_guard_checks_bus", "loop", 3500, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:opening_hood"), 3800) end
                            Citizen.Wait(3470)
                            ClearPedTasks(ped)
                            Citizen.Wait(1)
                            PlayAnimation(ped, "mp_action", "thanks_male_06", 455, 1)
                            Citizen.Wait(320)
                            SetVehicleDoorOpen(missionData.vehicle, 4, false, false)
                            Config.Notification(TRANSLATE("notify.mission:opened_hood"), 4000, "success")
                            missionData.tasks.openHood = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        -- original here used "help.mission:open_trunk" as the help key (checked code at ~4793)
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:open_trunk")
                        else
                            showESXHelp("help.mission:open_trunk")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "anim@heists@prison_heistig1_p1_guard_checks_bus", "loop", 3500, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:opening_hood"), 3800) end
                            Citizen.Wait(3470)
                            ClearPedTasks(ped)
                            Citizen.Wait(1)
                            PlayAnimation(ped, "mp_action", "thanks_male_06", 455, 1)
                            Citizen.Wait(320)
                            SetVehicleDoorOpen(missionData.vehicle, 4, false, false)
                            Config.Notification(TRANSLATE("notify.mission:opened_hood"), 4000, "success")
                            missionData.tasks.openHood = true
                        end
                    end
                end

            elseif not missionData.tasks.diagnoseProblem then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:diagnose_problem"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            local offset = Config.UseTarget and vec(0.0, -0.1, 0.2) or vec(0.0, -0.2, 0.2)
                            missionData.getPartsCoords = calculateInstallPosition(missionData.mechanicVehicle, "rear", offset)
                            PlayAnimation(ped, "random@train_tracks", "idle_e", 9500, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:diagnose_problem"), 9500) end
                            Citizen.Wait(9500)
                            Config.Notification(TRANSLATE("notify.mission:diagnosed_battery"), 6000, "info")
                            missionData.tasks.diagnoseProblem = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:diagnose_problem")
                        else
                            showESXHelp("help.mission:diagnose_problem")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            local offset = Config.UseTarget and vec(0.0, -0.1, 0.2) or vec(0.0, -0.2, 0.2)
                            missionData.getPartsCoords = calculateInstallPosition(missionData.mechanicVehicle, "rear", offset)
                            PlayAnimation(ped, "random@train_tracks", "idle_e", 9500, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:diagnose_problem"), 9500) end
                            Citizen.Wait(9500)
                            Config.Notification(TRANSLATE("notify.mission:diagnosed_battery"), 6000, "info")
                            missionData.tasks.diagnoseProblem = true
                        end
                    end
                end

            elseif not missionData.tasks.fixBattery then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:fix_battery"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "mini@repair", "fixing_a_ped", 8000, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:fixing_battery"), 8000) end
                            Citizen.Wait(8000)
                            Config.Notification(TRANSLATE("notify.mission:cleaned_battery"), 6000, "success")
                            SetVehicleEngineHealth(missionData.vehicle, 100.0)
                            SetVehicleFuelLevel(missionData.vehicle, 100.0)
                            missionData.tasks.fixBattery = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:fix_battery")
                        else
                            showESXHelp("help.mission:fix_battery")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "mini@repair", "fixing_a_ped", 8000, 1)
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:fixing_battery"), 8000) end
                            Citizen.Wait(8000)
                            Config.Notification(TRANSLATE("notify.mission:cleaned_battery"), 6000, "success")
                            SetVehicleEngineHealth(missionData.vehicle, 100.0)
                            SetVehicleFuelLevel(missionData.vehicle, 100.0)
                            missionData.tasks.fixBattery = true
                        end
                    end
                end

            elseif not missionData.tasks.closeHood then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:close_hood"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "veh@handler@ds@enter_exit", "d_open_out", 900, 1)
                            Citizen.Wait(840)
                            SetVehicleDoorShut(missionData.vehicle, 4, false)
                            Citizen.Wait(60)
                            Config.Notification(TRANSLATE("notify.mission:closed_hood_salary"), 4000, "success")
                            missionData.tasks.closeHood = true
                            missionData.damages.faultyBattery = false
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:close_hood")
                        else
                            showESXHelp("help.mission:close_hood")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "veh@handler@ds@enter_exit", "d_open_out", 900, 1)
                            Citizen.Wait(840)
                            SetVehicleDoorShut(missionData.vehicle, 4, false)
                            Citizen.Wait(60)
                            Config.Notification(TRANSLATE("notify.mission:closed_hood_salary"), 4000, "success")
                            missionData.tasks.closeHood = true
                            missionData.damages.faultyBattery = false
                        end
                    end
                end
            end
        end

        -- ---- No Fuel ----
        if missionData.damages.noFuel then
            hasDamage = true

            if not missionData.tasks.enterToVehicle then
                -- Player must sit in the driver seat to diagnose
                local vehPos = missionData.localization.vehicle.xyz
                if #(playerPos - vehPos) < 5.0 then
                    if Config.Interact.Enabled then
                        interactLabel = TRANSLATE("help.mission:enter_to_vehicle")
                    else
                        showESXHelp("help.mission:enter_to_vehicle")
                    end
                    if IsPedInVehicle(ped, missionData.vehicle, false) then
                        if GetPedInVehicleSeat(missionData.vehicle, -1) == ped then
                            interactLabel = false
                            closeInteract()
                            missionData.tasks.enterToVehicle = true
                        end
                    end
                end

            elseif not missionData.tasks.diagnoseProblem then
                if IsPedInVehicle(ped, missionData.vehicle, false)
                    and GetPedInVehicleSeat(missionData.vehicle, -1) == ped then

                    if Config.Interact.Enabled then
                        interactLabel = TRANSLATE("help.mission:diagnose_problem")
                    else
                        showESXHelp("help.mission:diagnose_problem")
                    end
                    if IsControlJustPressed(0, 38) then
                        interactLabel = false
                        closeInteract()
                        local offset = Config.UseTarget and vec(0.0, -0.1, 0.2) or vec(0.0, -0.2, 0.2)
                        missionData.getPartsCoords = calculateInstallPosition(missionData.mechanicVehicle, "rear", offset)
                        SetVehicleDoorsLocked(missionData.vehicle, 4)
                        if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:diagnose_problem"), 9500) end
                        Citizen.Wait(9500)
                        Config.Notification(TRANSLATE("notify.mission:diagnosed_lack_of_fuel"), 6000, "info")
                        SetVehicleDoorsLocked(missionData.vehicle, 1)
                        missionData.tasks.diagnoseProblem = true
                        -- Point the blip at the mechanic vehicle (vehicleSpawn) so the
                        -- player knows to go back there to grab the jerry can.
                        updateMissionBlip("back")
                    end
                end

            elseif not missionData.tasks.openTrunk then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:open_trunk_doors"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "rcmepsilonism8", "bag_handler_close_trunk_walk_right", 1200, 1)
                            Citizen.Wait(1100)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 2, false, false)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 3, false, false)
                            Citizen.Wait(110)
                            missionData.tasks.openTrunk = true
                            -- Player now has the jerry can — point blip back at the customer vehicle
                            updateMissionBlip("mission")
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    -- marker path handled inline in original at ~6800 block
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:open_trunk")
                        else
                            showESXHelp("help.mission:open_trunk")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "rcmepsilonism8", "bag_handler_close_trunk_walk_right", 1200, 1)
                            Citizen.Wait(1100)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 2, false, false)
                            SetVehicleDoorOpen(missionData.mechanicVehicle, 3, false, false)
                            Citizen.Wait(110)
                            missionData.tasks.openTrunk = true
                            -- Player now has the jerry can — point blip back at the customer vehicle
                            updateMissionBlip("mission")
                        end
                    end
                end

            elseif not missionData.tasks.getJerryCan then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:get_jerry_can"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "random@domestic", "pickup_low", 500, 1, {
                                "prop_ld_jerrycan_01",
                                {
                                    attachTo = ped,
                                    boneIndex = GetPedBoneIndex(ped, 28422),
                                    placement = { 0.1, 0.0, 0.0, 0.0, 280.0, 150.0 }
                                }
                            })
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:taking_jerry_can"), 500) end
                            Citizen.Wait(500)
                            Config.Notification(TRANSLATE("notify.mission:you_taken_jerry_can"), 4000, "success")
                            missionData.tasks.getJerryCan = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:get_jerry_can")
                        else
                            showESXHelp("help.mission:get_jerry_can")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "random@domestic", "pickup_low", 500, 1, {
                                "prop_ld_jerrycan_01",
                                {
                                    attachTo = ped,
                                    boneIndex = GetPedBoneIndex(ped, 28422),
                                    placement = { 0.1, 0.0, 0.0, 0.0, 280.0, 150.0 }
                                }
                            })
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:taking_jerry_can"), 500) end
                            Citizen.Wait(500)
                            Config.Notification(TRANSLATE("notify.mission:you_taken_jerry_can"), 4000, "success")
                            missionData.tasks.getJerryCan = true
                        end
                    end
                end

            elseif not missionData.tasks.refuelVehicle then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.installationCoords.xyz,
                            size = vec(2.0, 1.7, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.vehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:refuel_vehicle"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            StopAnimation(ped)
                            PlayAnimation(ped, "weapon@w_sp_jerrycan", "fire", 10000, 1, {
                                "prop_ld_jerrycan_01",
                                {
                                    attachTo = ped,
                                    boneIndex = GetPedBoneIndex(ped, 28422),
                                    placement = { 0.0, 0.0, 0.0, 0.0, 280.0, 150.0 }
                                }
                            })
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:refueling_vehicle"), 10010) end
                            Citizen.Wait(10010)
                            StopAnimation(ped)
                            Config.Notification(TRANSLATE("notify.mission:refueled_vehicle"), 6000, "success")
                            missionData.tasks.refuelVehicle = true
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawInstallationMarker(missionData.installationCoords.xyz)
                    if #(playerPos - missionData.installationCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:refuel_vehicle")
                        else
                            showESXHelp("help.mission:refuel_vehicle")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            StopAnimation(ped)
                            PlayAnimation(ped, "weapon@w_sp_jerrycan", "fire", 10000, 1, {
                                "prop_ld_jerrycan_01",
                                {
                                    attachTo = ped,
                                    boneIndex = GetPedBoneIndex(ped, 28422),
                                    placement = { 0.0, 0.0, 0.0, 0.0, 280.0, 150.0 }
                                }
                            })
                            if Config.UseProgressBar then CL.ProgressBar(TRANSLATE("progressbar.mission:refueling_vehicle"), 10010) end
                            Citizen.Wait(10010)
                            StopAnimation(ped)
                            Config.Notification(TRANSLATE("notify.mission:refueled_vehicle"), 6000, "success")
                            missionData.tasks.refuelVehicle = true
                        end
                    end
                end

            elseif not missionData.tasks.closeTrunk then
                if Config.UseTarget then
                    if not missionData.target then
                        local zoneData = {
                            coords = missionData.getPartsCoords.xyz,
                            size = vec(2.0, 1.2, 2.0),
                            vehicleHeading = GetEntityHeading(missionData.mechanicVehicle),
                            icon = "fa-solid fa-plus",
                            label = TRANSLATE("target.mission:close_trunk_doors"),
                        }
                        local function cb()
                            if missionData.usedTarget then return end
                            missionData.usedTarget = true
                            PlayAnimation(ped, "veh@std@ps@enter_exit", "d_close_out", 700, 1)
                            Citizen.Wait(600)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 2, false)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 3, false)
                            Citizen.Wait(110)
                            Config.Notification(TRANSLATE("notify.mission:closed_trunk"), 4000, "success")
                            missionData.tasks.closeTrunk = true
                            missionData.damages.noFuel = false
                            CL.Target("remove-zone", missionData.target)
                            missionData.target = nil
                            missionData.usedTarget = false
                        end
                        registerTarget("part", zoneData, cb)
                    end
                else
                    drawPartMarker(missionData.getPartsCoords.xyz)
                    if #(playerPos - missionData.getPartsCoords.xyz) < 1.5 then
                        if Config.Interact.Enabled then
                            interactLabel = TRANSLATE("help.mission:close_trunk")
                        else
                            showESXHelp("help.mission:close_trunk")
                        end
                        if IsControlJustPressed(0, 38) then
                            interactLabel = false
                            closeInteract()
                            PlayAnimation(ped, "veh@std@ps@enter_exit", "d_close_out", 700, 1)
                            Citizen.Wait(600)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 2, false)
                            SetVehicleDoorShut(missionData.mechanicVehicle, 3, false)
                            Citizen.Wait(110)
                            Config.Notification(TRANSLATE("notify.mission:closed_trunk"), 4000, "success")
                            missionData.tasks.closeTrunk = true
                            missionData.damages.noFuel = false
                        end
                    end
                end
            end
        end

        -- If no damage remains, inform player and proceed to collect reward
        if not hasDamage then
            Config.Notification(TRANSLATE("notify.mission:mission_completed_inform_the_customer"), 6000, "info")
            break
        end

        -- Manage Interact menu open/close state
        if interactLabel and not interactOpen then
            interactOpen = true
            Config.Interact.Open(interactLabel)
        elseif not interactLabel and interactOpen then
            interactOpen = false
            Config.Interact.Close()
        end

        Citizen.Wait(1)
    end

    -- Phase 4: Collect reward from NPC
    if Config.UseTarget then
        local npcPos = GetEntityCoords(missionData.npc)
        local zoneData = {
            coords = npcPos,
            size = vec(2.0, 2.4, 2.0),
            vehicleHeading = GetEntityHeading(missionData.npc),
            icon = "fa-solid fa-comments",
            label = TRANSLATE("target.mission.collect_money"),
        }
        local function collectCallback()
            if missionData.usedTarget then return end
            missionData.usedTarget = true
            local localPed = PlayerPedId()
            PlayAnimation(localPed, "mp_common", "givetake1_a", 2000, 1)
            PlayAnimation(missionData.npc, "mp_common", "givetake1_b", 2000, 1)
            Citizen.Wait(2000)
            Config.Notification(TRANSLATE("notify.mission:return_to_the_workshop"), 4000, "info")
            CL.Target("remove-zone", missionData.target)
            missionData.target = nil
            missionData.usedTarget = false
        end
        registerTarget("part", zoneData, collectCallback)
        waitForTargetDone()
    else
        local farFromNpc = true
        local interactOpen2 = false
        local interactLabel2 = false

        while true do
            interactLabel2 = false
            local localPed = PlayerPedId()
            local playerPos2 = GetEntityCoords(localPed)
            local npcPos2 = GetEntityCoords(missionData.npc)
            local dist = #(playerPos2 - npcPos2)
            local cfg = Config.Markers.collectMoney

            if dist < cfg.distanceToSee then
                farFromNpc = false
                if Config.UseMarkers then
                    DrawMarker(cfg.id,
                        npcPos2.x, npcPos2.y, npcPos2.z + 1.0,
                        0.0, 0.0, 0.0,
                        cfg.rotation[1], cfg.rotation[2], cfg.rotation[3],
                        cfg.size.xyz,
                        cfg.color.r, cfg.color.g, cfg.color.b, cfg.color.a,
                        cfg.bobUpAndDown, false, false, cfg.rotate, nil, nil, false)
                end
                -- Config.UseText3D block empty in original

                if dist < cfg.distanceToAccess then
                    if Config.Interact.Enabled then
                        interactLabel2 = true
                    else
                        showESXHelp("help.mission.collect_money")
                    end

                    if IsControlJustPressed(0, 38) then
                        interactLabel2 = false
                        closeInteract()
                        PlayAnimation(localPed, "mp_common", "givetake1_a", 2000, 1)
                        PlayAnimation(missionData.npc, "mp_common", "givetake1_b", 2000, 1)
                        Citizen.Wait(2000)
                        Config.Notification(TRANSLATE("notify.mission:return_to_the_workshop"), 4000, "info")
                        break
                    end
                end
            else
                farFromNpc = true
            end

            if interactLabel2 and not interactOpen2 then
                interactOpen2 = true
                Config.Interact.Open(TRANSLATE("help.mission.collect_money"))
            elseif not interactLabel2 and interactOpen2 then
                interactOpen2 = false
                Config.Interact.Close()
            end

            Citizen.Wait(farFromNpc and 500 or 1)
        end
    end

    -- Switch blip to "back" / return-to-workshop
    updateMissionBlip("back")

    -- Wait until player drives away from the NPC (> 70 m), then clean up NPC + customer vehicle
    while true do
        local playerPos3 = GetEntityCoords(PlayerPedId())
        local dist = #(playerPos3 - missionData.localization.vehicle.xyz)
        if dist > 70.0 then
            DeletePed(missionData.npc)
            DeleteVehicle(missionData.vehicle)
            break
        end
        Citizen.Wait(400)
    end

    -- Phase 5: Return to workshop and complete
    local farFromSpawn = true
    local returnInteractLabel = false
    local returnInteractOpen = false

    while true do
        returnInteractLabel = false
        local localPed2 = PlayerPedId()
        local playerPos4 = GetEntityCoords(localPed2)
        local spawnPos = missionData.tuningTable.vehicleSpawn
        local dist4 = #(playerPos4 - spawnPos.xyz)
        local cfg2 = Config.Markers.returnVehicle

        if dist4 < cfg2.distanceToSee then
            farFromSpawn = false
            if Config.UseMarkers then
                local zOffset = (cfg2.zOffset or 0.2)
                DrawMarker(cfg2.id,
                    spawnPos.x, spawnPos.y, spawnPos.z + zOffset,
                    0.0, 0.0, 0.0,
                    cfg2.rotation[1], cfg2.rotation[2], cfg2.rotation[3],
                    cfg2.size.xyz,
                    cfg2.color.r, cfg2.color.g, cfg2.color.b, cfg2.color.a,
                    cfg2.bobUpAndDown, false, false, cfg2.rotate, nil, nil, false)
            end
            -- Config.UseText3D block empty in original

            if dist4 < cfg2.distanceToAccess then
                if Config.Interact.Enabled then
                    returnInteractLabel = true
                else
                    showESXHelp("help.mission.complete_the_mission")
                end

                if IsControlJustPressed(0, 38) then
                    returnInteractLabel = false
                    closeInteract()
                    TriggerServerEvent("zyra_tuning:missionComplete", missionData)
                    Config.Notification(TRANSLATE("notify.mission:money_collected", missionData.reward), 4000, "success")
                    break
                end
            end
        else
            farFromSpawn = true
        end

        if returnInteractLabel and not returnInteractOpen then
            returnInteractOpen = true
            Config.Interact.Open(TRANSLATE("help.mission.complete_the_mission"))
        elseif not returnInteractLabel and returnInteractOpen then
            returnInteractOpen = false
            Config.Interact.Close()
        end

        Citizen.Wait(farFromSpawn and 500 or 1)
    end

    -- Remove blip, give back keys, delete mechanic vehicle, reset missionData
    updateMissionBlip(nil, true)
    CL.RemoveVehicleKeys(missionData.mechanicVehicle, GetVehicleNumberPlateText(missionData.mechanicVehicle))
    Citizen.Wait(10)
    DeleteVehicle(missionData.mechanicVehicle)
    Citizen.Wait(20)
    missionData = {}
end

-- ============================================================
-- teleportToVehicleSpawn()
--   Teleports the player (frozen) to the vehicleSpawn point,
--   spawns their mechanic vehicle, warps them into it, then
--   calls runMission() to start the main thread.
-- ============================================================
local function teleportToVehicleSpawn()
    local ped = PlayerPedId()
    FreezeEntityPosition(ped, true)
    SetEntityCoords(ped, missionData.tuningTable.vehicleSpawn.xyz)
    Citizen.Wait(50)

    RequestEntity(missionData.mechanicVehicleModel)

    local mechVehicle = CreateVehicle(
        GetHashKey(missionData.mechanicVehicleModel),
        missionData.tuningTable.vehicleSpawn.xyz,
        missionData.tuningTable.vehicleSpawn.w,
        true, false
    )
    missionData.mechanicVehicle = mechVehicle

    Citizen.Wait(5)
    TaskWarpPedIntoVehicle(ped, mechVehicle, -1)
    FreezeEntityPosition(ped, false)
    CL.GiveVehicleKeys(mechVehicle, GetVehicleNumberPlateText(mechVehicle))
    runMission()
end

-- ============================================================
-- pickRandomLocalization(missionId, callback)
--   Picks a random unused localization index for the given
--   mission, skipping any that are already in progress on the
--   server. Calls callback(localizationIndex) or callback(nil).
-- ============================================================
local function pickRandomLocalization(missionId, callback)
    local count = #Config.Missions[missionId].localizations
    local available = {}
    for i = 1, count do
        table.insert(available, i)
    end

    local function tryNext(inProgressTable)
        if #available == 0 then
            return callback(nil)
        end
        local idx = math.random(1, #available)
        local chosen = available[idx]
        table.remove(available, idx)

        if not inProgressTable[chosen] then
            return callback(chosen)
        else
            tryNext(inProgressTable)
        end
    end

    local function onServerResponse(inProgressTable)
        tryNext(inProgressTable)
    end

    if Config.Core == "ESX" then
        ESX.TriggerServerCallback("zyra_tuning:getMissionInProgress", onServerResponse, missionId)
    else
        QBCore.Functions.TriggerCallback("zyra_tuning:getMissionInProgress", onServerResponse, missionId)
    end
end

-- ============================================================
-- L5_1 cooldown timestamp (file-scoped, intentionally nil until first use)
-- ============================================================
local missionCooldownUntil = nil

-- ============================================================
-- takeMission(data, cb) — NUI callback for "takeMission"
--   data.missionId : mission config index (string, will be tonumber'd)
--   data.id        : store mission slot index
--   data.reward    : expected reward value
-- ============================================================
local function takeMission(data, cb)
    if missionCooldownUntil then
        if GetGameTimer() < missionCooldownUntil then
            Config.Notification(TRANSLATE("notify.wait"), 4000, "info")
            return
        end
    end
    missionCooldownUntil = GetGameTimer() + 5000

    if missionData.npcModel then
        return
    end

    if not CL.IsEmployee(Config.TuningPoints[currentTuningManagement].job) then
        return
    end

    local missionId = tonumber(data.missionId)
    local missionCfg = Config.Missions[missionId]
    if not missionCfg then
        return
    end

    pickRandomLocalization(missionId, function(localizationIndex)
        if not localizationIndex then
            Config.Notification(TRANSLATE("notify.mission:no_mission_available"), 6500, "info")
            return
        end

        local storeId = tonumber(data.id)
        local storeMission = stores[currentTuningManagement].missions[storeId]
        if storeMission then
            if storeMission.reward == tonumber(data.reward) then
                TriggerServerEvent(
                    "zyra_tuning:startMission",
                    currentTuningManagement,
                    storeId,
                    missionId,
                    localizationIndex,
                    data
                )
            end
        end
    end)
end

-- ============================================================
-- RegisterNUICallback / RegisterNetEvent
-- ============================================================
RegisterNUICallback("takeMission", takeMission)

RegisterNetEvent("zyra_tuning:cl:startMission", function(success, missionId, localizationIndex, missionInfo)
    if not success then return end

    local missionCfg = Config.Missions[tonumber(missionId)]
    if not missionCfg then return end

    local vehicleIndex = math.random(1, #missionCfg.vehicles)
    local animIndex = math.random(1, #Config.PedsAnimations)

    local newData = {}
    newData.tuning = currentTuningManagement
    newData.tuningTable = Config.TuningPoints[currentTuningManagement]
    newData.missionTable = missionCfg
    newData.npcName = missionInfo.name
    newData.npcModel = missionInfo.npcModel
    newData.reward = missionInfo.reward
    newData.animation = Config.PedsAnimations[animIndex] or nil
    newData.localization = missionCfg.localizations[localizationIndex]
    newData.vehicleModel = missionCfg.vehicles[vehicleIndex]
    newData.mechanicVehicleModel = missionCfg.mechanicVehicle
    newData.missionId = missionId
    newData.localizationId = localizationIndex
    missionData = newData

    closeManagementMenu()
    teleportToVehicleSpawn()
end)