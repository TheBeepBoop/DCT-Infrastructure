local UEHelpers = require("UEHelpers")
local ModKit = (type(DCT) == "table" and type(DCT.mod) == "table" and type(DCT.config) == "function") and DCT or nil
local DCT = {}
DCT.ModKit = ModKit
local function Exists(Path)
    local File = io.open(Path, "rb")
    if File then File:close() return true end
    return false
end
function DCT.DataDir()
    if ModKit then
        local Dir = (tostring(ModKit.mod.dir or ""):gsub("[\\/]+$", "")):match("^(.*[\\/])")
        if Dir then return Dir end
    end
    local Here = (debug.getinfo(1, "S").source or ""):match("^@(.*[\\/])")
    return Here and (Here .. "..\\..\\") or "ue4ss\\Mods\\"
end
function DCT.LoadConfig(Defaults)
    local Config = {}
    for Key, Value in pairs(Defaults or {}) do Config[Key] = Value end
    local Ok, Found
    if ModKit then
        Ok, Found = pcall(ModKit.config, Defaults or {})
    else
        Ok, Found = pcall(require, "config")
    end
    if Ok and type(Found) == "table" then
        for Key, Value in pairs(Found) do Config[Key] = Value end
    end
    return Config
end
function DCT.CopyOldData(Names)
    local Copied = {}
    if not ModKit then return Copied end
    local Dir = DCT.DataDir()
    local Old = Dir .. "../AITycoon/Binaries/Win64/ue4ss/Mods/"
    for _, Name in ipairs(Names) do
        if not Exists(Dir .. Name) then
            local From = io.open(Old .. Name, "rb")
            if From then
                local Data = From:read("a")
                From:close()
                local To = io.open(Dir .. Name, "wb")
                if To and Data then
                    To:write(Data)
                    To:close()
                    Copied[#Copied + 1] = Name
                elseif To then
                    To:close()
                end
            end
        end
    end
    return Copied
end
function DCT.LauncherCopyInstalled(Id)
    if ModKit then return false end
    local Mods = DCT.DataDir()
    local Root = Mods .. "..\\..\\..\\..\\..\\"
    if not Exists(Mods .. "DCTModKit\\Scripts\\main.lua") then return false end
    if not Exists(Root .. "DCTMods\\" .. Id .. "\\mod.json") then return false end
    local Order = io.open(Root .. "DCTMods\\load_order.txt", "r")
    if Order then
        local Off = false
        for Line in Order:lines() do
            if Line:gsub("%s", "") == "-" .. Id then Off = true end
        end
        Order:close()
        if Off then return false end
    end
    return true
end
DCT.Finance     = { Products = 0, InvestorBonus = 1, Sales = 2, Power = 3, Cooling = 4, Hardware = 5, Construction = 6,
                    Location = 7, Other = 8, Platform = 9, Marketing = 10, Supplies = 11, Staff = 12, Mining = 13, Cloud = 14 }
DCT.TokenSource = { Racks = 0, Bonus = 1, Refund = 2, Debug = 3 }
DCT.UIState     = { None = 0, Ok = 1, Warn = 2, Error = 3, Locked = 4, New = 5, Info = 6, Off = 7, Active = 8, Paused = 9, Pending = 10 }
DCT.ToastValue  = { None = 0, Money = 1, Tokens = 2, Percent = 3, Duration = 4, Racks = 5, Count = 6 }
local GameStateClass = nil
local function GetGameStateClass()
    if GameStateClass == nil or not GameStateClass:IsValid() then
        GameStateClass = StaticFindObject("/Script/AITycoon.DCTGameState")
    end
    return GameStateClass
end
function DCT.GameLoop(Ms, Fn, Name)
    local Stopped = false
    local Handle = nil
    local function Step()
        if Stopped then return true end
        local Ok, Stop = pcall(Fn)
        if not Ok then print(string.format("[%s] error: %s\n", Name or "DCT", tostring(Stop))) end
        if Stop == true then
            Stopped = true
            if Handle ~= nil and CancelDelayedAction ~= nil then pcall(CancelDelayedAction, Handle) end
            return true
        end
        return false
    end
    if LoopInGameThreadWithDelay ~= nil then
        Handle = LoopInGameThreadWithDelay(Ms, Step)
    else
        LoopAsync(Ms, function()
            if Stopped then return true end
            ExecuteInGameThread(Step)
            return false
        end)
    end
    return Handle
end
function DCT.GetGameState()
    local GameState = UEHelpers.GetGameStateBase()
    local Class = GetGameStateClass()
    if GameState:IsValid() and Class:IsValid() and GameState:IsA(Class) then
        return GameState
    end
    return nil
end
function DCT.InGame()
    return DCT.GetGameState() ~= nil
end
local Settle = { Address = nil, Since = 0 }
function DCT.Settled(Seconds)
    local GameState = DCT.GetGameState()
    if GameState == nil then
        Settle.Address = nil
        return false
    end
    local Address = GameState:GetAddress()
    if Address ~= Settle.Address then Settle.Address, Settle.Since = Address, os.clock() end
    return os.clock() - Settle.Since >= (Seconds or 12)
end
function DCT.Unsettle()
    Settle.Address = nil
end
function DCT.IsHost()
    return UEHelpers.GetGameModeBase():IsValid()
end
local LocalPlayer = nil
local function FindLocalPlayer()
    if LocalPlayer ~= nil and LocalPlayer:IsValid() then return LocalPlayer end
    LocalPlayer = nil
    for _, Player in ipairs(FindAllOf("LocalPlayer") or {}) do
        if Player:IsValid() and not Player:GetFName():ToString():find("^Default__") then
            LocalPlayer = Player
            break
        end
    end
    return LocalPlayer
end
function DCT.GetPlayerController()
    local Ok, Player = pcall(FindLocalPlayer)
    if not Ok or Player == nil then return UEHelpers.GetPlayerController() end
    local Read, Controller = pcall(function() return Player.PlayerController end)
    if not Read then return UEHelpers.GetPlayerController() end
    if Controller ~= nil and Controller:IsValid() then return Controller end
    return CreateInvalidObject()
end
function DCT.GetProgression()
    local GameState = DCT.GetGameState()
    if GameState == nil then return nil end
    local Progression = GameState.Progression
    if Progression ~= nil and Progression:IsValid() then return Progression end
    return nil
end
function DCT.GetMoney()
    local GameState = DCT.GetGameState()
    return GameState and GameState.CompanyMoney or nil
end
function DCT.GetTokens()
    local GameState = DCT.GetGameState()
    return GameState and GameState.CompanyTokens or nil
end
local function HostGameState()
    local GameState = DCT.GetGameState()
    if GameState == nil then return nil, "load a save first" end
    if not DCT.IsHost() then return nil, "only the host can do that in co-op" end
    return GameState
end
function DCT.AddMoney(Amount, Category)
    local GameState, Reason = HostGameState()
    if not GameState then return false, Reason end
    GameState:AddMoney(math.tointeger(Amount) or 0, Category or DCT.Finance.Other)
    return true
end
function DCT.AddTokens(Amount, Source)
    local GameState, Reason = HostGameState()
    if not GameState then return false, Reason end
    GameState:AddTokens(math.tointeger(Amount) or 0, Source or DCT.TokenSource.Bonus)
    return true
end
function DCT.AddXP(Amount)
    local _, Reason = HostGameState()
    if Reason then return false, Reason end
    local Progression = DCT.GetProgression()
    if Progression == nil then return false, "progression not found" end
    Progression.XP = math.max(0, Progression.XP + (math.tointeger(Amount) or 0))
    Progression:OnRep_Progress()
    return true
end
function DCT.SetLevel(Level)
    local _, Reason = HostGameState()
    if Reason then return false, Reason end
    local Progression = DCT.GetProgression()
    if Progression == nil then return false, "progression not found" end
    local Max = Progression:GetMaxLevel()
    Level = math.tointeger(Level) or Progression.Level
    if type(Max) == "number" and Max > 0 then Level = math.min(Level, Max) end
    Progression.Level = math.max(1, Level)
    Progression:OnRep_Progress()
    return true
end
function DCT.Toast(Text, State, ValueKind, Value)
    local PlayerController = DCT.GetPlayerController()
    if not PlayerController:IsValid() then return false end
    local Ok = pcall(function()
        PlayerController:ClientShowToast(State or DCT.UIState.Info, NAME_None, FText(Text), ValueKind or DCT.ToastValue.None, Value or 0.0)
    end)
    return Ok
end
function DCT.SetGameSpeed(Multiplier)
    local World = UEHelpers.GetWorld()
    if not World:IsValid() then return false, "no world" end
    if not DCT.IsHost() then return false, "only the host can change game speed" end
    UEHelpers.GetGameplayStatics():SetGlobalTimeDilation(World, Multiplier)
    return true
end
function DCT.GetGameSpeed()
    local World = UEHelpers.GetWorld()
    if not World:IsValid() then return 1.0 end
    return UEHelpers.GetGameplayStatics():GetGlobalTimeDilation(World)
end
function DCT.GetPawn()
    local Controller = DCT.GetPlayerController()
    if not Controller:IsValid() then return nil end
    local Ok, Pawn = pcall(function() return Controller.Pawn end)
    if Ok and Pawn ~= nil and Pawn:IsValid() then return Pawn end
    return nil
end
function DCT.GetMovement()
    local Pawn = DCT.GetPawn()
    if Pawn == nil then return nil end
    local Movement = Pawn.CharacterMovement
    if Movement ~= nil and Movement:IsValid() then return Movement end
    return nil
end
function DCT.GetSettings(ClassName)
    local Settings = StaticFindObject("/Script/AITycoon.Default__" .. ClassName)
    if Settings ~= nil and Settings:IsValid() then return Settings end
    return nil
end
function DCT.IsTimeStopped()
    local GameState = DCT.GetGameState()
    if GameState == nil then return false end
    return GameState:IsTimeStopped() == true
end
function DCT.SetTimeStopped(bStop)
    local PlayerController = DCT.GetPlayerController()
    if not PlayerController:IsValid() or not DCT.InGame() then return false, "load a save first" end
    PlayerController:ServerSetTimeStopped(bStop and true or false)
    return true
end
function DCT.FormatShort(Number)
    Number = tonumber(Number) or 0
    local Abs = math.abs(Number)
    for _, Unit in ipairs({ { 1e12, "T" }, { 1e9, "B" }, { 1e6, "M" }, { 1e3, "K" } }) do
        if Abs >= Unit[1] then
            local Text = string.format("%.2f", Number / Unit[1]):gsub("%.?0+$", "")
            return Text .. Unit[2]
        end
    end
    return tostring(math.tointeger(Number) or Number)
end
function DCT.FormatNumber(Number)
    local Text = tostring(math.tointeger(Number) or Number)
    local Sign, Digits, Rest = Text:match("^([-]?)(%d+)(.*)$")
    if not Digits then return Text end
    Digits = Digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return Sign .. Digits .. Rest
end
return DCT
