local UI = {}
local ClassPaths = {
    CanvasPanel   = "/Script/UMG.CanvasPanel",
    Border        = "/Script/UMG.Border",
    VerticalBox   = "/Script/UMG.VerticalBox",
    HorizontalBox = "/Script/UMG.HorizontalBox",
    TextBlock     = "/Script/UMG.TextBlock",
    SizeBox       = "/Script/UMG.SizeBox",
    EditableText  = "/Script/UMG.EditableText",
    Overlay       = "/Script/UMG.Overlay",
    Spacer        = "/Script/UMG.Spacer",
    ScaleBox      = "/Script/UMG.ScaleBox",
    ScrollBox     = "/Script/UMG.ScrollBox",
}
UI.Colors = {
    Panel  = { R = 0.018, G = 0.022, B = 0.032, A = 0.94 },
    Header = { R = 0.040, G = 0.050, B = 0.075, A = 1.00 },
    Clear  = { R = 0.0,   G = 0.0,   B = 0.0,   A = 0.00 },
    Select = { R = 0.085, G = 0.290, B = 0.510, A = 0.95 },
    TabOn  = { R = 0.085, G = 0.290, B = 0.510, A = 1.00 },
    TabOff = { R = 0.070, G = 0.085, B = 0.120, A = 1.00 },
    Text   = { R = 0.93,  G = 0.95,  B = 0.98,  A = 1.00 },
    Dim    = { R = 0.56,  G = 0.61,  B = 0.69,  A = 1.00 },
    Accent = { R = 0.45,  G = 0.78,  B = 1.00,  A = 1.00 },
    On     = { R = 0.40,  G = 0.92,  B = 0.56,  A = 1.00 },
    Off    = { R = 0.96,  G = 0.52,  B = 0.47,  A = 1.00 },
    Warn   = { R = 1.00,  G = 0.79,  B = 0.36,  A = 1.00 },
}
local ClassCache = {}
local function GetClass(Name)
    local Class = ClassCache[Name]
    if Class == nil or not Class:IsValid() then
        Class = StaticFindObject(ClassPaths[Name])
        ClassCache[Name] = Class
    end
    return Class
end
local function Margin(L, T, R, B)
    return { Left = L, Top = T or L, Right = R or L, Bottom = B or T or L }
end
local Outer = nil
local FindHost
local function New(Name, ObjectName)
    local Class = GetClass(Name)
    if Class == nil or not Class:IsValid() then error("widget class not found: " .. Name) end
    local Tree = Outer
    if Tree == nil or not Tree:IsValid() then
        local _, HudTree = FindHost()
        Tree = HudTree
    end
    if Tree == nil then error("no widget tree to make " .. Name .. " in (SetOuter first)") end
    local Widget
    if ObjectName then
        Widget = StaticConstructObject(Class, Tree, FName(ObjectName))
    else
        Widget = StaticConstructObject(Class, Tree)
    end
    if Widget == nil or not Widget:IsValid() then error("could not create " .. Name) end
    return Widget
end
local Fonts = nil
local function FindTypeface(FontObject, Wanted)
    local Names = {}
    pcall(function()
        local Kept = FontObject.CompositeFont.DefaultTypeface.Fonts
        Kept:ForEach(function(_, Element)
            Names[#Names + 1] = Element:get().Name:ToString()
        end)
    end)
    for _, Want in ipairs(Wanted) do
        for _, Name in ipairs(Names) do
            if string.lower(Name) == string.lower(Want) then return Name end
        end
    end
    for _, Want in ipairs(Wanted) do
        for _, Name in ipairs(Names) do
            if string.find(string.lower(Name), string.lower(Want), 1, true) then return Name end
        end
    end
    return nil
end
local function ResolveFonts()
    if Fonts ~= nil and Fonts.Object:IsValid() then return Fonts end
    for _, Path in ipairs({ "/Game/DCT/UI/Fonts/F_DCT_UI.F_DCT_UI", "/Engine/EngineFonts/Roboto.Roboto" }) do
        local FontObject = StaticFindObject(Path)
        if FontObject ~= nil and FontObject:IsValid() then
            Fonts = {
                Object  = FontObject,
                Regular = FindTypeface(FontObject, { "Regular", "Medium", "Default" }) or "Regular",
                Bold    = FindTypeface(FontObject, { "SemiBold", "Bold" }) or "Bold",
            }
            return Fonts
        end
    end
    return nil
end
local function StyleText(TextBlock, Size, Bold)
    local F = ResolveFonts()
    local Ok = pcall(function()
        local Font = TextBlock.Font
        if F then
            Font.FontObject = F.Object
            Font.TypefaceFontName = FName(Bold and F.Bold or F.Regular)
        end
        Font.Size = Size
    end)
    if not Ok and F then
        pcall(function()
            TextBlock:SetFont({ FontObject = F.Object, TypefaceFontName = FName(Bold and F.Bold or F.Regular), Size = Size })
        end)
    end
end
local function MakeText(Text, Size, Bold)
    local TextBlock = New("TextBlock")
    StyleText(TextBlock, Size, Bold)
    TextBlock:SetText(FText(Text))
    return TextBlock
end
local function Tinted(Child, Color)
    local Box = New("Border")
    Box:SetBrushColor(UI.Colors.Clear)
    Box:SetPadding(Margin(0))
    Box:SetContentColorAndOpacity(Color)
    Box:SetContent(Child)
    return Box
end
local function Filled(Child, Color, Pad)
    local Box = New("Border")
    Box:SetBrushColor(Color)
    Box:SetPadding(Pad or Margin(0))
    if Child then Box:SetContent(Child) end
    return Box
end
local function AddToVBox(Box, Child, Pad)
    local Slot = Box:AddChildToVerticalBox(Child)
    if Pad then Slot:SetPadding(Pad) end
    return Slot
end
local function AddToHBox(Box, Child, Fill, Pad)
    local Slot = Box:AddChildToHorizontalBox(Child)
    if Fill then Slot:SetSize({ SizeRule = 1, Value = 1.0 }) end
    Slot:SetVerticalAlignment(2)
    if Pad then Slot:SetPadding(Pad) end
    return Slot
end
local function OnScreen(Widget)
    if Widget == nil or not Widget:IsValid() then return false end
    return Widget:IsInViewport() or Widget:IsVisible()
end
function FindHost()
    local CanvasClass = GetClass("CanvasPanel")
    local Huds = FindAllOf("WBP_HUD_C") or {}
    for _, Hud in ipairs(Huds) do
        if OnScreen(Hud) then
            local Tree = Hud.WidgetTree
            if Tree ~= nil and Tree:IsValid() then
                local Root = Tree.RootWidget
                if Root ~= nil and Root:IsValid() and Root:IsA(CanvasClass) then
                    return Hud, Tree, Root
                end
            end
        end
    end
    return nil
end
UI.Lib = {
    New = New, MakeText = MakeText, Tinted = Tinted, Filled = Filled, Margin = Margin,
    AddToVBox = AddToVBox, AddToHBox = AddToHBox, FindHost = FindHost, OnScreen = OnScreen,
    SetOuter = function(Tree) Outer = Tree end,
    GetOuter = function() return Outer end,
    StyleText = function(TextBlock, Size, Bold) StyleText(TextBlock, Size, Bold) end,
    Fonts = function() return ResolveFonts() end,
    GetClass = GetClass,
}
return UI
