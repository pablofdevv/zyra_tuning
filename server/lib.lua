

--- Debug logger (no-op unless Config.Debug).
function Debug(message, level)
    if not Config.Debug then return end
    if level then
        if level == "error" then
            error(message)
        elseif level == "warn" then
            warn(message)
        end
    else
        print(message)
    end
end

--- Serialize a value to a readable string (tables recurse).
function Dump(value, arrayMode)
    if not Config.Debug then return end
    if type(value) == "table" then
        local out = "{"
        if arrayMode then
            for _, v in ipairs(value) do
                out = out .. v .. ","
            end
        else
            for k, v in pairs(value) do
                if type(k) ~= "number" then
                    k = "\"" .. k .. "\""
                end
                out = out .. "[" .. k .. "] = " .. Dump(v) .. ","
            end
        end
        return out .. "}"
    else
        return tostring(value)
    end
end

--- Current balance of a tuning point's company account.
function getCompanyMoney(storeId)
    if Config.UseBuildInCompanyBalance then
        local externalAccount = Config.TuningPoints[storeId].external_acoount
        if externalAccount then
            return stores[externalAccount].data.balance
        end
        return stores[storeId].data.balance
    end

    -- Society-money path: ask the framework and wait up to 2s for the callback.
    local balance = nil
    SV.getSocietyMoney(Config.TuningPoints[storeId].society_name, function(money)
        balance = money
    end)
    local start = GetGameTimer()
    while not balance do
        if GetGameTimer() - start >= 2000 then break end
        Citizen.Wait(100)
    end
    return balance
end
exports("getCompanyMoney", getCompanyMoney)

--- Add money to a tuning point's company account.
-- @param storeId         any
-- @param amount          number
-- @param addToEarned     bool  also add to the totalEarned stat
-- @param incrementTuned  bool  also bump the totalTuned counter
function addCompanyMoney(storeId, amount, addToEarned, incrementTuned)
    if Config.UseBuildInCompanyBalance then
        local externalAccount = Config.TuningPoints[storeId].external_acoount
        if externalAccount then
            storeId = externalAccount
        end

        local data = stores[storeId].data
        data.balance = data.balance + amount
        if addToEarned then
            data.totalEarned = data.totalEarned + amount
        end
        if incrementTuned then
            data.totalTuned = data.totalTuned + 1
        end

        MySQL.Async.execute("UPDATE zyra_business SET data = @data WHERE id = @id", {
            ["@data"] = json.encode(stores[storeId].data),
            ["@id"]   = storeId,
        })

        local changes = {}
        changes[1] = { sub = "balance", value = stores[storeId].data.balance }
        if addToEarned then
            changes[2] = { sub = "totalEarned", value = stores[storeId].data.totalEarned }
        else
            changes[2] = addToEarned
        end
        if incrementTuned then
            changes[3] = { sub = "totalTuned", value = stores[storeId].data.totalTuned }
        else
            changes[3] = incrementTuned
        end
        TriggerClientEvent("zyra_tuning:updateBusiness", -1, storeId, nil, changes)
    else
        local societyName = Config.TuningPoints[storeId].society_name
        if not societyName then
            return Debug("You have not configured society_name in Config.TuningPoints (" .. storeId .. ")", "warn")
        end

        SV.addSocietyMoney(Config.TuningPoints[storeId].society_name, amount)
        if addToEarned then
            stores[storeId].data.totalEarned = stores[storeId].data.totalEarned + amount
        end
        if incrementTuned then
            stores[storeId].data.totalTuned = stores[storeId].data.totalTuned + 1
        end

        if addToEarned or incrementTuned then
            MySQL.Async.execute("UPDATE zyra_business SET data = @data WHERE id = @id", {
                ["@data"] = json.encode(stores[storeId].data),
                ["@id"]   = storeId,
            })

            local changes = {}
            if addToEarned then
                changes[1] = { sub = "totalEarned", value = stores[storeId].data.totalEarned }
            else
                changes[1] = addToEarned
            end
            if incrementTuned then
                changes[2] = { sub = "totalTuned", value = stores[storeId].data.totalTuned }
            else
                changes[2] = incrementTuned
            end
            TriggerClientEvent("zyra_tuning:updateBusiness", -1, storeId, nil, changes)
        end
    end
end
exports("addCompanyMoney", addCompanyMoney)

--- Remove money from a tuning point's company account.
function removeCompanyMoney(storeId, amount)
    amount = tonumber(amount)
    if Config.UseBuildInCompanyBalance then
        local externalAccount = Config.TuningPoints[storeId].external_acoount
        if externalAccount then
            storeId = externalAccount
        end

        local data = stores[storeId].data
        data.balance = data.balance - amount

        MySQL.Async.execute("UPDATE zyra_business SET data = @data WHERE id = @id", {
            ["@data"] = json.encode(stores[storeId].data),
            ["@id"]   = storeId,
        })
        TriggerClientEvent("zyra_tuning:updateBusiness", -1, storeId, nil, {
            sub   = "balance",
            value = stores[storeId].data.balance,
        })
    else
        local societyName = Config.TuningPoints[storeId].society_name
        if not societyName then
            return Debug("You have not configured society_name in Config.TuningPoints (" .. storeId .. ")", "warn")
        end
        SV.removeSocietyMoney(Config.TuningPoints[storeId].society_name, amount)
    end
end
exports("removeCompanyMoney", removeCompanyMoney)

--- Withdraw company money to the player's cash (management menu).
function withdrawManagement(storeId, amount)
    local src    = source
    local player = SV.getPlayer(src)

    if amount > getCompanyMoney(storeId) then
        TriggerClientEvent("zyra_tuning:notification", src,
            TRANSLATE("notify.balance:store_dont_have_that_money"), 5500, "error")
        return
    end

    TriggerClientEvent("zyra_tuning:notification", src,
        TRANSLATE("notify.balance:withdraw", amount), 6500, "success")
    SV.addMoney(player, "cash", amount)
    removeCompanyMoney(storeId, amount)

    local charName = SV.getCharacterName(player)
    SV.Webhook(
        getWebhook("WITHDRAW", storeId),
        SV.WebhookText["TITLE.WITHDRAW"],
        SV.WebhookText["DESCRIPTION.WITHDRAW"]:format(charName, src, amount, storeId),
        5766999,
        SV.getIdentifier(player))
end

--- Deposit the player's cash into the company account (management menu).
function depositManagement(storeId, amount)
    local src    = source
    local player = SV.getPlayer(src)

    if amount > SV.getMoney(player, "cash") then
        TriggerClientEvent("zyra_tuning:notification", src,
            TRANSLATE("notify.balance:you_dont_have_that_money"), 5500, "error")
        return
    end

    TriggerClientEvent("zyra_tuning:notification", src,
        TRANSLATE("notify.balance:deposit", amount), 6500, "success")
    SV.removeMoney(player, "cash", amount)
    addCompanyMoney(storeId, amount)

    local charName = SV.getCharacterName(player)
    SV.Webhook(
        getWebhook("DEPOSIT", storeId),
        SV.WebhookText["TITLE.DEPOSIT"],
        SV.WebhookText["DESCRIPTION.DEPOSIT"]:format(charName, src, amount, storeId),
        1146129,
        SV.getIdentifier(player))
end

--- Resolve which webhook id to use: the per-point one when individual webhooks
--- are enabled and configured, otherwise the shared `webhookName`.
function getWebhook(webhookName, storeId)
    local point = Config.TuningPoints[storeId]
    if not point then return webhookName end
    if not point.useIndividualWebhooks then return webhookName end
    if not point.individualWebhooks then return webhookName end
    if not point.individualWebhooks[webhookName] then return webhookName end
    return storeId
end
