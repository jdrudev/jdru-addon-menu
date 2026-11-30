-- Jdru's Addon Menu
-- Collects addon minimap buttons into a single dropdown attached to the minimap.

local ADDON_NAME = ...
local TITLE = "Jdru's Addon Menu"

----------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------
local MAX_CHARS   = 30   -- label length limit (characters, not bytes)
local ROW_HEIGHT  = 20
local ICON_SIZE   = 16
local MAX_ROWS    = 20   -- rows per column before wrapping to a new column
local PADDING     = 8
local MENU_GAP    = 2    -- space between the button and the list or options
local DEFAULT_ANGLE = 225 -- degrees around the minimap (225 = bottom-left)

local DEFAULTS = {
    locked     = true,    -- "pinned": can't be dragged
    direction  = "DOWN",  -- "DOWN" or "UP"
    point      = nil,     -- saved free position when unpinned and moved
    ignore     = {},      -- [key] = true -> leave that button on the minimap
    autoClose  = true,    -- close the list when the mouse stays away from it
    openGrace  = 3,       -- Y: seconds after opening before auto-close can happen
    closeDelay = 1.5,     -- X: seconds the mouse must be away before it closes
}

-- Slider ranges in the Options panel (seconds)
local GRACE_MIN, GRACE_MAX = 0, 10
local DELAY_MIN, DELAY_MAX = 0.5, 10
local TIME_STEP = 0.5

local db

----------------------------------------------------------------------
-- Which minimap children are NOT addon buttons
----------------------------------------------------------------------
local IGNORE_PATTERNS = {
    "^Minimap", "^MiniMap", "^GameTimeFrame", "^TimeManager", "^QueueStatus",
    "^ExpansionLanding", "^GarrisonLanding", "^AddonCompartment", "^JdruAddonMenu",
    "^LibDBIcon10_",          -- handled through LibDBIcon directly
    "^GatherMatePin", "^GatherNote", "^HandyNotes", "^TomTom", "^Questie",
    "Pin%d*$", "Blip", "POI", "Node%d*$",
}

local SKIP_TEXTURES = {
    [136430] = true, -- Interface\Minimap\MiniMap-TrackingBorder
    [136467] = true, -- Interface\Minimap\UI-Minimap-Background
    [136477] = true, -- Interface\Minimap\UI-Minimap-ZoomButton-Highlight
}

----------------------------------------------------------------------
-- State
----------------------------------------------------------------------
local entries = {}   -- [key] = entry
local managed = {}   -- [button] = true while we are hiding it
local hooked  = {}   -- [button] = true once SetParent is hooked

local hiddenParent = CreateFrame("Frame", nil, UIParent)
hiddenParent:Hide()

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------
local function Print(msg) print("|cff33ff99" .. TITLE .. "|r: " .. msg) end

local function StripCodes(s)
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    s = s:gsub("|T.-|t", ""):gsub("|A.-|a", "")
    return strtrim(s)
end

local function Truncate(s, n)
    local chars = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        chars[#chars + 1] = ch
    end
    if #chars <= n then return s end
    return strtrim(table.concat(chars, "", 1, n - 1)) .. "…"
end

local function CleanButtonName(name)
    local n = name
        :gsub("[_%-]?[Mm]ini[Mm]ap[_%-]?[Bb]utton.*$", "")
        :gsub("[_%-]?[Bb]utton$", "")
        :gsub("[_%-]?[Mm]ini[Mm]ap$", "")
        :gsub("^[Mm]ini[Mm]ap[_%-]?", "")
        :gsub("[_%-]", " ")
    n = strtrim(n)
    if n == "" then n = name end
    return n
end

local function IsSkippedTexture(tex)
    if not tex then return true end
    if type(tex) == "number" then return SKIP_TEXTURES[tex] end
    local t = tex:lower()
    return t:find("trackingborder") or t:find("minimap%-background")
        or t:find("highlight") or false
end

-- Find the visible icon texture of a loose minimap button.
local function FindIconRegion(btn)
    local cand = btn.icon or btn.Icon
    if cand and cand.GetTexture and (cand:GetTexture() or cand:GetAtlas()) then
        return cand
    end
    local fallback
    for _, r in ipairs({ btn:GetRegions() }) do
        if r:IsObjectType("Texture") then
            local atlas = r:GetAtlas()
            local tex = r:GetTexture()
            if (atlas or not IsSkippedTexture(tex)) and r:GetDrawLayer() ~= "HIGHLIGHT" then
                local layer = r:GetDrawLayer()
                if layer == "ARTWORK" then return r end
                fallback = fallback or r
            end
        end
    end
    if fallback then return fallback end
    if btn.GetNormalTexture then
        local nt = btn:GetNormalTexture()
        if nt and (nt:GetTexture() or nt:GetAtlas()) then return nt end
    end
end

----------------------------------------------------------------------
-- Capturing / releasing buttons
----------------------------------------------------------------------
local reparenting = false

local function HookParent(btn)
    if hooked[btn] then return end
    hooked[btn] = true
    -- Some addons re-parent their button back to the minimap; send it back.
    hooksecurefunc(btn, "SetParent", function(self, parent)
        if managed[self] and parent ~= hiddenParent and not reparenting then
            reparenting = true
            self:SetParent(hiddenParent)
            reparenting = false
        end
    end)
end

local function Capture(e)
    local b = e.button
    if not b or managed[b] or db.ignore[e.key] then return end
    if InCombatLockdown() and b:IsProtected() then return end
    e.origParent = e.origParent or b:GetParent()
    managed[b] = true
    HookParent(b)
    reparenting = true
    b:SetParent(hiddenParent)
    reparenting = false
end

local function Release(e)
    local b = e.button
    if not b or not managed[b] then return end
    managed[b] = nil
    reparenting = true
    b:SetParent(e.origParent or Minimap)
    reparenting = false
end

----------------------------------------------------------------------
-- Scanning
----------------------------------------------------------------------
local function AddLDBEntry(name, btn)
    local key = "ldb:" .. name
    local e = entries[key]
    if not e then
        e = { key = key, kind = "ldb", name = name }
        entries[key] = e
    end
    e.button = btn
    e.dataObject = btn and btn.dataObject
    if not e.dataObject and LibStub then
        local ldb = LibStub("LibDataBroker-1.1", true)
        e.dataObject = ldb and ldb:GetDataObjectByName(name)
    end
    Capture(e)
end

local function ScanLibDBIcon()
    local lib = LibStub and LibStub("LibDBIcon-1.0", true)
    if not lib then return end
    if lib.objects then
        for name, btn in pairs(lib.objects) do AddLDBEntry(name, btn) end
    elseif lib.GetButtonList then
        for _, name in ipairs(lib:GetButtonList()) do
            AddLDBEntry(name, lib:GetMinimapButton(name))
        end
    end
end

local toggle -- forward declaration (the menu button itself)

local function IsLooseCandidate(f)
    if f == toggle or managed[f] then return false end
    if f:IsForbidden() or f:IsProtected() then return false end
    local name = f:GetName()
    if not name then return false end
    for _, pat in ipairs(IGNORE_PATTERNS) do
        if name:find(pat) then return false end
    end
    if not f:IsShown() or not f:IsMouseEnabled() then return false end
    local w, h = f:GetSize()
    if w < 14 or w > 50 or h < 14 or h > 50 then return false end
    if not (f:IsObjectType("Button") or f:GetScript("OnMouseUp") or f:GetScript("OnMouseDown")) then
        return false
    end
    return true
end

local function ScanLoose(parent)
    if not parent then return end
    for _, f in ipairs({ parent:GetChildren() }) do
        if IsLooseCandidate(f) then
            local name = f:GetName()
            local key = "btn:" .. name
            if not entries[key] then
                entries[key] = { key = key, kind = "button", name = name, button = f }
            end
            Capture(entries[key])
        end
    end
end

local function Scan()
    ScanLibDBIcon()
    ScanLoose(Minimap)
    ScanLoose(MinimapBackdrop)
end

----------------------------------------------------------------------
-- Entry display info
----------------------------------------------------------------------
local function EntryLabel(e)
    if e.kind == "ldb" then
        local d = e.dataObject
        return (d and (d.label or d.tocname)) or e.name
    end
    return CleanButtonName(e.name)
end

local function EntryVisible(e)
    if db.ignore[e.key] then return false end
    local b = e.button
    if e.kind == "ldb" then
        if b and b.db and b.db.hide then return false end -- user hid it in that addon
        return e.dataObject ~= nil
    end
    return b and b:IsShown()
end

local function ApplyIcon(tex, e)
    tex:SetTexCoord(0, 1, 0, 1)
    tex:SetVertexColor(1, 1, 1)
    tex:SetTexture(nil)
    if e.kind == "ldb" then
        local d = e.dataObject
        tex:SetTexture(d and d.icon or 134400) -- 134400 = question mark
        if d and d.iconCoords then tex:SetTexCoord(unpack(d.iconCoords)) end
        if d and d.iconR then tex:SetVertexColor(d.iconR, d.iconG or 1, d.iconB or 1) end
        return
    end
    local r = e.button and FindIconRegion(e.button)
    if not r then tex:SetTexture(134400) return end
    local atlas = r:GetAtlas()
    if atlas then
        tex:SetAtlas(atlas)
    else
        tex:SetTexture(r:GetTexture())
        tex:SetTexCoord(r:GetTexCoord())
    end
    tex:SetVertexColor(r:GetVertexColor())
end

----------------------------------------------------------------------
-- The dropdown list
----------------------------------------------------------------------
local menu = CreateFrame("Frame", "JdruAddonMenuList", UIParent, "BackdropTemplate")
menu:SetFrameStrata("DIALOG")
menu:SetClampedToScreen(true)
menu:EnableMouse(true)
menu:Hide()
menu:SetBackdrop({
    bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
})
menu:SetBackdropColor(0.05, 0.05, 0.05, 0.92)
menu:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
tinsert(UISpecialFrames, "JdruAddonMenuList") -- Escape closes it

local emptyText = menu:CreateFontString(nil, "OVERLAY", "GameFontDisable")
emptyText:SetPoint("CENTER")
emptyText:SetText("No addon buttons found")

local rows = {}

local function TooltipSide(owner)
    local x = owner:GetCenter()
    return (x and x > GetScreenWidth() / 2) and "LEFT" or "RIGHT"
end

local function AnchorTooltip(row)
    GameTooltip:ClearAllPoints()
    if TooltipSide(menu) == "LEFT" then
        GameTooltip:SetPoint("TOPRIGHT", row, "TOPLEFT", -PADDING, 0)
    else
        GameTooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", PADDING, 0)
    end
end

local function Row_OnEnter(row)
    local e = row.entry
    if not e then return end
    if e.kind == "ldb" then
        local d = e.dataObject
        if d and d.OnTooltipShow then
            GameTooltip:SetOwner(row, "ANCHOR_NONE")
            AnchorTooltip(row)
            d.OnTooltipShow(GameTooltip)
            GameTooltip:Show()
        elseif d and d.OnEnter then
            d.OnEnter(row)
        else
            GameTooltip:SetOwner(row, "ANCHOR_NONE")
            AnchorTooltip(row)
            GameTooltip:SetText(EntryLabel(e))
            GameTooltip:Show()
        end
    else
        local b = e.button
        local fn = b and b:GetScript("OnEnter")
        if fn then
            pcall(fn, b)
            if GameTooltip:IsShown() and GameTooltip:GetOwner() == b then
                AnchorTooltip(row) -- original anchor is on the hidden button
            end
        else
            GameTooltip:SetOwner(row, "ANCHOR_NONE")
            AnchorTooltip(row)
            GameTooltip:SetText(EntryLabel(e))
            GameTooltip:Show()
        end
    end
end

local function Row_OnLeave(row)
    local e = row.entry
    if e and e.kind == "ldb" and e.dataObject and e.dataObject.OnLeave then
        e.dataObject.OnLeave(row)
    elseif e and e.kind == "button" and e.button and e.button:GetScript("OnLeave") then
        pcall(e.button:GetScript("OnLeave"), e.button)
    end
    GameTooltip:Hide()
end

local function Row_OnClick(row, mouseButton)
    local e = row.entry
    if not e then return end
    GameTooltip:Hide()
    -- Left-click usually opens a window: close the list. Other clicks often
    -- open an options menu anchored to the row, so keep the list open.
    if mouseButton == "LeftButton" then menu:Hide() end

    if e.kind == "ldb" then
        local d = e.dataObject
        if d and d.OnClick then d.OnClick(row, mouseButton) end
    else
        local b = e.button
        if b:GetScript("OnClick") then
            b:Click(mouseButton)
        else
            local down = b:GetScript("OnMouseDown")
            local up = b:GetScript("OnMouseUp")
            if down then down(b, mouseButton) end
            if up then up(b, mouseButton, true) end
        end
    end
end

local function GetRow(i)
    local row = rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, menu)
    row:SetHeight(ROW_HEIGHT)
    row:RegisterForClicks("AnyUp")

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD")
    hl:SetAllPoints()

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ICON_SIZE, ICON_SIZE)
    row.icon:SetPoint("LEFT", 4, 0)

    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.text:SetPoint("RIGHT", -4, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)

    row:SetScript("OnEnter", Row_OnEnter)
    row:SetScript("OnLeave", Row_OnLeave)
    row:SetScript("OnClick", Row_OnClick)
    rows[i] = row
    return row
end

-- Shared by the list (left-click) and the options menu (right-click).
local function AnchorBeside(frame)
    -- Sits beside the button, never above or below it, so clamping to the top
    -- or bottom of the screen can't push the frame over the button. Opens to the
    -- left unless it doesn't fit there and the right has more room.
    local openRight = false
    local left, right = toggle:GetLeft(), toggle:GetRight()
    if left and right then
        local scale = toggle:GetEffectiveScale() / frame:GetEffectiveScale()
        local roomLeft = left * scale - MENU_GAP
        local roomRight = UIParent:GetWidth() - right * scale - MENU_GAP
        openRight = roomLeft < frame:GetWidth() and roomRight > roomLeft
    end

    local edge = db.direction == "UP" and "BOTTOM" or "TOP"
    frame:ClearAllPoints()
    if openRight then
        frame:SetPoint(edge .. "LEFT", toggle, edge .. "RIGHT", MENU_GAP, 0)
    else
        frame:SetPoint(edge .. "RIGHT", toggle, edge .. "LEFT", -MENU_GAP, 0)
    end
end

local function AnchorMenu() AnchorBeside(menu) end

local function BuildMenu()
    Scan()

    local list = {}
    for _, e in pairs(entries) do
        if EntryVisible(e) then
            e.label = Truncate(StripCodes(EntryLabel(e)), MAX_CHARS)
            list[#list + 1] = e
        end
    end
    table.sort(list, function(a, b) return a.label:lower() < b.label:lower() end)

    local textWidth = 0
    for i, e in ipairs(list) do
        local row = GetRow(i)
        row.entry = e
        row.text:SetText(e.label)
        ApplyIcon(row.icon, e)
        textWidth = math.max(textWidth, row.text:GetStringWidth())
        row:Show()
    end
    for i = #list + 1, #rows do
        rows[i].entry = nil
        rows[i]:Hide()
    end

    if #list == 0 then
        emptyText:Show()
        menu:SetSize(emptyText:GetStringWidth() + PADDING * 4, ROW_HEIGHT + PADDING * 2)
    else
        emptyText:Hide()
        local rowWidth = math.ceil(4 + ICON_SIZE + 6 + textWidth + 8)
        local perCol = math.min(#list, MAX_ROWS)
        local cols = math.ceil(#list / perCol)
        for i in ipairs(list) do
            local col = math.floor((i - 1) / perCol)
            local r = (i - 1) % perCol
            local row = rows[i]
            row:SetWidth(rowWidth)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", menu, "TOPLEFT", PADDING + col * rowWidth, -PADDING - r * ROW_HEIGHT)
        end
        menu:SetSize(PADDING * 2 + cols * rowWidth, PADDING * 2 + perCol * ROW_HEIGHT)
    end
    AnchorMenu()
end

local function ToggleMenu()
    if menu:IsShown() then
        menu:Hide()
    else
        BuildMenu()
        menu:Show()
    end
end

----------------------------------------------------------------------
-- Auto-close: after a grace period (Y) from opening, the list closes once
-- the mouse has been away from it for closeDelay (X) seconds.
----------------------------------------------------------------------
local openedAt, lastHover, sinceCheck = 0, 0, 0

local function ListHovered()
    if menu:IsMouseOver() or (toggle and toggle:IsMouseOver()) then return true end
    -- An options menu an addon opened from a row (right-click) counts as the list.
    if Menu and Menu.GetManager then
        local ok, over = pcall(function()
            local open = Menu.GetManager():GetOpenMenu()
            return open and open:IsMouseOver()
        end)
        if ok and over then return true end
    end
    return false
end

menu:SetScript("OnShow", function()
    openedAt = GetTime()
    lastHover = openedAt
    sinceCheck = 0
end)

menu:SetScript("OnUpdate", function(self, elapsed)
    sinceCheck = sinceCheck + elapsed
    if sinceCheck < 0.1 then return end
    sinceCheck = 0
    if not db.autoClose then return end

    local now = GetTime()
    if ListHovered() then
        lastHover = now
    elseif now - openedAt >= db.openGrace and now - lastHover >= db.closeDelay then
        self:Hide()
    end
end)

----------------------------------------------------------------------
-- The minimap toggle button
----------------------------------------------------------------------
toggle = CreateFrame("Button", "JdruAddonMenuToggleButton", Minimap)
toggle:SetSize(31, 31)
toggle:SetFrameStrata("MEDIUM")
toggle:SetFrameLevel(Minimap:GetFrameLevel() + 8)
toggle:SetMovable(true)
toggle:SetClampedToScreen(true)
toggle:RegisterForClicks("LeftButtonUp", "RightButtonUp")
toggle:RegisterForDrag("LeftButton")
if toggle.SetDontSavePosition then toggle:SetDontSavePosition(true) end
toggle:SetHighlightTexture(136477) -- UI-Minimap-ZoomButton-Highlight

do
    local overlay = toggle:CreateTexture(nil, "OVERLAY")
    overlay:SetSize(53, 53)
    overlay:SetTexture(136430) -- MiniMap-TrackingBorder
    overlay:SetPoint("TOPLEFT")

    local bg = toggle:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetTexture(136467) -- UI-Minimap-Background
    bg:SetPoint("TOPLEFT", 7, -5)

    local icon = toggle:CreateTexture(nil, "ARTWORK")
    icon:SetSize(17, 17)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Gear_01")
    icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
    icon:SetPoint("TOPLEFT", 7, -6)
end

local function PlaceToggle()
    toggle:ClearAllPoints()
    local p = db.point
    if p then
        toggle:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        local a = math.rad(DEFAULT_ANGLE)
        local r = Minimap:GetWidth() / 2 + 5
        toggle:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
    end
end

local dragging = false

toggle:SetScript("OnDragStart", function(self)
    if db.locked then return end
    menu:Hide()
    dragging = true
    self:StartMoving()
end)

toggle:SetScript("OnDragStop", function(self)
    -- Also fires when a pinned drag was refused. The button is then still
    -- anchored to the minimap, so its offsets must not be saved as a position.
    if not dragging then return end
    dragging = false
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    db.point = { p, rp, x, y }
    PlaceToggle()
end)

local optionsOpen = false
local optionsClosedAt, mouseDownAt

local function OpenOptions(owner)
    if not MenuUtil or not MenuUtil.CreateContextMenu then
        Print("type /addonmenu for options.")
        return
    end
    local options = MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle(TITLE)
        root:CreateCheckbox("Pinned (can't drag)",
            function() return db.locked end,
            function() db.locked = not db.locked end)
        root:CreateRadio("Open downwards",
            function() return db.direction == "DOWN" end,
            function() db.direction = "DOWN"; AnchorMenu() end)
        root:CreateRadio("Open upwards",
            function() return db.direction == "UP" end,
            function() db.direction = "UP"; AnchorMenu() end)
        root:CreateButton("Reset position", function()
            db.point = nil
            PlaceToggle()
        end)

        local sub = root:CreateButton("Buttons in menu")
        local keys = {}
        for key in pairs(entries) do keys[#keys + 1] = key end
        table.sort(keys, function(a, b)
            return EntryLabel(entries[a]):lower() < EntryLabel(entries[b]):lower()
        end)
        for _, key in ipairs(keys) do
            local e = entries[key]
            sub:CreateCheckbox(Truncate(StripCodes(EntryLabel(e)), MAX_CHARS),
                function() return not db.ignore[key] end,
                function()
                    if db.ignore[key] then
                        db.ignore[key] = nil
                        Capture(e)
                    else
                        db.ignore[key] = true
                        Release(e)
                    end
                    if menu:IsShown() then BuildMenu() end
                end)
        end
        if #keys == 0 then sub:CreateTitle("None found") end
    end)
    if not options then return end

    optionsOpen = true
    options:SetClosedCallback(function()
        optionsOpen = false
        optionsClosedAt = GetTime()
    end)
    AnchorBeside(options) -- Blizzard opens it at the cursor
end

toggle:SetScript("OnMouseDown", function() mouseDownAt = GetTime() end)

toggle:SetScript("OnClick", function(self, mouseButton)
    GameTooltip:Hide()
    if mouseButton == "RightButton" then
        menu:Hide()
        -- Pressing the mouse outside the options menu closes it, so if this very
        -- click closed it, leave it closed (like left-click does with the list).
        if not optionsClosedAt or optionsClosedAt ~= mouseDownAt then
            OpenOptions(self)
        end
    else
        ToggleMenu()
    end
end)

toggle:SetScript("OnEnter", function(self)
    if menu:IsShown() or optionsOpen then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText(TITLE)
    GameTooltip:AddLine("Left-click: show addons", 1, 1, 1)
    GameTooltip:AddLine("Right-click: options", 1, 1, 1)
    if not db.locked then GameTooltip:AddLine("Drag: move", 1, 1, 1) end
    GameTooltip:Show()
end)
toggle:SetScript("OnLeave", function() GameTooltip:Hide() end)

----------------------------------------------------------------------
-- Actions (shared by the slash command and the Options panel)
----------------------------------------------------------------------
local panel -- forward declaration; refreshed after each action

local function RefreshPanel()
    if panel and panel:IsShown() and panel.Refresh then panel:Refresh() end
end

local function SetPinned(pinned)
    db.locked = pinned
    RefreshPanel()
end

local function SetDirection(dir)
    db.direction = dir
    AnchorMenu()
    RefreshPanel()
end

local function ResetPosition()
    db.point = nil
    PlaceToggle()
end

local function SetAutoClose(on)
    db.autoClose = on
    RefreshPanel()
end

local function CountEntries()
    local n = 0
    for _, e in pairs(entries) do
        if EntryVisible(e) then n = n + 1 end
    end
    return n
end

local function Rescan()
    Scan()
    if menu:IsShown() then BuildMenu() end
    RefreshPanel()
    return CountEntries()
end

----------------------------------------------------------------------
-- Options > AddOns > Jdru's Addon Menu
----------------------------------------------------------------------
local settingsCategory

local function CreateOptionsPanel()
    if not (Settings and Settings.RegisterCanvasLayoutCategory) then return end

    panel = CreateFrame("Frame")
    panel:Hide()

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(TITLE)

    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    sub:SetText("Collects addon minimap buttons into one dropdown on the minimap.")

    local function Label(anchor, text, template)
        local fs = panel:CreateFontString(nil, "ARTWORK", template or "GameFontHighlight")
        fs:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
        fs:SetText(text)
        return fs
    end

    -- Pinned
    local pin = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    pin:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", -2, -20)
    Label(pin, "Pinned (can't drag the minimap button)")
    pin:SetScript("OnClick", function(self) SetPinned(self:GetChecked() and true or false) end)

    -- Open direction
    local dirHeader = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    dirHeader:SetPoint("TOPLEFT", pin, "BOTTOMLEFT", 2, -16)
    dirHeader:SetText("Open the list")

    local down = CreateFrame("CheckButton", nil, panel, "UIRadioButtonTemplate")
    down:SetPoint("TOPLEFT", dirHeader, "BOTTOMLEFT", 0, -8)
    Label(down, "Downwards")
    down:SetScript("OnClick", function() SetDirection("DOWN") end)

    local up = CreateFrame("CheckButton", nil, panel, "UIRadioButtonTemplate")
    up:SetPoint("TOPLEFT", down, "BOTTOMLEFT", 0, -6)
    Label(up, "Upwards")
    up:SetScript("OnClick", function() SetDirection("UP") end)

    -- Auto-close
    local acHeader = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    acHeader:SetPoint("TOPLEFT", up, "BOTTOMLEFT", 0, -20)
    acHeader:SetText("Auto-close")

    local ac = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    ac:SetPoint("TOPLEFT", acHeader, "BOTTOMLEFT", -2, -6)
    Label(ac, "Close the list when the mouse moves away from it")
    ac:SetScript("OnClick", function(self) SetAutoClose(self:GetChecked() and true or false) end)

    local function Slider(anchor, label, minV, maxV, key)
        local s = CreateFrame("Slider", nil, panel, "BackdropTemplate")
        s:SetOrientation("HORIZONTAL")
        s:SetSize(220, 17)
        s:SetHitRectInsets(0, 0, -10, -10)
        s:SetBackdrop({
            bgFile   = "Interface\\Buttons\\UI-SliderBar-Background",
            edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
            tile = true, tileSize = 8, edgeSize = 8,
            insets = { left = 3, right = 3, top = 6, bottom = 6 },
        })
        s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
        s:SetMinMaxValues(minV, maxV)
        s:SetValueStep(TIME_STEP)
        s:SetObeyStepOnDrag(true)
        s:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -28)

        local title = s:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        title:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 4)
        title:SetText(label)

        local value = s:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        value:SetPoint("LEFT", s, "RIGHT", 10, 0)

        s:SetScript("OnValueChanged", function(self, v)
            v = math.floor(v / TIME_STEP + 0.5) * TIME_STEP
            value:SetText(string.format("%.1f s", v))
            if not self.refreshing then db[key] = v end
        end)

        function s:Refresh()
            self.refreshing = true
            self:SetValue(db[key])
            self.refreshing = false
            value:SetText(string.format("%.1f s", db[key]))
            self:SetEnabled(db.autoClose)
            self:SetAlpha(db.autoClose and 1 or 0.5)
        end
        return s
    end

    local grace = Slider(ac, "Keep open after opening for", GRACE_MIN, GRACE_MAX, "openGrace")
    grace:SetPoint("TOPLEFT", ac, "BOTTOMLEFT", 4, -28)
    local delay = Slider(grace, "Then close when the mouse is away for", DELAY_MIN, DELAY_MAX, "closeDelay")

    -- Reset position
    local reset = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    reset:SetSize(160, 24)
    reset:SetPoint("TOPLEFT", delay, "BOTTOMLEFT", -4, -24)
    reset:SetText("Reset position")
    reset:SetScript("OnClick", function()
        ResetPosition()
        Print("position reset.")
    end)

    -- Rescan
    local rescan = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    rescan:SetSize(160, 24)
    rescan:SetPoint("TOPLEFT", reset, "BOTTOMLEFT", 0, -8)
    rescan:SetText("Rescan buttons")
    local found = Label(rescan, "", "GameFontHighlightSmall")
    found:SetPoint("LEFT", rescan, "RIGHT", 8, 0)
    rescan:SetScript("OnClick", function()
        Print("rescanned - " .. Rescan() .. " button(s) in the menu.")
    end)

    local hint = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", rescan, "BOTTOMLEFT", 0, -16)
    hint:SetText("Right-click the minimap button to choose which addons appear in the list.")

    function panel:Refresh()
        pin:SetChecked(db.locked)
        down:SetChecked(db.direction == "DOWN")
        up:SetChecked(db.direction == "UP")
        ac:SetChecked(db.autoClose)
        grace:Refresh()
        delay:Refresh()
        found:SetText(CountEntries() .. " button(s) in the menu")
    end
    panel:SetScript("OnShow", panel.Refresh)

    settingsCategory = Settings.RegisterCanvasLayoutCategory(panel, TITLE)
    Settings.RegisterAddOnCategory(settingsCategory)
end

local function OpenSettings()
    if settingsCategory and Settings.OpenToCategory then
        Settings.OpenToCategory(settingsCategory:GetID())
        return true
    end
end

----------------------------------------------------------------------
-- Slash command
----------------------------------------------------------------------
SLASH_JDRUADDONMENU1 = "/addonmenu"
SLASH_JDRUADDONMENU2 = "/amenu"
SlashCmdList.JDRUADDONMENU = function(msg)
    local cmd = strtrim(msg or ""):lower()
    if cmd == "lock" or cmd == "pin" then
        SetPinned(true); Print("pinned.")
    elseif cmd == "unlock" or cmd == "unpin" then
        SetPinned(false); Print("unpinned - drag the button to move it.")
    elseif cmd == "up" or cmd == "down" then
        SetDirection(cmd:upper()); Print("opens " .. cmd .. "wards.")
    elseif cmd == "reset" then
        ResetPosition(); Print("position reset.")
    elseif cmd == "rescan" then
        Print("rescanned - " .. Rescan() .. " button(s) in the menu.")
    elseif cmd == "" and OpenSettings() then
        -- bare /addonmenu opens Options > AddOns > Jdru's Addon Menu
    else
        Print("/addonmenu pin | unpin | up | down | reset | rescan")
        Print("/addonmenu on its own opens the options panel.")
    end
end

----------------------------------------------------------------------
-- Events
----------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        JdruAddonMenuDB = JdruAddonMenuDB or {}
        db = JdruAddonMenuDB
        for k, v in pairs(DEFAULTS) do
            if db[k] == nil then db[k] = (type(v) == "table") and {} or v end
        end
        CreateOptionsPanel()
    elseif event == "PLAYER_LOGIN" then
        PlaceToggle()
        local lib = LibStub and LibStub("LibDBIcon-1.0", true)
        if lib and lib.RegisterCallback then
            lib.RegisterCallback(entries, "LibDBIcon_IconCreated", function(_, btn, name)
                AddLDBEntry(name, btn)
            end)
        end
        Scan()
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Addons create buttons at different times; sweep a few times.
        for _, delay in ipairs({ 1, 5, 15 }) do C_Timer.After(delay, Scan) end
    end
end)
