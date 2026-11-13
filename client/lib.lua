
--- Debug logger (no-op unless Config.Debug).
-- @param message any
-- @param level   string?  "error" or "warn" (defaults to print)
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
-- @param value     any
-- @param arrayMode bool  treat tables as plain arrays (ipairs)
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

-- Resolve a model arg (number, numeric-string, or name) to a usable model.
local function resolveModel(model)
    local hash = model or tonumber(model)
    if not hash or not model then
        hash = GetHashKey(model)
    end
    return hash
end

--- Block until a model is loaded.
function RequestEntity(model)
    local hash = resolveModel(model)
    RequestModel(hash)
    while not HasModelLoaded(hash) do
        RequestModel(hash)
        Wait(1)
    end
end

--- Spawn a frozen, invincible ped.
-- @param model        any    model name/hash
-- @param coords       table  { x, y, z, w? } (w = heading)
-- @param noCollision  bool
function SpawnPed(model, coords, noCollision)
    local hash = resolveModel(model)
    RequestEntity(hash)
    local ped = CreatePed(1, hash, vec(coords.x, coords.y, coords.z), false, false)
    if coords.w then
        SetEntityHeading(ped, coords.w)
    end
    SetEntityInvincible(ped, true)
    FreezeEntityPosition(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    if noCollision then
        SetEntityCollision(ped, false, false)
    end
    return ped
end

--- Spawn a prop, optionally attached to an entity.
-- @param model        any
-- @param coords       table?  spawn position (defaults to the player's coords)
-- @param dynamic      bool
-- @param attach       table?  { attachTo, boneIndex, placement = {6 floats} }
-- @param noCollision  bool
function SpawnProp(model, coords, dynamic, attach, noCollision)
    local pos = (coords and vec(coords.x, coords.y, coords.z)) or GetEntityCoords(PlayerPedId())
    RequestEntity(model)
    local prop = CreateObject(model, pos.xyz, dynamic, false, true)
    if attach then
        AttachEntityToEntity(prop, attach.attachTo, attach.boneIndex,
            attach.placement[1], attach.placement[2], attach.placement[3],
            attach.placement[4], attach.placement[5], attach.placement[6],
            true, true, false, true, 1, true)
    end
    if noCollision then
        SetEntityCollision(prop, false, true)
    end
    return prop
end

-- Prop spawned alongside the current animation (deleted when it stops).
local animProp = nil

--- Load an animation dictionary (gives up after 5s).
function LoadDict(dict)
    local timedOut = false
    SetTimeout(5000, function() timedOut = true end)
    repeat
        RequestAnimDict(dict)
        Wait(50)
    until HasAnimDictLoaded(dict) or timedOut
end

--- Play an animation, optionally spawning + attaching a prop.
-- @param ped       number
-- @param dict      string
-- @param anim      string
-- @param duration  number
-- @param flag      number
-- @param propSpec  table?  { propModelName, attachSpec }
function PlayAnimation(ped, dict, anim, duration, flag, propSpec)
    LoadDict(dict)
    if propSpec then
        animProp = SpawnProp(GetHashKey(propSpec[1]), nil, true, propSpec[2], true)
    end
    TaskPlayAnim(ped, dict, anim, 1.5, 1.5, duration, flag, 0, false, false, false)
end

--- Stop the current animation and remove its prop.
function StopAnimation(ped)
    if animProp then
        DeleteEntity(animProp)
    end
    ClearPedTasks(ped)
    animProp = nil
end
