local ModName = "DCT_TVAndBotStation"
local DCT = require("DCTHelpers")
if DCT.LauncherCopyInstalled(ModName) then
    print(string.format("[%s] not started: this mod is also installed through the DCT Launcher (DCTMods), which runs it\n", ModName))
    return
end
DCT.CopyOldData({ "DCT_TVAndBotStation.botsearch.skip.txt" })
local BotSearch = require("botsearch")
local Monitor = require("monitor")
local Console = require("console")
local Config = DCT.LoadConfig({
    MonitorMode = "Off", MonitorRotateSeconds = 20, MonitorKeys = { "CTRL+T" }, MonitorTabKeys = {},
    BotSearchEnabled = true, ConsoleTab = true,
})
Monitor.Init(Config)
Console.Init(Config)
BotSearch.Enabled = Config.BotSearchEnabled ~= false
if BotSearch.Enabled then BotSearch.Init() end
local function Log(Message) print(string.format("[%s] %s\n", ModName, tostring(Message))) end
local function Report(Ok, Message)
    if Message == nil then return end
    Log(Message)
    DCT.Toast(tostring(Message), Ok == false and DCT.UIState.Warn or DCT.UIState.Ok)
end
local function Run(Fn)
    local Ok, Err = pcall(Fn)
    if not Ok then Log("error: " .. tostring(Err)) end
end
local function OnGameThread(Fn)
    ExecuteInGameThread(function() Run(Fn) end)
end
local function Settling()
    local Ready = DCT.Settled(12)
    return DCT.InGame() and not Ready
end
local function BindKey(Spec, Callback, Setting)
    local Parts = {}
    for Part in string.gmatch(string.upper(Spec), "[^+%s]+") do Parts[#Parts + 1] = Part end
    local KeyName = table.remove(Parts)
    local KeyValue = KeyName and Key[KeyName]
    if KeyValue == nil then
        Log("unknown key in " .. (Setting or "config") .. ": " .. tostring(Spec))
        return nil
    end
    local Modifiers = {}
    for _, Part in ipairs(Parts) do
        local Name = (Part == "CTRL") and "CONTROL" or Part
        if ModifierKey[Name] then Modifiers[#Modifiers + 1] = ModifierKey[Name] end
    end
    if #Modifiers > 0 then RegisterKeyBind(KeyValue, Modifiers, Callback) else RegisterKeyBind(KeyValue, Callback) end
    return Spec
end
for _, Spec in ipairs(type(Config.MonitorKeys) == "table" and Config.MonitorKeys or { "CTRL+T" }) do
    BindKey(Spec, function() OnGameThread(function() Report(Monitor.CycleMode()) end) end, "MonitorKeys")
end
for _, Spec in ipairs(Monitor.TabKeys) do
    BindKey(Spec, function() OnGameThread(function() Report(Monitor.TabPressed()) end) end, "MonitorTabKeys")
end
RegisterKeyBind(Key.UP_ARROW, function() OnGameThread(function() Monitor.StepTV(-1) end) end)
RegisterKeyBind(Key.DOWN_ARROW, function() OnGameThread(function() Monitor.StepTV(1) end) end)
RegisterKeyBind(Key.LEFT_MOUSE_BUTTON, function()
    OnGameThread(function()
        if Console.Click(Report) then return end
        if BotSearch.IsShown() then BotSearch.Click(Report) end
    end)
end)
if BotSearch.Enabled then
    DCT.GameLoop(150, function() if not Settling() then BotSearch.Tick(Report) end end, ModName)
end
if Console.Enabled then
    DCT.GameLoop(100, function() if not Settling() then Run(Console.Tick) end end, ModName)
end
DCT.GameLoop(1000, function() if not Settling() then Run(Monitor.Tick) end end, ModName)
RegisterInitGameStatePostHook(function()
    DCT.Unsettle()
    BotSearch.OnWorldChanged()
    Monitor.OnWorldChanged()
    Console.OnWorldChanged()
end)
Log("loaded: Ctrl+T switches the wall TV, Infrastructure is in the Agent Ops console")
