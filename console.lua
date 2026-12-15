local DCT = require("DCTHelpers")
local UI = require("DCTWidgets")
local World = require("world")
local View = require("infraview")
local Monitor = require("monitor")
local K = { Enabled = true }
local L = UI.Lib
local Prefix = "DCTConsoleInfra_"
local Label = "Infrastructure"
local Subtitle = "Power, cooling, water and network, live"
local Glyph = utf8.char(0xE335)
local RowsPerPage, ProblemRows, DetailRows = 10, 8, 12
local RefreshSeconds = 2
local S = {}
local HudRef = nil
local Described = false
local LogCounts = {}
local Counter = 0
local function Log(Message) print("[DCT_TVAndBotStation] " .. tostring(Message) .. "\n") end
local function LogLimited(Key, Message, Max)
    LogCounts[Key] = (LogCounts[Key] or 0) + 1
    if LogCounts[Key] <= (Max or 3) then Log(Message) end
end
local function Now() return os.clock() end
local function Valid(Object) return Object ~= nil and Object:IsValid() end
local function Try(Fn) local Ok, Value = pcall(Fn) if Ok then return Value end return nil end
local function Hovered(Widget) return Try(function() return Widget:IsHovered() end) == true end
local function Reset()
    S = { Console = nil, Item = nil, Page = nil, Active = false, Saved = nil, First = 1, Refresh = -1000, BuildFailedAt = -1000, Shown = false }
end
Reset()
local function Unique(Tag)
    Counter = Counter + 1
    return string.format("%s%s%d_%d", Prefix, Tag, os.time() % 100000, Counter)
end
local function List(Array)
    local Out = {}
    if Array == nil then return Out end
    pcall(function() Array:ForEach(function(_, Element) Out[#Out + 1] = Element:get() end) end)
    return Out
end
local function Describe(Object)
    if not Valid(Object) then return "none" end
    return Try(function() return Object:GetClass():GetFName():ToString() .. ":" .. Object:GetFName():ToString() end) or "?"
end
local function Color4(X) return { R = X.R, G = X.G, B = X.B, A = X.A } end
local function ColorText(X) return string.format("(%.2f %.2f %.2f %.2f)", X.R, X.G, X.B, X.A) end
local function Margin4(P) return { Left = P.Left, Top = P.Top, Right = P.Right, Bottom = P.Bottom } end
local function SlotPadding(Widget) return Try(function() return Margin4(Widget.Slot.Padding) end) end
local function TextOf(Block) return Try(function() return Block:GetText():ToString() end) end
local function CopySlot(To, From)
    if To == nil or From == nil then return end
    pcall(function() To:SetPadding(Margin4(From.Padding)) end)
    pcall(function() To:SetHorizontalAlignment(From.HorizontalAlignment) end)
    pcall(function() To:SetVerticalAlignment(From.VerticalAlignment) end)
end
local function CopyFont(To, From, FallbackSize)
    local Ok = pcall(function()
        local Src, Dst = From.Font, To.Font
        Dst.FontObject = Src.FontObject
        Dst.TypefaceFontName = Src.TypefaceFontName
        Dst.Size = Src.Size
        Dst.LetterSpacing = Src.LetterSpacing
    end)
    if not Ok then L.StyleText(To, FallbackSize, false) end
    return Ok
end
local function CopyColor(To, From)
    return pcall(function()
        local Src = From.ColorAndOpacity
        To:SetColorAndOpacity({ SpecifiedColor = Color4(Src.SpecifiedColor), ColorUseRule = Src.ColorUseRule })
    end)
end
local function Palette(Plain)
    local P = setmetatable({}, { __index = UI.Colors })
    local Style = not Plain and StaticFindObject("/Game/DCT/UI/DA_DCT_UIStyle.DA_DCT_UIStyle") or nil
    if Valid(Style) then
        for Ours, Theirs in pairs({ Text = "Text", Dim = "TextSubtle", Accent = "Accent", On = "Success", Warn = "Warning", Off = "Danger" }) do
            local Value = Try(function() return Color4(Style[Theirs]) end)
            if Value and Value.A > 0 then P[Ours] = Value end
        end
    end
    local T, A = P.Text, P.Accent
    P.Clear = UI.Colors.Clear
    P.Track = { R = T.R, G = T.G, B = T.B, A = 0.10 }
    P.Hover = { R = T.R, G = T.G, B = T.B, A = 0.06 }
    P.ChipOff = { R = T.R, G = T.G, B = T.B, A = 0.08 }
    P.ChipHover = { R = T.R, G = T.G, B = T.B, A = 0.14 }
    P.Select = { R = A.R, G = A.G, B = A.B, A = 0.24 }
    return P
end
local function GetHud()
    if Valid(HudRef) then return HudRef end
    HudRef = nil
    local PlayerController = DCT.GetPlayerController()
    if not Valid(PlayerController) then return nil end
    local Hud = Try(function() return PlayerController:GetHUD() end)
    if not Valid(Hud) then Hud = Try(function() return PlayerController.MyHUD end) end
    if Valid(Hud) then HudRef = Hud end
    return HudRef
end
local function FindConsole()
    local Hud = GetHud()
    if Hud == nil then return nil, nil end
    local Console = Try(function() return Hud.AgentConsoleWidget end)
    if not Valid(Console) then return nil, nil end
    local Open = Try(function() return Hud:IsAgentConsoleOpen() end)
    if type(Open) ~= "boolean" then Open = Try(function() return Console:IsInViewport() end) end
    if Open == true then return Console, Console end
    return nil, Console
end
local function RailInfo(Console)
    local Rail = Console.Rail
    if not Valid(Rail) then return nil, "the console has no nav rail" end
    local Info = { Rail = Rail, Items = List(Rail.Items) }
    for i = #Info.Items, 1, -1 do
        local Item = Info.Items[i]
        if Valid(Item) and Item:GetVisibility() ~= 1 then
            Info.Last = Info.Last or Item
            local Selected = Try(function() return Item.Button:IsSelected() end)
            if Selected == true then Info.Selected = Info.Selected or Item
            elseif Selected == false then Info.Plain = Info.Plain or Item end
        end
    end
    if Info.Last == nil then return nil, "the nav rail has no items" end
    Info.Plain = Info.Plain or Info.Last
    Info.Group = Info.Last:GetParent()
    if not (Valid(Info.Group) and Info.Group:IsA(L.GetClass("VerticalBox"))) then
        return nil, "the nav rail's items are not in a vertical box (" .. Describe(Info.Group) .. ")"
    end
    return Info
end
local function Prefixed(Panel, Tag)
    local Found = {}
    local Count = Try(function() return Panel:GetChildrenCount() end) or 0
    for i = 0, Count - 1 do
        local Child = Panel:GetChildAt(i)
        if Valid(Child) and string.find(Child:GetFName():ToString(), Prefix .. Tag, 1, true) == 1 then Found[#Found + 1] = Child end
    end
    return Found
end
local function DescribeTree(Widget, Depth, MaxDepth, Lines)
    if #Lines >= (Lines.Max or 70) or not Valid(Widget) then return end
    local Parts = { string.rep("  ", Depth) .. Describe(Widget) }
    local function Add(Key, Fn) local Value = Try(Fn) if Value ~= nil then Parts[#Parts + 1] = Key .. "=" .. tostring(Value) end end
    Add("vis", function() return Widget:GetVisibility() end)
    Add("size", function() local D = Widget:GetDesiredSize() return string.format("%.0fx%.0f", D.X, D.Y) end)
    Add("pad", function() local P = Widget.Slot.Padding return string.format("%.0f,%.0f,%.0f,%.0f", P.Left, P.Top, P.Right, P.Bottom) end)
    Add("align", function() return Widget.Slot.HorizontalAlignment .. "/" .. Widget.Slot.VerticalAlignment end)
    Add("font", function() local F = Widget.Font return F.TypefaceFontName:ToString() .. "@" .. F.Size end)
    Add("text", function() local T = Widget:GetText():ToString() if #T > 28 then T = T:sub(1, 28) .. ".." end return "'" .. T .. "'" end)
    Add("color", function() local C = Widget.ColorAndOpacity return ColorText(C.SpecifiedColor) .. "/rule" .. C.ColorUseRule end)
    Add("brushColor", function() return ColorText(Widget.BrushColor) end)
    Add("drawAs", function() return Widget.Background.DrawAs end)
    Add("w", function() return Widget.WidthOverride end)
    Add("h", function() return Widget.HeightOverride end)
    Add("kind", function() return Widget:GetKind() end)
    Add("selected", function() return Widget:IsSelected() end)
    Lines[#Lines + 1] = table.concat(Parts, " ")
    if Depth >= MaxDepth then return end
    local Count = Try(function() return Widget:GetChildrenCount() end)
    if Count then
        for i = 0, Count - 1 do DescribeTree(Widget:GetChildAt(i), Depth + 1, MaxDepth, Lines) end
    else
        local Root = Try(function() return Widget.WidgetTree.RootWidget end)
        if Root then DescribeTree(Root, Depth + 1, MaxDepth, Lines) end
    end
end
local function DescribeConsole(Console, Info, Notes)
    local Lines = { "Agent Ops console layout, for tuning the Infrastructure tab:" }
    for _, Note in ipairs(Notes or {}) do Lines[#Lines + 1] = "  note: " .. Note end
    Lines[#Lines + 1] = string.format("  rail items=%d last=%s plain=%s selected=%s group=%s page=%s",
        #Info.Items, Describe(Info.Last), Describe(Info.Plain), Describe(Info.Selected), Describe(Info.Group),
        tostring(Try(function() return Console:GetPage() end)))
    Lines[#Lines + 1] = "  -- a rail item:"
    DescribeTree(Info.Selected or Info.Plain, 1, 7, Lines)
    Lines[#Lines + 1] = "  -- the page header:"
    DescribeTree(Console.Header, 1, 5, Lines)
    Lines[#Lines + 1] = "  -- the pages and what is next to them:"
    DescribeTree(Try(function() return Console.Pages:GetParent() end), 1, 2, Lines)
    Lines[#Lines + 1] = "  -- the page showing:"
    DescribeTree(Try(function() return Console.Pages:GetActiveWidget() end), 1, 3, Lines)
    Log(table.concat(Lines, "\n"))
end
local StyledClass, NoGameButtons = nil, false
local function NewGameButton(Kind, SelectedKind, Like)
    if NoGameButtons then return nil end
    if not Valid(StyledClass) then StyledClass = StaticFindObject("/Script/AITycoon.DCTStyledButton") end
    if not Valid(StyledClass) then NoGameButtons = true return nil end
    local Ok, Button = pcall(function()
        local B = StaticConstructObject(StyledClass, L.GetOuter())
        if Like then
            pcall(function() B.CornerRadius = Like.CornerRadius end)
            pcall(function() B.bPlaySounds = Like.bPlaySounds end)
            pcall(function() B.SelectedKind = Like.SelectedKind end)
            B:SetKind(Like:GetKind())
        else
            if SelectedKind then B.SelectedKind = SelectedKind end
            B:SetKind(Kind)
        end
        return B
    end)
    if Ok and Valid(Button) then return Button end
    NoGameButtons = true
    Log("console tab: the game's buttons could not be made (" .. tostring(Button) .. "); using plain ones")
    return nil
end
local function StyleKey(Button)
    return Try(function() return ColorText(Button.WidgetStyle.Normal.TintColor.SpecifiedColor) end)
end
local GlyphChecked, GlyphWorks = false, true
local function CanUseGlyph()
    if not GlyphChecked then
        GlyphChecked = true
        local Lib = StaticFindObject("/Script/Engine.Default__KismetStringLibrary")
        local Length = Valid(Lib) and Try(function() return Lib:Len(Glyph) end) or nil
        GlyphWorks = Length == nil or Length == 1
        if not GlyphWorks then Log("console tab: icon text came through as " .. tostring(Length) .. " characters; using the game's icon") end
    end
    return GlyphWorks
end
local function PutText(Block, Value, Fallback)
    if not Valid(Block) or Value == nil then return end
    if pcall(function() Block:SetText(type(Value) == "string" and FText(Value) or Value) end) then return end
    if Fallback then pcall(function() Block:SetText(FText(Fallback)) end) end
end
local function BuildItem(Info, Notes)
    local Like = Info.Plain
    local Item = { Selected = false }
    local OldOuter = L.GetOuter()
    L.SetOuter(Info.Group:GetOuter())
    local Ok, Err = pcall(function()
        Item.Root = L.New("SizeBox", Unique("Item_"))
        local Height = Try(function() return Info.Last:GetDesiredSize().Y end) or 0
        if Height > 4 then Item.Root:SetHeightOverride(Height) end
        local Stack = L.New("Overlay")
        Item.Button = NewGameButton(nil, nil, Like.Button)
        Item.GameButton = Item.Button ~= nil
        if Item.GameButton then
            local Mine, Theirs = StyleKey(Item.Button), StyleKey(Like.Button)
            if Mine ~= Theirs then
                local Copied = pcall(function() Item.Button:SetStyle(Like.Button.WidgetStyle) end)
                Notes[#Notes + 1] = string.format("button style after SetKind %s, game's %s, copied=%s", tostring(Mine), tostring(Theirs), tostring(Copied))
            end
        else
            Item.Button = L.Filled(nil, S.Palette.Clear)
        end
        local Row = L.New("HorizontalBox")
        local Icon = L.New("TextBlock")
        if not CopyFont(Icon, Like.IconGlyph, 16) then Notes[#Notes + 1] = "icon font not copied" end
        CopyColor(Icon, Like.IconGlyph)
        if CanUseGlyph() then Icon:SetText(FText(Glyph)) else PutText(Icon, Try(function() return Like.IconGlyph:GetText() end)) end
        local IconBox = L.New("SizeBox")
        local TheirIconBox = Try(function() local P = Like.IconGlyph:GetParent() if P:IsA(L.GetClass("SizeBox")) then return P end end)
        local IconWidth = TheirIconBox and Try(function() return TheirIconBox.WidthOverride end)
        if IconWidth and IconWidth > 0 then IconBox:SetWidthOverride(IconWidth) end
        local IconSlot = IconBox:SetContent(Icon)
        pcall(function() IconSlot:SetHorizontalAlignment(2) IconSlot:SetVerticalAlignment(2) end)
        local IconPad = TheirIconBox and SlotPadding(TheirIconBox) or SlotPadding(Like.IconGlyph)
        L.AddToHBox(Row, IconBox, false, IconPad or L.Margin(0, 0, 10, 0))
        Item.Label = L.New("TextBlock")
        if not CopyFont(Item.Label, Like.LabelText, 13) then Notes[#Notes + 1] = "label font not copied" end
        if not CopyColor(Item.Label, Like.LabelText) then Notes[#Notes + 1] = "label colour not copied" end
        Item.Label:SetText(FText(Label))
        L.AddToHBox(Row, Item.Label, true, SlotPadding(Like.LabelText))
        local Tint = L.Tinted(Row, UI.Colors.Text)
        Tint:SetContentColorAndOpacity({ R = 1.0, G = 1.0, B = 1.0, A = 1.0 })
        Tint:SetVisibility(3)
        local ContentSlot = Item.Button:SetContent(Tint)
        CopySlot(ContentSlot, Try(function() return Like.Button:GetContent().Slot end))
        local ButtonSlot = Stack:AddChildToOverlay(Item.Button)
        ButtonSlot:SetHorizontalAlignment(0)
        ButtonSlot:SetVerticalAlignment(0)
        Item.BarBox = L.New("SizeBox")
        Item.BarBox:SetWidthOverride(3)
        Item.BarBox:SetContent(L.Filled(nil, S.Palette.Accent))
        Item.BarBox:SetVisibility(1)
        local BarSlot = Stack:AddChildToOverlay(Item.BarBox)
        BarSlot:SetHorizontalAlignment(1)
        BarSlot:SetVerticalAlignment(0)
        BarSlot:SetPadding(L.Margin(0, 8, 0, 8))
        local TheirBar = Try(function() return (Info.Selected or Like).SelectedBar end)
        if Valid(TheirBar) and Try(function() return TheirBar.Slot:GetClass():GetFName():ToString() end) == "OverlaySlot" then
            CopySlot(BarSlot, TheirBar.Slot)
        end
        Item.Root:SetContent(Stack)
        local Slot = Info.Group:AddChildToVerticalBox(Item.Root)
        local Pad = SlotPadding(Info.Last)
        if Pad then Slot:SetPadding(Pad) end
        Item.Address = Item.Root:GetAddress()
    end)
    L.SetOuter(OldOuter)
    if not Ok then error(Err) end
    return Item
end
local function SetItemSelected(On)
    local Item = S.Item
    if Item == nil then return end
    Item.Selected = On
    if Item.GameButton then pcall(function() Item.Button:SetSelected(On) end) end
    pcall(function() Item.BarBox:SetVisibility(On and 3 or 1) end)
end
local Columns = {
    Devices = { "DEVICE", "TYPE", "PORTS", "LOAD" },
    Racks = { "RACK", "STATUS", "TOKENS/S", "POWER" },
}
local ColumnWidths = { nil, 190, 130, 90 }
local function PanelMaker(Console, V)
    local Source
    for _, Field in ipairs({ "OverviewPanels", "DetailCards", "ListCards" }) do
        if Source == nil then
            for _, Border in ipairs(List(Try(function() return Console[Field] end))) do
                if Source == nil and Valid(Border) then Source = Border end
            end
        end
    end
    local Color = UI.Colors.Header
    local UseBrush = Source ~= nil
    if Source then
        local Brush = Try(function() return Color4(Source.BrushColor) end)
        local Tint = Try(function() return Color4(Source.Background.TintColor.SpecifiedColor) end)
        if Brush and Tint then Color = { R = Brush.R * Tint.R, G = Brush.G * Tint.G, B = Brush.B * Tint.B, A = Brush.A * Tint.A } end
        V.Notes[#V.Notes + 1] = string.format("cards copy %s, colour %s", Describe(Source), ColorText(Color))
    end
    return function(Child, Padding)
        local Box = L.New("Border")
        local Copied = false
        if UseBrush and Valid(Source) then
            Copied = pcall(function()
                Box:SetBrush(Source.Background)
                Box:SetBrushColor(Color4(Source.BrushColor))
            end)
            if not Copied then UseBrush = false V.Notes[#V.Notes + 1] = "card brush not copied, using its colour" end
        end
        if not Copied then Box:SetBrushColor(Color) end
        Box:SetPadding(Padding)
        if Child then Box:SetContent(Child) end
        return Box
    end
end
local function SetChipSelected(V, Chip, On)
    if Chip.Selected == On then return end
    Chip.Selected = On
    if Chip.Game then pcall(function() Chip.Widget:SetSelected(On) end) end
end
local function SetChipShown(Chip, On)
    if Chip.Shown == On then return end
    Chip.Shown = On
    Chip.Widget:SetVisibility(On and 0 or 1)
end
local function SetChipEnabled(V, Chip, On)
    if Chip.Enabled == On then return end
    Chip.Enabled = On
    if Chip.Game then pcall(function() Chip.Widget:SetIsEnabled(On) end)
    else Chip.Tint:SetContentColorAndOpacity(On and V.C.Text or V.C.Dim) end
end
local function Chip(V, Row, Text, Action, Kind, Padding)
    local _, Tint = View.Text(V, Text, 16, true, V.C.Text)
    Tint:SetVisibility(3)
    local Button = NewGameButton(Kind or 1, 0)
    local C = { Tint = Tint, Action = Action, Game = Button ~= nil, Enabled = true, Shown = true }
    if Button == nil then
        Button = L.Filled(nil, V.C.ChipOff)
        C.Paint = function(Target, Over)
            local Color = Target.Selected and V.C.Select or (Over and V.C.ChipHover or V.C.ChipOff)
            if Target.Color ~= Color then Target.Color = Color Target.Widget:SetBrushColor(Color) end
        end
    end
    local ContentSlot = Button:SetContent(Tint)
    pcall(function() ContentSlot:SetPadding(View.Pad(V, 12, 4)) ContentSlot:SetHorizontalAlignment(2) ContentSlot:SetVerticalAlignment(2) end)
    C.Widget = Button
    L.AddToHBox(Row, Button, false, Padding or View.Pad(V, 6, 0, 0, 0))
    V.Targets[#V.Targets + 1] = C
    return C
end
local function ClickRow(V, Box, Line, OnClick)
    local Row = { Cache = {} }
    Row.Widget = L.Filled(Line, V.C.Clear, View.Pad(V, 8, 3))
    Row.Widget:SetVisibility(0)
    Row.Action = function() if Valid(Row.Actor) then Monitor.Select(Row.Actor) end if OnClick then OnClick(Row) end end
    Row.Paint = function(Target, Over)
        local Color = Target.Picked and V.C.Select or (Over and Target.Actor and V.C.Hover or V.C.Clear)
        if Target.Color ~= Color then Target.Color = Color Target.Widget:SetBrushColor(Color) end
    end
    L.AddToVBox(Box, Row.Widget, View.Pad(V, 0, 0, 0, 2))
    V.Targets[#V.Targets + 1] = Row
    return Row
end
local function Cell(V, Line, Width, Size, Bold, Color)
    local Block, Tint = View.Text(V, "", Size, Bold, Color)
    pcall(function() Tint:SetClipping(1) end)
    if Width then L.AddToHBox(Line, View.Sized(V, Tint, Width), false) else L.AddToHBox(Line, Tint, true) end
    return Block, Tint
end
local function PageList(V)
    return Monitor.MenuPickList()
end
local function ReadBoxSlot(Slot)
    return {
        Size = Try(function() return { SizeRule = Slot.Size.SizeRule, Value = Slot.Size.Value } end) or { SizeRule = 1, Value = 1.0 },
        Padding = Try(function() return Margin4(Slot.Padding) end),
        H = Try(function() return Slot.HorizontalAlignment end),
        V = Try(function() return Slot.VerticalAlignment end),
    }
end
local function ApplyBoxSlot(Slot, Layout)
    pcall(function() Slot:SetSize(Layout.Size) end)
    if Layout.Padding then pcall(function() Slot:SetPadding(Layout.Padding) end) end
    if Layout.H then pcall(function() Slot:SetHorizontalAlignment(Layout.H) end) end
    if Layout.V then pcall(function() Slot:SetVerticalAlignment(Layout.V) end) end
end
local function PlacePage(Pages, Holder, Root)
    if Holder:IsA(L.GetClass("Overlay")) then
        local Slot = Holder:AddChildToOverlay(Root)
        Slot:SetHorizontalAlignment(0)
        Slot:SetVerticalAlignment(0)
        local Pad = SlotPadding(Pages)
        if Pad then Slot:SetPadding(Pad) end
        return
    end
    local Index = Holder:GetChildIndex(Pages)
    local After = {}
    for i = Index + 1, Holder:GetChildrenCount() - 1 do
        local Child = Holder:GetChildAt(i)
        if Valid(Child) then After[#After + 1] = { Widget = Child, Layout = ReadBoxSlot(Child.Slot) } end
    end
    for _, Entry in ipairs(After) do Holder:RemoveChild(Entry.Widget) end
    ApplyBoxSlot(Holder:AddChildToVerticalBox(Root), ReadBoxSlot(Pages.Slot))
    for _, Entry in ipairs(After) do ApplyBoxSlot(Holder:AddChildToVerticalBox(Entry.Widget), Entry.Layout) end
    if #After > 0 then Log(string.format("console tab: moved %d widget(s) after the page", #After)) end
end
local function BuildPage(Console)
    local Pages = Console.Pages
    local Holder = Pages:GetParent()
    if not (Valid(Holder) and (Holder:IsA(L.GetClass("Overlay")) or Holder:IsA(L.GetClass("VerticalBox")))) then
        error("the console's pages are not in an overlay or a vertical box (" .. Describe(Holder) .. ")")
    end
    local V = { Scale = S.Scale, C = S.Palette, Targets = {}, Rows = {}, Problems = {}, Filters = {}, Chains = {}, Heads = {}, Cache = {}, Notes = {} }
    V.Panel = PanelMaker(Console, V)
    local OldOuter = L.GetOuter()
    L.SetOuter(Holder:GetOuter())
    local Ok, Err = pcall(function()
        local Main = L.New("VerticalBox")
        View.MakeCards(V, Main, 16)
        local Middle = L.New("HorizontalBox")
        local DeviceBox = L.New("VerticalBox")
        local Head = L.New("HorizontalBox")
        local _, TitleTint = View.Text(V, "MACHINES", 22, true, V.C.Dim)
        L.AddToHBox(Head, TitleTint, true)
        for i, Name in ipairs(Monitor.Filters) do
            V.Filters[i] = Chip(V, Head, Name, function() Monitor.Pick.Filter = i S.First = 1 end, 1)
        end
        L.AddToVBox(DeviceBox, Head, View.Pad(V, 0, 0, 0, 10))
        local HeadLine = L.New("HorizontalBox")
        for i = 1, 4 do V.Heads[i] = Cell(V, HeadLine, ColumnWidths[i], 15, true, V.C.Dim) end
        L.AddToVBox(DeviceBox, L.Filled(HeadLine, V.C.Clear, View.Pad(V, 8, 0)), View.Pad(V, 0, 0, 0, 4))
        for i = 1, RowsPerPage do
            local Line = L.New("HorizontalBox")
            local Row
            local Name, NameTint = Cell(V, Line, nil, 18, false, V.C.Text)
            local Kind, KindTint = Cell(V, Line, ColumnWidths[2], 17, false, V.C.Dim)
            local Ports, PortsTint = Cell(V, Line, ColumnWidths[3], 17, false, V.C.Dim)
            local Load, LoadTint = Cell(V, Line, ColumnWidths[4], 18, true, V.C.Text)
            Row = ClickRow(V, DeviceBox, Line)
            Row.Cells = { Name, Kind, Ports, Load }
            Row.NameTint, Row.LoadTint = NameTint, LoadTint
            V.Rows[i] = Row
        end
        local Pager = L.New("HorizontalBox")
        V.Prev = Chip(V, Pager, "Previous", function() S.First = math.max(1, S.First - RowsPerPage) end, 1, View.Pad(V, 0))
        local PageText, PageTint = View.Text(V, "", 16, false, V.C.Dim)
        V.PageText = PageText
        L.AddToHBox(Pager, PageTint, true, View.Pad(V, 12, 0))
        V.Next = Chip(V, Pager, "Next", function()
            if S.First + RowsPerPage <= #PageList(V) then S.First = S.First + RowsPerPage end
        end, 1)
        L.AddToVBox(DeviceBox, Pager, View.Pad(V, 0, 8, 0, 0))
        L.AddToHBox(Middle, V.Panel(DeviceBox, View.Pad(V, 16, 14)), true, View.Pad(V, 0, 0, 14, 0))
        local DetailBox = L.New("VerticalBox")
        local DetailHead = L.New("HorizontalBox")
        local DetailTint
        V.DetailTitle, DetailTint = View.Text(V, "SELECTED", 22, true, V.C.Dim)
        L.AddToHBox(DetailHead, DetailTint, true)
        for i, ChainInfo in ipairs(Monitor.Chains) do
            V.Chains[i] = Chip(V, DetailHead, ChainInfo.Label, function() Monitor.Pick.Chain = i end, 1)
        end
        L.AddToVBox(DetailBox, DetailHead, View.Pad(V, 0, 0, 0, 10))
        V.Detail = View.MakeLines(V, DetailBox, DetailRows, 18)
        local Actions = L.New("HorizontalBox")
        V.GoTo = Chip(V, Actions, "Go to it", function()
            local Moved, Message = Monitor.GoTo()
            if Moved then
                local Open = FindConsole()
                if Open then pcall(function() Open:CloseConsole() end) end
            end
            return Moved, Message
        end, 0, View.Pad(V, 0))
        local NoteTint
        V.GoToNote, NoteTint = View.Text(V, "", 15, false, V.C.Dim)
        L.AddToHBox(Actions, NoteTint, true, View.Pad(V, 12, 0))
        L.AddToVBox(DetailBox, Actions, View.Pad(V, 0, 6, 0, 0))
        L.AddToHBox(Middle, V.Panel(DetailBox, View.Pad(V, 16, 14)), true)
        L.AddToVBox(Main, Middle, View.Pad(V, 0, 0, 0, 16))
        local Bottom = L.New("HorizontalBox")
        local HistoryBox = L.New("VerticalBox")
        View.SectionTitle(V, HistoryBox, "HISTORY  -  last 10 minutes, % of capacity used")
        View.MakeGraphs(V, HistoryBox)
        L.AddToHBox(Bottom, V.Panel(HistoryBox, View.Pad(V, 16, 14)), true, View.Pad(V, 0, 0, 14, 0))
        local ProblemBox = L.New("VerticalBox")
        V.ProblemTitle = View.SectionTitle(V, ProblemBox, "PROBLEMS")
        for i = 1, ProblemRows do
            local Line = L.New("HorizontalBox")
            local Text, Tint = Cell(V, Line, nil, 18, false, V.C.Text)
            local Row = ClickRow(V, ProblemBox, Line)
            Row.Text, Row.Tint = Text, Tint
            V.Problems[i] = Row
        end
        L.AddToHBox(Bottom, V.Panel(ProblemBox, View.Pad(V, 16, 14)), true)
        L.AddToVBox(Main, Bottom)
        local Scroll = L.New("ScrollBox")
        local ScrollSlot = Scroll:AddChild(Main)
        pcall(function() ScrollSlot:SetPadding(L.Margin(0, 0, 14, 0)) end)
        V.Root = L.New("Border", Unique("Page_v" .. tostring(Pages:GetVisibility()) .. "_"))
        V.Root:SetBrushColor(UI.Colors.Clear)
        V.Root:SetPadding(L.Margin(32, 16, 18, 16))
        V.Root:SetContent(Scroll)
        V.Root:SetVisibility(1)
        PlacePage(Pages, Holder, V.Root)
    end)
    L.SetOuter(OldOuter)
    if not Ok then error(Err) end
    V.Address = V.Root:GetAddress()
    return V
end
local function PickedAddress()
    return Valid(Monitor.Selected) and Monitor.Selected:GetAddress() or nil
end
local function FillList(V)
    local Racks = Monitor.Filters[Monitor.Pick.Filter] == "Racks"
    local Heads = Racks and Columns.Racks or Columns.Devices
    for i, Block in ipairs(V.Heads) do View.SetText(Block, V.Cache, "Head" .. i, Heads[i]) end
    for i, Filter in ipairs(V.Filters) do SetChipSelected(V, Filter, i == Monitor.Pick.Filter) end
    local Items = PageList(V)
    local Count = #V.Rows
    if S.First > #Items then S.First = math.max(1, (math.ceil(#Items / Count) - 1) * Count + 1) end
    local Picked = PickedAddress()
    for i, Row in ipairs(V.Rows) do
        local Entry = Items[S.First + i - 1]
        local Cells = { "", "", "", "" }
        local NameColor, LoadColor = V.C.Text, V.C.Text
        Row.Actor = nil
        if Entry and Valid(Entry.Actor) then
            Row.Actor = Entry.Actor
            Cells[1] = World.Name(Entry)
            if Racks then
                local Ok, R = pcall(World.Rack, Entry.Actor)
                if Ok then
                    Cells[2] = World.RackStatusNames[R.Status] or "?"
                    Cells[3] = View.Num(R.Tokens)
                    local Share = (R.PowerDemand and R.PowerDemand > 0) and math.min(1, (R.PowerSupply or 0) / R.PowerDemand) or nil
                    Cells[4] = Share and string.format("%d%%", math.floor(Share * 100 + 0.5)) or "-"
                    LoadColor = (R.Status == 4 and V.C.On) or (R.Status == 5 and V.C.Warn) or (R.Status == 0 and V.C.Dim) or V.C.Off
                end
            else
                local Ok, D = pcall(World.Device, Entry.Actor)
                if Ok then
                    Cells[2] = World.KindNames[D.Kind] or "?"
                    if D.MaxConnections and D.MaxConnections > 0 then Cells[3] = string.format("%d/%d", D.Plugged or 0, D.MaxConnections) end
                    if D.NoLoad then
                        Cells[4] = (D.Demand or 0) > 0 and (View.Num(D.Demand) .. " kW") or "-"
                        LoadColor = V.C.Dim
                    else
                        Cells[4] = string.format("%d%%", math.floor(D.Load * 100 + 0.5))
                        LoadColor = View.LoadColor(V.C, D.Load)
                    end
                    if D.Overloaded then NameColor = V.C.Off end
                end
            end
        elseif i == 1 then
            Cells[1] = Racks and "No racks built" or "Nothing of this kind built"
            NameColor = V.C.Dim
        end
        Row.Picked = Picked ~= nil and Row.Actor ~= nil and Row.Actor:GetAddress() == Picked
        if Row.Picked then NameColor = V.C.Accent end
        for c, Block in ipairs(Row.Cells) do View.SetText(Block, Row.Cache, "Cell" .. c, Cells[c]) end
        View.SetTint(Row.NameTint, Row.Cache, "NameColor", NameColor)
        View.SetTint(Row.LoadTint, Row.Cache, "LoadColor", LoadColor)
    end
    local Last = math.min(S.First + Count - 1, #Items)
    local Text = #Items == 0 and "" or string.format("%d-%d of %d%s", S.First, Last, #Items, Racks and "" or ", busiest first")
    View.SetText(V.PageText, V.Cache, "PageText", Text)
    SetChipEnabled(V, V.Prev, S.First > 1)
    SetChipEnabled(V, V.Next, Last < #Items)
end
local function FillProblems(V, Machines)
    local Alerts = World.Alerts(Machines)
    View.SetText(V.ProblemTitle, V.Cache, "ProblemTitle", #Alerts > 0 and string.format("PROBLEMS  (%d)", #Alerts) or "PROBLEMS")
    local Items = View.AlertItems(V.C, Alerts, #V.Problems)
    local Picked = PickedAddress()
    for i, Row in ipairs(V.Problems) do
        local Item = Items[i]
        Row.Actor = Item and Item.Actor or nil
        Row.Picked = Picked ~= nil and Valid(Row.Actor) and Row.Actor:GetAddress() == Picked
        View.SetText(Row.Text, Row.Cache, "Text", Item and Item.Text or "")
        View.SetTint(Row.Tint, Row.Cache, "Color", Item and Item.Color or V.C.Text)
    end
end
local function FillDetail(V)
    local Actor = Monitor.Selected
    local Picked = Valid(Actor)
    local IsRack = Picked and World.IsA(Actor, "DCTServerRack")
    View.SetText(V.DetailTitle, V.Cache, "DetailTitle", Picked and "SELECTED" or "SELECTED  -  click a machine or a problem")
    for i, ChainChip in ipairs(V.Chains) do
        SetChipShown(ChainChip, IsRack)
        SetChipSelected(V, ChainChip, i == Monitor.Pick.Chain)
    end
    View.FillLines(V, V.Detail, View.DetailLines(V.C, Actor, Monitor.Chains[Monitor.Pick.Chain].Field))
    SetChipShown(V.GoTo, Picked)
    View.SetText(V.GoToNote, V.Cache, "GoToNote", (Picked and not DCT.IsHost()) and "only the host can teleport" or "")
end
local function Refresh()
    local V = S.Page
    if V == nil then return end
    S.Refresh = Now()
    local Ok, Err = pcall(function()
        local Machines = World.Machines(5)
        View.FillCards(V, World.Totals(Machines), Machines)
        View.FillGraphs(V, Monitor.History())
        FillList(V)
        FillProblems(V, Machines)
        FillDetail(V)
    end)
    if not Ok then LogLimited("refresh", "console tab update failed: " .. tostring(Err)) end
end
local function Paint(V)
    for _, Target in ipairs(V.Targets) do
        if Target.Paint then Target.Paint(Target, Hovered(Target.Widget)) end
    end
end
local function SetHeader(Header, Title, Sub, Icon, Fallbacks)
    if not Valid(Header) then return end
    Fallbacks = Fallbacks or {}
    PutText(Try(function() return Header.TitleText end), Title, Fallbacks.Title)
    PutText(Try(function() return Header.SubtitleText end), Sub, Fallbacks.Subtitle)
    PutText(Try(function() return Header.TileGlyph end), Icon)
end
local HeaderFields = { "TitleText", "SubtitleText", "TileGlyph" }
local function SwapHeader(Header)
    local Swap = {}
    for _, Field in ipairs(HeaderFields) do
        local Real = Try(function() return Header[Field] end)
        if Valid(Real) then
            local Ok = pcall(function()
                local Stand = L.New("TextBlock", Unique("Head_"))
                pcall(function() Stand:SetText(Real:GetText()) end)
                Header[Field] = Stand
                if Header[Field]:GetAddress() == Stand:GetAddress() then Swap[Field] = { Real = Real, Stand = Stand } end
            end)
            if not Ok or not Swap[Field] then pcall(function() Header[Field] = Real end) end
        end
    end
    return Swap
end
local function UnswapHeader(Header, Swap)
    for Field, Pair in pairs(Swap or {}) do
        if Valid(Header) and Valid(Pair.Real) then
            pcall(function() Header[Field] = Pair.Real end)
            local Text = Valid(Pair.Stand) and Try(function() return Pair.Stand:GetText() end) or nil
            if Text then pcall(function() Pair.Real:SetText(Text) end) end
        end
    end
end
local function RepairHeader(Header)
    if not Valid(Header) then return end
    local TextClass = L.GetClass("TextBlock")
    local function IsText(W) return Valid(W) and W:IsA(TextClass) end
    local function Stale(Field)
        local Block = Try(function() return Header[Field] end)
        return Valid(Block) and Block:GetFName():ToString():find(Prefix, 1, true) ~= nil
    end
    local Fixed = 0
    local Title = Try(function() return Header.TitleBox:GetContent() end)
    if Stale("TitleText") and IsText(Title) then Header.TitleText = Title Fixed = Fixed + 1 end
    if Stale("SubtitleText") then
        local Column = Try(function() return Header.TitleBox:GetParent() end)
        for i = 0, (Try(function() return Column:GetChildrenCount() end) or 0) - 1 do
            local Content = Try(function() return Column:GetChildAt(i):GetContent() end)
            if IsText(Content) and not (IsText(Title) and Content:GetAddress() == Title:GetAddress()) then
                Header.SubtitleText = Content
                Fixed = Fixed + 1
                break
            end
        end
    end
    local Icon = Try(function() return Header.TileBox:GetContent() end)
    if Stale("TileGlyph") and IsText(Icon) then Header.TileGlyph = Icon Fixed = Fixed + 1 end
    if Fixed > 0 then Log(string.format("console tab: put back %d header field(s) left by the previous script", Fixed)) end
end
local function ShowOurHeader(Header)
    local Values = { TitleText = Label, SubtitleText = Subtitle, TileGlyph = CanUseGlyph() and Glyph or nil }
    for _, Field in ipairs(HeaderFields) do
        local Pair = S.HeaderSwap and S.HeaderSwap[Field]
        PutText(Pair and Pair.Real or Try(function() return Header[Field] end), Values[Field])
    end
end
local function KeepHeader(Console)
    local Header = Console.Header
    if not Valid(Header) then return end
    local Pair = S.HeaderSwap and S.HeaderSwap.TitleText
    local Title = TextOf(Pair and Pair.Real or Try(function() return Header.TitleText end))
    if Title == nil or Title == Label then return end
    S.HeaderFights = (S.HeaderFights or 0) + 1
    if S.HeaderFights == 1 then
        S.HeaderFightsAt = Now()
        Log(string.format("console tab: the game set the header back to '%s'; putting ours back", Title))
    elseif S.HeaderFightsAt and Now() - S.HeaderFightsAt > 10 then
        Log(string.format("console tab: header put back %d times in %d s", S.HeaderFights, math.floor(Now() - S.HeaderFightsAt + 0.5)))
        S.HeaderFightsAt = nil
    end
    ShowOurHeader(Header)
end
local function Activate(Console)
    if S.Active then return end
    if S.Page == nil then
        local Ok, V = pcall(BuildPage, Console)
        if not Ok then
            LogLimited("build", "console tab: could not build the page: " .. tostring(V), 3)
            return
        end
        S.Page = V
        if #V.Notes > 0 then Log("console tab: " .. table.concat(V.Notes, "; ")) end
    end
    local Info = RailInfo(Console)
    local Header = Console.Header
    local Saved = { Page = Try(function() return Console:GetPage() end), PagesVisibility = Console.Pages:GetVisibility(), Selected = {}, Opacity = {} }
    if Valid(Header) then
        Saved.Title = Try(function() return Header.TitleText:GetText() end)
        Saved.Subtitle = Try(function() return Header.SubtitleText:GetText() end)
        Saved.Glyph = Try(function() return Header.TileGlyph:GetText() end)
        Saved.Strings = { Title = TextOf(Header.TitleText), Subtitle = TextOf(Header.SubtitleText) }
    end
    for _, Item in ipairs(Info and Info.Items or {}) do
        if Valid(Item) then
            local Address = Item:GetAddress()
            if Try(function() return Item.Button:IsSelected() end) == true then
                Saved.Selected[Address] = true
                pcall(function() Item.Button:SetSelected(false) end)
            end
            local Opacity = Try(function() return Item.SelectedBar:GetRenderOpacity() end)
            if Opacity then
                Saved.Opacity[Address] = Opacity
                pcall(function() Item.SelectedBar:SetRenderOpacity(0.0) end)
            end
        end
    end
    S.Saved, S.Active = Saved, true
    Console.Pages:SetVisibility(1)
    S.Page.Root:SetVisibility(0)
    S.HeaderSwap = Valid(Header) and SwapHeader(Header) or {}
    if not S.HeaderSwapLogged then
        S.HeaderSwapLogged = true
        local Names = {}
        for _, Field in ipairs(HeaderFields) do if S.HeaderSwap[Field] then Names[#Names + 1] = Field end end
        Log("console tab: header fields kept for our page: " .. (#Names > 0 and table.concat(Names, ", ") or "none"))
    end
    ShowOurHeader(Header)
    SetItemSelected(true)
    Refresh()
end
local function Deactivate(Console, GameMoved)
    local Saved = S.Saved
    S.Active, S.Saved = false, nil
    if S.Page then pcall(function() S.Page.Root:SetVisibility(1) end) end
    SetItemSelected(false)
    if Saved == nil or not Valid(Console) then return end
    pcall(function() Console.Pages:SetVisibility(Saved.PagesVisibility) end)
    local Moved = GameMoved or Try(function() return Console:GetPage() end) ~= Saved.Page
    local Info = RailInfo(Console)
    for _, Item in ipairs(Info and Info.Items or {}) do
        if Valid(Item) then
            local Address = Item:GetAddress()
            if Saved.Opacity[Address] then pcall(function() Item.SelectedBar:SetRenderOpacity(Saved.Opacity[Address]) end) end
            if Saved.Selected[Address] and not Moved then pcall(function() Item.Button:SetSelected(true) end) end
        end
    end
    local Swapped = S.HeaderSwap ~= nil and next(S.HeaderSwap) ~= nil
    UnswapHeader(Console.Header, S.HeaderSwap)
    S.HeaderSwap = nil
    if not Moved and not Swapped then SetHeader(Console.Header, Saved.Title, Saved.Subtitle, Saved.Glyph, Saved.Strings) end
end
local function Ensure(Console)
    local Address = Console:GetAddress()
    if S.Console ~= Address then
        Reset()
        S.Console = Address
        pcall(RepairHeader, Console.Header)
    end
    S.Palette = S.Palette or Palette()
    local Info, Why = RailInfo(Console)
    if Info == nil then error(Why) end
    local Found = Prefixed(Info.Group, "Item_")
    local Ours = nil
    for _, Child in ipairs(Found) do
        if S.Item and Child:GetAddress() == S.Item.Address then Ours = Child
        else Child:RemoveFromParent() end
    end
    if Ours == nil and S.Item then
        LogLimited("rebuilt", "the console rebuilt its nav rail; adding the Infrastructure tab again", 3)
        S.Item = nil
    end
    local Holder = Try(function() return Console.Pages:GetParent() end)
    if Valid(Holder) then
        for _, Child in ipairs(Prefixed(Holder, "Page_")) do
            if not (S.Page and Child:GetAddress() == S.Page.Address) then
                local Visibility = tonumber(string.match(Child:GetFName():ToString(), "Page_v(%d+)_"))
                if Child:GetVisibility() ~= 1 and Visibility and Console.Pages:GetVisibility() == 1 then
                    Console.Pages:SetVisibility(Visibility)
                    pcall(function() Console:ShowPage(Console:GetPage()) end)
                end
                Child:RemoveFromParent()
            end
        end
        if S.Page and #Prefixed(Holder, "Page_") == 0 then
            if S.Active then Deactivate(Console, true) end
            S.Page = nil
        end
    end
    if S.Item == nil then
        if Now() - S.BuildFailedAt < 10 then return end
        S.Scale = S.Scale or math.max(0.5, math.min(0.9, (Try(function() return Info.Plain.LabelText.Font.Size end) or 12) / 19))
        local Notes = {}
        local Ok, Item = pcall(BuildItem, Info, Notes)
        if not Ok then
            S.BuildFailedAt = Now()
            error("could not add the tab: " .. tostring(Item))
        end
        S.Item = Item
        Log("Infrastructure tab added to the Agent Ops console")
        if not Described then
            Described = true
            Notes[#Notes + 1] = string.format("text scale %.2f", S.Scale)
            pcall(DescribeConsole, Console, Info, Notes)
        end
        if S.Active then SetItemSelected(true) end
    end
end
function K.Init(Config)
    K.Enabled = Config.ConsoleTab ~= false
end
function K.Click(Report)
    if not K.Enabled or not S.Shown or S.Item == nil then return false end
    local Console = FindConsole()
    if Console == nil or Console:GetAddress() ~= S.Console then return false end
    if Hovered(S.Item.Button) then
        if not S.Active then Activate(Console) end
        return true
    end
    if not S.Active then return false end
    local Info = RailInfo(Console)
    for _, Item in ipairs(Info and Info.Items or {}) do
        if Valid(Item) and (Hovered(Item.Button) or Hovered(Item)) then
            Deactivate(Console, false)
            return false
        end
    end
    for _, Target in ipairs(S.Page and S.Page.Targets or {}) do
        if Target.Action and (Target.Shown ~= false) and (Target.Enabled ~= false) and Hovered(Target.Widget) then
            local Ok, A, B = pcall(Target.Action)
            if not Ok then Log("console tab click failed: " .. tostring(A))
            elseif B ~= nil and Report then Report(A, B) end
            if S.Active then Refresh() Paint(S.Page) end
            return true
        end
    end
    return false
end
function K.Tick()
    if not K.Enabled then return end
    local Console, Any = FindConsole()
    if Console == nil then
        S.Shown = false
        if S.Active then
            if Valid(Any) and Any:GetAddress() == S.Console then Deactivate(Any, false) else S.Active, S.Saved = false, nil end
        end
        return
    end
    local Ok, Err = pcall(Ensure, Console)
    if not Ok then
        S.Shown = false
        LogLimited("ensure", "console tab: " .. tostring(Err), 3)
        return
    end
    S.Shown = S.Item ~= nil
    if S.Item and not S.Item.GameButton then
        local P = S.Palette
        local Color = S.Item.Selected and P.Select or (Hovered(S.Item.Button) and P.Hover or P.Clear)
        if S.Item.Color ~= Color then S.Item.Color = Color pcall(function() S.Item.Button:SetBrushColor(Color) end) end
    end
    if not S.Active then return end
    local Page = Try(function() return Console:GetPage() end)
    if Page ~= nil and S.Saved and S.Saved.Page ~= nil and Page ~= S.Saved.Page then
        Deactivate(Console, true)
        return
    end
    if Console.Pages:GetVisibility() ~= 1 then Console.Pages:SetVisibility(1) end
    KeepHeader(Console)
    Paint(S.Page)
    if Now() - S.Refresh >= RefreshSeconds then Refresh() end
end
function K.IsShowing() return S.Active end
K.Look = {
    Describe = Describe, DescribeTree = DescribeTree, List = List, GetHud = GetHud,
    NewGameButton = NewGameButton, CopyFont = CopyFont, CopyColor = CopyColor, PutText = PutText,
    CanUseGlyph = CanUseGlyph, Palette = Palette, ReadBoxSlot = ReadBoxSlot, ApplyBoxSlot = ApplyBoxSlot,
    Color4 = Color4, ColorText = ColorText, Margin4 = Margin4,
}
function K.OnWorldChanged()
    HudRef = nil
    Reset()
end
return K
