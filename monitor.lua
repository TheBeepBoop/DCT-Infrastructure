local DCT = require("DCTHelpers")
local UI = require("DCTWidgets")
local World = require("world")
local View = require("infraview")
local M = {}
local L = UI.Lib
local C = UI.Colors
M.Modes = { "Off", "Ops", "Infrastructure", "Rotate" }
M.Mode = "Off"
M.RotateSeconds = 20
M.Filters = { "All", "Power", "Cooling", "Water", "Network", "Racks" }
M.FilterKinds = { Power = 0, Cooling = 1, Water = 3, Network = 2 }
M.Chains = { { Label = "Power", Field = "PowerSource" }, { Label = "Cooling", Field = "CoolingSource" }, { Label = "Network", Field = "DataSource" } }
M.Pick = { Filter = 1, Index = 1, Chain = 1 }
M.Selected = nil
local Prefix, WrapPrefix = "DCTMonitor_", "DCTMonitorWrap_"
local HistorySize, SampleSeconds, RefreshSeconds = View.HistorySize, 10, 3
local Series = View.Series
local History = { Power = {}, Cooling = {}, Water = {}, Network = {} }
local TV = nil
local Timers = { Sample = -1000, Refresh = -1000, RotateStart = 0, Attach = -1000 }
local Reattaches = 0
M.TabKeys = {}
M.TabKeyLabel = nil
M.LookDistance = 3000
local LastTotals = nil
local TVColors = setmetatable({ Track = C.TabOff }, { __index = C })
local function Log(Message) print("[DCT_TVAndBotStation] " .. tostring(Message) .. "\n") end
local function Now() return os.clock() end
local function Valid(Object) return Object ~= nil and Object:IsValid() end
local Percent, Num = View.Percent, View.Num
local function LoadColor(Load) return View.LoadColor(C, Load) end
local function Push(Name, Value)
    local List = History[Name]
    List[#List + 1] = Value or 0
    if #List > HistorySize then table.remove(List, 1) end
end
local function Sample(Totals)
    Push("Power", Percent(Totals.Power.Demand, Totals.Power.Capacity))
    Push("Cooling", Percent(Totals.Cooling.Demand, Totals.Cooling.Capacity))
    Push("Water", Percent(Totals.Water.Demand, Totals.Water.Capacity))
    Push("Network", Percent(Totals.Network.Demand, Totals.Network.Capacity))
end
local function FindScreen()
    for _, ClassName in ipairs({ "BP_DCT_OpsScreen_C", "DCTOpsScreen" }) do
        for _, Screen in ipairs(FindAllOf(ClassName) or {}) do
            if Valid(Screen) then return Screen end
        end
    end
    return nil
end
local function ScreenWidget(Screen)
    local Ok, Widget = pcall(function() return Screen.Display:GetUserWidgetObject() end)
    if Ok and Valid(Widget) then return Widget end
    Ok, Widget = pcall(function() return Screen.Display:GetWidget() end)
    if Ok and Valid(Widget) then return Widget end
    return nil
end
local function Container(Root)
    if Root:IsA(L.GetClass("CanvasPanel")) or Root:IsA(L.GetClass("Overlay")) then return Root end
    local Content = Root:GetContent()
    if Valid(Content) and string.find(Content:GetFName():ToString(), WrapPrefix, 1, true) == 1 then return Content end
    local Wrap = L.New("Overlay", WrapPrefix .. tostring(os.time()))
    Root:SetContent(Wrap)
    if Valid(Content) then
        local Slot = Wrap:AddChildToOverlay(Content)
        Slot:SetHorizontalAlignment(0)
        Slot:SetVerticalAlignment(0)
    end
    return Wrap
end
local function RemoveOurs(Panel)
    local Stale = {}
    for i = 0, Panel:GetChildrenCount() - 1 do
        local Child = Panel:GetChildAt(i)
        if Valid(Child) and string.find(Child:GetFName():ToString(), Prefix, 1, true) == 1 then Stale[#Stale + 1] = Child end
    end
    for _, Child in ipairs(Stale) do Child:RemoveFromParent() end
end
local function RemoveLeftovers()
    local Screen = FindScreen()
    local Widget = Screen and ScreenWidget(Screen)
    local Ok, Root = pcall(function() return Widget.WidgetTree.RootWidget end)
    if not (Ok and Valid(Root)) then return false end
    local Panel = Root
    if not (Root:IsA(L.GetClass("CanvasPanel")) or Root:IsA(L.GetClass("Overlay"))) then
        local OkContent, Content = pcall(function() return Root:GetContent() end)
        if not (OkContent and Valid(Content) and string.find(Content:GetFName():ToString(), WrapPrefix, 1, true) == 1) then return true end
        Panel = Content
    end
    RemoveOurs(Panel)
    pcall(function() Screen.Display:RequestRedraw() end)
    return true
end
local function Place(Panel, Child, Where, ZOrder)
    local Top = 14 * TV.Scale
    if Panel:IsA(L.GetClass("CanvasPanel")) then
        local Slot = Panel:AddChildToCanvas(Child)
        if Where == "fill" then
            Slot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 1.0 } })
            Slot:SetOffsets({ Left = 0.0, Top = 0.0, Right = 0.0, Bottom = 0.0 })
        else
            Slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.0 }, Maximum = { X = 0.5, Y = 0.0 } })
            Slot:SetAlignment({ X = 0.5, Y = 0.0 })
            Slot:SetAutoSize(true)
            Slot:SetPosition({ X = 0.0, Y = Top })
        end
        Slot:SetZOrder(ZOrder)
    else
        local Slot = Panel:AddChildToOverlay(Child)
        if Where == "fill" then
            Slot:SetHorizontalAlignment(0)
            Slot:SetVerticalAlignment(0)
        else
            Slot:SetHorizontalAlignment(2)
            Slot:SetVerticalAlignment(1)
            Slot:SetPadding(L.Margin(0, Top, 0, 0))
        end
    end
end
local function Text(Value, Size, Bold, Color) return View.Text(TV, Value, Size, Bold, Color) end
local function Sized(Child, Width, Height) return View.Sized(TV, Child, Width, Height) end
local function Pad(L_, T_, R_, B_) return View.Pad(TV, L_, T_, R_, B_) end
local function SectionTitle(Box, Label) return View.SectionTitle(TV, Box, Label) end
local SetText, SetTint = View.SetText, View.SetTint
local function MakeTable(Box, Count)
    local Rows = {}
    for i = 1, Count do
        local Row = { Cache = {} }
        local Line = L.New("HorizontalBox")
        Row.Name, Row.NameTint = Text("", 19, false, C.Text)
        L.AddToHBox(Line, Row.NameTint, true)
        Row.Ports, Row.PortsTint = Text("", 17, false, C.Dim)
        L.AddToHBox(Line, Sized(Row.PortsTint, 110), false)
        Row.Load, Row.LoadTint = Text("", 19, true, C.On)
        L.AddToHBox(Line, Sized(Row.LoadTint, 80), false)
        L.AddToVBox(Box, Line, Pad(0, 0, 0, 4))
        Rows[i] = Row
    end
    return Rows
end
local function MakeStrip()
    local Row = L.New("HorizontalBox")
    TV.Tabs = {}
    for i, Name in ipairs({ "OPS", "INFRASTRUCTURE" }) do
        local _, Tint = Text(Name, 18, true, C.Dim)
        local Box = L.Filled(Tint, C.TabOff, Pad(14, 6))
        L.AddToHBox(Row, Box, false, Pad(0, 0, 6, 0))
        TV.Tabs[i] = { Box = Box, Tint = Tint }
    end
    local HintTint
    TV.StripHint, HintTint = Text("", 15, false, C.Dim)
    L.AddToHBox(Row, HintTint, false, Pad(8, 0, 6, 0))
    local Strip = L.New("Border", Prefix .. "Tabs_" .. tostring(os.time()) .. "_" .. tostring(math.random(1000, 9999)))
    Strip:SetBrushColor({ R = 0.0, G = 0.0, B = 0.0, A = 0.6 })
    Strip:SetPadding(Pad(6))
    Strip:SetContent(Row)
    Strip:SetVisibility(3)
    return Strip
end
local function BuildView(Screen, Widget)
    local Tree = Widget.WidgetTree
    local Root = Tree and Tree.RootWidget
    if not Valid(Root) then return nil, "the TV's widget has no root" end
    local Width = 1920
    if not Root:IsA(L.GetClass("ScaleBox")) then
        pcall(function() local Size = Screen.Display:GetDrawSize() if Size.X > 0 then Width = Size.X end end)
    end
    TV = { Screen = Screen, Widget = Widget, Tree = Tree, Scale = Width / 1920, Cards = {}, Graphs = {}, BusyCache = {}, DetailCache = {},
        C = TVColors, Panel = function(Child, Padding) return L.Filled(Child, C.Header, Padding) end }
    local OldOuter = L.GetOuter()
    L.SetOuter(Tree)
    local Ok, Err = pcall(function()
        TV.Container = Container(Root)
        RemoveOurs(TV.Container)
        local Main = L.New("VerticalBox")
        local Head = L.New("HorizontalBox")
        local _, Title = Text("INFRASTRUCTURE", 42, true, C.Accent)
        L.AddToHBox(Head, Title, true)
        TV.Clock, TV.ClockTint = Text("", 22, false, C.Dim)
        L.AddToHBox(Head, TV.ClockTint, false)
        L.AddToVBox(Main, Head, Pad(0, 0, 0, 16))
        View.MakeCards(TV, Main)
        local Middle = L.New("HorizontalBox")
        local HistoryBox = L.New("VerticalBox")
        SectionTitle(HistoryBox, "HISTORY  -  last 10 minutes, % of capacity used")
        View.MakeGraphs(TV, HistoryBox)
        L.AddToHBox(Middle, L.Filled(HistoryBox, C.Header, Pad(16, 14)), true, Pad(0, 0, 14, 0))
        local BusyBox = L.New("VerticalBox")
        TV.BusyTitle = SectionTitle(BusyBox, "BUSIEST DEVICES")
        TV.Busy = MakeTable(BusyBox, 8)
        L.AddToHBox(Middle, L.Filled(BusyBox, C.Header, Pad(16, 14)), true)
        L.AddToVBox(Main, Middle, Pad(0, 0, 0, 20))
        local Bottom = L.New("HorizontalBox")
        local AlertBox = L.New("VerticalBox")
        SectionTitle(AlertBox, "PROBLEMS")
        TV.Alerts = View.MakeLines(TV, AlertBox, 7)
        L.AddToHBox(Bottom, L.Filled(AlertBox, C.Header, Pad(16, 14)), true, Pad(0, 0, 14, 0))
        local DetailBox = L.New("VerticalBox")
        TV.DetailTitle = SectionTitle(DetailBox, "SELECTED")
        TV.Detail = View.MakeLines(TV, DetailBox, 9)
        L.AddToHBox(Bottom, L.Filled(DetailBox, C.Header, Pad(16, 14)), true)
        L.AddToVBox(Main, Bottom)
        TV.Root = L.New("Border", Prefix .. tostring(os.time()) .. "_" .. tostring(math.random(1000, 9999)))
        TV.Root:SetBrushColor({ R = 0.012, G = 0.015, B = 0.024, A = 1.0 })
        TV.Root:SetPadding(Pad(32, 26))
        TV.Root:SetContent(Main)
        TV.Root:SetVisibility(1)
        Place(TV.Container, TV.Root, "fill", 1000)
        TV.Strip = MakeStrip()
        Place(TV.Container, TV.Strip, "top", 1001)
    end)
    L.SetOuter(OldOuter)
    if not Ok then
        TV = nil
        return nil, tostring(Err)
    end
    return TV
end
local function TVList(Machines)
    return M.Cached("TVList", 2.5, function() return World.BusiestDevices(Machines, nil, nil) end) or {}
end
local function FillBusy(Machines)
    local Rows = TVList(Machines)
    local Count = #TV.Busy
    local Cursor = nil
    if Valid(M.Selected) then
        local Address = M.Selected:GetAddress()
        for i, Item in ipairs(Rows) do
            if Item.Entry.Address == Address then Cursor = i break end
        end
    end
    TV.Cursor = Cursor
    local First = 1
    if Cursor and Cursor > Count - 1 then First = math.min(Cursor - Count + 2, #Rows - Count + 1) end
    First = math.max(1, First)
    local Title = "BUSIEST DEVICES"
    if #Rows > Count then Title = Title .. string.format("   %d-%d of %d", First, math.min(First + Count - 1, #Rows), #Rows) end
    SetText(TV.BusyTitle, TV.BusyCache, "Title", Title)
    for i, Row in ipairs(TV.Busy) do
        local Index = First + i - 1
        local Item = Rows[Index]
        if Item then
            local S = Item.Stats
            local Picked = Index == Cursor
            SetText(Row.Name, Row.Cache, "Name", (Picked and "> " or "") .. World.Name(Item.Entry) .. "  (" .. (World.KindNames[S.Kind] or "?") .. ")")
            local Ports = ""
            if S.IsDistributor and S.MaxConnections and S.MaxConnections > 0 then
                Ports = string.format("%d/%d ports", S.Plugged or 0, S.MaxConnections)
            end
            SetText(Row.Ports, Row.Cache, "Ports", Ports)
            SetText(Row.Load, Row.Cache, "Load", string.format("%d%%", math.floor(S.Load * 100 + 0.5)))
            SetTint(Row.LoadTint, Row.Cache, "Color", LoadColor(S.Load))
            SetTint(Row.NameTint, Row.Cache, "NameColor", Picked and C.Accent or (S.Overloaded and C.Off or C.Text))
        else
            SetText(Row.Name, Row.Cache, "Name", (i == 1 and #Rows == 0) and "No devices under load" or "")
            SetText(Row.Ports, Row.Cache, "Ports", "")
            SetText(Row.Load, Row.Cache, "Load", "")
        end
    end
end
local function FillAlerts(Machines)
    View.FillLines(TV, TV.Alerts, View.AlertItems(TV.C, World.Alerts(Machines), #TV.Alerts))
end
function M.DetailLines(Actor, ChainField) return View.DetailLines(C, Actor, ChainField) end
local function FillDetail()
    View.FillLines(TV, TV.Detail, M.DetailLines(M.Selected, M.Chains[M.Pick.Chain].Field))
end
function M.PickList()
    local Filter = M.Filters[M.Pick.Filter]
    local Machines = World.Machines()
    if Filter == "Racks" then
        local Racks = {}
        for _, Entry in ipairs(Machines) do if Entry.IsRack and Valid(Entry.Actor) then Racks[#Racks + 1] = Entry end end
        table.sort(Racks, function(A, B) return World.Name(A) < World.Name(B) end)
        return Racks
    end
    local Rows = World.DeviceList(Machines, M.FilterKinds[Filter] and Filter or nil)
    local List = {}
    for i, Row in ipairs(Rows) do List[i] = Row.Entry end
    return List
end
function M.Select(Actor) M.Selected = Actor end
local Cached = {}
function M.Cached(Key, MaxAge, Fn)
    local Entry = Cached[Key]
    if Entry == nil or Now() - Entry.At > MaxAge then
        local Ok, Value = pcall(Fn)
        Entry = { At = Now(), Value = Ok and Value or nil }
        Cached[Key] = Entry
    end
    return Entry.Value
end
function M.ForgetCached() Cached = {} end
function M.MenuTotals() return M.Cached("Totals", 2, function() return World.Totals(World.Machines(5)) end) end
function M.MenuAlerts() return M.Cached("Alerts", 2, function() return World.Alerts(World.Machines(5)) end) or {} end
function M.MenuPickList() return M.Cached("Pick" .. M.Pick.Filter, 3, M.PickList) or {} end
function M.GoTo()
    if not DCT.IsHost() then return false, "Only the host can teleport" end
    if not Valid(M.Selected) then return false, "Pick a device first" end
    local Pawn = DCT.GetPawn()
    if Pawn == nil then return false, "No character" end
    local Target, Here = M.Selected:K2_GetActorLocation(), Pawn:K2_GetActorLocation()
    local DX, DY = Here.X - Target.X, Here.Y - Target.Y
    local Length = math.sqrt(DX * DX + DY * DY)
    if Length < 1 then DX, DY, Length = 1, 0, 1 end
    local Spot = { X = Target.X + DX / Length * 160, Y = Target.Y + DY / Length * 160, Z = Here.Z }
    local Yaw = math.deg(math.atan(-DY, -DX))
    local Moved = Pawn:K2_TeleportTo(Spot, { Pitch = 0.0, Yaw = Yaw, Roll = 0.0 })
    pcall(function() DCT.GetPlayerController():SetControlRotation({ Pitch = 0.0, Yaw = Yaw, Roll = 0.0 }) end)
    if Moved == false then return false, "Teleport blocked (something is in the way)" end
    return true, "Teleported to " .. World.NameOf(M.Selected)
end
local function WantInfrastructure()
    if M.Mode == "Ops" then return false end
    if M.Mode == "Infrastructure" then return true end
    local Phase = math.floor((Now() - Timers.RotateStart) / M.RotateSeconds)
    return Phase % 2 == 1
end
local function Attached()
    return TV ~= nil and Valid(TV.Root) and Valid(TV.Widget) and Valid(TV.Screen)
end
local function StillOnScreen()
    local Current = ScreenWidget(TV.Screen)
    if Current == nil or Current:GetAddress() ~= TV.Widget:GetAddress() then return false end
    local Top = TV.Root
    for _ = 1, 32 do
        local Parent = Top:GetParent()
        if not Valid(Parent) then break end
        Top = Parent
    end
    local RootNow = TV.Widget.WidgetTree.RootWidget
    return Valid(RootNow) and Top:GetAddress() == RootNow:GetAddress()
end
local function Repaint()
    pcall(function() TV.Screen.Display:RequestRedraw() end)
end
local function Describe(Object)
    if not Valid(Object) then return "none" end
    local Ok, Name = pcall(function() return Object:GetClass():GetFName():ToString() .. ":" .. Object:GetFName():ToString() end)
    return Ok and Name or "?"
end
local function UpdateStrip()
    local Showing = TV.Visibility == 3
    for i, Tab in ipairs(TV.Tabs) do
        local Active = (i == 2) == Showing
        if Tab.Active ~= Active then
            Tab.Active = Active
            Tab.Box:SetBrushColor(Active and C.TabOn or C.TabOff)
            Tab.Tint:SetContentColorAndOpacity(Active and C.Text or C.Dim)
        end
    end
    local Hint = "[" .. (M.TabKeyLabel or "Ctrl+T") .. "] switch" .. (M.Mode == "Rotate" and "   (auto)" or "")
    SetText(TV.StripHint, TV.DetailCache, "StripHint", Hint)
    SetText(TV.DetailTitle, TV.DetailCache, "Title", Valid(M.Selected) and "SELECTED   (Up / Down while looking here picks another)"
        or "SELECTED   -  look at the screen and press Up / Down to pick a device")
end
local function ApplyView()
    local Show = WantInfrastructure()
    local Visibility = Show and 3 or 1
    local Changed = TV.Visibility ~= Visibility
    if Changed then
        TV.Visibility = Visibility
        TV.Root:SetVisibility(Visibility)
        if Show then Timers.Refresh = -1000 end
    end
    UpdateStrip()
    if Changed then Repaint() end
    return Show
end
local function RefreshNow(Machines)
    Timers.Refresh = Now()
    local Ok, Err = pcall(function()
        local Totals = World.Totals(Machines)
        LastTotals = Totals
        View.FillCards(TV, Totals, Machines)
        View.FillGraphs(TV, History)
        FillBusy(Machines)
        FillAlerts(Machines)
        FillDetail()
        UpdateStrip()
    end)
    if not Ok then Log("wall TV update failed: " .. tostring(Err)) end
    Repaint()
end
function M.SetMode(Mode)
    M.Mode = Mode
    Timers.RotateStart = Now()
    Timers.Refresh = -1000
    if Mode == "Off" then
        M.Destroy()
        Timers.Attach, Timers.Cleaned = -1000, false
    elseif Attached() then
        local Ok, Err = pcall(ApplyView)
        if not Ok then Log("wall TV switch failed: " .. tostring(Err)) end
    end
    local Text = ({ Off = "Wall TV: the game's own screen only", Ops = "Wall TV: game's Ops view (tab strip shown)",
        Infrastructure = "Wall TV: Infrastructure view",
        Rotate = string.format("Wall TV: switching views every %d s", M.RotateSeconds) })[Mode]
    return true, Text
end
function M.CycleMode()
    local Index = 1
    for i, Mode in ipairs(M.Modes) do if Mode == M.Mode then Index = i end end
    return M.SetMode(M.Modes[Index % #M.Modes + 1])
end
function M.LookingAtTV()
    if not Attached() then return false, "the TV view is not set up" end
    local Why = "?"
    local Ok, Result = pcall(function()
        local Camera = DCT.GetPlayerController().PlayerCameraManager
        local From, Rotation = Camera:GetCameraLocation(), Camera:GetCameraRotation()
        local Display = TV.Screen.Display
        local To = Display:K2_GetComponentLocation()
        local DX, DY, DZ = To.X - From.X, To.Y - From.Y, To.Z - From.Z
        local Distance = math.sqrt(DX * DX + DY * DY + DZ * DZ)
        if Distance < 1 or Distance > M.LookDistance then
            Why = string.format("%.0f m away, more than %.0f m", Distance / 100, M.LookDistance / 100)
            return false
        end
        local Pitch, Yaw = math.rad(Rotation.Pitch), math.rad(Rotation.Yaw)
        local FX, FY, FZ = math.cos(Pitch) * math.cos(Yaw), math.cos(Pitch) * math.sin(Yaw), math.sin(Pitch)
        local Cos = (FX * DX + FY * DY + FZ * DZ) / Distance
        local Size, Scale = Display:GetDrawSize(), Display:K2_GetComponentScale()
        local Half = math.max(Size.X * math.abs(Scale.Y), Size.Y * math.abs(Scale.Z)) * 0.5
        local Allowed = math.atan(math.max(Half * 0.8, 40) / Distance)
        Why = string.format("%.1f m away, %.0f deg off its centre, %.0f deg allowed", Distance / 100,
            math.deg(math.acos(math.max(-1, math.min(1, Cos)))), math.deg(Allowed))
        return Cos >= math.cos(Allowed)
    end)
    if not Ok then Why = tostring(Result) end
    return Ok and Result == true, Why
end
local ClickLogs = 0
function M.TabPressed()
    local Looking, Why = M.LookingAtTV()
    if not Looking then
        ClickLogs = ClickLogs + 1
        if ClickLogs <= 20 then Log("TV tab key: not looking at the wall TV (" .. tostring(Why) .. ")") end
        return nil
    end
    Log("TV tab key while looking at the TV (" .. tostring(Why) .. ")")
    return M.SetMode(TV.Visibility == 3 and "Ops" or "Infrastructure")
end
function M.StepTV(Delta)
    if not Attached() or TV.Visibility ~= 3 or not M.LookingAtTV() then return false end
    local Machines = World.Machines(5)
    local Rows = TVList(Machines)
    if #Rows == 0 then return true end
    local Cursor
    if TV.Cursor == nil or not Valid(M.Selected) then Cursor = Delta > 0 and 1 or #Rows
    else Cursor = ((TV.Cursor - 1 + Delta) % #Rows) + 1 end
    M.Select(Rows[Cursor].Entry.Actor)
    RefreshNow(Machines)
    return true
end
local KeyLabels = { MIDDLE_MOUSE_BUTTON = "Middle click", XBUTTON_ONE = "Mouse 4", XBUTTON_TWO = "Mouse 5" }
function M.Init(Config)
    if type(Config.MonitorMode) == "string" then
        for _, Mode in ipairs(M.Modes) do if string.lower(Mode) == string.lower(Config.MonitorMode) then M.Mode = Mode end end
    end
    if tonumber(Config.MonitorRotateSeconds) then M.RotateSeconds = math.max(5, tonumber(Config.MonitorRotateSeconds)) end
    if type(Config.MonitorTabKeys) == "table" then M.TabKeys = Config.MonitorTabKeys end
    if #M.TabKeys > 0 then
        local First = tostring(M.TabKeys[1])
        M.TabKeyLabel = KeyLabels[string.upper(First)] or First
    end
    Timers.RotateStart = Now()
end
function M.Destroy()
    if TV then
        for _, Widget in ipairs({ TV.Root, TV.Strip }) do
            if Valid(Widget) then pcall(function() Widget:RemoveFromParent() end) end
        end
    end
    TV = nil
end
function M.Totals() return LastTotals end
function M.History() return History end
function M.Tick()
    if not DCT.InGame() then return end
    local Machines = World.Machines(5)
    if Now() - Timers.Sample >= SampleSeconds then
        Timers.Sample = Now()
        local Ok, Totals = pcall(World.Totals, Machines)
        if Ok then LastTotals = Totals Sample(Totals) end
    end
    if M.Mode == "Off" then
        if TV ~= nil then M.Destroy() end
        if not Timers.Cleaned and Now() - Timers.Attach >= 10 then
            Timers.Attach = Now()
            local Ok, Done = pcall(RemoveLeftovers)
            Timers.Cleaned = Ok and Done == true
        end
        return
    end
    if Attached() then
        local Ok, OnScreen = pcall(StillOnScreen)
        if not (Ok and OnScreen) then
            Reattaches = Reattaches + 1
            if Reattaches <= 5 then
                Log("the wall TV rebuilt its screen; adding the Infrastructure view again")
                Timers.Attach = -1000
            end
            M.Destroy()
        end
    end
    if not Attached() then
        if Now() - Timers.Attach < 10 then return end
        Timers.Attach = Now()
        local Screen = FindScreen()
        local Widget = Screen and ScreenWidget(Screen)
        if Widget == nil then return end
        local Ok, Err = BuildView(Screen, Widget)
        if not Ok then Log("wall TV view failed: " .. tostring(Err)) return end
        Log("Infrastructure view added to the wall TV")
        Timers.Refresh = -1000
    end
    local Show = ApplyView()
    if not Show then return end
    if M.Mode == "Rotate" then
        local Left = M.RotateSeconds - ((Now() - Timers.RotateStart) % M.RotateSeconds)
        SetText(TV.Clock, TV.DetailCache, "Clock", string.format("Ops view in %d s", math.floor(Left + 0.5)))
        Repaint()
    else
        SetText(TV.Clock, TV.DetailCache, "Clock", "live")
    end
    if Now() - Timers.Refresh < RefreshSeconds then return end
    RefreshNow(Machines)
end
function M.OnWorldChanged()
    TV = nil
    Timers.Cleaned = false
    M.Selected = nil
    LastTotals = nil
    Reattaches = 0
    for _, Name in ipairs(Series) do History[Name] = {} end
    Timers.Sample, Timers.Refresh, Timers.Attach = -1000, -1000, -1000
    World.Forget()
    M.ForgetCached()
end
return M
