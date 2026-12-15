local DCT = require("DCTHelpers")
local UI = require("DCTWidgets")
local World = require("world")
local View = {}
local L = UI.Lib
View.Series = { "Power", "Cooling", "Water", "Network" }
View.HistorySize = 60
local GraphHeight = 58
local function Valid(Object) return Object ~= nil and Object:IsValid() end
function View.Percent(Part, Whole)
    if not Whole or Whole <= 0 then return nil end
    return Part / Whole
end
function View.LoadColor(P, Load)
    if Load == nil then return P.Dim end
    if Load > 1.0 then return P.Off end
    if Load >= 0.85 then return P.Warn end
    return P.On
end
function View.Num(Value)
    if Value == nil then return "-" end
    if math.abs(Value) >= 1000 then return DCT.FormatShort(Value) end
    if math.abs(Value) >= 100 then return tostring(math.floor(Value + 0.5)) end
    return tostring(math.floor(Value * 10 + 0.5) / 10)
end
function View.Text(V, Value, Size, Bold, Color)
    local Block = L.MakeText(Value, math.max(6, math.floor(Size * V.Scale + 0.5)), Bold)
    return Block, L.Tinted(Block, Color or V.C.Text)
end
function View.Sized(V, Child, Width, Height)
    local Box = L.New("SizeBox")
    if Width then Box:SetWidthOverride(Width * V.Scale) end
    if Height then Box:SetHeightOverride(Height * V.Scale) end
    if Child then Box:SetContent(Child) end
    return Box
end
function View.Pad(V, L_, T_, R_, B_)
    local S = V.Scale
    return L.Margin(L_ * S, (T_ or L_) * S, (R_ or L_) * S, (B_ or T_ or L_) * S)
end
function View.SectionTitle(V, Box, Label)
    local Block, Tint = View.Text(V, Label, 22, true, V.C.Dim)
    L.AddToVBox(Box, Tint, View.Pad(V, 0, 0, 0, 8))
    return Block
end
function View.SetText(Block, Cache, Key, Value)
    if Cache[Key] ~= Value then Cache[Key] = Value Block:SetText(FText(Value)) end
end
function View.SetTint(Tint, Cache, Key, Color)
    if Cache[Key] ~= Color then Cache[Key] = Color Tint:SetContentColorAndOpacity(Color) end
end
function View.MakeMeter(V, Height)
    local Row = L.New("HorizontalBox")
    local Fill = L.Filled(nil, V.C.On)
    local Rest = L.Filled(nil, V.C.Track)
    local FillSlot = Row:AddChildToHorizontalBox(Fill)
    FillSlot:SetSize({ SizeRule = 1, Value = 0.001 })
    local RestSlot = Row:AddChildToHorizontalBox(Rest)
    RestSlot:SetSize({ SizeRule = 1, Value = 1.0 })
    return { Box = View.Sized(V, Row, nil, Height), Fill = Fill, FillSlot = FillSlot, RestSlot = RestSlot, Cache = {} }
end
function View.SetMeter(V, Meter, Value, FixedColor)
    local Clamped = math.max(0.0, math.min(1.0, Value or 0))
    local Key = math.floor(Clamped * 200)
    if Meter.Cache.Key ~= Key then
        Meter.Cache.Key = Key
        Meter.FillSlot:SetSize({ SizeRule = 1, Value = math.max(Clamped, 0.001) })
        Meter.RestSlot:SetSize({ SizeRule = 1, Value = math.max(1.0 - Clamped, 0.001) })
    end
    local Color = FixedColor or View.LoadColor(V.C, Value)
    if Meter.Cache.Color ~= Color then Meter.Cache.Color = Color Meter.Fill:SetBrushColor(Color) end
end
View.CardNames = { "POWER", "COOLING", "WATER", "NETWORK", "RACKS", "JUNCTIONS" }
function View.Fit(Child)
    local Box = L.New("ScaleBox")
    pcall(function() Box:SetStretch(2) end)
    pcall(function() Box:SetStretchDirection(1) end)
    local Slot = Box:SetContent(Child)
    pcall(function() Slot:SetHorizontalAlignment(1) end)
    pcall(function() Slot:SetVerticalAlignment(2) end)
    return Box
end
local function MakeCard(V, Row, Label, IsLast)
    local Card = { Cache = {} }
    local Box = L.New("VerticalBox")
    local _, LabelTint = View.Text(V, Label, 20, true, V.C.Dim)
    L.AddToVBox(Box, View.Fit(LabelTint))
    Card.Value, Card.ValueTint = View.Text(V, "-", 34, true, V.C.Text)
    L.AddToVBox(Box, View.Fit(Card.ValueTint), View.Pad(V, 0, 2, 0, 0))
    Card.Sub, Card.SubTint = View.Text(V, "", 18, false, V.C.Dim)
    L.AddToVBox(Box, View.Fit(Card.SubTint), View.Pad(V, 0, 0, 0, 8))
    Card.Meter = View.MakeMeter(V, 10)
    L.AddToVBox(Box, Card.Meter.Box)
    L.AddToHBox(Row, V.Panel(Box, View.Pad(V, 16, 14)), true, IsLast and nil or View.Pad(V, 0, 0, 14, 0))
    return Card
end
function View.MakeCards(V, Box, Gap)
    V.Cards = {}
    local Row = L.New("HorizontalBox")
    for i, Name in ipairs(View.CardNames) do V.Cards[Name] = MakeCard(V, Row, Name, i == #View.CardNames) end
    L.AddToVBox(Box, Row, View.Pad(V, 0, 0, 0, Gap or 20))
end
local function FillCard(V, Name, Group, Unit, Note)
    local Card = V.Cards[Name]
    local Load = View.Percent(Group.Demand, Group.Capacity)
    local Format = Unit == "ports" and function(N) return tostring(math.floor((N or 0) + 0.5)) end or View.Num
    local UnitText = (Unit ~= "" and (" " .. Unit) or "")
    View.SetText(Card.Value, Card.Cache, "Value", Format(Group.Demand) .. " / " .. Format(Group.Capacity) .. UnitText)
    local Sub
    if Load == nil then Sub = (Group.Capacity or 0) <= 0 and "nothing built" or "-"
    else Sub = string.format("%d%% used", math.floor(Load * 100 + 0.5)) end
    if Group.Sources and Group.Sources > 0 then Sub = Sub .. string.format(",  %d source%s", Group.Sources, Group.Sources == 1 and "" or "s") end
    if Note then Sub = Sub .. ",  " .. Note end
    View.SetText(Card.Sub, Card.Cache, "Sub", Sub)
    View.SetTint(Card.ValueTint, Card.Cache, "Color", Load and Load > 1.0 and V.C.Off or V.C.Text)
    View.SetMeter(V, Card.Meter, Load)
end
function View.JunctionStats(Machines)
    local Total, Full, Over = 0, 0, 0
    for _, Entry in ipairs(Machines) do
        if Entry.IsDevice and Valid(Entry.Actor) and World.IsA(Entry.Actor, "DCTDistributor") then
            Total = Total + 1
            local Ok = pcall(function()
                local Max = Entry.Actor.MaxConnections
                if Max and Max > 0 and Entry.Actor.Runtime.PluggedCables >= Max then Full = Full + 1 end
                if Entry.Actor:IsOverloaded() == true then Over = Over + 1 end
            end)
            if not Ok then break end
        end
    end
    return Total, Full, Over
end
function View.FillCards(V, Totals, Machines)
    FillCard(V, "POWER", Totals.Power, "kW")
    FillCard(V, "COOLING", Totals.Cooling, "kW")
    local Water, Network = Totals.Water, Totals.Network
    FillCard(V, "WATER", Water, "ports",
        (Water.Pressure and Water.Pressure < 0.95) and string.format("pressure %d%%", math.floor(Water.Pressure * 100 + 0.5)) or nil)
    FillCard(V, "NETWORK", Network, "ports",
        (Network.Outages or 0) > 0 and string.format("%d outage%s", Network.Outages, Network.Outages == 1 and "" or "s") or nil)
    local Racks = V.Cards.RACKS
    View.SetText(Racks.Value, Racks.Cache, "Value", string.format("%d / %d", Totals.Racks.Running, Totals.Racks.Total))
    View.SetText(Racks.Sub, Racks.Cache, "Sub", string.format("running,  %d throttled", Totals.Racks.Throttled))
    View.SetMeter(V, Racks.Meter, Totals.Racks.Total > 0 and (Totals.Racks.Running / Totals.Racks.Total) or nil,
        (Totals.Racks.Throttled > 0 or Totals.Racks.Running < Totals.Racks.Total) and V.C.Warn or V.C.On)
    local Total, Full, Over = View.JunctionStats(Machines)
    local Junctions = V.Cards.JUNCTIONS
    View.SetText(Junctions.Value, Junctions.Cache, "Value", string.format("%d full", Full))
    View.SetText(Junctions.Sub, Junctions.Cache, "Sub", string.format("of %d,  %d overloaded", Total, Over))
    View.SetTint(Junctions.ValueTint, Junctions.Cache, "Color", Over > 0 and V.C.Off or V.C.Text)
    View.SetMeter(V, Junctions.Meter, Total > 0 and Full / Total or nil)
end
local function MakeGraph(V, Box, Label)
    local Graph = { Bars = {}, Cache = {} }
    local Row = L.New("HorizontalBox")
    local _, LabelTint = View.Text(V, Label, 20, false, V.C.Text)
    L.AddToHBox(Row, View.Sized(V, LabelTint, 120), false)
    local Bars = L.New("HorizontalBox")
    for i = 1, View.HistorySize do
        local Bar = { Fill = L.Filled(nil, V.C.On), Cache = {} }
        Bar.Size = View.Sized(V, Bar.Fill, 7, 1)
        local Slot = Bars:AddChildToHorizontalBox(Bar.Size)
        Slot:SetVerticalAlignment(3)
        Slot:SetPadding(View.Pad(V, 0, 0, 2, 0))
        Graph.Bars[i] = Bar
    end
    L.AddToHBox(Row, View.Sized(V, Bars, nil, GraphHeight), true)
    Graph.Value, Graph.ValueTint = View.Text(V, "", 20, true, V.C.Text)
    L.AddToHBox(Row, View.Sized(V, Graph.ValueTint, 80), false, View.Pad(V, 10, 0, 0, 0))
    L.AddToVBox(Box, Row, View.Pad(V, 0, 0, 0, 10))
    return Graph
end
function View.MakeGraphs(V, Box)
    V.Graphs = {}
    for _, Name in ipairs(View.Series) do V.Graphs[Name] = MakeGraph(V, Box, Name) end
end
function View.FillGraphs(V, History)
    for _, Name in ipairs(View.Series) do
        local Graph, List = V.Graphs[Name], History[Name] or {}
        local Offset = View.HistorySize - #List
        for i, Bar in ipairs(Graph.Bars) do
            local Value = List[i - Offset]
            local Height = Value and math.max(1, math.min(1.0, Value) * GraphHeight) or 1
            local Key = math.floor(Height)
            if Bar.Cache.Height ~= Key then Bar.Cache.Height = Key Bar.Size:SetHeightOverride(Height * V.Scale) end
            local Color = Value and View.LoadColor(V.C, Value) or V.C.Track
            if Bar.Cache.Color ~= Color then Bar.Cache.Color = Color Bar.Fill:SetBrushColor(Color) end
        end
        local Last = List[#List]
        View.SetText(Graph.Value, Graph.Cache, "Value", Last and string.format("%d%%", math.floor(Last * 100 + 0.5)) or "-")
        View.SetTint(Graph.ValueTint, Graph.Cache, "Color", View.LoadColor(V.C, Last))
    end
end
function View.MakeLines(V, Box, Count, Size)
    local Lines = {}
    for i = 1, Count do
        local Line = { Cache = {} }
        Line.Text, Line.Tint = View.Text(V, "", Size or 19, false, V.C.Text)
        L.AddToVBox(Box, Line.Tint, View.Pad(V, 0, 0, 0, 4))
        Lines[i] = Line
    end
    return Lines
end
function View.FillLines(V, Lines, Items)
    for i, Line in ipairs(Lines) do
        local Item = Items[i]
        View.SetText(Line.Text, Line.Cache, "Text", Item and Item.Text or "")
        View.SetTint(Line.Tint, Line.Cache, "Color", Item and Item.Color or V.C.Text)
    end
end
function View.AlertItems(P, Alerts, Count)
    local Items = {}
    if #Alerts == 0 then return { { Text = "No problems", Color = P.On } } end
    for i = 1, math.min(#Alerts, Count) do
        local Alert = Alerts[i]
        Items[i] = { Text = Alert.Text, Color = Alert.Severity >= 3 and P.Off or P.Warn, Actor = Alert.Actor }
    end
    if #Alerts > Count then Items[Count] = { Text = string.format("... and %d more", #Alerts - Count + 1), Color = P.Dim } end
    return Items
end
function View.DetailLines(P, Actor, ChainField)
    local Num = View.Num
    local function LoadColor(Load) return View.LoadColor(P, Load) end
    if not Valid(Actor) then return { { Text = "Nothing picked", Color = P.Dim } } end
    local Lines = {}
    local function Add(Text, Color) Lines[#Lines + 1] = { Text = Text, Color = Color or P.Text } end
    local Entry = World.Find(Actor)
    local Name = Entry and World.Name(Entry) or World.NameOf(Actor)
    local Chain
    if World.IsA(Actor, "DCTServerRack") then
        local R = World.Rack(Actor)
        Add(string.format("%s  -  %s", Name, World.RackStatusNames[R.Status] or "?"), R.Status == 4 and P.On or P.Warn)
        Add(string.format("Power %s / %s kW     Cooling %s / %s kW", Num(R.PowerSupply), Num(R.PowerDemand), Num(R.CoolingSupply), Num(R.CoolingDemand)))
        Add(string.format("%s tokens/s     network %s", Num(R.Tokens), R.Network == 1 and "OUTAGE" or (R.Network == 2 and "booting" or "OK")),
            R.Network == 1 and P.Off or P.Text)
        if Valid(R.PowerLimiter) then Add("Power limited by " .. World.NameOf(R.PowerLimiter), P.Off) end
        if Valid(R.CoolingLimiter) then Add("Cooling limited by " .. World.NameOf(R.CoolingLimiter), P.Off) end
        Chain = World.Chain(Actor, ChainField or "PowerSource")
        Add((ChainField == "CoolingSource" and "Cooling" or ChainField == "DataSource" and "Network" or "Power") .. " chain, nearest first:", P.Dim)
    else
        local S = World.Device(Actor)
        Add(string.format("%s  -  %s", Name, World.KindNames[S.Kind] or "?"), S.Overloaded and P.Off or P.Text)
        local Unit = World.KindUnits[S.Kind] or ""
        Add(string.format("Load %d%%:  %s / %s %s", math.floor(S.Load * 100 + 0.5), Num(S.Demand), Num((S.Effective and S.Effective > 0) and S.Effective or S.Capacity), Unit),
            LoadColor(S.Load))
        local Extra = {}
        if S.MaxConnections and S.MaxConnections > 0 then Extra[#Extra + 1] = string.format("%d/%d ports", S.Plugged or 0, S.MaxConnections) end
        if S.Consumers and S.Consumers > 0 then Extra[#Extra + 1] = string.format("%d consumers", S.Consumers) end
        if S.RacksBehind and S.RacksBehind > 0 then Extra[#Extra + 1] = string.format("%d racks behind it", S.RacksBehind) end
        if #Extra > 0 then Add(table.concat(Extra, "     ")) end
        local Condition = World.ConditionNames[S.Condition] or "?"
        local ConditionLine = "Condition " .. Condition
        if (S.Kind == 3 or S.Kind == 4) and S.Pressure and S.Pressure > 0 then ConditionLine = ConditionLine .. string.format("     water pressure %s", Num(S.Pressure)) end
        if S.HeldBack and S.HeldBack > 0 then ConditionLine = ConditionLine .. string.format("     %d racks held back", S.HeldBack) end
        Add(ConditionLine, S.Condition == 2 and P.Off or (S.Condition == 1 and P.Warn or P.Text))
        Chain = World.Chain(Actor)
        if #Chain > 0 then Add("Fed by, nearest first:", P.Dim) end
    end
    for i, Device in ipairs(Chain or {}) do
        local Ok, S = pcall(World.Device, Device)
        if Ok then
            Add(string.format("%d. %s  %d%%%s", i, World.NameOf(Device), math.floor(S.Load * 100 + 0.5), S.Overloaded and "  OVERLOADED" or ""), LoadColor(S.Load))
        else
            Add(string.format("%d. %s", i, World.NameOf(Device)))
        end
    end
    return Lines
end
return View
