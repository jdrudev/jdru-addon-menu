-- Jdru Addon Menu
-- Collects addon minimap buttons into a single dropdown attached to the minimap.

local ADDON_NAME = ...
local TITLE = "Jdru Addon Menu"

----------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------
local MAX_CHARS   = 30   -- label length limit (characters, not bytes)
local ROW_HEIGHT  = 20
local ICON_SIZE   = 16
local STAR_SIZE   = 12
local STAR_WIDTH  = 20   -- clickable width of the favourite star
local HANDLE_WIDTH = 16  -- drag handle on favourites, left of the star
local SEPARATOR_HEIGHT = 9 -- gap between favourites and the rest
local MIN_ROWS    = 5    -- shortest the list can be resized to
local PADDING     = 8
local MENU_GAP    = 2    -- space between the button and the list or options
local DEFAULT_ANGLE = 225 -- degrees around the minimap: bottom-left, the usual spot for addon buttons

local DEFAULTS = {
    locked     = true,    -- "pinned": can't be dragged
    direction  = "DOWN",  -- "DOWN" or "UP"
    point      = nil,     -- saved free position when unpinned and moved
    ignore     = {},      -- [key] = true -> leave that button on the minimap
    favourites = {},      -- [key] = position -> listed first, above the separator
    maxRows    = 20,      -- rows before the list adds another column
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

-- Runs another addon's code (its tooltip, click or hover). If it fails, the error
-- goes to the error handler, so it's reported against that code rather than this
-- addon, and the menu carries on. Returns true if it ran without error.
local function SafeCall(fn, ...)
    if type(fn) ~= "function" then return false end
    local ok, err = pcall(fn, ...)
    if not ok then geterrorhandler()(err) end
    return ok
end

-- Windows out of the way in combat: hidden when it starts, back when it ends.
-- Only for plain frames: a secure one can't be shown or hidden in combat.
local combatWatched, combatHidden = {}, {}

-- Watch a window. onRestore(frame), optional, reopens it instead of frame:Show().
-- A window opened during combat stays open. Call it after the frame's own
-- SetScript("OnShow"), which would replace the hook.
local function HideInCombat(frame, onRestore)
    if combatWatched[frame] then return end
    combatWatched[frame] = onRestore or true
    frame:HookScript("OnShow", function(self) combatHidden[self] = nil end) -- opened again: not tucked away
end

local combatEvents = CreateFrame("Frame")
combatEvents:RegisterEvent("PLAYER_REGEN_DISABLED")
combatEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
combatEvents:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
        for f in pairs(combatWatched) do
            if f:IsShown() then
                pcall(f.Hide, f)
                combatHidden[f] = true
            end
        end
        return
    end
    for f in pairs(combatHidden) do
        combatHidden[f] = nil
        local restore = combatWatched[f]
        if not f:IsShown() then
            if type(restore) == "function" then SafeCall(restore, f) else f:Show() end
        end
    end
end)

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

-- Buttons to give back to the minimap once combat ends: a protected one can't be
-- re-parented in combat.
local pendingRelease = {}
local releaseWaiter = CreateFrame("Frame")

local function Release(e)
    local b = e.button
    if not b or not managed[b] then return end
    if InCombatLockdown() and b:IsProtected() then
        pendingRelease[e] = true
        releaseWaiter:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    pendingRelease[e] = nil
    managed[b] = nil
    reparenting = true
    b:SetParent(e.origParent or Minimap)
    reparenting = false
end

releaseWaiter:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    for e in pairs(pendingRelease) do
        pendingRelease[e] = nil
        if db.ignore[e.key] then Release(e) end -- still wanted on the minimap
    end
end)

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

-- A line exactly one screen pixel tall. At most UI scales a height of 1 isn't a
-- whole pixel, and snapping can round it to nothing on some rows. Call again
-- when the scale may have changed: each time the list is built.
local function OnePixelTall(tex)
    if PixelUtil and PixelUtil.SetHeight then
        PixelUtil.SetHeight(tex, 1, 1)
    else
        tex:SetHeight(1)
    end
end

local separator = menu:CreateTexture(nil, "ARTWORK")
separator:SetColorTexture(0.6, 0.6, 0.6, 0.5)
OnePixelTall(separator)
separator:Hide()

local rows = {}
local BuildMenu -- forward declaration; clicking a star rebuilds the list
local reorder   -- favourite drag state, nil unless dragging
local layout = { favCount = 0, cols = 1, rowWidth = 1 } -- as last built

-- All favourites in order, including ones that aren't in the list right now.
local function FavouriteKeys()
    local keys = {}
    for key in pairs(db.favourites) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b)
        local posA, posB = db.favourites[a], db.favourites[b]
        posA = type(posA) == "number" and posA or math.huge
        posB = type(posB) == "number" and posB or math.huge
        if posA ~= posB then return posA < posB end
        local nameA, nameB = a:sub(5):lower(), b:sub(5):lower() -- without "ldb:" / "btn:"
        if nameA ~= nameB then return nameA < nameB end
        return a < b
    end)
    return keys
end

local function SaveFavouriteOrder(keys)
    for i, key in ipairs(keys) do db.favourites[key] = i end
end

local function AddFavourite(key)
    local keys = FavouriteKeys()
    keys[#keys + 1] = key
    SaveFavouriteOrder(keys)
end

-- Moves key in front of beforeKey, or to the end without one.
local function MoveFavourite(key, beforeKey)
    local keys = {}
    for _, k in ipairs(FavouriteKeys()) do
        if k == beforeKey then keys[#keys + 1] = key end
        if k ~= key then keys[#keys + 1] = k end
    end
    if not beforeKey then keys[#keys + 1] = key end
    SaveFavouriteOrder(keys)
end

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
            if not SafeCall(d.OnTooltipShow, GameTooltip) then
                GameTooltip:SetText(EntryLabel(e))
                GameTooltip:AddLine("This addon's tooltip failed.", 0.5, 0.5, 0.5)
            end
            GameTooltip:Show()
        elseif d and d.OnEnter then
            SafeCall(d.OnEnter, row)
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
            SafeCall(fn, b)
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
        SafeCall(e.dataObject.OnLeave, row)
    elseif e and e.kind == "button" and e.button and e.button:GetScript("OnLeave") then
        SafeCall(e.button:GetScript("OnLeave"), e.button)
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
        if d and d.OnClick then SafeCall(d.OnClick, row, mouseButton) end
    else
        local b = e.button
        if b:GetScript("OnClick") then
            SafeCall(b.Click, b, mouseButton)
        else
            local down = b:GetScript("OnMouseDown")
            local up = b:GetScript("OnMouseUp")
            if down then SafeCall(down, b, mouseButton) end
            if up then SafeCall(up, b, mouseButton, true) end
        end
    end
end

-- The star is only made transparent, never hidden: it must keep receiving the
-- mouse when the cursor moves onto it from the row.
local function UpdateStar(row, hovered)
    local e = row.entry
    local favourite = e and db.favourites[e.key]
    row.star.tex:SetDesaturated(not favourite)
    if favourite then
        row.star:SetAlpha(1)
    else
        row.star:SetAlpha(hovered and 0.6 or 0)
    end
end

local function Star_OnEnter(star)
    local row = star:GetParent()
    local e = row.entry
    if not e or reorder then return end
    UpdateStar(row, true)
    row:LockHighlight()
    GameTooltip:SetOwner(star, "ANCHOR_NONE")
    AnchorTooltip(row)
    GameTooltip:SetText(db.favourites[e.key] and "Remove from favourites" or "Add to favourites")
    GameTooltip:Show()
end

local function Star_OnLeave(star)
    if reorder then return end
    local row = star:GetParent()
    UpdateStar(row, false)
    row:UnlockHighlight()
    GameTooltip:Hide()
end

local function Star_OnClick(star, mouseButton)
    local row = star:GetParent()
    local e = row.entry
    if not e then return end
    if mouseButton ~= "LeftButton" then
        Row_OnClick(row, mouseButton) -- only left-click belongs to the star
        return
    end
    if db.favourites[e.key] then
        db.favourites[e.key] = nil
    else
        AddFavourite(e.key)
    end
    GameTooltip:Hide()
    BuildMenu()
    -- The row under the cursor may now be a different addon.
    if star:IsVisible() and star:IsMouseOver() then Star_OnEnter(star) end
end

----------------------------------------------------------------------
-- Reordering favourites by their drag handle
----------------------------------------------------------------------
local HANDLE_ALPHA = 0.4

local dropMarker = CreateFrame("Frame", nil, menu)
dropMarker:SetFrameLevel(menu:GetFrameLevel() + 10) -- above the rows
dropMarker:Hide()
do
    local line = dropMarker:CreateTexture(nil, "OVERLAY")
    line:SetColorTexture(1, 0.82, 0, 1)
    line:SetAllPoints()
end

local function EndReorder(drop)
    local state = reorder
    if not state then return end
    reorder = nil
    dropMarker:Hide()
    state.row:SetAlpha(1)
    state.row:UnlockHighlight()
    state.row.handle:SetAlpha(HANDLE_ALPHA)
    GameTooltip:Hide()
    -- The slots on either side of the dragged row leave it where it is.
    local slot = state.slot
    if drop and slot and slot ~= state.from and slot ~= state.from + 1 then
        local target = slot <= layout.favCount and rows[slot].entry
        MoveFavourite(state.key, target and target.key)
        BuildMenu()
    end
end

-- Finds the slot under the cursor (the favourite is dropped in front of it) and
-- shows the marker there. Anything past the last favourite is the last slot.
local function UpdateReorder()
    local x, y = GetCursorPosition()
    local scale = menu:GetEffectiveScale()
    x = x / scale - menu:GetLeft() - PADDING
    y = menu:GetTop() - PADDING - y / scale

    local count, cols, rowWidth = layout.favCount, layout.cols, layout.rowWidth
    local favRows = math.ceil(count / cols)
    local slot
    dropMarker:ClearAllPoints()
    if cols == 1 then
        local r = math.max(0, math.min(math.floor(y / ROW_HEIGHT + 0.5), count))
        slot = r + 1
        dropMarker:SetSize(rowWidth, 2)
        dropMarker:SetPoint("LEFT", menu, "TOPLEFT", PADDING, -PADDING - r * ROW_HEIGHT)
    else
        local r = math.max(0, math.floor(y / ROW_HEIGHT))
        local col = math.max(0, math.min(math.floor(x / rowWidth + 0.5), cols))
        slot = r * cols + col + 1
        if r >= favRows or slot > count then
            slot = count + 1
            r = favRows - 1
            col = (count - 1) % cols + 1
        end
        dropMarker:SetSize(2, ROW_HEIGHT)
        dropMarker:SetPoint("TOP", menu, "TOPLEFT", PADDING + col * rowWidth, -PADDING - r * ROW_HEIGHT)
    end
    reorder.slot = slot
    dropMarker:SetShown(slot ~= reorder.from and slot ~= reorder.from + 1)
end

local function Handle_OnEnter(handle)
    if reorder then return end
    local row = handle:GetParent()
    handle:SetAlpha(1)
    row:LockHighlight()
    GameTooltip:SetOwner(handle, "ANCHOR_NONE")
    AnchorTooltip(row)
    GameTooltip:SetText("Drag to reorder")
    GameTooltip:Show()
end

local function Handle_OnLeave(handle)
    if reorder then return end
    handle:SetAlpha(HANDLE_ALPHA)
    handle:GetParent():UnlockHighlight()
    GameTooltip:Hide()
end

local function Handle_OnMouseDown(handle, mouseButton)
    local row = handle:GetParent()
    if mouseButton ~= "LeftButton" or not row.entry then return end
    GameTooltip:Hide()
    reorder = { key = row.entry.key, row = row, from = row.index }
    row:SetAlpha(0.4)
end

local function Handle_OnMouseUp(handle, mouseButton)
    if mouseButton == "LeftButton" then
        EndReorder(true)
    elseif not reorder and handle:IsMouseOver() then
        Row_OnClick(handle:GetParent(), mouseButton) -- only left belongs to the handle
    end
end

local function Handle_OnUpdate(handle)
    if not reorder or reorder.row.handle ~= handle then return end
    if IsMouseButtonDown("LeftButton") then
        UpdateReorder()
    else
        EndReorder(true)
    end
end

menu:SetScript("OnHide", function() EndReorder(false) end) -- e.g. Escape

local function GetRow(i)
    local row = rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, menu)
    row.index = i
    row:SetHeight(ROW_HEIGHT)
    row:RegisterForClicks("AnyUp")

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD")
    hl:SetAllPoints()

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ICON_SIZE, ICON_SIZE)
    row.icon:SetPoint("LEFT", 4, 0)

    local star = CreateFrame("Button", nil, row)
    star:SetSize(STAR_WIDTH, ROW_HEIGHT)
    star:SetPoint("RIGHT")
    star:RegisterForClicks("AnyUp")
    star.tex = star:CreateTexture(nil, "ARTWORK")
    star.tex:SetSize(STAR_SIZE, STAR_SIZE)
    star.tex:SetPoint("CENTER")
    star.tex:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1") -- yellow star
    star:SetScript("OnEnter", Star_OnEnter)
    star:SetScript("OnLeave", Star_OnLeave)
    star:SetScript("OnClick", Star_OnClick)
    row.star = star

    local handle = CreateFrame("Frame", nil, row)
    handle:SetSize(HANDLE_WIDTH, ROW_HEIGHT)
    handle:SetPoint("RIGHT", star, "LEFT")
    handle:EnableMouse(true)
    handle:SetAlpha(HANDLE_ALPHA)
    for n = -1, 1 do
        local line = handle:CreateTexture(nil, "ARTWORK")
        line:SetColorTexture(1, 1, 1, 1)
        line:SetSize(8, 1)
        line:SetPoint("CENTER", 0, n * 3)
    end
    handle:SetScript("OnEnter", Handle_OnEnter)
    handle:SetScript("OnLeave", Handle_OnLeave)
    handle:SetScript("OnMouseDown", Handle_OnMouseDown)
    handle:SetScript("OnMouseUp", Handle_OnMouseUp)
    handle:SetScript("OnUpdate", Handle_OnUpdate)
    handle:Hide()
    row.handle = handle

    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.text:SetPoint("RIGHT", handle, "LEFT", 0, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)

    -- Green underline on Jdru addons; width is set to the label's in BuildMenu.
    row.underline = row:CreateTexture(nil, "OVERLAY")
    row.underline:SetColorTexture(0.25, 0.9, 0.25, 1)
    OnePixelTall(row.underline)
    row.underline:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -1)
    row.underline:Hide()

    row:SetScript("OnEnter", function(self)
        if reorder then return end
        UpdateStar(self, true)
        Row_OnEnter(self)
    end)
    row:SetScript("OnLeave", function(self)
        if reorder then return end
        UpdateStar(self, false)
        Row_OnLeave(self)
    end)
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

-- Resize handle on the edge of the list that isn't anchored to the button.
-- Dragging it changes how many rows fit before another column is added.
local resize -- drag state, nil unless dragging

local grip = CreateFrame("Frame", nil, menu)
grip:SetHeight(PADDING)
grip:EnableMouse(true)

local gripLine = grip:CreateTexture(nil, "ARTWORK")
gripLine:SetColorTexture(0.8, 0.8, 0.8, 1)
gripLine:SetSize(30, 2)
gripLine:SetPoint("CENTER")
gripLine:SetAlpha(0.3)

local function ScreenRows()
    local room = UIParent:GetHeight() - PADDING * 2 - SEPARATOR_HEIGHT
    return math.max(MIN_ROWS, math.floor(room / ROW_HEIGHT))
end

local function RowsForHeight(height)
    local room = height - PADDING * 2
    if separator:IsShown() then room = room - SEPARATOR_HEIGHT end
    local n = math.floor(room / ROW_HEIGHT + 0.5)
    return math.max(MIN_ROWS, math.min(n, ScreenRows()))
end

local function CursorY()
    local _, y = GetCursorPosition()
    return y / menu:GetEffectiveScale()
end

local function ShowGripTooltip()
    GameTooltip:SetOwner(grip, db.direction == "UP" and "ANCHOR_TOP" or "ANCHOR_BOTTOM")
    if resize then
        GameTooltip:SetText("Up to " .. resize.rows .. " rows")
    else
        GameTooltip:SetText("Drag to resize")
    end
    GameTooltip:Show()
end

local function StopResize()
    if not resize then return end
    resize = nil
    gripLine:SetAlpha(grip:IsMouseOver() and 0.9 or 0.3)
    GameTooltip:Hide()
end

grip:SetScript("OnEnter", function()
    gripLine:SetAlpha(0.9)
    ShowGripTooltip()
end)

grip:SetScript("OnLeave", function()
    if resize then return end
    gripLine:SetAlpha(0.3)
    GameTooltip:Hide()
end)

grip:SetScript("OnMouseDown", function(_, mouseButton)
    if mouseButton ~= "LeftButton" then return end
    local height = menu:GetHeight()
    resize = { y = CursorY(), height = height, rows = RowsForHeight(height) }
end)

grip:SetScript("OnMouseUp", function(_, mouseButton)
    if mouseButton == "LeftButton" then StopResize() end
end)
grip:SetScript("OnHide", StopResize)

grip:SetScript("OnUpdate", function()
    if not resize then return end
    if not IsMouseButtonDown("LeftButton") then
        StopResize()
        return
    end
    local moved = CursorY() - resize.y
    if db.direction ~= "UP" then moved = -moved end
    local n = RowsForHeight(resize.height + moved)
    if n ~= resize.rows then
        resize.rows = n
        db.maxRows = n
        BuildMenu()
        ShowGripTooltip()
    end
end)

local function AnchorMenu()
    AnchorBeside(menu)
    local edge = db.direction == "UP" and "TOP" or "BOTTOM"
    grip:ClearAllPoints()
    grip:SetPoint(edge .. "LEFT", menu, edge .. "LEFT", PADDING, 0)
    grip:SetPoint(edge .. "RIGHT", menu, edge .. "RIGHT", -PADDING, 0)
end

-- A Jdru addon loaded from its dev deploy (folder "<Name>-dev") gets a grey tag.
-- Its button is named "<Name>MinimapButton" either way.
local DEV_TAG = " |cff808080dev|r"
local IsLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded

local function IsDevCopy(e)
    if e.kind ~= "button" or type(e.name) ~= "string" or not IsLoaded then return false end
    local addon = e.name:match("^(Jdru%w+)MinimapButton$")
    return addon ~= nil and IsLoaded(addon .. "-dev") == true
end

function BuildMenu()
    EndReorder(false)
    Scan()

    local list = {}
    local favCount = 0
    for _, e in pairs(entries) do
        if EntryVisible(e) then
            e.label = Truncate(StripCodes(EntryLabel(e)), MAX_CHARS)
            list[#list + 1] = e
            if db.favourites[e.key] then favCount = favCount + 1 end
        end
    end
    table.sort(list, function(a, b)
        local favA = db.favourites[a.key] or math.huge
        local favB = db.favourites[b.key] or math.huge
        if favA ~= favB then return favA < favB end
        return a.label:lower() < b.label:lower()
    end)

    local textWidth = 0
    for i, e in ipairs(list) do
        local row = GetRow(i)
        row.entry = e
        row.text:SetText(e.label)
        local jdru = type(e.name) == "string" and e.name:sub(1, 4):lower() == "jdru"
        row.underline:SetWidth(math.max(1, row.text:GetStringWidth())) -- the name only, not the dev tag
        if IsDevCopy(e) then row.text:SetText(e.label .. DEV_TAG) end
        OnePixelTall(row.underline)
        row.underline:SetShown(jdru)
        ApplyIcon(row.icon, e)
        row:UnlockHighlight()
        UpdateStar(row, false)
        row.handle:SetAlpha(HANDLE_ALPHA)
        row.handle:SetShown(favCount > 1 and i <= favCount)
        textWidth = math.max(textWidth, row.text:GetStringWidth())
        row:Show()
    end
    for i = #list + 1, #rows do
        rows[i].entry = nil
        rows[i]:Hide()
    end

    separator:Hide()
    grip:SetShown(#list > MIN_ROWS) -- short lists never need a second column
    if #list == 0 then
        emptyText:Show()
        menu:SetSize(emptyText:GetStringWidth() + PADDING * 4, ROW_HEIGHT + PADDING * 2)
    else
        emptyText:Hide()
        local rowWidth = math.ceil(4 + ICON_SIZE + 6 + textWidth + 4 + HANDLE_WIDTH + STAR_WIDTH)
        local y = PADDING

        -- Fewest columns that keep both sections together within the row limit,
        -- without getting wider than the screen.
        local maxRows = math.max(MIN_ROWS, math.min(db.maxRows, ScreenRows()))
        local maxCols = math.floor((UIParent:GetWidth() - PADDING * 2) / rowWidth)
        local cols = 1
        while cols < maxCols
            and math.ceil(favCount / cols) + math.ceil((#list - favCount) / cols) > maxRows do
            cols = cols + 1
        end
        layout.favCount, layout.cols, layout.rowWidth = favCount, cols, rowWidth

        -- Lays out list[first..last] left to right, then down, starting at y.
        local function Section(first, last)
            for i = first, last do
                local col = (i - first) % cols
                local r = math.floor((i - first) / cols)
                local row = rows[i]
                row:SetWidth(rowWidth)
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", menu, "TOPLEFT", PADDING + col * rowWidth, -y - r * ROW_HEIGHT)
            end
            y = y + math.ceil((last - first + 1) / cols) * ROW_HEIGHT
        end

        if favCount > 0 and favCount < #list then
            Section(1, favCount)
            local lineY = -y - math.floor(SEPARATOR_HEIGHT / 2)
            separator:ClearAllPoints()
            separator:SetPoint("TOPLEFT", menu, "TOPLEFT", PADDING, lineY)
            separator:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -PADDING, lineY)
            OnePixelTall(separator)
            separator:Show()
            y = y + SEPARATOR_HEIGHT
            Section(favCount + 1, #list)
        else
            Section(1, #list)
        end
        menu:SetSize(PADDING * 2 + cols * rowWidth, y + PADDING)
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
    if resize or reorder then return true end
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

-- Out of the way in a fight, and back afterwards with fresh rows
HideInCombat(menu, function()
    BuildMenu()
    menu:Show()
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
-- Options > AddOns > Jdru Addon Menu
----------------------------------------------------------------------
local settingsCategory

local function CreateOptionsPanel()
    if not (Settings and Settings.RegisterCanvasLayoutCategory) then return end

    panel = CreateFrame("Frame")
    panel:Hide()

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    -- the release tag, e.g. "v1.2.0"; a local copy still has the packager's placeholder
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local version = get and get(ADDON_NAME, "Version")
    version = type(version) == "string" and (version:find("@") and "dev" or "v" .. version:gsub("^v", "")) or nil
    title:SetText(TITLE .. (version and "  |cff999999" .. version .. "|r" or ""))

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
    hint:SetJustifyH("LEFT")
    hint:SetText("Right-click the minimap button to choose which addons appear in the list.\n"
        .. "Hover an addon in the list and click its star to make it a favourite.")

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
    if settingsCategory and InCombatLockdown() then -- opening the panel is restricted in combat
        Print("the options can't open in combat.")
        return true
    end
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
        -- bare /addonmenu opens Options > AddOns > Jdru Addon Menu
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
        SaveFavouriteOrder(FavouriteKeys()) -- number any without a position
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
