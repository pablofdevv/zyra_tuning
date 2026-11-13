

Config = {}

-- ███████╗██████╗  █████╗ ███╗   ███╗███████╗██╗    ██╗ ██████╗ ██████╗ ██╗  ██╗
-- ██╔════╝██╔══██╗██╔══██╗████╗ ████║██╔════╝██║    ██║██╔═══██╗██╔══██╗██║ ██╔╝
-- █████╗  ██████╔╝███████║██╔████╔██║█████╗  ██║ █╗ ██║██║   ██║██████╔╝█████╔╝ 
-- ██╔══╝  ██╔══██╗██╔══██║██║╚██╔╝██║██╔══╝  ██║███╗██║██║   ██║██╔══██╗██╔═██╗ 
-- ██║     ██║  ██║██║  ██║██║ ╚═╝ ██║███████╗╚███╔███╔╝╚██████╔╝██║  ██║██║  ██╗
-- ╚═╝     ╚═╝  ╚═╝╚═╝  ╚═╝╚═╝     ╚═╝╚══════╝ ╚══╝╚══╝  ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝
local frameworkAutoFind = function()
    if GetResourceState('es_extended') ~= 'missing' then
        return "ESX"
    elseif GetResourceState('qb-core') ~= 'missing' then
        return "QB-Core"
    end
end

Config.Core = frameworkAutoFind()
Config.CoreExport = function()
    if Config.Core == "ESX" then
        return exports['es_extended']:getSharedObject()
    elseif Config.Core == "QB-Core" then
        return exports['qb-core']:GetCoreObject()
    end
end

---@field PlayerLoaded: ESX: "esx:playerLoaded" / QB-Core: "QBCore:Client:OnPlayerLoaded"
Config.PlayerLoaded = Config.Core == "ESX" and "esx:playerLoaded" or "QBCore:Client:OnPlayerLoaded"

---@field PlayerLogoutServer: ESX: "esx:playerDropped" / QB-Core: "QBCore:Server:OnPlayerUnload"
Config.PlayerLogoutServer = Config.Core == "ESX" and "esx:playerDropped" or "QBCore:Server:OnPlayerUnload"

---@field PlayerSetJob: ESX: "esx:setJob" / QB-Core: "QBCore:Client:OnJobUpdate"
Config.PlayerSetJob = Config.Core == "ESX" and "esx:setJob" or "QBCore:Client:OnJobUpdate"

local currentTextId = nil

Config.Notification = function(message, time, type)
    local title = "zyra notify"
    local color = "#34c759"
    local icon = "fa-solid fa-screwdriver-wrench"
    
    if type == "error" then
        color = "#ff3b30"
        icon = "fa-solid fa-triangle-exclamation"
    elseif type == "info" then
        color = "#007aff"
        icon = "fa-solid fa-circle-info"
    elseif type == "success" then
        color = "#34c759"
        icon = "fa-solid fa-circle-check"
    end

    local status = pcall(function()
        if GetResourceState("zyra_notify") == 'started' then
            exports['zyra_notify']:Notification(title, message, time or 4500, color, icon)
        elseif GetResourceState("zyra_notifyv2") == 'started' then
            exports['zyra_notifyv2']:Notification(title, message, time or 4500, color, icon)
        end
    end)
    if not status then
        local status2 = pcall(function()
            exports['zyra_notify']:Notify(title, message, time or 4500, color, icon)
        end)
        if not status2 then
            if GetResourceState('ox_lib') == 'started' then
                lib.notify({ title = title, description = message, type = type or 'info', duration = time or 4500 })
            else
                TriggerEvent('QBCore:Notify', message, type == 'error' and 'error' or (type == 'success' and 'success' or 'primary'), time or 4500)
                TriggerEvent('esx:showNotification', message)
            end
        end
    end
end

Config.Hud = {
    Enable = function()
        DisplayRadar(true)

        if GetResourceState('zyra_hud') ~= 'missing' then
            exports['zyra_hud']:Display(true)
        end
    end,
    Disable = function()
        DisplayRadar(false)
        
        if GetResourceState('zyra_hud') ~= 'missing' then
            exports['zyra_hud']:Display(false)
        end
    end
}

Config.Interact = {
    Enabled = true,
    Open = function(text)
        local key = "E"
        local cleanText = text or ""

        if string.find(cleanText, "%[.-%]") then
            key, cleanText = string.match(cleanText, "%[(.)%](.+)")
        end

        if currentTextId then
            pcall(function()
                exports['zyra_notify']:RemoveHelp(currentTextId)
            end)
            currentTextId = nil
        end

        local status, result = pcall(function()
            return exports['zyra_notify']:CreateHelp(key, cleanText or text)
        end)

        if status and result then
            currentTextId = result
        else
            pcall(function()
                exports['zyra_notify']:ShowTextUI(text)
            end)
        end
    end,

    Close = function()
        if currentTextId then
            pcall(function()
                exports['zyra_notify']:RemoveHelp(currentTextId)
            end)
            currentTextId = nil
        else
            pcall(function()
                exports['zyra_notify']:HideTextUI()
            end)
        end
    end
}



-- ███╗   ███╗ █████╗ ██╗███╗   ██╗    ███████╗███████╗████████╗████████╗██╗███╗   ██╗ ██████╗ ███████╗
-- ████╗ ████║██╔══██╗██║████╗  ██║    ██╔════╝██╔════╝╚══██╔══╝╚══██╔══╝██║████╗  ██║██╔════╝ ██╔════╝
-- ██╔████╔██║███████║██║██╔██╗ ██║    ███████╗█████╗     ██║      ██║   ██║██╔██╗ ██║██║  ███╗███████╗
-- ██║╚██╔╝██║██╔══██║██║██║╚██╗██║    ╚════██║██╔══╝     ██║      ██║   ██║██║╚██╗██║██║   ██║╚════██║
-- ██║ ╚═╝ ██║██║  ██║██║██║ ╚████║    ███████║███████╗   ██║      ██║   ██║██║ ╚████║╚██████╔╝███████║
-- ╚═╝     ╚═╝╚═╝  ╚═╝╚═╝╚═╝  ╚═══╝    ╚══════╝╚══════╝   ╚═╝      ╚═╝   ╚═╝╚═╝  ╚═══╝ ╚═════╝ ╚══════╝
---@field AutoExecuteQuery boolean: Automatic execution of the creation of the zyra_business table in database
Config.AutoExecuteQuery = true

---@field Debug boolean: By running debugging, you will receive prints at various activities, in case of any problems, this will be able to help you find the cause of the misconfiguration.
Config.Debug = true

---@field UseProgressbar boolean: If you want to use a progress bar for part installation, you can do so below.
Config.UseProgressBar = false

---@field UseSkillbar boolean: If you want to use the skill bar to install parts, you can do so below.
Config.UseSkillbar = false

---@field UseTarget boolean: Do you want to use target system
Config.UseTarget = false
Config.TargetResource = 'ox_target' -- 'ox_target' / 'qb-target'
Config.UseTargetSystemForTuningPoints = false
Config.UseTargetSystemForBossMenu = false

---@field Menu string: Menu that will appear to the mechanic if the player sends a tuning request
Config.Menu = 'esx_context' -- 'esx_menu_default' / 'esx_context' / 'qb-menu' / 'ox_lib'
Config.ESXMenuDefault_Align = 'right'
Config.UseCustomQuestionMenu = false -- if you want to use for example zyra_notify Question Menu, set it true, if you want to use default menu from Config.Menu set it false

Config.KeyToAccess = 38 -- E

Config.UseMarkers = true
Config.UseText3D = true
Config.UseHelpNotify = true

Config.Markers = {
    part = {
        id = 2,
        size = vec(0.5, 0.5, 0.5),
        rotation = {0.0, 0.0, 0.0},
        color = {r=255, g=0, b=0, a=200},
        bobUpAndDown = true,
        rotate = true,
        zOffset = 0.2,
        distanceToSee = 25.0,
        distanceToAccess = 1.5
    },
    installation = {
        id = 2,
        size = vec(0.5, 0.5, 0.5),
        rotation = {0.0, 0.0, 0.0},
        color = {r=255, g=0, b=0, a=200},
        bobUpAndDown = true,
        rotate = true,
        zOffset = 0.2,
        distanceToSee = 25.0,
        distanceToAccess = 1.5
    },
    talkWithNpc = { -- talk with npc marker from missions
        id = 2,
        size = vec(0.5, 0.5, 0.5),
        rotation = {0.0, 0.0, 0.0},
        color = {r=255, g=0, b=0, a=200},
        bobUpAndDown = true,
        rotate = true,
        zOffset = 0.2,
        distanceToSee = 25.0,
        distanceToAccess = 1.5
    },
    collectMoney = { -- Collect Money marker from missions
        id = 2,
        size = vec(0.5, 0.5, 0.5),
        rotation = {0.0, 0.0, 0.0},
        color = {r=255, g=0, b=0, a=200},
        bobUpAndDown = true,
        rotate = true,
        zOffset = 0.2,
        distanceToSee = 25.0,
        distanceToAccess = 1.5
    },
    returnVehicle = { -- Return vehicle marker from missions
        id = 2,
        size = vec(0.5, 0.5, 0.5),
        rotation = {0.0, 0.0, 0.0},
        color = {r=255, g=0, b=0, a=200},
        bobUpAndDown = true,
        rotate = true,
        zOffset = 0.2,
        distanceToSee = 25.0,
        distanceToAccess = 4.0
    },
}

---@field RequiredJobToBeHired string | nil: Do you want a player to have to be unemployed to be hired?
Config.RequiredJobToBeHired = 'unemployed'

---@field LoadPricesFromDatabase boolean: You can load vehicle prices from the database to automate the configuration process, but make sure that your database match to the function SV.getPricesFromDatabase in config.server.lua
Config.LoadPricesFromDatabase = false

---@field UseSharedVehiclesFromQB boolean: Automatic loading of vehicle prices from QBCore.Shared.Vehicles
Config.UseSharedVehiclesFromQB = false

---@field LiveriesUseCustomNames boolean: When using this option, it will search if a name other than NULL exists, if found, it will display the custom name, otherwise, it will set 'Livery ID' as before.
Config.LiveriesUseCustomNames = true

---@field RemoveGunsTuningMods boolean: Do you want tuning parts that add weapons to the vehicle to be automatically detected and removed from the purchase option
Config.RemoveGunsTuningMods = true
Config.DebugModsNames = false -- you will receive name prints that can be entered into Config.BlacklistArmedMods
Config.BlacklistArmedMods = {
    -- This works as a string.find, so for example if you debug the names of the mods and there is GUN_MOD1, GUN_MOD2 etc., just enter "GUN" as below
    "GUN", "ARMOR", "TORPEDO", "MISSILE", "REMOTE", "WIRE", "ROCKET", "HSW"
}

---@field VehiclePropertiesStateBag string: State bag to update vehicle properties, recommended no modification, default name should work for most users, unless you use another.
Config.VehiclePropertiesStateBag = "VehicleProperties" -- ESX/QB = "VehicleProperties", QBX = "ox_lib:setVehicleProperties"

---@field DefaultVehiclePrice number: Default price if the vehicle is not defined in Config.Vehicles (config.vehicles.lua)
Config.DefaultVehiclePrice = 50000

---@field ForMotorcyclesOnlyMotoWheels boolean: When a player wants to tune the wheels of a motorcycle, he will only be able to choose from the 'Motorcycle' section, because by using other types of rims, there may be problems for motorcycles
Config.ForMotorcyclesOnlyMotoWheels = true



-- ██████╗ ██╗███████╗ ██████╗ ██████╗ ██╗   ██╗███╗   ██╗████████╗     ██████╗ ██████╗ ██████╗ ███████╗███████╗
-- ██╔══██╗██║██╔════╝██╔════╝██╔═══██╗██║   ██║████╗  ██║╚══██╔══╝    ██╔════╝██╔═══██╗██╔══██╗██╔════╝██╔════╝
-- ██║  ██║██║███████╗██║     ██║   ██║██║   ██║██╔██╗ ██║   ██║       ██║     ██║   ██║██║  ██║█████╗  ███████╗
-- ██║  ██║██║╚════██║██║     ██║   ██║██║   ██║██║╚██╗██║   ██║       ██║     ██║   ██║██║  ██║██╔══╝  ╚════██║
-- ██████╔╝██║███████║╚██████╗╚██████╔╝╚██████╔╝██║ ╚████║   ██║       ╚██████╗╚██████╔╝██████╔╝███████╗███████║
-- ╚═════╝ ╚═╝╚══════╝ ╚═════╝ ╚═════╝  ╚═════╝ ╚═╝  ╚═══╝   ╚═╝        ╚═════╝ ╚═════╝ ╚═════╝ ╚══════╝╚══════╝
---@field UseDiscountCodes boolean: Do you want it to be possible to use the discount code for tuning
Config.UseDiscountCodes = true

---@field DiscountCodeLength number: from how many characters the code will be generated
Config.DiscountCodeLength = 12

---@field EnableDiscountsForWorkshops boolean: This allows in the boss-menu to create discount codes for the heads of tuning workshops
Config.EnableDiscountsForWorkshops = true

---@class DiscountCodesPercentages Percentages available to generate codes in boss menu for player
Config.DiscountCodesPercentages = {5, 10, 15, 20}

---@class DiscountCodesUsablesCount Number of coupons available to generate codes in player's boss menu
Config.DiscountCodesUsablesCount = {1, 2, 3, 4, 5, 10, 15, 20}

---@class AdminDiscountCodesCommand Commands for administrators to generate and delete discount codes
Config.AdminDiscountCodesCommand = {
    generate = {
        enabled = true,
        oldESX = false, -- oldESX only for ESX which use essentialmode script.
        commandName = "generatetuningcode",
        argumentsLabels = {
            [1] = "Code name or 0 - if you want to be random", 
            [2] = "Mechanic Point name or all", 
            [3] = "Percentage of discount", 
            [4] = "Count to use"
        },
        helpLabel = "Generate a discount code for tuning.",
        groups = "admin", -- example: string: "admin" or table: {"admin", "moderator"}
    },
    remove = {
        enabled = true,
        oldESX = false, -- oldESX only for ESX which use essentialmode script.
        commandName = "removetuningcode",
        argumentsLabels = {
            [1] = "Code name"
        },
        helpLabel = "Remove tuning discount code by name.",
        groups = "admin", -- example: string: "admin" or table: {"admin", "moderator"}
    }
}



---@field UseBuildInCompanyBalance boolean: If you dont want to use the balance built into the Management Menu, set this to false and configure config.server.lua to be compatible with your server, for example a script for banks that may have company accounts
Config.UseBuildInCompanyBalance = true
Config.RemoveBalanceFromMenu = false -- if you are using other than our prepared esx_society or buildet-in balance, set it true

Config.ESXSocietyEvents = {
    ['check'] = 'esx_society:checkSocietyBalance',
    ['withdraw'] = 'esx_society:withdrawMoney',
    ['deposit'] = 'esx_society:depositMoney',
}

---@field BillMoneyToSocietyPercent number: Do you want the company to receive a % from paid billing of tuning a vehicle?
Config.BillMoneyToSocietyPercent = 80

---@field BillMoneyToTunerPercent number: Do you want the tuner to receive a % from paid billing of tuning a vehicle?
Config.BillMoneyToTunerPercent = 20

---@field RequestMoneyToTunerPercent number: Do you want the tuner to receive a % from request of tuning a vehicle?
Config.RequestMoneyToTunerPercent = 5

---@field AddSocietyMoneyForTuningPercent number: Do you want the company to receive a % from price of tuning a vehicle?
Config.AddSocietyMoneyForTuningPercent = 10 -- number or false



--- ██╗   ██╗███╗   ███╗███████╗     ██████╗██╗████████╗██╗   ██╗██╗  ██╗ █████╗ ██╗     ██╗     
--- ██║   ██║████╗ ████║██╔════╝    ██╔════╝██║╚══██╔══╝╚██╗ ██╔╝██║  ██║██╔══██╗██║     ██║     
--- ██║   ██║██╔████╔██║███████╗    ██║     ██║   ██║    ╚████╔╝ ███████║███████║██║     ██║     
--- ╚██╗ ██╔╝██║╚██╔╝██║╚════██║    ██║     ██║   ██║     ╚██╔╝  ██╔══██║██╔══██║██║     ██║     
---  ╚████╔╝ ██║ ╚═╝ ██║███████║    ╚██████╗██║   ██║      ██║   ██║  ██║██║  ██║███████╗███████╗
---   ╚═══╝  ╚═╝     ╚═╝╚══════╝     ╚═════╝╚═╝   ╚═╝      ╚═╝   ╚═╝  ╚═╝╚═╝  ╚═╝╚══════╝╚══════╝
Config.ZYRACityHallResource = 'zyra_cityhall'
Config.UseZYRACityHall = GetResourceState(Config.ZYRACityHallResource) == 'started'

---@field UseCityHallResumes boolean: If you are using zyra_cityhall and using the job center section and want players to send resumes to companies, set true
Config.UseCityHallResumes = true

---@field UseCityHallTaxes boolean: If you are using zyra_cityhall and you use the tax option and want companies to have to pay tax on the money they earn, set true
Config.UseCityHallTaxes = true

---@field UseCityHallIncludedTaxes boolean: If you use taxes, do you want the taxes to be included in the default amounts you configure in zyra_barber, or do you want them to be price + tax paid by the customer
Config.UseCityHallIncludedTaxes = false

---@field ApplyDiscountForInsuredVehicles boolean: If you're using ZYRA City Hall with the vehicle insurance system, enabling this option will reduce tuning prices for insured vehicles.
Config.ApplyDiscountForInsuredVehicles = true
Config.InsuredVehicleDiscount = 20 -- Vehicles with valid insurance will have 20% cheaper parts



-- ██╗    ██╗ ██████╗ ██████╗ ██╗  ██╗███████╗██╗  ██╗ ██████╗ ██████╗ ███████╗
-- ██║    ██║██╔═══██╗██╔══██╗██║ ██╔╝██╔════╝██║  ██║██╔═══██╗██╔══██╗██╔════╝
-- ██║ █╗ ██║██║   ██║██████╔╝█████╔╝ ███████╗███████║██║   ██║██████╔╝███████╗
-- ██║███╗██║██║   ██║██╔══██╗██╔═██╗ ╚════██║██╔══██║██║   ██║██╔═══╝ ╚════██║
-- ╚███╔███╔╝╚██████╔╝██║  ██║██║  ██╗███████║██║  ██║╚██████╔╝██║     ███████║
--  ╚══╝╚══╝  ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝╚══════╝╚═╝  ╚═╝ ╚═════╝ ╚═╝     ╚══════╝
---@field UseTuningPoints boolean: Do you want to use the points provided by the zyra_tuning resource, if you want to use export with another resource set false
Config.UseTuningPoints = true

Config.TuningPoints = {
    ['BennyS'] = { -- BennyS: Interior Benny'S.
        useIndividualWebhooks = false,
        individualWebhooks = {
            ['BILL'] = true,
            ['TUNING'] = true,
            
            ['GENERATED_DISCOUNT_CODE_BY_ADMIN'] = true,
            ['GENERATED_DISCOUNT_CODE'] = true,
            
            ['EMPLOYEE_BONUS'] = true,
            ['EMPLOYEE_CHANGE_GRADE'] = true,
            ['EMPLOYEE_FIRE'] = true,
            ['EMPLOYEE_HIRE'] = true,
            
            ['WITHDRAW'] = true,
            ['DEPOSIT'] = true,

            ['ANNOUNCEMENT'] = true,
        },
        blip = {
            enabled = true,
            sprite = 72,
            display = 4,
            scale = 0.85,
            color = 83,
            coords = vec(-222.41, -1329.52, 29.89),
            name = "Tuning",
        },
        marker = {
            enabled = true,
            id = 2,
            size = vec(0.5, 0.5, 0.5),
            color = {r=255, g=0, b=0, a=200},
            rotate = true,
            bobUpAndDown = true,
            zOffset = 0.2,
            distanceToSee = 15.0,
            distanceToAccess = 1.9
        },
        markerBossMenu = {
            enabled = true,
            id = 2,
            coords = vector3(-200.5019, -1306.6439, 31.2998),
            size = vec(0.5, 0.5, 0.5),
            color = {r=255, g=0, b=0, a=200},
            rotate = true,
            bobUpAndDown = true,
            zOffset = 0.2,
            distanceToSee = 15.0,
            distanceToAccess = 1.3,
        },
        whitelist = { -- https://docs.vames-store.com/assets/zyra_tuning/guides/
            vehicleClasses = {
                [0] = true, -- Compacts
                [1] = true, -- Sedans
                [2] = true, -- SUVs
                [3] = true, -- Coupes
                [4] = true, -- Muscle
                [5] = true, -- Sports Classics
                [6] = true, -- Sports
                [7] = true, -- Super
                [8] = true, -- Motorcycles
                [9] = true, -- Off-road
                -- [10] = true, -- Industrial
                -- [11] = true, -- Utility
                [12] = true, -- Vans
                [13] = true, -- Cycles
                -- [14] = true, -- Boats
                -- [15] = true, -- Helicopters
                -- [16] = true, -- Planes
                -- [17] = true, -- Service
                [18] = true, -- Emergency
                -- [19] = true, -- Military
                [20] = true, -- Commercial
                -- [21] = true, -- Trains
                -- [22] = true, -- Open Wheel
            },
            -- indexedColors = {},
            -- menus = {},
            -- parts = {},
            -- actions = {},
        },
        blacklist = { -- https://docs.vames-store.com/assets/zyra_tuning/guides/
            -- vehicleClasses = {},
            -- indexedColors = {
            --     ['chameleon'] = true,
            -- },
            -- menus = {},
            -- parts = {},
            -- actions = {},
        },
        points = { --# Points where you can tune vehicles
            [1] = vector3(-222.41, -1329.52, 29.89),
            [2] = vector3(-223.26, -1323.21, 29.89),
            -- [3] = vector(0.0, 0.0, 0.0),
        },
        jobGradesToSet = {
            {grade = 0, label = 'Recruit'},
            {grade = 1, label = 'Employee'},
            {grade = 2, label = 'Manager', needToBeBoss = true}, -- needToBeBoss means that only the boss can give this grade, the manager will not be able to do so
            {grade = 3, label = 'Boss', needToBeBoss = true}, -- needToBeBoss means that only the boss can give this grade, the manager will not be able to do so
        },

        vehicleSpawn = vector4(-181.4, -1289.19, 30.3, 175.67), -- The point where the vehicle with which you will be going on the mission is spawned

        client_can_select_tuning = false, -- This results in each player being able to select parts for his vehicle, and then paying, he selects the nearest mechanic who will install all the selected parts for him.

        send_bill_to_player = true, -- This allows the mechanic to send a bill for the nearest player to whom he is tuning the vehicle

        pay_from_society_money = false, -- Do you want the payment to be made with money from the society, if so, you need to enter the account name in society_name
        society_name = 'society_mechanic', -- Society name will be requiered for pay_from_society_money or for Config.AddSocietyMoneyForTuningPercent or for Config.BillMoneyToSocietyPercent only if you are using esx_society/qb-management | example: 'society_mechanic',
        
        -- Job Configuration common errors: https://docs.vames-store.com/assets/zyra_tuning/common-errors#i-dont-see-tuning-points
        job = 'mechanic', -- job name - not required if you want to use this public removing this line.
        grades_access = nil, -- nil: for every user with job, string: 'name', table: {'name', 'name2'}
        manager_grades = 'manager', -- string: 'name', table: {'name', 'name2'}
        boss_grades = 'boss', -- string: 'name', table: {'name', 'name2'}
        cityhall_grades = { -- Grades for sections from zyra_cityhall
            ['resumes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
            ['taxes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        },
    },
    ['BennyS-Paintshop'] = {
        -- BennyS: Interior Benny'S.
        blip = {
            enabled = false,
        },
        marker = {
            enabled = true,
            id = 2,
            size = vec(0.5, 0.5, 0.5),
            color = {r=255, g=0, b=0, a=200},
            rotate = true,
            bobUpAndDown = true,
            zOffset = 0.2,
            distanceToSee = 15.0,
            distanceToAccess = 1.9
        },
        whitelist = {
            -- vehicleClasses = {},
            -- indexedColors = {},
            menus = {
                ['visual'] = true, 
                ['paint'] = true,
                ['color1'] = true, 
                ['color2'] = true, 
            },
            parts = {
                ['color1'] = true, 
                ['color2'] = true, 
                ['pearlescentColor'] = true, 
                ['paintType1'] = true, 
                ['paintType2'] = true,
            },
            -- actions = {}
        },
        blacklist = {
            -- vehicleClasses = {},
            -- indexedColors = {},
            -- menus = {},
            -- parts = {},
            actions = {
                ['repair'] = true
            },
        },
        points = {
            [1] = vector3(-200.73, -1324.29, 29.71),
            -- [2] = vector(0.0, 0.0, 0.0),
        },

        isPaintBooth = true,
        paintBoothSettings = {
            --[[
                Explanation of how paintBoothSettings works:
                - offset: Offset from vehicle - position from which particles spray appears (X = left/right, Y = forward/backward, Z = up/down)
                - rotation: Rotation towards the vehicle (Default facing the vehicle, no need to modify this)
                - coords: Static coordinates in which the spray appears (NOT RECOMMENDED USAGE)
                - rotation: Rotation for option `coords` (NOT RECOMMENDED USAGE - it requires a carefully set rotation to coords)
                - scale: Scale of the spray (default is 1.4, you can set it to 0.5 for smaller spray or 2.0 for larger spray)
            ]]
            
            [1] = { -- Point Number 1 from points
                { -- Front Left
                    -- offset = vec(-3.2, 2.35, 0.6), -- Offset from vehicle - position from which particles spray appears (X = left/right, Y = forward/backward, Z = up/down)
                    -- rotation = vec(-100.0, 100.0, -10.0), -- Rotation towards the vehicle (Default facing the vehicle, no need to modify this)

                    coords = vector3(-201.76, -1327.09, 32.06), -- Static coordinates in which the spray appears (NOT RECOMMENDED USAGE)
                    rotation = vec(-110.131271362305, 0.054827820509672, -25.16682434082), -- Rotation for option `coords` (NOT RECOMMENDED USAGE)
                    
                    scale = 1.4,
                },
                { -- Front Right
                    -- offset = vec(3.2, 2.35, 0.6),
                    -- rotation = vec(100.0, -100.0, 30.0),
                    
                    coords = vector3(-201.89, -1321.74, 32.04), -- Static coordinates in which the spray appears (NOT RECOMMENDED USAGE)
                    rotation = vec(-110.294807434082, 0.056433282792568, -165.65940856934), -- Rotation for option `coords` (NOT RECOMMENDED USAGE)

                    scale = 1.4,
                },
                { -- Rear Left
                    -- offset = vec(-3.2, -2.35, 0.6),
                    -- rotation = vec(-100.0, 100.0, 30.0),
                    
                    coords = vector3(-196.8, -1321.74, 32.06), -- Static coordinates in which the spray appears (NOT RECOMMENDED USAGE)
                    rotation = vec(-110.892490386963, 0.053344376385212, 140.25662231445), -- Rotation for option `coords` (NOT RECOMMENDED USAGE)

                    scale = 1.4,
                },
                { -- Rear Right
                    -- offset = vec(3.2, -2.35, 0.6),
                    -- rotation = vec(100.0, -100.0, -10.0),

                    coords = vector3(-196.56, -1327.09, 32.09), -- Static coordinates in which the spray appears (NOT RECOMMENDED USAGE)
                    rotation = vec(-110.091567993164, 0.060863707214594, 34.872100830078), -- Rotation for option `coords` (NOT RECOMMENDED USAGE)
                    
                    scale = 1.4,
                }
            },
            -- [2] = {},
        },

        external_acoount = 'BennyS', -- Then it will use the built-in company account from BennyS tuning

        client_can_select_tuning = true,
        
        send_bill_to_player = true,

        pay_from_society_money = false,
        society_name = nil,

        job = 'mechanic', -- not required if you want to use this public.
        grades_access = nil, -- {'recruit', 'employee', 'boss'},
        cityhall_grades = { -- Grades for sections from zyra_cityhall
            ['resumes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
            ['taxes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        },
    },
    ['LSCustoms1'] = {
        -- LSCustoms1: Interior LS Customs located in the city center.
        blip = {
            enabled = true,
            sprite = 72,
            display = 4,
            scale = 0.85,
            color = 83,
            coords = vec(-338.74, -137.13, 38.0),
            name = "Tuning",
        },
        marker = {
            enabled = true,
            id = 2,
            size = vec(0.5, 0.5, 0.5),
            color = {r=255, g=0, b=0, a=200},
            rotate = true,
            bobUpAndDown = true,
            zOffset = 0.2,
            distanceToSee = 15.0,
            distanceToAccess = 1.9
        },
        --[[whitelist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {}
        },]]
        --[[blacklist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {},
        },]]
        points = {
            [1] = vector3(-338.74, -137.13, 38.0)
        },
        -- jobGradesToSet = {
        --     {grade = 'recruit', label = 'Recruit'},
        --     {grade = 'employee', label = 'Employee'},
        --     {grade = 'manager', label = 'Manager', needToBeManager = true},
        --     {grade = 'boss', label = 'Boss', needToBeBoss = true},
        -- },
        -- client_can_select_tuning = false,
        -- send_bill_to_player = false,
        -- job = 'mechanic', -- not required if you want to use this public.
        -- grades_access = {'tuning'},
        -- manager_grades = 'manager', -- string: 'name', table: {'name', 'name2'}
        -- boss_grades = 'boss', -- string: 'name', table: {'name', 'name2'}
        -- cityhall_grades = { -- Grades for sections from zyra_cityhall
        --     ['resumes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        --     ['taxes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        -- },
    },
    ['LSCustoms2'] = {
        -- LSCustoms2: Interior LS Customs located near the central airport.
        blip = {
            enabled = true,
            sprite = 72,
            display = 4,
            scale = 0.85,
            color = 83,
            coords = vec(-1155.1, -2006.39, 12.15),
            name = "Tuning",
        },
        marker = {
            enabled = true,
            id = 2,
            size = vec(0.5, 0.5, 0.5),
            color = {r=255, g=0, b=0, a=200},
            rotate = true,
            bobUpAndDown = true,
            zOffset = 0.2,
            distanceToSee = 15.0,
            distanceToAccess = 1.9
        },
        --[[whitelist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {}
        },]]
        --[[blacklist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {},
        },]]
        points = {
            [1] = vector3(-1155.1, -2006.39, 12.15),
        },
        -- jobGradesToSet = {
        --     {grade = 'recruit', label = 'Recruit'},
        --     {grade = 'employee', label = 'Employee'},
        --     {grade = 'manager', label = 'Manager', needToBeManager = true},
        --     {grade = 'boss', label = 'Boss', needToBeBoss = true},
        -- },
        -- client_can_select_tuning = false,
        -- send_bill_to_player = false,
        -- job = 'mechanic', -- not required if you want to use this public.
        -- grades_access = {'tuning'},
        -- manager_grades = 'manager', -- string: 'name', table: {'name', 'name2'}
        -- boss_grades = 'boss', -- string: 'name', table: {'name', 'name2'}
        -- cityhall_grades = { -- Grades for sections from zyra_cityhall
        --     ['resumes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        --     ['taxes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        -- },
    },
    ['LSCustoms3'] = {
        -- LSCustoms3: Interior LS Customs located over the bridge from Mission Row police station.
        blip = {
            enabled = true,
            sprite = 72,
            display = 4,
            scale = 0.85,
            color = 83,
            coords = vec(731.63, -1088.84, 21.1),
            name = "Tuning",
        },
        marker = {
            enabled = true,
            id = 2,
            size = vec(0.5, 0.5, 0.5),
            color = {r=255, g=0, b=0, a=200},
            rotate = true,
            bobUpAndDown = true,
            zOffset = 0.2,
            distanceToSee = 15.0,
            distanceToAccess = 1.9
        },
        --[[whitelist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {}
        },]]
        --[[blacklist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {},
        },]]
        points = {
            [1] = vector3(731.63, -1088.84, 21.1),
        },
        -- jobGradesToSet = {
        --     {grade = 'recruit', label = 'Recruit'},
        --     {grade = 'employee', label = 'Employee'},
        --     {grade = 'manager', label = 'Manager', needToBeManager = true},
        --     {grade = 'boss', label = 'Boss', needToBeBoss = true},
        -- },
        -- client_can_select_tuning = false,
        -- send_bill_to_player = false,
        -- job = 'mechanic', -- not required if you want to use this public.
        -- grades_access = {'tuning'},
        -- manager_grades = 'manager', -- string: 'name', table: {'name', 'name2'}
        -- boss_grades = 'boss', -- string: 'name', table: {'name', 'name2'}
        -- cityhall_grades = { -- Grades for sections from zyra_cityhall
        --     ['resumes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        --     ['taxes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        -- },
    },
    ['AutoRepairs'] = {
        -- AutoRepairs: Interior Auto Repairs located in Sandy Shores.
        blip = {
            enabled = true,
            sprite = 72,
            display = 4,
            scale = 0.85,
            color = 83,
            coords = vec(1175.03, 2640.15, 36.8),
            name = "Tuning",
        },
        marker = {
            enabled = true,
            id = 2,
            size = vec(0.5, 0.5, 0.5),
            color = {r=255, g=0, b=0, a=200},
            rotate = true,
            bobUpAndDown = true,
            zOffset = 0.2,
            distanceToSee = 15.0,
            distanceToAccess = 1.9
        },
        --[[whitelist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {}
        },]]
        --[[blacklist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {},
        },]]
        points = {
            [1] = vector3(1175.03, 2640.15, 36.8)
        },
        -- jobGradesToSet = {
        --     {grade = 'recruit', label = 'Recruit'},
        --     {grade = 'employee', label = 'Employee'},
        --     {grade = 'manager', label = 'Manager', needToBeManager = true},
        --     {grade = 'boss', label = 'Boss', needToBeBoss = true},
        -- },
        -- client_can_select_tuning = false,
        -- send_bill_to_player = false,
        -- job = 'mechanic', -- not required if you want to use this public.
        -- grades_access = {'tuning'},
        -- manager_grades = 'manager', -- string: 'name', table: {'name', 'name2'}
        -- boss_grades = 'boss', -- string: 'name', table: {'name', 'name2'}
        -- cityhall_grades = { -- Grades for sections from zyra_cityhall
        --     ['resumes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        --     ['taxes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        -- },
    },
    ['BeekersGarage'] = {
        -- BeekersGarage: Interior Beekers Garage & Parts located in Paleto Bay.
        blip = {
            enabled = true,
            sprite = 72,
            display = 4,
            scale = 0.85,
            color = 83,
            coords = vec(110.45, 6626.54, 30.8),
            name = "Tuning",
        },
        marker = {
            enabled = true,
            id = 2,
            size = vec(0.5, 0.5, 0.5),
            color = {r=255, g=0, b=0, a=200},
            rotate = true,
            bobUpAndDown = true,
            zOffset = 0.2,
            distanceToSee = 15.0,
            distanceToAccess = 1.9
        },
        --[[whitelist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {}
        },]]
        --[[blacklist = {
            vehicleClasses = {},
            indexedColors = {},
            menus = {},
            parts = {},
            actions = {},
        },]]
        points = {
            [1] = vector3(110.45, 6626.54, 30.8),
        },
        -- jobGradesToSet = {
        --     {grade = 'recruit', label = 'Recruit'},
        --     {grade = 'employee', label = 'Employee'},
        --     {grade = 'manager', label = 'Manager', needToBeManager = true},
        --     {grade = 'boss', label = 'Boss', needToBeBoss = true},
        -- },
        -- client_can_select_tuning = false,
        -- send_bill_to_player = false,
        -- job = 'mechanic', -- not required if you want to use this public.
        -- grades_access = {'tuning'},
        -- manager_grades = 'manager', -- string: 'name', table: {'name', 'name2'}
        -- boss_grades = 'boss', -- string: 'name', table: {'name', 'name2'}
        -- cityhall_grades = { -- Grades for sections from zyra_cityhall
        --     ['resumes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        --     ['taxes'] = {'manager', 'boss'}, -- string: 'name', table: {'name', 'name2'}
        -- },
    },
}


