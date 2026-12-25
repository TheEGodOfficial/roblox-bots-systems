--[[
MIT License

Copyright (c) 2026 E God/Fred
]]

local env = (type(getgenv) == "function" and getgenv()) or shared or _G

-- AI Chat Bot
local APIKey = nil
local AIModel = "gemini-3.1-flash-lite"
local ChatCommand = "/ai "
local TokenCount = 200
local ChatRadius = 35
local Wandering = true
local WanderDistance = 40
local WanderWait = 3

-- Loop Kill Bot
local GistToken = nil
local GistLink = nil

-- Alt Controller
local MASTER_NAMES = {}
local PREFIX = "!"
local BOT_INDEX = 1
local MAX_BOTS = 4

local NOVA_URL = "https://raw.githubusercontent.com/TheEGodOfficial/Nova-UI-Library/refs/heads/main/NovaUILib.lua"

local Nova = loadstring(game:HttpGet(NOVA_URL))()

local function trim(s)
    return (tostring(s or ""):gsub("^%s*(.-)%s*$", "%1"))
end

-- fetch + run a remote script, report failures in the UI instead of erroring silently
local function runRemote(name, url)
    local ok, err = pcall(function()
        loadstring(game:HttpGet(url))()
    end)
    if ok then
        Nova.Notify{ Title = name, Text = "Script loaded.", Type = "success", Duration = 3 }
    else
        warn("[BotLoader] " .. name .. " failed: " .. tostring(err))
        Nova.Notify{ Title = name, Text = "Failed to load. Check the console (F9).", Type = "error", Duration = 5 }
    end
    return ok
end

local win = Nova.Window{
    Title = "Bot Loader",
    Subtitle = "V1.0.5",
    ToggleKey = Enum.KeyCode.RightShift,
}

--------------------------------------------------------------------------------
-- Sword Fight Bot
--------------------------------------------------------------------------------

local sfbTab = win:AddTab("Sword Fight Bot", "⚔️")

sfbTab:AddSection("Loader")
sfbTab:AddLabel("Loads the Sword Fighter bot script onto your character.")
sfbTab:AddButton{
    Text = "Load Script",
    Callback = function()
        runRemote("Sword Fight Bot", "https://raw.githubusercontent.com/TheEGodOfficial/roblox-bots-systems/refs/heads/main/Sword%20Fighter/source.luau")
    end,
}

--------------------------------------------------------------------------------
-- Loop Kill Bot
--------------------------------------------------------------------------------

local lkbTab = win:AddTab("Loop Kill Bot", "🔁")

lkbTab:AddSection("Loader")
lkbTab:AddButton{
    Text = "Load Script",
    Callback = function()
        env.GistToken = GistToken
        env.GistLink = GistLink
        runRemote("Loop Kill Bot", "https://raw.githubusercontent.com/TheEGodOfficial/roblox-bots-systems/refs/heads/main/Loop%20Kill%20Sword%20Bot/source.luau")
    end,
}

lkbTab:AddSection("Webhook Config (Optional)")
lkbTab:AddLabel("Read README.md for more information about how to use this.")

lkbTab:AddTextInput{
    Text = "Gist Token",
    Key = "gistToken",
    Placeholder = "Make a classic token",
    Tooltip = "Saved in your config file as plain text. Leave the Key off if you'd rather not store it.",
    Callback = function(text)
        text = trim(text)
        GistToken = text ~= "" and text or nil
    end,
}

lkbTab:AddTextInput{
    Text = "Gist Link",
    Key = "gistLink",
    Placeholder = "Private raw gist link",
    Callback = function(text)
        text = trim(text)
        GistLink = text ~= "" and text or nil
    end,
}

--------------------------------------------------------------------------------
-- AI Chat Bot
--------------------------------------------------------------------------------

local acbTab = win:AddTab("AI Chat Bot", "🤖")

acbTab:AddSection("Loader")
acbTab:AddButton{
    Text = "Load Script",
    Callback = function()
        if APIKey == nil or APIKey == "" then
            Nova.Dialog{
                Title = "No API Key",
                Text = "No API Key provided. Get one at aistudio.google.com/app/apikey then enter it in Bot Config.",
                Buttons = { { Text = "OK", Primary = true } },
            }
            return
        end

        env.APIKey = APIKey
        env.AIModel = AIModel
        env.ChatCommand = ChatCommand
        env.TokenCount = TokenCount
        env.ChatRadius = ChatRadius
        env.Wandering = Wandering
        env.WanderDistance = WanderDistance
        env.WanderWait = WanderWait
        runRemote("AI Chat Bot", "https://raw.githubusercontent.com/TheEGodOfficial/roblox-bots-systems/refs/heads/main/AI%20Chat%20Bot/source.luau")
    end,
}

acbTab:AddSection("Bot Config")

acbTab:AddTextInput{
    Text = "API Key",
    Key = "apiKey",
    Placeholder = "Get at aistudio.google.com/app/apikey",
    Tooltip = "Saved in your config file as plain text. Leave the Key off if you'd rather not store it.",
    Callback = function(text)
        text = trim(text)
        APIKey = text ~= "" and text or nil
    end,
}

acbTab:AddDropdown{
    Text = "AI Model",
    Key = "aiModel",
    Options = {
        "gemini-flash-latest",
        "gemini-flash-lite-latest",
        "gemini-3.8-flash",
        "gemini-3.6-flash",
        "gemini-3.5-flash-lite",
        "gemini-3.1-flash-lite",
        "gemini-2.5-flash",
        "gemini-2.5-flash-lite",
    },
    Default = "gemini-3.1-flash-lite",
    Callback = function(v) AIModel = v end,
}

acbTab:AddTextInput{
    Text = "Chat Command",
    Key = "chatCommand",
    Default = "/ai",
    Placeholder = "Chat cmd for far interaction",
    Callback = function(text)
        text = trim(text)
        if text ~= "" then ChatCommand = text .. " " end
    end,
}

acbTab:AddSlider{
    Text = "Token Count",
    Key = "tokenCount",
    Min = 50,
    Max = 1000,
    Default = 200,
    Increment = 10,
    Callback = function(v) TokenCount = v end,
}

acbTab:AddSlider{
    Text = "Chat Radius",
    Key = "chatRadius",
    Min = 5,
    Max = 150,
    Default = 35,
    Increment = 1,
    Suffix = " st",
    Callback = function(v) ChatRadius = v end,
}

local wander = acbTab:AddGroup("Wandering")

wander:AddToggle{
    Text = "Wandering",
    Key = "wandering",
    Default = true,
    Callback = function(v) Wandering = v end,
}

wander:AddSlider{
    Text = "Wander Distance",
    Key = "wanderDistance",
    Min = 5,
    Max = 200,
    Default = 40,
    Increment = 5,
    Suffix = " st",
    Callback = function(v) WanderDistance = v end,
}

wander:AddSlider{
    Text = "Wander Wait",
    Key = "wanderWait",
    Min = 1,
    Max = 30,
    Default = 3,
    Increment = 1,
    Suffix = "s",
    Callback = function(v) WanderWait = v end,
}

--------------------------------------------------------------------------------
-- Alt Controller
--------------------------------------------------------------------------------

local altTab = win:AddTab("Alt Controller", "🕹️")

altTab:AddSection("Loader")
altTab:AddButton{
    Text = "Load Script",
    Callback = function()
        env.MASTER_NAMES = MASTER_NAMES
        env.PREFIX = PREFIX
        env.BOT_INDEX = BOT_INDEX
        env.MAX_BOTS = MAX_BOTS
        runRemote("Alt Controller", "https://raw.githubusercontent.com/TheEGodOfficial/roblox-bots-systems/refs/heads/main/Bot%20Control/source.luau")
    end,
}

altTab:AddSection("Bot Config")
altTab:AddLabel("Read README.md for more information about how to use this.")

altTab:AddTextInput{
    Text = "Masters",
    Key = "mastersBox",
    Placeholder = "Split the usernames with ',' (spaces are trimmed)",
    Callback = function(text)
        table.clear(MASTER_NAMES)
        for _, user in ipairs(text:split(",")) do
            user = trim(user)
            if user ~= "" then table.insert(MASTER_NAMES, user) end
        end
    end,
}

altTab:AddTextInput{
    Text = "Cmd Prefix",
    Key = "prefixBox",
    Placeholder = "Put a cmd prefix that isnt | or ,",
    Default = "!",
    MaxLength = 3,
    Callback = function(text)
        text = trim(text)
        if text ~= "" and text ~= "|" and text ~= "," then
            PREFIX = text
        end
    end,
}

altTab:AddSlider{
    Text = "Bot Amount",
    Key = "botIndex",
    Min = 1,
    Max = 20,
    Default = 1,
    Increment = 1,
    Suffix = " bots",
    Callback = function(v) BOT_INDEX = v end,
}

altTab:AddSlider{
    Text = "Max Bots",
    Key = "maxBots",
    Min = 1,
    Max = 20,
    Default = 4,
    Increment = 1,
    Suffix = " bots",
    Callback = function(v) MAX_BOTS = v end,
}

--------------------------------------------------------------------------------
-- Config / Theme
--------------------------------------------------------------------------------

win:AddTab("Config", "⚙️"):MountConfig()
win:AddTab("Theme", "🎨"):MountTheme()

Nova.AutoLoad()
