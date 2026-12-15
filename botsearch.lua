local DCT = require("DCTHelpers")
local UI = require("DCTWidgets")
local World = require("world")
local Look = require("console").Look
local BS = { Enabled = true }
local L = UI.Lib
local Prefix = "DCTBotFind_"
local MaxRows = 6
local SearchSeconds = 1.5
local Glyphs = {
    Search = 0xE8B6, Rack = 0xE875, Power = 0xE3E7, Cooling = 0xEB3B,
    Water = 0xE91C, Network = 0xE335, Device = 0xE8B8,
}
local State = { Station = nil, Open = false, Query = nil, SearchedAt = -1000, Results = {}, Pending = {}, First = 1, BuildFailedAt = -1000 }
local W = nil
local Counter = 0
local LogCounts = {}
local function Log(Message) print("[DCT_TVAndBotStation] " .. tostring(Message) .. "\n") end
local function LogLimited(Key, Message, Max)
    LogCounts[Key] = (LogCounts[Key] or 0) + 1
    if LogCounts[Key] <= (Max or 3) then Log(Message) end
end
local function Now() return os.clock() end
local function Valid(Object) return Object ~= nil and Object:IsValid() end
local function Try(Fn) local Ok, Value = pcall(Fn) if Ok then return Value end return nil end
local function Hovered(Widget) return Valid(Widget) and Try(function() return Widget:IsHovered() end) == true end
local function Unique(Tag)
    Counter = Counter + 1
    return string.format("%s%s%d_%d", Prefix, Tag, os.time() % 100000, Counter)
end
local function ClassOf(Path)
    local Class = StaticFindObject(Path)
    return Valid(Class) and Class or nil
end
local function IsA(Widget, Path)
    local Class = ClassOf(Path)
    return Class ~= nil and Valid(Widget) and Try(function() return Widget:IsA(Class) end) == true
end
local function Kind(Widget, Name)
    local Class = L.GetClass(Name)
    return Class ~= nil and Valid(Widget) and Try(function() return Widget:IsA(Class) end) == true
end
local ModsDir = DCT.DataDir()
local StepFile = ModsDir .. "DCT_TVAndBotStation.botsearch.step.txt"
local SkipFile = ModsDir .. "DCT_TVAndBotStation.botsearch.skip.txt"
local Skip, StepNow = {}, nil
do
    local File = io.open(SkipFile, "r")
    if File then
        for Line in File:lines() do if Line ~= "" then Skip[Line] = true end end
        File:close()
    end
    File = io.open(StepFile, "r")
    if File then
        local Crashed = File:read("*l")
        File:close()
        os.remove(StepFile)
        if Crashed and Crashed ~= "" and not Skip[Crashed] then
            Skip[Crashed] = true
            local Out = io.open(SkipFile, "a")
            if Out then Out:write(Crashed, "\n") Out:close() end
            Log("bot search: the game closed while Find machines was " .. Crashed .. "; that step is skipped from now on")
        end
    end
    local Names = {}
    for Name in pairs(Skip) do Names[#Names + 1] = Name end
    if #Names > 0 then Log("bot search: skipping (crashed before): " .. table.concat(Names, "; ")) end
end
local function Step(Name)
    if Skip[Name] then return false end
    if StepNow ~= Name then
        StepNow = Name
        local File = io.open(StepFile, "w")
        if File then File:write(Name) File:close() end
    end
    return true
end
local function StepsDone()
    if StepNow ~= nil then
        StepNow = nil
        os.remove(StepFile)
    end
end
local function FindPanel()
    local Hud = Look.GetHud()
    local Panel = Hud and Try(function() return Hud.BotPanelWidget end)
    if Valid(Panel) then return Panel end
    return nil
end
local function PanelOpen(Panel)
    local Ok, Open = pcall(function()
        local Visibility = Panel:GetVisibility()
        if Visibility == 1 or Visibility == 2 then return false end
        if Panel:IsInViewport() then return true end
        local Parent = Panel:GetParent()
        return Valid(Parent) and Parent:IsVisible()
    end)
    return Ok and Open == true
end
local function NearestStation()
    local Pawn = DCT.GetPawn()
    if Pawn == nil then return nil end
    local Best, BestDistance = nil, 600.0
    for _, Entry in ipairs(World.Stations()) do
        local Distance = World.Distance(Pawn, Entry.Actor)
        if Distance < BestDistance then Best, BestDistance = Entry.Actor, Distance end
    end
    return Best
end
function BS.Init()
    local Ok, Err = pcall(RegisterHook, "/Script/AITycoon.DCTPlayerController:ClientOpenBotPanel", function(_, Station)
        local Ok2, Actor = pcall(function() return Station:get() end)
        if Ok2 and Valid(Actor) then
            if not (Valid(State.Station) and State.Station:GetAddress() == Actor:GetAddress()) then
                State.First, State.SearchedAt, State.NewStation = 1, -1000, true
            end
            State.Station = Actor
        end
    end, function() end)
    if not Ok then Log("bot search: could not watch the bot station window (" .. tostring(Err) .. "), using the nearest station") end
end
local function StationLimits(Station)
    local Settings = DCT.GetSettings("DCTBotSettings")
    if Settings == nil then return math.huge, 99 end
    local IsHub = World.IsA(Station, "DCTBotHub")
    local Range = IsHub and Settings.HubRange or Settings.MaxRange
    if IsHub and (Try(function() return Station.UpgradeLevel end) or 0) > 0 then
        local Upgraded = Try(function() return Settings.HubRangeUpgraded end)
        if Upgraded and Range and Upgraded > Range then Range = Upgraded end
    end
    local Max = IsHub and Settings.HubMaxTargets or Settings.MaxTargets
    if Range and Range < 200 then Range = Range * 100 end
    return Range or math.huge, Max or 99
end
local function AssignedSet(Station)
    local Set, Count = {}, 0
    pcall(function()
        local Kept = Station.Targets
        Kept:ForEach(function(_, Element)
            local Actor = Element:get()
            if Valid(Actor) then Set[Actor:GetAddress()] = true Count = Count + 1 end
        end)
    end)
    return Set, Count
end
local function StateWords(Entry)
    local Actor, Words = Entry.Actor, {}
    if Entry.IsDevice then
        local Condition = Actor.Condition
        if Condition == 2 then Words[#Words + 1] = "broken" elseif Condition == 1 then Words[#Words + 1] = "warning" end
        local Ok, Over = pcall(function() return Actor:IsOverloaded() end)
        if Ok and Over == true then Words[#Words + 1] = "overloaded" end
    elseif Entry.IsRack then
        if Actor.NetworkState == 1 then Words[#Words + 1] = "outage" end
        local Status = Actor.Runtime.Status
        if Status ~= 4 then Words[#Words + 1] = string.lower(World.RackStatusNames[Status] or "") end
    end
    return Words
end
local function GlyphFor(Entry)
    if Entry.IsRack then return Glyphs.Rack end
    if World.IsCooling(Entry.Actor) then return Glyphs.Cooling end
    local Kind = Try(function() return Entry.Actor.Kind end)
    if Kind == 0 or Kind == 5 or Kind == 6 then return Glyphs.Power end
    if Kind == 2 then return Glyphs.Network end
    if Kind == 3 or Kind == 4 then return Glyphs.Water end
    return Glyphs.Device
end
local GeneratorClasses = { "DCTMicroReactor", "DCTPowerGenerator", "DCTGasTurbine", "DCTFuelCell" }
local Serviceable = {}
local function IsGenerator(Actor)
    for _, Name in ipairs(GeneratorClasses) do
        if World.IsA(Actor, Name) then return true end
    end
    local Name = string.lower(Actor:GetClass():GetFName():ToString())
    return Name:find("reactor", 1, true) ~= nil or Name:find("turbine", 1, true) ~= nil
        or Name:find("generator", 1, true) ~= nil or Name:find("fuelcell", 1, true) ~= nil
end
local function CanService(Entry)
    local Known = Serviceable[Entry.Address]
    if Known ~= nil then return Known end
    local Actor, Yes = Entry.Actor, false
    if Entry.IsRack then
        Yes = true
    elseif Entry.IsDevice then
        local Class = ClassOf("/Script/AITycoon.DCTConsumableComponent")
        Yes = Class ~= nil and Valid(Try(function() return Actor:GetComponentByClass(Class) end))
        if not Yes then Yes = Valid(Try(function() return Actor.Repair end)) and Try(function() return IsGenerator(Actor) end) == true end
    end
    Serviceable[Entry.Address] = Yes
    return Yes
end
local LoggedStations = {}
local function LogStationMachines(Station)
    local Address = Station:GetAddress()
    if LoggedStations[Address] then return end
    LoggedStations[Address] = true
    local Counts, Order, Outside = {}, {}, 0
    for _, Actor in ipairs(Look.List(Try(function() return Station.Targets end))) do
        if Valid(Actor) then
            local Name = Actor:GetClass():GetFName():ToString()
            if Counts[Name] == nil then Counts[Name] = 0 Order[#Order + 1] = Name end
            Counts[Name] = Counts[Name] + 1
            local Entry = World.Find(Actor)
            if Entry and not CanService(Entry) then Outside = Outside + 1 end
        end
    end
    table.sort(Order)
    local Parts = {}
    for _, Name in ipairs(Order) do Parts[#Parts + 1] = string.format("%s x%d", Name, Counts[Name]) end
    Log(string.format("bot search: %s has %s%s", World.NameOf(Station), #Parts > 0 and table.concat(Parts, ", ") or "no machines",
        Outside > 0 and string.format(" (%d of them not racks, machines with consumables or generators)", Outside) or ""))
end
local function Rank(Result)
    if not Result.InRange then return 3 end
    return Result.Assigned and 2 or 1
end
local function TakenElsewhere(Station)
    local Taken = {}
    local Mine = Station:GetAddress()
    for _, Entry in ipairs(World.Stations()) do
        if Valid(Entry.Actor) and Entry.Address ~= Mine then
            for Address in pairs(AssignedSet(Entry.Actor)) do Taken[Address] = true end
        end
    end
    return Taken
end
local function Search(Query)
    local Station = State.Station
    local Range = StationLimits(Station)
    local Assigned = AssignedSet(Station)
    local Taken = TakenElsewhere(Station)
    State.Hidden = 0
    local Tokens = {}
    for Token in string.gmatch(string.lower(Query or ""), "%S+") do Tokens[#Tokens + 1] = Token end
    local Results = {}
    for _, Entry in ipairs(World.Machines(3)) do
        local Actor = Entry.Actor
        local Elsewhere = Taken[Entry.Address] == true and not Assigned[Entry.Address]
        if Valid(Actor) and (Assigned[Entry.Address] or CanService(Entry)) then
            local Name, Type = World.Name(Entry), World.TypeName(Entry)
            local Words = StateWords(Entry)
            local IsAssigned = Assigned[Entry.Address] == true
            local Haystack = string.lower(Name .. " " .. Type .. " " .. table.concat(Words, " ")
                .. (IsAssigned and " assigned" or " free unassigned") .. (Entry.IsRack and " rack" or ""))
            local Match = true
            for _, Token in ipairs(Tokens) do
                if not string.find(Haystack, Token, 1, true) then Match = false break end
            end
            if Match and Elsewhere then State.Hidden = State.Hidden + 1 Match = false end
            if Match then
                local Distance = World.Distance(Station, Actor)
                Results[#Results + 1] = {
                    Entry = Entry, Name = Name, Type = Type, Words = Words, Assigned = IsAssigned,
                    Distance = Distance, InRange = Distance <= Range, Glyph = GlyphFor(Entry),
                }
            end
        end
    end
    table.sort(Results, function(A, B)
        local Ra, Rb = Rank(A), Rank(B)
        if Ra ~= Rb then return Ra < Rb end
        return A.Distance < B.Distance
    end)
    return Results
end
local function MachinesPage(Panel)
    local Box = Try(function() return Panel.MachineBox end)
    local Views = Try(function() return Panel.SegmentViews end)
    if not Valid(Box) or not Valid(Views) then return nil, nil, "the window has no machine list" end
    local ViewsAddress = Views:GetAddress()
    local Page, Widget = nil, Box
    for _ = 1, 16 do
        local Parent = Try(function() return Widget:GetParent() end)
        if not Valid(Parent) then break end
        if Parent:GetAddress() == ViewsAddress then Page = Widget break end
        Widget = Parent
    end
    if Page == nil then return nil, nil, "the machine list is not in one of the window's pages" end
    local Holder = Page
    for _ = 1, 4 do
        if IsA(Holder, "/Script/UMG.ScrollBox") or IsA(Holder, "/Script/UMG.VerticalBox") then return Page, Holder end
        local Count = Try(function() return Holder:GetChildrenCount() end) or 0
        if Count ~= 1 then break end
        Holder = Holder:GetChildAt(0)
    end
    return nil, nil, "the Machines page has no list box to add to (" .. Look.Describe(Page) .. ")"
end
local function InsertFirst(Holder, Widget)
    local Children = {}
    for i = 0, Holder:GetChildrenCount() - 1 do
        local Child = Holder:GetChildAt(i)
        if Valid(Child) then Children[#Children + 1] = { Widget = Child, Layout = Look.ReadBoxSlot(Child.Slot) } end
    end
    for _, Entry in ipairs(Children) do Holder:RemoveChild(Entry.Widget) end
    local Ok, Slot = pcall(function() return Holder:AddChild(Widget) end)
    for _, Entry in ipairs(Children) do
        pcall(function() Look.ApplyBoxSlot(Holder:AddChild(Entry.Widget), Entry.Layout) end)
    end
    if not Ok then error(Slot) end
    return Slot
end
local function SampleRow(Panel)
    local RowClass = ClassOf("/Script/AITycoon.DCTListRow")
    local Box = Try(function() return Panel.MachineBox end)
    for i = 0, (Try(function() return Box:GetChildrenCount() end) or 0) - 1 do
        local Child = Box:GetChildAt(i)
        if Valid(Child) and RowClass and Child:IsA(RowClass) then return Child end
    end
    for _, Field in ipairs({ "TaskRows", "StockTargetRows", "BladeRows" }) do
        for _, Row in ipairs(Look.List(Try(function() return Panel[Field] end))) do
            if Valid(Row) then return Row end
        end
    end
    local Row = Try(function() return Panel.AutoAssignRow end)
    if Valid(Row) then return Row end
    return nil
end
local function SectionLabel(Panel)
    local TextClass = L.GetClass("TextBlock")
    for _, Field in ipairs({ "MachinesInfo", "MagazineInfo", "TaskInfo" }) do
        local Row = Try(function() return Panel[Field]:GetParent() end)
        for i = 0, (Try(function() return Row:GetChildrenCount() end) or 0) - 1 do
            local Child = Row:GetChildAt(i)
            if Valid(Child) and Child:IsA(TextClass) then return Child end
        end
    end
    return nil
end
local function NewText(Like, Size, Value, Color)
    local Block = L.New("TextBlock")
    if Like and Step("copying the row fonts") then Look.CopyFont(Block, Like, Size) else L.StyleText(Block, Size, false) end
    if Color then pcall(function() Block:SetColorAndOpacity({ SpecifiedColor = Color, ColorUseRule = 0 }) end)
    elseif Like and Step("copying the row text colours") then Look.CopyColor(Block, Like) end
    if Value then Block:SetText(FText(Value)) end
    return Block
end
local function SetText(Block, Cache, Key, Value)
    if Cache[Key] ~= Value then Cache[Key] = Value pcall(function() Block:SetText(FText(Value)) end) end
end
local function SetColor(Block, Cache, Key, Color)
    if Cache[Key] ~= Color then
        Cache[Key] = Color
        pcall(function() Block:SetColorAndOpacity({ SpecifiedColor = Color, ColorUseRule = 0 }) end)
    end
end
local function Brighter(C, F) return { R = C.R * F, G = C.G * F, B = C.B * F, A = C.A } end
local function Surface(Section, Child, Padding)
    local Box = L.New("Border")
    local Copied = Section.Surface ~= nil and Step("using the row background") and pcall(function()
        Box:SetBrush(Section.Surface.Background)
        Box:SetBrushColor(Section.SurfaceColor)
    end)
    if not Copied then Box:SetBrushColor(UI.Colors.Header) end
    Box:SetPadding(Padding or Section.RowPadding)
    if Child then Box:SetContent(Child) end
    return Box
end
local function Button(Section, Text, Kind)
    local B = { Kind = Kind, Enabled = true, Cache = {} }
    B.Widget = Step("making the game's buttons") and Look.NewGameButton(Kind, 0) or nil
    B.Game = B.Widget ~= nil
    if not B.Game then B.Widget = L.Filled(nil, Section.P.ChipOff) end
    B.Text = NewText(Section.TitleLike, 14, Text, Section.P.Text)
    pcall(function() B.Text:SetVisibility(3) end)
    local Slot = B.Widget:SetContent(B.Text)
    pcall(function() Slot:SetPadding(L.Margin(14, 6)) Slot:SetHorizontalAlignment(2) Slot:SetVerticalAlignment(2) end)
    Section.Buttons[#Section.Buttons + 1] = B
    return B
end
local function SetButton(Section, B, Text, Kind, Enabled)
    SetText(B.Text, B.Cache, "Text", Text)
    if B.Game and B.Kind ~= Kind then B.Kind = Kind pcall(function() B.Widget:SetKind(Kind) end) end
    if B.Enabled ~= Enabled then
        B.Enabled = Enabled
        if B.Game then pcall(function() B.Widget:SetIsEnabled(Enabled) end) end
        SetColor(B.Text, B.Cache, "Color", Enabled and Section.P.Text or Section.P.Dim)
    end
end
local function Glyph(Section, Code, Color, Tile)
    local Block = NewText(Section.GlyphLike, 18, nil, Color)
    if Section.GlyphLike and Look.CanUseGlyph() then pcall(function() Block:SetText(FText(utf8.char(Code))) end) end
    local Box = L.New("SizeBox")
    local Content = Block
    if Tile then
        Box:SetWidthOverride(Section.TileSize)
        Box:SetHeightOverride(Section.TileSize)
        local Back = L.New("Border")
        local Copied = Section.TileLike ~= nil and Step("copying the icon tile") and pcall(function()
            Back:SetBrush(Section.TileLike.Background)
            Back:SetBrushColor(Look.Color4(Section.TileLike.BrushColor))
        end)
        if not Copied then Back:SetBrushColor(UI.Colors.Clear) end
        local Inner = Back:SetContent(Block)
        pcall(function() Inner:SetHorizontalAlignment(2) Inner:SetVerticalAlignment(2) end)
        Content = Back
    else
        Box:SetWidthOverride(30)
    end
    local Slot = Box:SetContent(Content)
    pcall(function()
        if Tile then Slot:SetHorizontalAlignment(0) Slot:SetVerticalAlignment(0)
        else Slot:SetHorizontalAlignment(1) Slot:SetVerticalAlignment(2) end
    end)
    return Block, Box
end
local function Build(Panel, Page, Holder)
    local Row0, Label0 = SampleRow(Panel), SectionLabel(Panel)
    local function Field(Name, KindName)
        local Widget = Row0 and Try(function() return Row0[Name] end)
        if Kind(Widget, KindName) then return Widget end
    end
    if not Kind(Label0, "TextBlock") then Label0 = nil end
    local New = {
        P = Look.Palette(not Step("reading the game's colours")), Rows = {}, Buttons = {}, Cache = {}, Page = Page, Holder = Holder,
        TitleLike = Field("TitleText", "TextBlock"),
        MetaLike = Field("MetaText", "TextBlock"),
        GlyphLike = Field("LeadingGlyph", "TextBlock"),
        Surface = Field("surface", "Border") or Field("Surface", "Border"),
        TileLike = Field("LeadingTileBox", "Border"),
    }
    local Notes = { "copies the look of " .. Look.Describe(Row0) .. " and " .. Look.Describe(Label0) }
    if New.Surface and Step("reading the row background") then
        New.SurfaceColor = Try(function() return Look.Color4(New.Surface.BrushColor) end) or { R = 1, G = 1, B = 1, A = 1 }
        local Pad = Try(function() return Look.Margin4(New.Surface.Padding) end)
        if Pad and (Pad.Left + Pad.Top) > 0 then New.RowPadding = L.Margin(Pad.Left, Pad.Top, Pad.Right, Pad.Bottom) end
    else
        New.Surface = nil
        Notes[#Notes + 1] = "no row background to copy"
    end
    New.RowPadding = New.RowPadding or L.Margin(12, 8)
    local RootBox, LeadingBox = Field("RootBox", "SizeBox"), Field("LeadingBox", "SizeBox")
    if Step("reading the row sizes") then
        New.RowHeight = RootBox and Try(function() return RootBox.HeightOverride end)
        New.TileSize = LeadingBox and Try(function() return LeadingBox.WidthOverride end)
        New.TileGap = LeadingBox and Try(function() return Look.Margin4(LeadingBox.Slot.Padding).Right end)
    end
    if not New.RowHeight or New.RowHeight < 20 then New.RowHeight = 72 end
    if not New.TileSize or New.TileSize < 16 then New.TileSize = 40 end
    New.TileGap = New.TileGap or 12
    Notes[#Notes + 1] = string.format("rows %.0f high, icon tile %.0f (%s)", New.RowHeight, New.TileSize, Look.Describe(New.TileLike))
    local P = New.P
    local OldOuter = L.GetOuter()
    L.SetOuter(Holder:GetOuter())
    local Ok, Err = pcall(function()
        local Column = L.New("VerticalBox")
        local Head = L.New("HorizontalBox")
        L.AddToHBox(Head, NewText(Label0, 15, "FIND MACHINES", Label0 == nil and P.Dim or nil), true)
        New.Count = NewText(New.MetaLike, 13, "", P.Dim)
        L.AddToHBox(Head, New.Count, false)
        local HeadBox = L.New("SizeBox")
        HeadBox:SetHeightOverride(32)
        HeadBox:SetContent(Head)
        L.AddToVBox(Column, HeadBox, L.Margin(0, 0, 0, 8))
        local SearchRow = L.New("HorizontalBox")
        local _, SearchIcon = Glyph(New, Glyphs.Search, P.Dim)
        L.AddToHBox(SearchRow, SearchIcon, false)
        New.Edit = L.New("EditableText")
        if New.TitleLike and Step("copying the row fonts") then pcall(function() New.Edit:SetFont(New.TitleLike.Font) end) end
        if Step("colouring the search box") then pcall(function() New.Edit.WidgetStyle.ColorAndOpacity.SpecifiedColor = P.Text end) end
        pcall(function() New.Edit:SetHintText(FText("Search: rack, filter, switch, broken, free...")) end)
        pcall(function() New.Edit.ClearKeyboardFocusOnCommit = false end)
        L.AddToHBox(SearchRow, New.Edit, true)
        New.SearchBox = Surface(New, SearchRow, L.Margin(12, 8))
        New.SearchBox:SetVisibility(0)
        L.AddToVBox(Column, New.SearchBox, L.Margin(0, 0, 0, 8))
        for i = 1, MaxRows do
            local Row = { Cache = {} }
            local Line = L.New("HorizontalBox")
            local GlyphBox
            Row.Glyph, GlyphBox = Glyph(New, Glyphs.Device, P.Dim, true)
            L.AddToHBox(Line, GlyphBox, false, L.Margin(0, 0, New.TileGap, 0))
            local Main = L.New("VerticalBox")
            Row.Name = NewText(New.TitleLike, 15, "", nil)
            Row.Meta = NewText(New.MetaLike, 12, "", nil)
            pcall(function() Row.Name:SetClipping(1) Row.Meta:SetClipping(1) end)
            L.AddToVBox(Main, Row.Name)
            L.AddToVBox(Main, Row.Meta)
            L.AddToHBox(Line, Main, true)
            Row.Button = Button(New, "Add", 1)
            L.AddToHBox(Line, Row.Button.Widget, false, L.Margin(10, 0, 0, 0))
            Row.Root = Surface(New, Line)
            Row.Root:SetVisibility(0)
            Row.Outer = L.New("SizeBox")
            Row.Outer:SetHeightOverride(New.RowHeight)
            Row.Outer:SetContent(Row.Root)
            Row.Outer:SetVisibility(1)
            L.AddToVBox(Column, Row.Outer, L.Margin(0, 0, 0, 8))
            New.Rows[i] = Row
        end
        local Foot = L.New("HorizontalBox")
        New.PageText = NewText(New.MetaLike, 13, "", P.Dim)
        L.AddToHBox(Foot, New.PageText, true)
        New.Prev = Button(New, "Previous", 6)
        L.AddToHBox(Foot, New.Prev.Widget, false, L.Margin(8, 0, 0, 0))
        New.Next = Button(New, "Next", 6)
        L.AddToHBox(Foot, New.Next.Widget, false, L.Margin(6, 0, 0, 0))
        New.AddAll = Button(New, "Add all in range", 0)
        L.AddToHBox(Foot, New.AddAll.Widget, false, L.Margin(6, 0, 0, 0))
        L.AddToVBox(Column, Foot, L.Margin(0, 4, 0, 0))
        New.Root = L.New("Border", Unique("Section_"))
        New.Root:SetBrushColor(UI.Colors.Clear)
        New.Root:SetPadding(L.Margin(0, 4, 0, 20))
        New.Root:SetContent(Column)
        New.Root:SetVisibility(4)
        local Slot
        if Step("putting it first on the Machines page") then
            Slot = InsertFirst(Holder, New.Root)
        else
            Slot = Holder:AddChild(New.Root)
        end
        pcall(function() Slot:SetHorizontalAlignment(0) end)
        New.Address = New.Root:GetAddress()
    end)
    L.SetOuter(OldOuter)
    if not Ok then error(Err) end
    LogLimited("look", "bot search: " .. table.concat(Notes, "; "), 1)
    return New
end
local function Ensure(Panel)
    local Page, Holder, Why = MachinesPage(Panel)
    if Page == nil then error(Why) end
    local Mine = nil
    for i = Holder:GetChildrenCount() - 1, 0, -1 do
        local Child = Holder:GetChildAt(i)
        if Valid(Child) and string.find(Child:GetFName():ToString(), Prefix, 1, true) == 1 then
            if W and Child:GetAddress() == W.Address then Mine = Child else Child:RemoveFromParent() end
        end
    end
    if Mine == nil then
        if W then LogLimited("rebuilt", "bot search: the window rebuilt its Machines page; adding Find machines again", 3) end
        W = nil
        if Now() - State.BuildFailedAt < 5 then return end
        local Ok, New = pcall(Build, Panel, Page, Holder)
        StepsDone()
        if not Ok then
            State.BuildFailedAt = Now()
            LogLimited("build", "bot search: could not add Find machines to the window: " .. tostring(New), 3)
            return
        end
        W = New
        State.Query, State.SearchedAt = nil, -1000
        Log("bot search: Find machines added to the bot window's Machines tab")
    end
end
local function OnMachinesTab(Panel)
    local Active = Try(function() return Panel.SegmentViews:GetActiveWidget() end)
    return Valid(Active) and W ~= nil and Valid(W.Page) and Active:GetAddress() == W.Page:GetAddress()
end
local function Meta(Result)
    local Parts = {}
    if Result.Type ~= Result.Name then Parts[#Parts + 1] = Result.Type end
    for _, Word in ipairs(Result.Words) do if Word ~= "" then Parts[#Parts + 1] = Word end end
    if Result.Distance < math.huge then Parts[#Parts + 1] = string.format("%d m", math.floor(Result.Distance / 100 + 0.5)) end
    if Result.Assigned then Parts[#Parts + 1] = "on this station" end
    return table.concat(Parts, Look.CanUseGlyph() and "  \u{B7}  " or "  |  ")
end
local function Render(Assigned, Count)
    local P = W.P
    local _, Max = StationLimits(State.Station)
    local Results = State.Results
    local Total = #Results
    if State.First > Total then State.First = math.max(1, (math.ceil(Total / MaxRows) - 1) * MaxRows + 1) end
    local Hidden = (State.Hidden or 0) > 0 and string.format(",  %d on other stations", State.Hidden) or ""
    SetText(W.Count, W.Cache, "Count", string.format("%d found%s,  %d / %d here", Total, Hidden, Count, Max))
    for i, Row in ipairs(W.Rows) do
        local Result = Results[State.First + i - 1]
        if Result then
            local IsAssigned = Assigned[Result.Entry.Address] == true
            Result.Assigned = IsAssigned
            SetText(Row.Name, Row.Cache, "Name", Result.Name)
            SetText(Row.Meta, Row.Cache, "Meta", Meta(Result))
            SetColor(Row.Meta, Row.Cache, "MetaColor", (Result.Words[1] == "broken" and P.Off) or (#Result.Words > 0 and P.Warn) or P.Dim)
            if W.GlyphLike and Look.CanUseGlyph() then SetText(Row.Glyph, Row.Cache, "Glyph", utf8.char(Result.Glyph)) end
            SetColor(Row.Glyph, Row.Cache, "GlyphColor", IsAssigned and P.Accent or (Result.InRange and P.Text or P.Dim))
            if IsAssigned then SetButton(W, Row.Button, "Remove", 6, true)
            elseif not Result.InRange then SetButton(W, Row.Button, "Too far", 6, false)
            elseif Count >= Max then SetButton(W, Row.Button, "Full", 6, false)
            else SetButton(W, Row.Button, "Add", 1, true) end
            if W.Surface then
                local Color = Hovered(Row.Root) and Brighter(W.SurfaceColor, 1.35) or W.SurfaceColor
                if Row.Cache.Bg ~= Color then Row.Cache.Bg = Color pcall(function() Row.Root:SetBrushColor(Color) end) end
            end
            if Row.Cache.Shown ~= true then Row.Cache.Shown = true Row.Outer:SetVisibility(4) end
        elseif Row.Cache.Shown ~= false then
            Row.Cache.Shown = false
            Row.Outer:SetVisibility(1)
        end
    end
    local Last = math.min(State.First + MaxRows - 1, Total)
    SetText(W.PageText, W.Cache, "Page", Total == 0 and "Nothing matches" or string.format("%d-%d of %d", State.First, Last, Total))
    SetButton(W, W.Prev, "Previous", 6, State.First > 1)
    SetButton(W, W.Next, "Next", 6, Last < Total)
    local CanAdd = false
    if Count < Max then
        for _, Result in ipairs(Results) do if Result.InRange and not Result.Assigned then CanAdd = true break end end
    end
    SetButton(W, W.AddAll, "Add all in range", CanAdd and 0 or 6, CanAdd)
end
local function SetAssigned(Target, On)
    local PlayerController = DCT.GetPlayerController()
    if not PlayerController:IsValid() then return end
    PlayerController:ServerSetBotTarget(State.Station, Target, On)
    State.Pending[#State.Pending + 1] = { Target = Target, Want = On, At = Now() + 0.6 }
    State.SearchedAt = -1000
end
local function CheckPending(Assigned, Report)
    local Left = {}
    for _, Item in ipairs(State.Pending) do
        if Now() < Item.At then
            Left[#Left + 1] = Item
        elseif Valid(Item.Target) and (Assigned[Item.Target:GetAddress()] == true) ~= Item.Want then
            Report(false, Item.Want and "The station did not take " .. World.NameOf(Item.Target)
                .. ": too far, full, or not a machine its bots work on" or "Could not remove " .. World.NameOf(Item.Target))
        end
    end
    State.Pending = Left
end
function BS.Tick(Report)
    if W then W.Visible = false end
    if not BS.Enabled or not DCT.InGame() then return end
    local Panel = FindPanel()
    if Panel == nil or not PanelOpen(Panel) then
        State.Open = false
        return
    end
    if not State.Open then State.Open, State.First, State.SearchedAt = true, 1, -1000 end
    if not Valid(State.Station) then State.Station = NearestStation() end
    if not Valid(State.Station) then return end
    if State.NewStation then
        State.NewStation = false
        LogLimited("opened", "bot search: the game opened the bot window for " .. World.NameOf(State.Station), 2)
    end
    local Ok, Err = pcall(Ensure, Panel)
    if not Ok then LogLimited("ensure", "bot search: " .. tostring(Err), 3) return end
    if W == nil or not OnMachinesTab(Panel) then return end
    W.Visible = true
    pcall(LogStationMachines, State.Station)
    local Query = ""
    pcall(function() Query = W.Edit:GetText():ToString() end)
    if Query ~= State.Query then State.First = 1 end
    if Query ~= State.Query or Now() - State.SearchedAt > SearchSeconds then
        State.Query, State.SearchedAt = Query, Now()
        local OkSearch, Results = pcall(Search, Query)
        State.Results = OkSearch and Results or {}
        if not OkSearch then LogLimited("search", "bot search: " .. tostring(Results), 3) end
    end
    local Assigned, Count = AssignedSet(State.Station)
    CheckPending(Assigned, Report)
    local OkRender, RenderErr = pcall(Render, Assigned, Count)
    if not OkRender then LogLimited("render", "bot search: " .. tostring(RenderErr), 3) end
end
function BS.IsShown() return W ~= nil and W.Visible == true and Valid(W.Root) end
function BS.Click(Report)
    if not BS.IsShown() or not Valid(State.Station) then return false end
    if Hovered(W.AddAll.Widget) then
        if not W.AddAll.Enabled then return true end
        local Assigned, Count = AssignedSet(State.Station)
        local _, Max = StationLimits(State.Station)
        local Added = 0
        for _, Result in ipairs(State.Results) do
            if Count + Added >= Max then break end
            if Result.InRange and not Assigned[Result.Entry.Address] then
                SetAssigned(Result.Entry.Actor, true)
                Added = Added + 1
            end
        end
        Report(true, Added > 0 and string.format("Adding %d machine(s) to the station", Added) or "Nothing to add (all on the station, too far, or the station is full)")
        return true
    end
    if Hovered(W.Prev.Widget) then
        if W.Prev.Enabled then State.First = math.max(1, State.First - MaxRows) end
        return true
    end
    if Hovered(W.Next.Widget) then
        if W.Next.Enabled then State.First = State.First + MaxRows end
        return true
    end
    for i, Row in ipairs(W.Rows) do
        local Result = State.Results[State.First + i - 1]
        if Result and Hovered(Row.Root) then
            if not Result.Assigned and not Result.InRange then
                Report(false, Result.Name .. " is too far from this station")
            elseif not Result.Assigned and not Row.Button.Enabled then
                Report(false, "This station is full")
            else
                SetAssigned(Result.Entry.Actor, not Result.Assigned)
                Report(true, (Result.Assigned and "Removing " or "Adding ") .. Result.Name)
            end
            return true
        end
    end
    return Hovered(W.Root)
end
function BS.Destroy()
    if W and Valid(W.Root) then pcall(function() W.Root:RemoveFromParent() end) end
    W = nil
end
function BS.OnWorldChanged()
    W = nil
    Serviceable = {}
    State.Station, State.Results, State.Pending, State.Open = nil, {}, {}, false
end
return BS
