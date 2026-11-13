stores = {}
local cachedPrices = {}
local playerSessions = {}
local billTargets = {}
local tuningState = {}
local tuneRequestState = {}
local missionInProgress = {}

Core = Config.CoreExport()

-- ============================================================
-- Helper: compute effective price/tax after discount
-- ============================================================
local function applyDiscount(base, pct)
    if pct then
        return math.floor(base * ((100 - pct) / 100))
    end
    return base
end

-- ============================================================
-- Helper: update in-memory discount code count and broadcast
-- ============================================================
local function decrementOrDeleteDiscountCode(data, tuningId, code, newCount)
    if tuningId and stores[tuningId] and stores[tuningId].discountCodes and stores[tuningId].discountCodes[code] then
        if newCount then
            stores[tuningId].discountCodes[code].count = newCount
        else
            stores[tuningId].discountCodes[code] = nil
        end
        TriggerClientEvent("zyra_tuning:updateBusiness", -1, tuningId, nil, {
            sub = "discountCodes",
            value = stores[tuningId].discountCodes
        })
    end
end

-- ============================================================
-- Helper: consume one use of a discount code on payment
-- ============================================================
local function consumeDiscountCode(data)
    MySQL.Async.fetchSingle(
        "SELECT * FROM tuning_discount_codes WHERE code = @code",
        { ["@code"] = data.appliedDiscountCode },
        function(row)
            if row.count_to_use > 1 then
                MySQL.Async.execute(
                    "UPDATE tuning_discount_codes SET currently_using = 0, count_to_use = @count_to_use WHERE code = @code",
                    { ["@count_to_use"] = row.count_to_use - 1, ["@code"] = data.appliedDiscountCode }
                )
                decrementOrDeleteDiscountCode(data, data.tuningId, data.appliedDiscountCode, row.count_to_use - 1)
            else
                MySQL.Async.execute(
                    "DELETE FROM tuning_discount_codes WHERE code = @code",
                    { ["@code"] = data.appliedDiscountCode }
                )
                decrementOrDeleteDiscountCode(data, data.tuningId, data.appliedDiscountCode, nil)
            end
        end
    )
end

-- ============================================================
-- Helper: build a webhook options-list string from optionsList
-- ============================================================
local function buildOptionsList(optionsList, discountPct)
    local result = ""
    for _, item in pairs(optionsList) do
        local modLabel = item.modLabel or ""
        local label    = item.label    or ""
        local priceStr
        if discountPct then
            local discounted = math.floor(item.price * ((100 - discountPct) / 100))
            priceStr = discounted .. " ~~" .. item.price .. "~~"
        else
            priceStr = item.price
        end
        result = result .. ("- %s %s $%s\n"):format(modLabel, label, priceStr)
    end
    return result
end

-- ============================================================
-- Helper: remove one mission source reference from missionInProgress
-- ============================================================
local function removeMissionSource(src)
    Citizen.CreateThread(function()
        if next(missionInProgress) then
            for missionId, slots in pairs(missionInProgress) do
                if next(slots) then
                    for locId, playerSrc in pairs(slots) do
                        if playerSrc == src then
                            missionInProgress[missionId][locId] = nil
                        end
                    end
                end
            end
        end
    end)
end

-- ============================================================
-- Helper: notify tuner of a cancelled bill (getBillFeedback)
-- ============================================================
local function cancelTunerBill(tunerSrc, customerSrc)
    if billTargets[tunerSrc] then
        TriggerClientEvent("zyra_tuning:getBillFeedback", billTargets[tunerSrc], "tuner", tunerSrc, "cancel")
    end
end

-- ============================================================
-- playerDisconnected: cleanup on disconnect
-- ============================================================
local function playerDisconnected(src)
    if billTargets[src] then
        TriggerClientEvent("zyra_tuning:getBillFeedback", billTargets[src], "tuner", src, "cancel")
    end
    if playerSessions[src] then
        if playerSessions[src].code then
            MySQL.Async.execute(
                "UPDATE tuning_discount_codes SET currently_using = 0 WHERE code = @code",
                { ["@code"] = playerSessions[src].code }
            )
            playerSessions[src].code = nil
        end
        if playerSessions[src].veh then
            local ent = NetworkGetEntityFromNetworkId(playerSessions[src].veh.netId)
            if DoesEntityExist(ent) then
                TriggerClientEvent("zyra_tuning:resetVehicle", -1, playerSessions[src].veh.netId, playerSessions[src].veh.lastProperties)
            end
        end
    end
    removeMissionSource(src)
end
playerDisconnected = playerDisconnected

-- ============================================================
-- ESX block
-- ============================================================
if Config.Core == "ESX" then

    -- Admin: generate discount code command
    if Config.AdminDiscountCodesCommand and Config.AdminDiscountCodesCommand.generate and Config.AdminDiscountCodesCommand.generate.enabled then
        local genCfg = Config.AdminDiscountCodesCommand.generate
        if not genCfg.oldESX then
            Core.RegisterCommand(genCfg.commandName, genCfg.groups, function(player, args, raw)
                if not args.code_name then return end
                if not args.mechanic_point then
                    local pt = tonumber(args.mechanic_point)
                    if pt == 0 then
                        if not Config.TuningPoints[args.mechanic_point] then return end
                    else
                        return
                    end
                end
                if not args.percentage then
                    local pct = tonumber(args.percentage)
                    if not pct or pct < 1 then return end
                end
                if not args.count_to_use then
                    local cnt = tonumber(args.count_to_use)
                    if not cnt or cnt < 1 then return end
                end
                local src = (player and player.source) or 0
                createDiscountCode(src, args.code_name, args.mechanic_point, tonumber(args.percentage), tonumber(args.count_to_use), true)
            end, false, {
                help = genCfg.helpLabel,
                arguments = {
                    { name = "code_name",    help = genCfg.argumentsLabels[1], type = "any" },
                    { name = "mechanic_point", help = genCfg.argumentsLabels[2], type = "any" },
                    { name = "percentage",   help = genCfg.argumentsLabels[3], type = "number" },
                    { name = "count_to_use", help = genCfg.argumentsLabels[4], type = "number" },
                }
            })
        else
            TriggerEvent("es:addGroupCommand", genCfg.commandName, genCfg.groups, function(src, args, raw)
                if not args[1] then return end
                if not args[2] then
                    local pt = tonumber(args[2])
                    if pt == 0 then
                        if not Config.TuningPoints[args[2]] then return end
                    else
                        return
                    end
                end
                if not args[3] then
                    local pct = tonumber(args[3])
                    if not pct or pct < 1 then return end
                end
                if not args[4] then
                    local cnt = tonumber(args[4])
                    if not cnt or cnt < 1 then return end
                end
                createDiscountCode(src, args[1], args[2], tonumber(args[3]), tonumber(args[4]), true)
            end, function(src, args, raw)
                TriggerClientEvent("chat:addMessage", src, { args = { "^1SYSTEM", "Insufficient Permissions." } })
            end, {
                help = genCfg.helpLabel,
                params = {
                    { name = "code_name",    help = genCfg.argumentsLabels[1] },
                    { name = "mechanic_point", help = genCfg.argumentsLabels[2] },
                    { name = "percentage",   help = genCfg.argumentsLabels[3] },
                    { name = "count_to_use", help = genCfg.argumentsLabels[4] },
                }
            })
        end
    end

    -- Admin: remove discount code command
    if Config.AdminDiscountCodesCommand and Config.AdminDiscountCodesCommand.remove and Config.AdminDiscountCodesCommand.remove.enabled then
        local remCfg = Config.AdminDiscountCodesCommand.remove
        if not remCfg.oldESX then
            Core.RegisterCommand(remCfg.commandName, remCfg.groups, function(player, args, raw)
                if not args.code_name then return end
                removeDiscountCode(player.source, args.code_name, true)
            end, false, {
                help = remCfg.helpLabel,
                arguments = {
                    { name = "code_name", help = remCfg.argumentsLabels[1], type = "any" },
                }
            })
        else
            TriggerEvent("es:addGroupCommand", remCfg.commandName, remCfg.groups, function(src, args, raw)
                if not args[1] then return end
                removeDiscountCode(src, args[1], true)
            end, function(src, args, raw)
                TriggerClientEvent("chat:addMessage", src, { args = { "^1SYSTEM", "Insufficient Permissions." } })
            end, {
                help = remCfg.helpLabel,
                params = {
                    { name = "code_name", help = remCfg.argumentsLabels[1] },
                }
            })
        end
    end

    -- ESX Callback: getDiscountList
    Core.RegisterServerCallback("zyra_tuning:getDiscountList", function(source, cb, mechanicPoint)
        if not Config.UseDiscountCodes then return end
        if not mechanicPoint then return end
        MySQL.Async.fetchAll(
            "SELECT * FROM tuning_discount_codes WHERE mechanic_point = @mechanic_point",
            { ["@mechanic_point"] = mechanicPoint },
            function(rows)
                if rows then cb(rows) end
            end
        )
    end)

    -- ESX Callback: isCodeExist
    Core.RegisterServerCallback("zyra_tuning:isCodeExist", function(source, cb, data)
        if not Config.UseDiscountCodes then return end
        if not data then return end
        if not data.code then return end
        MySQL.Async.fetchSingle(
            "SELECT * FROM tuning_discount_codes WHERE code = @code",
            { ["@code"] = data.code },
            function(row)
                if row then
                    cb(true)
                else
                    createDiscountCode(source, data.code, data.mechanicPoint, data.percentage, data.countToUse, data.isAdmin)
                    cb(false)
                end
            end
        )
    end)

    -- ESX Callback: checkDiscountCode
    Core.RegisterServerCallback("zyra_tuning:checkDiscountCode", function(source, cb, code)
        if not Config.UseDiscountCodes then return end
        MySQL.Async.fetchSingle(
            "SELECT * FROM tuning_discount_codes WHERE code = @code",
            { ["@code"] = code },
            function(row)
                if row then
                    local inUse = row.currently_using
                    if not inUse or inUse == 0 then
                        if not playerSessions[source] then
                            playerSessions[source] = {}
                        end
                        playerSessions[source].code = row.code
                        MySQL.Async.execute(
                            "UPDATE tuning_discount_codes SET currently_using = 1 WHERE code = @code",
                            { ["@code"] = code }
                        )
                        cb({
                            code = row.code,
                            percentage = row.percentage,
                            count_to_use = row.count_to_use,
                            mechanic_point = row.mechanic_point
                        })
                    else
                        TriggerClientEvent("zyra_tuning:notification", source, TRANSLATE("notify.discount_code_is_currently_using"), 4500, "info")
                        cb(false)
                    end
                else
                    cb(false)
                end
            end
        )
    end)

    -- ESX Callback: verifyPlateNotExist
    Core.RegisterServerCallback("zyra_tuning:verifyPlateNotExist", function(source, cb, plate)
        local player = SV.getPlayer(source)
        SV.verifyPlateNotExist(player, plate, function(exists)
            if not exists then
                cb(true)
            else
                TriggerClientEvent("zyra_tuning:notification", source, TRANSLATE("notify.licenseplate_already_exist"), 4500, "error")
                cb(false)
            end
        end)
    end)

    -- ESX Callback: payForSelected
    Core.RegisterServerCallback("zyra_tuning:payForSelected", function(source, cb, moneyType, data, tunerSrc)
        tuningState[source] = false
        local player = SV.getPlayer(source)
        local balance = SV.getMoney(player, moneyType)

        if data.tuningId and data.payFromSociety then
            balance = getCompanyMoney(data.tuningId)
            if balance == nil then
                Debug("The script could not get the balance information, if you do not use the built-in balance, configure SV.getSocietyMoney.", "warn")
                return
            end
        end

        local totalPrice = applyDiscount(data.totalPrice, data.appliedDiscountCodePercentage)
        local totalTax   = applyDiscount(data.totalTax,   data.appliedDiscountCodePercentage)

        local isAdmin = data.isAdmin and SV.checkIsAdmin(player)

        if isAdmin or (totalPrice >= 0 and balance >= totalPrice) then
            if data.appliedDiscountCode and data.appliedDiscountCodePercentage then
                consumeDiscountCode(data)
            end

            if data.tuningId then
                if data.payFromSociety then
                    removeCompanyMoney(data.tuningId, totalPrice)
                else
                    SV.removeMoney(player, moneyType, totalPrice)
                end
                if Config.AddSocietyMoneyForTuningPercent then
                    local societyShare = math.floor(totalPrice * Config.AddSocietyMoneyForTuningPercent / 100)
                    addCompanyMoney(data.tuningId, societyShare, true, true)
                end
                if Config.UseZYRACityHall and Config.UseCityHallTaxes then
                    local ch = exports[Config.ZYRACityHallResource]
                    ch:addCompanyFlatTaxAmount(Config.TuningPoints[data.tuningId].job, totalTax)
                end
            else
                if not data.isAdmin then
                    SV.removeMoney(player, moneyType, totalPrice)
                end
            end

            if tunerSrc and Config.RequestMoneyToTunerPercent and Config.RequestMoneyToTunerPercent >= 1 then
                local tunerPlayer = SV.getPlayer(tunerSrc)
                SV.addMoney(tunerPlayer, moneyType, math.floor(totalPrice * Config.RequestMoneyToTunerPercent / 100))
            end

            tuningState[source] = true
            if playerSessions[source] and playerSessions[source].code then
                playerSessions[source].code = nil
            end

            local optStr = buildOptionsList(data.optionsList, data.appliedDiscountCodePercentage)
            local discountStr = data.appliedDiscountCodePercentage and (data.appliedDiscountCodePercentage .. "%") or "NONE"

            if tunerSrc then
                local tunerPlayer = SV.getPlayer(tunerSrc)
                local descTpl = SV.WebhookText["DESCRIPTION.TUNING_ACCEPTED_REQUEST"]
                local desc = descTpl:format(
                    descTpl, GetPlayerName(source), source, totalPrice,
                    data.vehicleName, data.lastProperties.plate, optStr, discountStr,
                    GetPlayerName(tunerSrc), tunerSrc, tunerPlayer.job.name, tunerPlayer.job.grade_name
                )
                SV.Webhook(getWebhook("TUNING", data.tuningId), SV.WebhookText["TITLE.TUNING_ACCEPTED_REQUEST"], desc, 10181046, SV.getIdentifier(player))
            else
                local descTpl = SV.WebhookText["DESCRIPTION.TUNING_BOUGHT"]
                local desc = descTpl:format(
                    descTpl, GetPlayerName(source), source, totalPrice,
                    data.vehicleName, data.lastProperties.plate, optStr, discountStr,
                    player.job.name, player.job.grade_name
                )
                SV.Webhook(getWebhook("TUNING", data.tuningId), SV.WebhookText["TITLE.TUNING_BOUGHT"], desc, 10181046, SV.getIdentifier(player))
            end

            TriggerClientEvent("zyra_tuning:notification", source, TRANSLATE("notify.paid_tuning", totalPrice), 4500, "success")
            cb(true)
        else
            cb(false)
        end
    end)

    -- ESX Callback: getInsurance
    Core.RegisterServerCallback("zyra_tuning:getInsurance", function(source, cb, plate)
        if not Config.UseZYRACityHall then return cb(false) end
        local result = exports.zyra_cityhall:getVehicleInsurance(plate)
        cb(result)
    end)

    -- ESX Callback: getMissionInProgress
    Core.RegisterServerCallback("zyra_tuning:getMissionInProgress", function(source, cb, missionId)
        if not missionInProgress[missionId] then
            missionInProgress[missionId] = {}
        end
        cb(missionInProgress[missionId])
    end)

-- ============================================================
-- QB-Core block
-- ============================================================
elseif Config.Core == "QB-Core" then

    -- Admin: generate discount code command
    if Config.AdminDiscountCodesCommand and Config.AdminDiscountCodesCommand.generate and Config.AdminDiscountCodesCommand.generate.enabled then
        local genCfg = Config.AdminDiscountCodesCommand.generate
        Core.Commands.Add(genCfg.commandName, genCfg.helpLabel, {
            { name = "code_name",    help = genCfg.argumentsLabels[1] },
            { name = "mechanic_point", help = genCfg.argumentsLabels[2] },
            { name = "percentage",   help = genCfg.argumentsLabels[3] },
            { name = "count_to_use", help = genCfg.argumentsLabels[4] },
        }, false, function(src, args)
            if not args[1] then return end
            if not args[2] then
                local pt = tonumber(args[2])
                if pt == 0 then
                    if not Config.TuningPoints[args[2]] then return end
                else
                    return
                end
            end
            if not args[3] then
                local pct = tonumber(args[3])
                if not pct or pct < 1 then return end
            end
            if not args[4] then
                local cnt = tonumber(args[4])
                if not cnt or cnt < 1 then return end
            end
            createDiscountCode(src, args[1], args[2], tonumber(args[3]), tonumber(args[4]), true)
        end, genCfg.groups)
    end

    -- Admin: remove discount code command
    if Config.AdminDiscountCodesCommand and Config.AdminDiscountCodesCommand.remove and Config.AdminDiscountCodesCommand.remove.enabled then
        local remCfg = Config.AdminDiscountCodesCommand.remove
        Core.Commands.Add(remCfg.commandName, remCfg.helpLabel, {
            { name = "code_name", help = remCfg.argumentsLabels[1] },
        }, false, function(src, args)
            if not args[1] then return end
            removeDiscountCode(src, args[1], true)
        end, remCfg.groups)
    end

    -- QB Callback: getDiscountList
    Core.Functions.CreateCallback("zyra_tuning:getDiscountList", function(source, cb, mechanicPoint)
        if not Config.UseDiscountCodes then return end
        if not mechanicPoint then return end
        MySQL.Async.fetchAll(
            "SELECT * FROM tuning_discount_codes WHERE mechanic_point = @mechanic_point",
            { ["@mechanic_point"] = mechanicPoint },
            function(rows)
                if rows then cb(rows) end
            end
        )
    end)

    -- QB Callback: isCodeExist
    Core.Functions.CreateCallback("zyra_tuning:isCodeExist", function(source, cb, data)
        if not Config.UseDiscountCodes then return end
        if not data then return end
        if not data.code then return end
        MySQL.Async.fetchSingle(
            "SELECT * FROM tuning_discount_codes WHERE code = @code",
            { ["@code"] = data.code },
            function(row)
                if row then
                    cb(true)
                else
                    createDiscountCode(source, data.code, data.mechanicPoint, data.percentage, data.countToUse, data.isAdmin)
                    cb(false)
                end
            end
        )
    end)

    -- QB Callback: checkDiscountCode
    Core.Functions.CreateCallback("zyra_tuning:checkDiscountCode", function(source, cb, code)
        if not Config.UseDiscountCodes then return end
        MySQL.Async.fetchSingle(
            "SELECT * FROM tuning_discount_codes WHERE code = @code",
            { ["@code"] = code },
            function(row)
                if row then
                    local inUse = row.currently_using
                    if not inUse or inUse == 0 then
                        if not playerSessions[source] then
                            playerSessions[source] = {}
                        end
                        playerSessions[source].code = row.code
                        MySQL.Async.execute(
                            "UPDATE tuning_discount_codes SET currently_using = 1 WHERE code = @code",
                            { ["@code"] = code }
                        )
                        cb({
                            code = row.code,
                            percentage = row.percentage,
                            count_to_use = row.count_to_use,
                            mechanic_point = row.mechanic_point
                        })
                    else
                        TriggerClientEvent("zyra_tuning:notification", source, TRANSLATE("notify.discount_code_is_currently_using"), 4500, "info")
                        cb(false)
                    end
                else
                    cb(false)
                end
            end
        )
    end)

    -- QB Callback: verifyPlateNotExist
    Core.Functions.CreateCallback("zyra_tuning:verifyPlateNotExist", function(source, cb, plate)
        local player = SV.getPlayer(source)
        SV.verifyPlateNotExist(player, plate, function(exists)
            if not exists then
                cb(true)
            else
                TriggerClientEvent("zyra_tuning:notification", source, TRANSLATE("notify.licenseplate_already_exist"), 4500, "error")
                cb(false)
            end
        end)
    end)

    -- QB Callback: payForSelected
    Core.Functions.CreateCallback("zyra_tuning:payForSelected", function(source, cb, moneyType, data, tunerSrc)
        tuningState[source] = false
        local player = SV.getPlayer(source)
        local balance = SV.getMoney(player, moneyType)

        if data.tuningId and data.payFromSociety then
            balance = getCompanyMoney(data.tuningId)
            if balance == nil then
                Debug("The script could not get the balance information, if you do not use the built-in balance, configure SV.getSocietyMoney.", "warn")
                return
            end
        end

        local totalPrice = applyDiscount(data.totalPrice, data.appliedDiscountCodePercentage)
        local totalTax   = applyDiscount(data.totalTax,   data.appliedDiscountCodePercentage)

        local isAdmin = data.isAdmin and SV.checkIsAdmin(player)

        if isAdmin or (totalPrice >= 0 and balance >= totalPrice) then
            if data.appliedDiscountCode and data.appliedDiscountCodePercentage then
                consumeDiscountCode(data)
            end

            if data.tuningId then
                if data.payFromSociety then
                    removeCompanyMoney(data.tuningId, totalPrice)
                else
                    SV.removeMoney(player, moneyType, totalPrice)
                end
                if Config.AddSocietyMoneyForTuningPercent then
                    local societyShare = math.floor(totalPrice * Config.AddSocietyMoneyForTuningPercent / 100)
                    addCompanyMoney(data.tuningId, societyShare, true, true)
                end
                if Config.UseZYRACityHall and Config.UseCityHallTaxes then
                    local ch = exports[Config.ZYRACityHallResource]
                    ch:addCompanyFlatTaxAmount(Config.TuningPoints[data.tuningId].job, totalTax)
                end
            else
                if not data.isAdmin then
                    SV.removeMoney(player, moneyType, totalPrice)
                end
            end

            if tunerSrc and Config.RequestMoneyToTunerPercent and Config.RequestMoneyToTunerPercent >= 1 then
                local tunerPlayer = SV.getPlayer(tunerSrc)
                SV.addMoney(tunerPlayer, moneyType, math.floor(totalPrice * Config.RequestMoneyToTunerPercent / 100))
            end

            tuningState[source] = true
            if playerSessions[source] and playerSessions[source].code then
                playerSessions[source].code = nil
            end

            local optStr = buildOptionsList(data.optionsList, data.appliedDiscountCodePercentage)
            local discountStr = data.appliedDiscountCodePercentage and (data.appliedDiscountCodePercentage .. "%") or "NONE"

            if tunerSrc then
                local tunerPlayer = SV.getPlayer(tunerSrc)
                local jobName  = tunerPlayer.PlayerData.job.name
                local jobGrade = tunerPlayer.PlayerData.job.grade.name
                local descTpl = SV.WebhookText["DESCRIPTION.TUNING_ACCEPTED_REQUEST"]
                local desc = descTpl:format(
                    descTpl, GetPlayerName(source), source, totalPrice,
                    data.vehicleName, data.lastProperties.plate, optStr, discountStr,
                    GetPlayerName(tunerSrc), tunerSrc, jobName, jobGrade
                )
                SV.Webhook(getWebhook("TUNING", data.tuningId), SV.WebhookText["TITLE.TUNING_ACCEPTED_REQUEST"], desc, 10181046, SV.getIdentifier(player))
            else
                local jobName  = player.PlayerData.job.name
                local jobGrade = player.PlayerData.job.grade.name
                local descTpl = SV.WebhookText["DESCRIPTION.TUNING_BOUGHT"]
                local desc = descTpl:format(
                    descTpl, GetPlayerName(source), source, totalPrice,
                    data.vehicleName, data.lastProperties.plate, optStr, discountStr,
                    jobName, jobGrade
                )
                SV.Webhook(getWebhook("TUNING", data.tuningId), SV.WebhookText["TITLE.TUNING_BOUGHT"], desc, 10181046, SV.getIdentifier(player))
            end

            TriggerClientEvent("zyra_tuning:notification", source, TRANSLATE("notify.paid_tuning", totalPrice), 4500, "success")
            cb(true)
        else
            cb(false)
        end
    end)

    -- QB Callback: getInsurance
    Core.Functions.CreateCallback("zyra_tuning:getInsurance", function(source, cb, plate)
        if not Config.UseZYRACityHall then return cb(false) end
        local result = exports.zyra_cityhall:getVehicleInsurance(plate)
        cb(result)
    end)

    -- QB Callback: getMissionInProgress
    Core.Functions.CreateCallback("zyra_tuning:getMissionInProgress", function(source, cb, missionId)
        if not missionInProgress[missionId] then
            missionInProgress[missionId] = {}
        end
        cb(missionInProgress[missionId])
    end)

else
    -- Misconfigured core warning loop
    Citizen.CreateThread(function()
        while true do
            print(("[WARNING]  - You missconfigure Config.Core: \"%s\", available: \"ESX\" / \"QB-Core\""):format(Config.Core))
            Citizen.Wait(7500)
        end
    end)
end

-- ============================================================
-- playerDisconnected event (shared)
-- ============================================================
AddEventHandler("playerDropped", function()
    local src = source
    if not tuningState[src] then
        playerDisconnected(src)
    end
end)

AddEventHandler(Config.PlayerLogoutServer, function(src)
    if billTargets[src] then
        TriggerClientEvent("zyra_tuning:getBillFeedback", billTargets[src], "tuner", src, "cancel")
    end
    TriggerClientEvent("zyra_tuning:playerDisconnected", src)
    removeMissionSource(src)
end)

-- ============================================================
-- Employees list (self-contained, no qb-bossmenu / esx_society dependency)
-- Works on ESX, QB-Core and qbx_core. Returns the shape the NUI expects:
--   { name = string, grade = { name = string }, identifier = string }
-- ============================================================
local function zyraGetEmployees(jobName)
    local employees = {}
    if not jobName then return employees end

    if Config.Core == "QB-Core" then
        local seen = {}

        -- Online players with the job.
        local online = (Core.Functions.GetQBPlayers and Core.Functions.GetQBPlayers())
            or (Core.Functions.GetPlayers and Core.Functions.GetPlayers())
            or {}
        for _, p in pairs(online) do
            local pd = p and p.PlayerData
            if pd and pd.job and pd.job.name == jobName then
                seen[pd.citizenid] = true
                local ci = pd.charinfo or {}
                employees[#employees + 1] = {
                    name       = ((ci.firstname or "") .. " " .. (ci.lastname or "")),
                    grade      = { name = (pd.job.grade and pd.job.grade.name) or "" },
                    identifier = pd.citizenid,
                }
            end
        end

        -- Offline employees from the DB.
        local rows = MySQL.query.await(
            "SELECT citizenid, charinfo, job FROM players WHERE job LIKE ?",
            { '%"name":"' .. jobName .. '"%' }
        ) or {}
        for _, row in ipairs(rows) do
            if not seen[row.citizenid] then
                local job = row.job and json.decode(row.job) or {}
                if job.name == jobName then
                    local ci = row.charinfo and json.decode(row.charinfo) or {}
                    employees[#employees + 1] = {
                        name       = ((ci.firstname or "") .. " " .. (ci.lastname or "")),
                        grade      = { name = (job.grade and job.grade.name) or "" },
                        identifier = row.citizenid,
                    }
                end
            end
        end

    elseif Config.Core == "ESX" then
        local rows = MySQL.query.await(
            "SELECT identifier, firstname, lastname, job_grade FROM users WHERE job = ?",
            { jobName }
        ) or {}
        for _, row in ipairs(rows) do
            employees[#employees + 1] = {
                name       = ((row.firstname or "") .. " " .. (row.lastname or "")),
                grade      = { name = tostring(row.job_grade) },
                identifier = row.identifier,
            }
        end
    end

    return employees
end

if Config.Core == "ESX" then
    Core.RegisterServerCallback("zyra_tuning:getEmployees", function(source, cb, jobName)
        cb(zyraGetEmployees(jobName))
    end)
elseif Config.Core == "QB-Core" then
    Core.Functions.CreateCallback("zyra_tuning:getEmployees", function(source, cb, jobName)
        cb(zyraGetEmployees(jobName))
    end)
end

-- ============================================================
-- qbx_vehiclekeys (Qbox): keys are granted server-side. The client asks us
-- to give/remove keys for a networked vehicle by its net id.
-- ============================================================
-- Resolve a freshly-spawned networked vehicle: the client may trigger this only
-- a few ms after CreateVehicle, before the server has registered the entity, so
-- we retry for up to ~3s. Without this GiveKeys runs on entity 0 (bogus session)
-- and the player never actually receives usable keys.
local function resolveNetworkVehicle(netId)
    if not netId then return nil end
    for _ = 1, 30 do
        local vehicle = NetworkGetEntityFromNetworkId(netId)
        if vehicle and vehicle ~= 0 and DoesEntityExist(vehicle) then
            return vehicle
        end
        Wait(100)
    end
    return nil
end

RegisterNetEvent("zyra_tuning:qbxGiveKeys", function(netId)
    if GetResourceState("qbx_vehiclekeys") == "missing" then return end
    local src = source
    CreateThread(function()
        local vehicle = resolveNetworkVehicle(netId)
        if vehicle then
            exports.qbx_vehiclekeys:GiveKeys(src, vehicle)
        end
    end)
end)

RegisterNetEvent("zyra_tuning:qbxRemoveKeys", function(netId)
    if GetResourceState("qbx_vehiclekeys") == "missing" then return end
    local src = source
    CreateThread(function()
        local vehicle = resolveNetworkVehicle(netId)
        if vehicle then
            exports.qbx_vehiclekeys:RemoveKeys(src, vehicle)
        end
    end)
end)

-- ============================================================
-- Common RegisterNetEvent handlers
-- ============================================================

RegisterNetEvent("zyra_tuning:statusOpen", function(vehData)
    local src = source
    if not playerSessions[src] then
        playerSessions[src] = {}
    end
    playerSessions[src].veh = {
        lastProperties = vehData.lastProperties,
        netId = vehData.netId
    }
end)

RegisterNetEvent("zyra_tuning:statusClose", function()
    local src = source
    if playerSessions[src] then
        playerSessions[src].veh = nil
    end
end)

RegisterNetEvent("zyra_tuning:updateVehicle", function(vehData)
    local src = source
    if not tuningState[src] then
        if not tuneRequestState[src] then
            SV.banPlayer(src)
            return
        end
    end
    local player = SV.getPlayer(src)
    if player then
        SV.updateVehicle(player, vehData)
        saveCustomMods(src, vehData.addOnMods, vehData.netId)
        playerSessions[src] = nil
        tuningState[src] = false
        tuneRequestState[src] = false
    end
end)

RegisterNetEvent("zyra_tuning:setDiscountCodeUsable", function(clientCode)
    if not Config.UseDiscountCodes then return end
    local src = source
    local codeToReset = (playerSessions[src] and playerSessions[src].code) or clientCode
    if codeToReset then
        MySQL.Async.execute(
            "UPDATE tuning_discount_codes SET currently_using = 0 WHERE code = @code",
            { ["@code"] = codeToReset }
        )
        if playerSessions[src] then
            playerSessions[src].code = nil
        end
    end
end)

RegisterNetEvent("zyra_tuning:removeDiscountCode", function(tuningId, code)
    local src = source
    local player = SV.getPlayer(src)
    if player then
        if Config.TuningPoints[tuningId] then
            if SV.isPlayerEmployee(player, Config.TuningPoints[tuningId].job) then
                removeDiscountCode(src, code)
            end
        end
    end
end)

-- ============================================================
-- createDiscountCode
-- ============================================================
function createDiscountCode(src, code, mechanicPoint, percentage, countToUse, isAdmin)
    if not code or code == "0" then
        if src then
            TriggerClientEvent("zyra_tuning:generateDiscountCode", src, mechanicPoint, percentage, countToUse, true)
        end
        return
    end

    MySQL.Async.insert(
        "INSERT INTO tuning_discount_codes (`code`, `mechanic_point`, `percentage`, `count_to_use`) VALUES (@code, @mechanic_point, @percentage, @count_to_use)",
        {
            ["@code"]          = code,
            ["@mechanic_point"] = mechanicPoint,
            ["@percentage"]    = percentage,
            ["@count_to_use"]  = countToUse,
        }
    )

    if src then
        local player = SV.getPlayer(src)
        if isAdmin then
            local descTpl = SV.WebhookText["DESCRIPTION.GENERATED_DISCOUNT_CODE_BY_ADMIN"]
            local desc = descTpl:format(descTpl, GetPlayerName(src), src, code, percentage, mechanicPoint, countToUse)
            SV.Webhook(getWebhook("GENERATED_DISCOUNT_CODE_BY_ADMIN", mechanicPoint), SV.WebhookText["TITLE.GENERATED_DISCOUNT_CODE_BY_ADMIN"], desc, 5763719, SV.getIdentifier(player))
        else
            local descTpl = SV.WebhookText["DESCRIPTION.GENERATED_DISCOUNT_CODE"]
            local desc = descTpl:format(descTpl, GetPlayerName(src), src, code, percentage, mechanicPoint, countToUse)
            SV.Webhook(getWebhook("GENERATED_DISCOUNT_CODE", mechanicPoint), SV.WebhookText["TITLE.GENERATED_DISCOUNT_CODE"], desc, 5763719, SV.getIdentifier(player))
        end
    end

    if stores[mechanicPoint] then
        stores[mechanicPoint].discountCodes[code] = {
            code       = code,
            percentage = percentage,
            count      = countToUse,
        }
        TriggerClientEvent("zyra_tuning:updateBusiness", -1, mechanicPoint, nil, {
            sub   = "discountCodes",
            value = stores[mechanicPoint].discountCodes
        })
    end

    if src then
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.generated_discount_code", code, mechanicPoint, percentage .. "%", countToUse), 10000, "success")
    end
end

exports("CreateDiscountCode", function(mechanicPoint, code, percentage, countToUse)
    createDiscountCode(nil, code, mechanicPoint, percentage, countToUse, false)
end)

-- ============================================================
-- removeDiscountCode
-- ============================================================
function removeDiscountCode(src, code, isAdmin)
    MySQL.Async.execute(
        "DELETE FROM tuning_discount_codes WHERE `code` = @code",
        { ["@code"] = code }
    )
    local player = SV.getPlayer(src)
    local descKey, titleKey
    if isAdmin then
        titleKey = "TITLE.REMOVED_DISCOUNT_CODE_BY_ADMIN"
        local descTpl = SV.WebhookText["DESCRIPTION.REMOVED_DISCOUNT_CODE_BY_ADMIN"]
        local desc = descTpl:format(descTpl, GetPlayerName(src), src, code)
        SV.Webhook("REMOVED_DISCOUNT_CODE_BY_ADMIN", SV.WebhookText[titleKey], desc, 15548997, SV.getIdentifier(player))
    else
        titleKey = "TITLE.REMOVED_DISCOUNT_CODE"
        local descTpl = SV.WebhookText["DESCRIPTION.REMOVED_DISCOUNT_CODE"]
        local desc = descTpl:format(descTpl, GetPlayerName(src), src, code)
        SV.Webhook("REMOVED_DISCOUNT_CODE", SV.WebhookText[titleKey], desc, 15548997, SV.getIdentifier(player))
    end
    TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.removed_discount_code", code), 10000, "success")
end

RegisterNetEvent("zyra_tuning:sv:paintBooth", function(data)
    local src = source
    if tuningState[src] or tuneRequestState[src] then
        TriggerClientEvent("zyra_tuning:cl:paintBooth", -1, data)
    end
end)

RegisterNetEvent("zyra_tuning:sendTuneData", function(requesterSrc, vehData)
    local src = source
    tuneRequestState[requesterSrc] = true
    TriggerClientEvent("zyra_tuning:acceptedTuneRequest", requesterSrc, src, vehData, "tuner")
end)

RegisterNetEvent("zyra_tuning:sendTuneRequest", function(tunerSrc, requestData)
    local src = source
    local tunerPlayer = SV.getPlayer(tunerSrc)
    if not tunerPlayer then return end

    local jobName
    if Config.Core == "ESX" then
        jobName = tunerPlayer.job.name
    else
        jobName = tunerPlayer.PlayerData.job.name
    end

    local gradeName
    if Config.Core == "ESX" then
        gradeName = tunerPlayer.job.grade_name
    else
        gradeName = tunerPlayer.PlayerData.job.grade.name
    end

    local hasAccess = false
    local pointJob = Config.TuningPoints[requestData.tuningId].job

    if jobName == pointJob then
        if not tuneRequestState[tunerSrc] then
            local gradesAccess = Config.TuningPoints[requestData.tuningId].grades_access
            if gradesAccess then
                if type(gradesAccess) == "table" then
                    for _, g in ipairs(gradesAccess) do
                        if gradeName == g then
                            hasAccess = true
                        end
                    end
                    if not hasAccess then
                        Debug(("[^1NO ACCESS^7] Player %s, tried to select player %s in tuning request in \"%s\" but he is not a mechanic - grade: ^5%s^7 - required grade: ^4%s^7"):format(
                            src, tunerSrc, requestData.tuningId, gradeName, Dump(gradesAccess, true)
                        ), "warn")
                    end
                else
                    if gradeName == gradesAccess then
                        hasAccess = true
                    else
                        Debug(("[^1NO ACCESS^7] Player %s, tried to select player %s in tuning request in \"%s\" but he is not a mechanic - grade: ^5%s^7 - required grade: ^4%s^7"):format(
                            src, tunerSrc, requestData.tuningId, gradeName, gradesAccess
                        ), "warn")
                    end
                end
            else
                hasAccess = true
            end
        end
    end

    if hasAccess then
        if SV.isPlayerOnDuty(tunerPlayer) then
            TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.you_sent_request"), 3500, "success")
            TriggerClientEvent("zyra_tuning:getTuneRequest", tunerSrc, src, requestData)
        end
    else
        TriggerClientEvent("zyra_tuning:setRequestStatus", src)
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.player_selected_is_not_tuner"), 3500, "error")
    end
end)

RegisterNetEvent("zyra_tuning:setRequestStatus", function(targetSrc)
    TriggerClientEvent("zyra_tuning:setRequestStatus", targetSrc)
end)

RegisterNetEvent("zyra_tuning:acceptTuneRequest", function(requesterSrc, vehData)
    local src = source
    TriggerClientEvent("zyra_tuning:acceptedTuneRequest", requesterSrc, src, vehData, "requester")
end)

RegisterNetEvent("zyra_tuning:rejectTuneRequest", function(requesterSrc)
    local src = source
    TriggerClientEvent("zyra_tuning:rejectedTuneRequest", requesterSrc, src)
end)

RegisterNetEvent("zyra_tuning:sendBill", function(customerSrc, billData)
    local src = source
    if billTargets[customerSrc] then
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.already_paying_another_bill", customerSrc), 3500, "error")
        return
    end
    local customerPlayer = SV.getPlayer(customerSrc)
    if customerPlayer then
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.you_sent_bill"), 3500, "success")
        TriggerClientEvent("zyra_tuning:getBillFeedback", src, "tuner", customerSrc, "wait")
        TriggerClientEvent("zyra_tuning:getBill", customerSrc, src, billData)
        billTargets[customerSrc] = src
    end
end)

-- ============================================================
-- payBill handler (shared ESX/QB logic inside)
-- ============================================================
RegisterNetEvent("zyra_tuning:payBill", function(action, moneyType, tunerSrc, billData)
    local src = source
    tuningState[tunerSrc] = false

    if action == "cancel" then
        billTargets[src] = nil
        TriggerClientEvent("zyra_tuning:getBillFeedback", src, "customer")
        TriggerClientEvent("zyra_tuning:getBillFeedback", tunerSrc, "tuner", source, "cancel")
        return
    end

    local player = SV.getPlayer(src)
    local balance = SV.getMoney(player, moneyType)

    local totalPrice = applyDiscount(billData.totalPrice, billData.appliedDiscountCodePercentage)
    local totalTax   = applyDiscount(billData.totalTax,   billData.appliedDiscountCodePercentage)

    if totalPrice >= 0 and balance >= totalPrice then
        if billData.appliedDiscountCode and billData.appliedDiscountCodePercentage then
            consumeDiscountCode(billData)
        end

        SV.removeMoney(player, moneyType, totalPrice)

        if billData.tuningId then
            if Config.BillMoneyToSocietyPercent then
                local societyShare = math.floor(totalPrice * Config.BillMoneyToSocietyPercent / 100)
                addCompanyMoney(billData.tuningId, societyShare, true, true)
            end
            if Config.BillMoneyToTunerPercent then
                local tunerPlayer = SV.getPlayer(tunerSrc)
                SV.addMoney(tunerPlayer, moneyType, math.floor(totalPrice * Config.BillMoneyToTunerPercent / 100))
            end
            if Config.UseZYRACityHall and Config.UseCityHallTaxes then
                local ch = exports[Config.ZYRACityHallResource]
                ch:addCompanyFlatTaxAmount(Config.TuningPoints[billData.tuningId].job, totalTax)
            end
        end

        billTargets[src] = nil
        tuningState[tunerSrc] = true
        if playerSessions[tunerSrc] and playerSessions[tunerSrc].code then
            playerSessions[tunerSrc].code = nil
        end

        local optStr = buildOptionsList(billData.optionsList, billData.appliedDiscountCodePercentage)
        local discountStr = billData.appliedDiscountCodePercentage and (billData.appliedDiscountCodePercentage .. "%") or "NONE"

        local descTpl = SV.WebhookText["DESCRIPTION.BILL_PAID"]
        local desc = descTpl:format(
            descTpl, GetPlayerName(src), src, totalPrice,
            billData.vehicleName, billData.lastProperties.plate,
            GetPlayerName(tunerSrc), tunerSrc, optStr, discountStr
        )
        SV.Webhook(getWebhook("BILL", billData.tuningId), SV.WebhookText["TITLE.BILL_PAID"], desc, 10181046, SV.getIdentifier(player))

        TriggerClientEvent("zyra_tuning:getBillFeedback", src, "customer")
        TriggerClientEvent("zyra_tuning:getBillFeedback", tunerSrc, "tuner", source, "paid")
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.paid_tuning", totalPrice), 4500, "success")
    else
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.enought_money"), 4500, "error")
    end
end)

RegisterNetEvent("zyra_tuning:sendAnnouncement", function(tuningId, message)
    local src = source
    local player = SV.getPlayer(src)
    local isManager = SV.isPlayerManager(player, Config.TuningPoints[tuningId].job, tuningId)
    local isBoss    = SV.isPlayerBoss(player, Config.TuningPoints[tuningId].job, tuningId)
    if not isManager and not isBoss then return end

    local authorName = SV.getCharacterName(player)
    local idx = #stores[tuningId].announcements + 1
    stores[tuningId].announcements[idx] = { name = authorName, message = message }

    local descTpl = SV.WebhookText["DESCRIPTION.ANNOUNCEMENT"]
    local desc = descTpl:format(descTpl, authorName, src, tuningId, message)
    SV.Webhook(getWebhook("ANNOUNCEMENT", tuningId), SV.WebhookText["TITLE.ANNOUNCEMENT"], desc, 16777215, SV.getIdentifier(player))

    MySQL.Async.execute(
        "UPDATE zyra_business SET announcements = @announcements WHERE id = @id",
        {
            ["@announcements"] = json.encode(stores[tuningId].announcements),
            ["@id"] = tuningId,
        }
    )
    TriggerClientEvent("zyra_tuning:updateBusiness", -1, tuningId, nil, {
        sub   = "announcements",
        value = stores[tuningId].announcements
    })
end)

function sendAnnouncement(src, tuningId, message, announcementType)
    if not stores[tuningId] then
        Debug(("You do not have a workshop registered as \"%s\""):format(tuningId), "warn")
        return
    end
    local name
    if announcementType == "cityhall" then
        name = TRANSLATE("announcement.cityhall") or "unknown"
    else
        name = "unknown"
    end
    local idx = #stores[tuningId].announcements + 1
    stores[tuningId].announcements[idx] = { name = name, message = message, type = announcementType }

    MySQL.Async.execute(
        "UPDATE zyra_business SET announcements = @announcements WHERE id = @id",
        {
            ["@announcements"] = json.encode(stores[tuningId].announcements),
            ["@id"] = tuningId,
        }
    )
    TriggerClientEvent("zyra_tuning:updateBusiness", -1, tuningId, nil, {
        sub   = "announcements",
        value = stores[tuningId].announcements
    })
end
sendAnnouncement = sendAnnouncement
exports("sendAnnouncement", sendAnnouncement)

RegisterNetEvent("zyra_tuning:hireAnEmployee", function(tuningId, targetSrc)
    local src = source
    if not stores[tuningId] then return end

    local srcPed    = GetPlayerPed(src)
    local srcCoords = GetEntityCoords(srcPed)
    local tgtPed    = GetPlayerPed(targetSrc)
    local tgtCoords = GetEntityCoords(tgtPed)
    local dist = #(srcCoords - tgtCoords)
    if dist > 6.0 then
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:player_is_too_far_away"), 4000, "error")
        return
    end

    local player = SV.getPlayer(src)
    local isManager = SV.isPlayerManager(player, Config.TuningPoints[tuningId].job, tuningId)
    local isBoss    = SV.isPlayerBoss(player, Config.TuningPoints[tuningId].job, tuningId)
    if not isManager and not isBoss then return end

    local targetPlayer = SV.getPlayer(targetSrc)
    if SV.isPlayerEmployee(targetPlayer, Config.TuningPoints[tuningId].job) then
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:player_is_already_employed"), 4000, "info")
        return
    end

    if Config.RequiredJobToBeHired then
        local tgtJob = SV.getPlayerJob(targetPlayer)
        if tgtJob ~= Config.RequiredJobToBeHired then
            TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:must_be_unemployed"), 4000, "info")
            return
        end
    end

    local bossName   = SV.getCharacterName(player)
    local bossId     = SV.getIdentifier(player)
    SV.setPlayerJob(src, targetPlayer, Config.TuningPoints[tuningId].job, 0)

    local hireName = SV.getCharacterName(targetPlayer)
    local hireId   = SV.getIdentifier(targetPlayer)
    local descTpl  = SV.WebhookText["DESCRIPTION.EMPLOYEE_HIRE"]
    local desc = descTpl:format(descTpl, bossName, src, hireName, hireId, tuningId)
    SV.Webhook(getWebhook("EMPLOYEE_HIRE", tuningId), SV.WebhookText["TITLE.EMPLOYEE_HIRE"], desc, 2287650, bossId)

    TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:you_employee_hired"), 5500, "success")
    TriggerClientEvent("zyra_tuning:updateBusiness", -1, tuningId, nil, { sub = "employees" })
end)

RegisterNetEvent("zyra_tuning:bonusEmployee", function(tuningId, targetId, amount)
    local src = source
    if not stores[tuningId] then return end

    local player = SV.getPlayer(src)
    local isManager = SV.isPlayerManager(player, Config.TuningPoints[tuningId].job, tuningId)
    local isBoss    = SV.isPlayerBoss(player, Config.TuningPoints[tuningId].job, tuningId)
    if not isManager and not isBoss then return end

    local myId = SV.getIdentifier(player)
    local balance = getCompanyMoney(tuningId)
    if balance == nil then
        Debug("The script could not get the balance information, if you do not use the built-in balance, configure SV.getSocietyMoney.", "warn")
        return
    end

    if tonumber(balance) < tonumber(amount) then
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.balance:store_dont_have_that_money"), 4500, "error")
        return
    end

    local targetPlayer = SV.getPlayerByIdentifier(targetId)
    if targetPlayer then
        local bossName = SV.getCharacterName(player)
        removeCompanyMoney(tuningId, tonumber(amount))
        SV.addMoney(targetPlayer, "bank", tonumber(amount))

        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:awarded_bonus", amount), 4500, "success")
        local tgtSrc = targetPlayer.source or (targetPlayer.PlayerData and targetPlayer.PlayerData.source)
        TriggerClientEvent("zyra_tuning:notification", tgtSrc, TRANSLATE("notify.employees:received_bonus", amount), 4500, "success")

        local descTpl = SV.WebhookText["DESCRIPTION.EMPLOYEE_BONUS"]
        local desc = descTpl:format(descTpl, bossName, src, targetId, amount, tuningId)
        SV.Webhook(getWebhook("EMPLOYEE_BONUS", tuningId), SV.WebhookText["TITLE.EMPLOYEE_BONUS"], desc, 2287650, myId)
    else
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:player_is_offline"), 4500, "error")
    end
end)

RegisterNetEvent("zyra_tuning:changeGradeEmployee", function(tuningId, targetId, gradeData)
    local src = source
    if not stores[tuningId] then return end

    local player = SV.getPlayer(src)
    local myId = SV.getIdentifier(player)
    if myId == targetId then return end

    local targetPlayer = SV.getPlayerByIdentifier(targetId)
    if targetPlayer then
        local isEmployee = SV.isPlayerEmployee(targetPlayer, Config.TuningPoints[tuningId].job)
        if not isEmployee then
            TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:player_is_not_employed"), 4500, "error")
            return
        end

        if gradeData.needToBeBoss then
            if not SV.isPlayerBoss(player, Config.TuningPoints[tuningId].job, tuningId) then
                TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.you_are_not_owner"), 4500, "error")
                return
            end
        else
            local isManager = SV.isPlayerManager(player, Config.TuningPoints[tuningId].job, tuningId)
            local isBoss    = SV.isPlayerBoss(player, Config.TuningPoints[tuningId].job, tuningId)
            if not isManager and not isBoss then return end
        end

        SV.setPlayerJob(src, targetPlayer, Config.TuningPoints[tuningId].job, gradeData.grade)

        local bossName = SV.getCharacterName(player)
        local descTpl  = SV.WebhookText["DESCRIPTION.EMPLOYEE_CHANGE_GRADE"]
        local desc = descTpl:format(descTpl, bossName, src, targetId, gradeData, tuningId)
        SV.Webhook(getWebhook("EMPLOYEE_CHANGE_GRADE", tuningId), SV.WebhookText["TITLE.EMPLOYEE_CHANGE_GRADE"], desc, 5688406, myId)
    else
        TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:player_is_offline"), 4500, "error")
    end

    TriggerClientEvent("zyra_tuning:updateBusiness", -1, tuningId, nil, { sub = "employees" })
end)

RegisterNetEvent("zyra_tuning:fireEmployee", function(tuningId, targetId)
    local src = source
    if not stores[tuningId] then return end

    local player = SV.getPlayer(src)
    local isManager = SV.isPlayerManager(player, Config.TuningPoints[tuningId].job, tuningId)
    local isBoss    = SV.isPlayerBoss(player, Config.TuningPoints[tuningId].job, tuningId)
    if not isManager and not isBoss then return end

    local myId = SV.getIdentifier(player)

    local targetPlayer = SV.getPlayerByIdentifier(targetId)
    if targetPlayer then
        local isEmployee = SV.isPlayerEmployee(targetPlayer, Config.TuningPoints[tuningId].job)
        if not isEmployee then
            TriggerClientEvent("zyra_tuning:notification", src, TRANSLATE("notify.employees:player_is_not_employed"), 4500, "error")
            return
        end
        SV.setPlayerJob(src, targetPlayer)
    else
        SV.setPlayerJob(src, targetId, nil, nil, true)
    end

    local bossName = SV.getCharacterName(player)
    local descTpl  = SV.WebhookText["DESCRIPTION.EMPLOYEE_FIRE"]
    local desc = descTpl:format(descTpl, bossName, src, targetId, tuningId)
    SV.Webhook(getWebhook("EMPLOYEE_FIRE", tuningId), SV.WebhookText["TITLE.EMPLOYEE_FIRE"], desc, 10887971, myId)

    TriggerClientEvent("zyra_tuning:updateBusiness", -1, tuningId, nil, { sub = "employees" })
end)

RegisterNetEvent("zyra_tuning:withdraw", withdrawManagement)
RegisterNetEvent("zyra_tuning:deposit",  depositManagement)

RegisterNetEvent("zyra_tuning:startMission", function(tuningId, missionIndex, missionId, localizationId, missionData)
    local src = source
    local player = SV.getPlayer(src)
    if not SV.isPlayerEmployee(player, Config.TuningPoints[tuningId].job) then return end

    local isNew = true
    if not missionInProgress[missionId] then
        missionInProgress[missionId] = {}
    end
    if missionInProgress[missionId][localizationId] then
        isNew = false
    end
    missionInProgress[missionId][localizationId] = src

    table.remove(stores[tuningId].missions, missionIndex)
    Citizen.Wait(1)
    TriggerClientEvent("zyra_tuning:updateBusiness", -1, tuningId, nil, {
        sub   = "missions",
        value = stores[tuningId].missions
    })
    TriggerClientEvent("zyra_tuning:cl:startMission", src, isNew, missionId, localizationId, missionData)
end)

RegisterNetEvent("zyra_tuning:missionComplete", function(data)
    local src = source
    local player = SV.getPlayer(src)
    if not SV.isPlayerEmployee(player, Config.TuningPoints[data.tuning].job) then return end
    if not data.missionTable then return end

    local missionId = data.missionId
    if not missionInProgress[missionId] then return end
    if not missionInProgress[missionId][data.localizationId] then return end
    if missionInProgress[missionId][data.localizationId] ~= src then return end

    missionInProgress[missionId][data.localizationId] = nil

    local rewardCfg = data.missionTable.reward
    if type(rewardCfg) == "table" then
        if data.reward > rewardCfg[2] then return end
        if data.reward < rewardCfg[1] then return end
    else
        if rewardCfg ~= data.reward then return end
    end

    if Config.MissionMoneyToSocietyPercent and Config.MissionMoneyToSocietyPercent > 0 then
        local share = math.floor(data.reward * Config.MissionMoneyToSocietyPercent / 100)
        addCompanyMoney(data.tuning, share, true, true)
    end

    if Config.MissionMoneyToMechanicPercent and Config.MissionMoneyToMechanicPercent > 0 then
        local pay = math.floor(data.reward * Config.MissionMoneyToMechanicPercent / 100)
        SV.addMoney(player, "bank", tonumber(data.reward))
    end
end)

RegisterNetEvent("zyra_tuning:fetchData", function()
    local src = source
    TriggerClientEvent("zyra_tuning:fetchedData", src, stores, cachedPrices)
end)

-- ============================================================
-- MySQL.ready: load stores & missions loop
-- ============================================================
MySQL.ready(function()
    if Config.AutoExecuteQuery then
        MySQL.Async.execute([[
            CREATE TABLE IF NOT EXISTS `zyra_business` (
                `id` varchar(50) NOT NULL DEFAULT '',
                `type` varchar(50) NOT NULL DEFAULT '',
                `owner` mediumtext DEFAULT NULL,
                `employees` longtext DEFAULT '{}',
                `stock` longtext DEFAULT '{}',
                `data` longtext DEFAULT '{}',
                `announcements` longtext DEFAULT '{}',
                `orders` longtext DEFAULT '{}',
                `history` longtext DEFAULT '{}'
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
        ]])
    end

    for tuningId, _ in pairs(Config.TuningPoints) do
        MySQL.Async.fetchAll(
            "SELECT * FROM zyra_business WHERE id = @id AND type = @type",
            { ["@id"] = tuningId, ["@type"] = "tuning" },
            function(rows)
                if rows and rows[1] then
                    local row = rows[1]
                    stores[tuningId] = {
                        type          = row.type,
                        data          = json.decode(row.data),
                        announcements = json.decode(row.announcements),
                        orders        = json.decode(row.orders),
                        acceptedOrders = {},
                        missions      = {},
                        discountCodes = {},
                    }
                else
                    MySQL.Async.execute(
                        "INSERT INTO zyra_business (`id`, `type`, `owner`, `employees`, `stock`, `data`, `announcements`, `orders`) VALUES (@id, @type, @owner, @employees, @stock, @data, @announcements, @orders)",
                        {
                            ["@id"]            = tuningId,
                            ["@type"]          = "tuning",
                            ["@owner"]         = nil,
                            ["@employees"]     = json.encode({}),
                            ["@stock"]         = json.encode({}),
                            ["@data"]          = json.encode({ balance = 0, totalTuned = 0, totalEarned = 0 }),
                            ["@announcements"] = json.encode({}),
                            ["@orders"]        = json.encode({}),
                        }
                    )
                    stores[tuningId] = {
                        type          = "tuning",
                        stock         = {},
                        data          = { balance = 0, totalTuned = 0, totalEarned = 0 },
                        announcements = {},
                        orders        = {},
                        acceptedOrders = {},
                        missions      = {},
                        discountCodes = {},
                    }
                end
            end
        )
    end

    if Config.UseDiscountCodes then
        MySQL.Async.fetchAll("SELECT * FROM tuning_discount_codes", {}, function(rows)
            if rows and rows[1] then
                for _, row in pairs(rows) do
                    if stores[row.mechanic_point] then
                        stores[row.mechanic_point].discountCodes[row.code] = {
                            code       = row.code,
                            percentage = row.percentage,
                            count      = row.count_to_use,
                        }
                    end
                end
            end
        end)
    end

    -- Load custom mods from vehicle DB
    local plateCol   = (Config.Core == "ESX" and SV.Database["esx-column:plate"])   or SV.Database["qb-column:plate"]
    local tuningCol  = (Config.Core == "ESX" and SV.Database["esx-column:tuning_data"]) or SV.Database["qb-column:tuning_data"]
    local vehicleTable = (Config.Core == "ESX" and SV.Database["esx-table:owned_vehicles"]) or SV.Database["qb-table:player_vehicles"]

    local rows = MySQL.query.await(("SELECT %s, %s FROM %s"):format(plateCol, tuningCol, vehicleTable))
    customModsLoad(rows)

    -- Missions refresh loop
    if Config.UseMissions then
        Citizen.CreateThread(function()
            Citizen.Wait(15000)
            while true do
                for storeId, storeData in pairs(stores) do
                    if #storeData.missions < 6 then
                        local missionIdx = math.random(1, #Config.Missions)
                        local npcIdx     = math.random(1, #Config.MissionsPeds)
                        local mission    = Config.Missions[missionIdx]
                        local npc        = Config.MissionsPeds[npcIdx]

                        local reward
                        if type(mission.reward) == "table" then
                            reward = math.random(mission.reward[1], mission.reward[2])
                        else
                            reward = mission.reward
                        end

                        table.insert(storeData.missions, {
                            image     = npc.image,
                            name      = npc.name,
                            npcModel  = npc.model,
                            reward    = reward,
                            missionId = missionIdx,
                            npcId     = npcIdx,
                        })

                        TriggerClientEvent("zyra_tuning:updateBusiness", -1, storeId, nil, {
                            sub   = "missions",
                            value = storeData.missions
                        })
                        Citizen.Wait(10000)
                    end
                end
                Citizen.Wait(Config.RefreshNewMissions)
            end
        end)
    end

    -- Load prices
    local prices
    if Config.LoadPricesFromDatabase then
        prices = SV.getPricesFromDatabase()
    end
    cachedPrices = prices or {}
end)
