local DCT = require("DCTHelpers")
local World = {}
World.KindNames = { [0] = "Power", "Cooling", "Network", "Water", "Drain", "Medium voltage", "High voltage" }
World.KindUnits = { [0] = "kW", "kW", "", "", "", "kW", "kW" }
World.ConditionNames = { [0] = "OK", "Warning", "Broken", "Starting" }
World.RackStatusNames = { [0] = "Off", "Missing parts", "PSU overloaded", "No power", "Running", "Throttled", "No network", "Network outage" }
local function Now() return os.clock() end
local ClassCache = {}
local function Class(Name)
    local C = ClassCache[Name]
    if C == nil or not C:IsValid() then
        C = StaticFindObject("/Script/AITycoon." .. Name)
        ClassCache[Name] = C
    end
    return C
end
local function IsA(Actor, Name)
    local C = Class(Name)
    return C ~= nil and C:IsValid() and Actor:IsA(C)
end
World.IsA = IsA
local function Valid(Object) return Object ~= nil and Object:IsValid() end
World.Valid = Valid
local function Try_(Fn)
    local Ok, Value = pcall(Fn)
    if Ok then return Value end
end
local function TextOf(Value)
    if Value == nil then return "" end
    local Ok, Text = pcall(function() return Value:ToString() end)
    return Ok and Text or ""
end
World.TextOf = TextOf
local Cache = { At = -1000, List = {}, ByAddress = {}, Stations = {} }
local MapScan = { At = -1000, Actors = {}, Logged = false }
local MapScanSeconds = 600
local function InLevel(Actor)
    local Ok, Name = pcall(function() return Actor:GetFullName() end)
    return Ok and type(Name) == "string" and Name:find("PersistentLevel", 1, true) ~= nil and Name:find("Default__", 1, true) == nil
end
local function MapActors(Placed)
    if Now() - MapScan.At < MapScanSeconds then return MapScan.Actors end
    local Actors, Seen = {}, {}
    local function Take(ClassName)
        for _, Actor in ipairs(FindAllOf(ClassName) or {}) do
            if Valid(Actor) then
                local Address = Actor:GetAddress()
                if not Placed[Address] and not Seen[Address] and InLevel(Actor) and not IsA(Actor, "DCTCombinerInlet") then
                    Seen[Address] = true
                    Actors[#Actors + 1] = Actor
                end
            end
        end
    end
    for _, ClassName in ipairs({ "DCTUtilityActor", "DCTNetworkHub", "DCTWaterMain", "DCTBuildingPipe" }) do Take(ClassName) end
    MapScan.At, MapScan.Actors = Now(), Actors
    return Actors
end
function World.Machines(MaxAge)
    if Now() - Cache.At < (MaxAge or 5) then return Cache.List, Cache.ByAddress end
    local List, ByAddress, Stations = {}, {}, {}
    local function Add(Entry)
        Entry.IsRack = IsA(Entry.Actor, "DCTServerRack")
        Entry.IsDevice = not Entry.IsRack and IsA(Entry.Actor, "DCTUtilityActor")
        if Entry.IsRack or Entry.IsDevice then
            List[#List + 1] = Entry
            ByAddress[Entry.Address] = Entry
        elseif IsA(Entry.Actor, "DCTBotStation") then
            Stations[#Stations + 1] = Entry
        end
    end
    local Manager = FindFirstOf("BaquBuildManager")
    if Valid(Manager) then
        local Kept = Manager.Placed
        Kept:ForEach(function(_, Element)
            local Placed = Element:get()
            local Actor = Placed.Actor
            if Valid(Actor) then Add({ Actor = Actor, Def = Placed.Definition, Address = Actor:GetAddress() }) end
        end)
    end
    local Placed = {}
    for _, Entry in ipairs(List) do Placed[Entry.Address] = true end
    for _, Entry in ipairs(Stations) do Placed[Entry.Address] = true end
    local Ok, Actors = pcall(MapActors, Placed)
    for _, Actor in ipairs(Ok and Actors or {}) do
        if Valid(Actor) and not ByAddress[Actor:GetAddress()] then
            Add({ Actor = Actor, Address = Actor:GetAddress(), FromMap = true })
        end
    end
    Cache.At, Cache.List, Cache.ByAddress, Cache.Stations = Now(), List, ByAddress, Stations
    if not MapScan.Logged and #List > 0 then
        MapScan.Logged = true
        pcall(World.LogSummary, List)
    end
    return List, ByAddress
end
function World.Stations()
    World.Machines()
    return Cache.Stations
end
function World.Forget()
    Cache.At, Cache.List, Cache.ByAddress, Cache.Stations = -1000, {}, {}, {}
    Cache.Roles, Cache.RolesAt = nil, nil
    MapScan.At, MapScan.Actors, MapScan.Logged = -1000, {}, false
end
function World.Find(Actor)
    if not Valid(Actor) then return nil end
    local _, ByAddress = World.Machines()
    return ByAddress[Actor:GetAddress()]
end
function World.TypeName(Entry)
    if Entry.Type then return Entry.Type end
    local Name = ""
    if Valid(Entry.Def) then Name = TextOf(Entry.Def.DisplayName) end
    if Name == "" and Entry.IsDevice then Name = TextOf(Entry.Actor.DeviceName) end
    if Name == "" then
        Name = Entry.Actor:GetClass():GetFName():ToString():gsub("^BP_DCT_", ""):gsub("_C$", ""):gsub("_", " ")
    end
    Entry.Type = Name
    return Name
end
function World.CustomName(Actor)
    local Ok, Name = pcall(function()
        if not Valid(Actor) then return "" end
        if not (IsA(Actor, "DCTUtilityActor") or IsA(Actor, "DCTBotStation")) then return "" end
        return TextOf(Actor.CustomName)
    end)
    return (Ok and Name ~= "") and Name or nil
end
function World.Name(Entry)
    if Entry.IsRack then
        local Custom = TextOf(Entry.Actor.CustomRackName)
        if Custom ~= "" then return Custom end
        local RackName = TextOf(Entry.Actor.RackName)
        if RackName ~= "" then return RackName end
    end
    return World.CustomName(Entry.Actor) or World.TypeName(Entry)
end
function World.NameOf(Actor)
    local Entry = World.Find(Actor)
    if Entry then return World.Name(Entry) end
    if not Valid(Actor) then return "?" end
    local Custom = World.CustomName(Actor)
    if Custom then return Custom end
    if IsA(Actor, "DCTUtilityActor") then
        local Name = TextOf(Actor.DeviceName)
        if Name ~= "" then return Name end
    end
    return (Actor:GetClass():GetFName():ToString():gsub("^BP_DCT_", ""):gsub("_C$", ""))
end
function World.Distance(A, B)
    local Ok, D = pcall(function()
        local P, Q = A:K2_GetActorLocation(), B:K2_GetActorLocation()
        local X, Y, Z = P.X - Q.X, P.Y - Q.Y, P.Z - Q.Z
        return math.sqrt(X * X + Y * Y + Z * Z)
    end)
    return Ok and D or math.huge
end
function World.Device(Actor)
    local Runtime = Actor.Runtime
    local S = {
        Kind = Actor.Kind,
        Capacity = Actor.CapacityKW,
        Demand = Runtime.DemandKW,
        Delivered = Runtime.DeliveredKW,
        Effective = Runtime.EffectiveKW,
        Consumers = Runtime.Consumers,
        Plugged = Runtime.PluggedCables,
        MaxConnections = Actor.MaxConnections,
        Stranded = Runtime.StrandedRacks,
        HeldBack = Runtime.HeldBackRacks,
        RacksBehind = Runtime.RacksBehind,
        LiveInputs = Runtime.LiveInputs,
        Condition = Actor.Condition,
        Pressure = Actor.WaterPressure,
        CostPerSecond = Runtime.CostPerSecond,
    }
    local Ok, Load = pcall(function() return Actor:GetLoadRatio() end)
    if not Ok or type(Load) ~= "number" then
        local Capacity = (S.Effective and S.Effective > 0) and S.Effective or S.Capacity
        Load = (Capacity and Capacity > 0) and (S.Demand / Capacity) or 0
    end
    S.Load = Load
    S.NoLoad = (S.Capacity or 0) <= 0 and (S.Effective or 0) <= 0
    local OkOver, Over = pcall(function() return Actor:IsOverloaded() end)
    S.Overloaded = (OkOver and Over == true) or Load > 1.0
    S.IsDistributor = IsA(Actor, "DCTDistributor")
    S.IsCombiner = IsA(Actor, "DCTCombiner")
    return S
end
function World.Rack(Actor)
    local Runtime = Actor.Runtime
    return {
        Status = Runtime.Status,
        PoweredOn = Actor.bPoweredOn,
        Tokens = Runtime.TokensPerSecond,
        PowerDemand = Runtime.PowerDemandKW, PowerSupply = Runtime.PowerSupplyKW,
        CoolingDemand = Runtime.CoolingDemandKW, CoolingSupply = Runtime.CoolingSupplyKW,
        PowerFactor = Runtime.PowerFactor, CoolingFactor = Runtime.CoolingFactor, NetworkFactor = Runtime.NetworkFactor,
        PowerLimiter = Runtime.PowerLimiter, CoolingLimiter = Runtime.CoolingLimiter,
        Network = Actor.NetworkState,
        Tier = Actor.RackTier,
    }
end
function World.Chain(Actor, Field)
    local Chain, Seen = {}, {}
    local Device
    if IsA(Actor, "DCTServerRack") then
        Device = Actor[Field or "PowerSource"]
    elseif IsA(Actor, "DCTDistributor") then
        Device = Actor.InputSource
    end
    while Valid(Device) and #Chain < 24 do
        local Address = Device:GetAddress()
        if Seen[Address] then break end
        Seen[Address] = true
        Chain[#Chain + 1] = Device
        if IsA(Device, "DCTDistributor") then Device = Device.InputSource else break end
    end
    return Chain
end
local function Infrastructure()
    local GameState = DCT.GetGameState()
    if GameState == nil then return nil end
    local Ok, Infra = pcall(function() return GameState.Infrastructure end)
    if Ok and Valid(Infra) then return Infra end
end
function World.Totals(Machines)
    local T = {
        Power = { Demand = 0, Capacity = 0 }, Cooling = { Demand = 0, Capacity = 0 },
        Water = { Demand = 0, Capacity = 0, Sources = 0, Pressure = nil, Unit = "ports" },
        Network = { Demand = 0, Capacity = 0, Sources = 0, Outages = 0, Unit = "ports" },
        Racks = { Total = 0, Running = 0, Throttled = 0 }, Cost = 0,
    }
    local Infra = Infrastructure()
    if Infra then
        T.Power.Demand, T.Power.Capacity = Infra.PowerDemandKW, Infra.PowerCapacityKW
        T.Cooling.Demand, T.Cooling.Capacity = Infra.HeatKW, Infra.CoolingCapacityKW
        T.Racks.Total, T.Racks.Running, T.Racks.Throttled = Infra.RacksTotal, Infra.RacksRunning, Infra.RacksThrottled
        T.Cost = (Infra.PowerCostPerSecond or 0) + (Infra.CoolingCostPerSecond or 0)
    end
    for _, Entry in ipairs(Machines or World.Machines()) do
        local Actor = Entry.Actor
        if Entry.IsDevice and Valid(Actor) then
            local Kind = Actor.Kind
            local Group = (Kind == 3 and T.Water) or (Kind == 2 and T.Network) or nil
            if Group and not IsA(Actor, "DCTCombinerInlet") then
                pcall(function()
                    Group.Demand = Group.Demand + (Actor.Runtime.PluggedCables or 0)
                    Group.Capacity = Group.Capacity + (Actor.MaxConnections or 0)
                    if not IsA(Actor, "DCTDistributor") then Group.Sources = Group.Sources + 1 end
                    if Kind == 3 then
                        local Pressure = Actor.WaterPressure
                        if type(Pressure) == "number" and (T.Water.Pressure == nil or Pressure < T.Water.Pressure) then T.Water.Pressure = Pressure end
                    end
                end)
            end
        elseif Entry.IsRack and Valid(Actor) then
            if Try_(function() return Actor.NetworkState end) == 1 then T.Network.Outages = T.Network.Outages + 1 end
        end
    end
    return T
end
function World.Alerts(Machines)
    local Alerts = {}
    for _, Entry in ipairs(Machines or World.Machines()) do
        local Actor = Entry.Actor
        if Valid(Actor) then
            if Entry.IsDevice then
                local Condition = Actor.Condition
                local Name = World.Name(Entry)
                if Condition == 2 then
                    Alerts[#Alerts + 1] = { Severity = 3, Text = Name .. " is broken", Actor = Actor }
                elseif Condition == 1 then
                    Alerts[#Alerts + 1] = { Severity = 2, Text = Name .. " needs service soon", Actor = Actor }
                end
                local Ok, Over = pcall(function() return Actor:IsOverloaded() end)
                if Ok and Over == true then
                    local Load = 0
                    pcall(function() Load = Actor:GetLoadRatio() end)
                    Alerts[#Alerts + 1] = { Severity = 2, Text = string.format("%s overloaded (%d%%)", Name, math.floor(Load * 100 + 0.5)), Actor = Actor }
                end
            elseif Entry.IsRack then
                local Network = Actor.NetworkState
                if Network == 1 then
                    Alerts[#Alerts + 1] = { Severity = 2, Text = World.Name(Entry) .. ": network outage", Actor = Actor }
                end
                local Status = Actor.Runtime.Status
                if Status == 2 or Status == 3 then
                    Alerts[#Alerts + 1] = { Severity = 2, Text = World.Name(Entry) .. ": " .. string.lower(World.RackStatusNames[Status]), Actor = Actor }
                end
            end
        end
    end
    table.sort(Alerts, function(A, B) return A.Severity > B.Severity end)
    return Alerts
end
World.GroupKinds = {
    Power = { [0] = true, [5] = true, [6] = true },
    Cooling = { [1] = true },
    Water = { [3] = true, [4] = true },
    Network = { [2] = true },
}
local RackSources = { Power = "PowerSource", Cooling = "CoolingSource", Network = "DataSource" }
function World.Roles(Machines)
    Machines = Machines or World.Machines()
    if Cache.Roles and Cache.RolesFor == Machines and Now() - (Cache.RolesAt or -1000) < 10 then return Cache.Roles end
    local Roles = {}
    for _, Entry in ipairs(Machines) do
        if Entry.IsRack and Valid(Entry.Actor) then
            for Role, Field in pairs(RackSources) do
                local Ok, Chain = pcall(World.Chain, Entry.Actor, Field)
                for _, Device in ipairs(Ok and Chain or {}) do
                    local Address = Device:GetAddress()
                    Roles[Address] = Roles[Address] or {}
                    Roles[Address][Role] = true
                end
            end
        end
    end
    Cache.Roles, Cache.RolesFor, Cache.RolesAt = Roles, Machines, Now()
    return Roles
end
local CoolingClasses = { "DCTCoolingStage", "DCTCoolingTower", "DCTCracUnit", "DCTCoolingPump", "DCTCoolantManifold", "DCTCoolantCombiner" }
function World.IsCooling(Actor)
    local Ok, Kind = pcall(function() return Actor.Kind end)
    if Ok and Kind == 1 then return true end
    for _, Name in ipairs(CoolingClasses) do if IsA(Actor, Name) then return true end end
    local Name = string.lower(Actor:GetClass():GetFName():ToString())
    if Name:find("cool", 1, true) or Name:find("cryo", 1, true) or Name:find("chill", 1, true) or Name:find("crac", 1, true) then return true end
    local OkCap, Capacity = pcall(function() return Actor.CapacityKW end)
    return Ok and Kind == 3 and OkCap and type(Capacity) == "number" and Capacity > 0
end
function World.InGroup(Entry, Group, Roles)
    if Group == nil then return true end
    if Group == "Cooling" and World.IsCooling(Entry.Actor) then return true end
    local Kinds = World.GroupKinds[Group]
    local Ok, Kind = pcall(function() return Entry.Actor.Kind end)
    if Ok and Kinds and Kinds[Kind] then return true end
    local Role = Roles and Roles[Entry.Address]
    return Role ~= nil and Role[Group] == true
end
function World.DeviceList(Machines, Group)
    Machines = Machines or World.Machines()
    local Roles = Group and World.Roles(Machines) or nil
    local Rows = {}
    for _, Entry in ipairs(Machines) do
        if Entry.IsDevice and Valid(Entry.Actor) and World.InGroup(Entry, Group, Roles) then
            local Ok, S = pcall(World.Device, Entry.Actor)
            if Ok then Rows[#Rows + 1] = { Entry = Entry, Stats = S } end
        end
    end
    local function Rank(Row)
        local S = Row.Stats
        if not S.NoLoad then return 3, S.Load end
        if (S.Demand or 0) > 0 then return 2, S.Demand end
        local Max = S.MaxConnections or 0
        return 1, Max > 0 and (S.Plugged or 0) / Max or 0
    end
    table.sort(Rows, function(A, B)
        local Ga, Va = Rank(A)
        local Gb, Vb = Rank(B)
        if Ga ~= Gb then return Ga > Gb end
        return Va > Vb
    end)
    return Rows
end
function World.LogSummary(List)
    local ByClass, Order = {}, {}
    for _, Entry in ipairs(List) do
        if Entry.IsDevice and Valid(Entry.Actor) then
            local Name = Entry.Actor:GetClass():GetFName():ToString()
            local C = ByClass[Name]
            if C == nil then
                C = { Count = 0, Map = 0, Demand = 0, Capacity = 0, Effective = 0, Plugged = 0, Max = 0, Load = 0, Kind = "?" }
                ByClass[Name] = C
                Order[#Order + 1] = Name
            end
            C.Count = C.Count + 1
            if Entry.FromMap then C.Map = C.Map + 1 end
            pcall(function()
                local S = World.Device(Entry.Actor)
                C.Kind = tostring(S.Kind)
                C.Demand = C.Demand + (S.Demand or 0)
                C.Capacity = C.Capacity + (S.Capacity or 0)
                C.Effective = C.Effective + (S.Effective or 0)
                C.Plugged = C.Plugged + (S.Plugged or 0)
                C.Max = C.Max + (S.MaxConnections or 0)
                C.Load = math.max(C.Load, S.Load or 0)
                C.Pressure = S.Pressure
            end)
        end
    end
    table.sort(Order)
    local Lines = { "machines in this building, by class (sums; load = highest):" }
    for _, Name in ipairs(Order) do
        local C = ByClass[Name]
        Lines[#Lines + 1] = string.format("  %-34s x%d%s kind=%s demand=%.1f capacity=%.1f effective=%.1f ports=%d/%d load=%.2f pressure=%s",
            Name, C.Count, C.Map > 0 and string.format(" (%d from the map)", C.Map) or "", C.Kind, C.Demand, C.Capacity,
            C.Effective, C.Plugged, C.Max, C.Load, tostring(C.Pressure))
    end
    local Sources = {}
    for _, Entry in ipairs(List) do
        if Entry.IsRack and Valid(Entry.Actor) then
            for Role, Field in pairs(RackSources) do
                local Ok, Name = pcall(function()
                    local Device = Entry.Actor[Field]
                    return Valid(Device) and Device:GetClass():GetFName():ToString() or "none"
                end)
                local Key = Role .. " <- " .. (Ok and Name or "?")
                Sources[Key] = (Sources[Key] or 0) + 1
            end
        end
    end
    local Keys = {}
    for Key in pairs(Sources) do Keys[#Keys + 1] = Key end
    table.sort(Keys)
    for _, Key in ipairs(Keys) do Lines[#Lines + 1] = string.format("  racks: %s x%d", Key, Sources[Key]) end
    print("[DCT_TVAndBotStation] " .. table.concat(Lines, "\n") .. "\n")
end
function World.BusiestDevices(Machines, Kind, Limit)
    local Rows = {}
    for _, Entry in ipairs(Machines or World.Machines()) do
        if Entry.IsDevice and Valid(Entry.Actor) and (Kind == nil or Entry.Actor.Kind == Kind) then
            local Ok, S = pcall(World.Device, Entry.Actor)
            if Ok and (S.Demand or 0) > 0 and not S.NoLoad then Rows[#Rows + 1] = { Entry = Entry, Stats = S } end
        end
    end
    table.sort(Rows, function(A, B) return A.Stats.Load > B.Stats.Load end)
    if Limit then for i = #Rows, Limit + 1, -1 do Rows[i] = nil end end
    return Rows
end
return World
