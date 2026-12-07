--[[ Shared.lua: the same file in every Jdru addon. Don't edit it in an addon:
change jdru-template/template/Shared.lua, then run jdru-template/sync.ps1.

Loaded first. Gives ns the addon's title, tagline, icon and version (read from
the .toc), the safe helpers, and the options page plumbing.
]]

local addonName, ns = ...

---------------------------------------------------------------------------
-- Errors. Nothing is caught silently while "Report all errors" is ticked on the
-- options page: every error ns.Try catches then goes to the error display (or
-- BugSack) with its stack. Never use a bare pcall; check.ps1 looks for one.
---------------------------------------------------------------------------
-- The saved table, found by name so this works before and without ns.db. A -dev copy
-- saves under the same name as the release.
local SAVED = (addonName:gsub("%-dev$", "")) .. "DB"

function ns.ReportingErrors()
    local saved = _G[SAVED]
    return type(saved) == "table" and saved.reportErrors == true
end

function ns.SetReportingErrors(on)
    if type(_G[SAVED]) ~= "table" then _G[SAVED] = {} end
    _G[SAVED].reportErrors = on and true or nil
end

-- Runs inside the error, so the error handler sees the whole stack
local function Report(err)
    geterrorhandler()(err)
    return err
end

-- Whether xpcall passes arguments on (retail's does); if not, they're wrapped
local XPCALL_ARGS = select(2, xpcall(function(v) return v end, Report, true)) == true

local function Guarded(fn, ...)
    if XPCALL_ARGS then return xpcall(fn, Report, ...) end
    local n, args = select("#", ...), { ... }
    return xpcall(function() return fn(unpack(args, 1, n)) end, Report)
end

-- pcall, for a call that may fail (a secret value, a missing function, a blocked
-- action): returns true and its results, or false and the error. With reporting on,
-- the error is reported too. With it off it's a plain pcall, cheap in busy code.
function ns.Try(fn, ...)
    if not ns.ReportingErrors() then return pcall(fn, ...) end
    return Guarded(fn, ...)
end

---------------------------------------------------------------------------
-- Who we are, from the .toc
---------------------------------------------------------------------------
local GetMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
local function Meta(field)
    local ok, v = ns.Try(GetMetadata, addonName, field)
    if ok and type(v) == "string" and v ~= "" then return v end
end

ns.TITLE = Meta("Title") or addonName
ns.TAGLINE = Meta("Notes") or ""
ns.ADDON_ICON = Meta("IconTexture") or "Interface\\Icons\\INV_Misc_QuestionMark"
ns.CHAT_PREFIX = "|cffffd100" .. ns.TITLE .. ":|r "

-- The release tag, e.g. "v0.1.0"; a local copy still has the packager's placeholder, so it's "dev"
do
    local version = Meta("Version")
    ns.VERSION = version and (version:find("@") and "dev" or "v" .. version:gsub("^v", "")) or nil
end
-- The title with the version after it, in grey
ns.TITLE_VERSION = ns.TITLE .. (ns.VERSION and "  |cff999999" .. ns.VERSION .. "|r" or "")

---------------------------------------------------------------------------
-- Safe helpers
---------------------------------------------------------------------------
-- Register events safely. Registering an event Forever doesn't have is an error,
-- so unknown ones are skipped. Returns how many were registered. The combat log
-- is protected and that error can't be caught: never pass it.
function ns.RegisterEvents(frame, ...)
    local valid = C_EventUtils and C_EventUtils.IsEventValid
    local n = 0
    for i = 1, select("#", ...) do
        local e = select(i, ...)
        if valid then
            if valid(e) then frame:RegisterEvent(e); n = n + 1 end
        elseif ns.Try(frame.RegisterEvent, frame, e) then
            n = n + 1
        end
    end
    return n
end

-- The same for one unit's events (UNIT_AURA, UNIT_HEALTH...): the game drops other
-- units' events before they reach Lua, which is far cheaper than filtering them.
function ns.RegisterUnitEvents(frame, unit, ...)
    local valid = C_EventUtils and C_EventUtils.IsEventValid
    local n = 0
    for i = 1, select("#", ...) do
        local e = select(i, ...)
        if (not valid or valid(e)) and ns.Try(frame.RegisterUnitEvent, frame, e, unit) then n = n + 1 end
    end
    return n
end

-- A value that's safe to compare or print: nil if the game keeps it secret
function ns.Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

-- Calls a game function that may be missing, fail or return a secret value.
-- Returns its first result, or nil.
function ns.Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = ns.Try(fn, ...)
    if not ok then return nil end
    return ns.Plain(v)
end

function ns.Print(text) print(ns.CHAT_PREFIX .. text) end

-- Runs code whose failure must always be seen: another addon's (an LDB tooltip or
-- click, a callback), or a step of ours that something else mustn't wait on. If it
-- fails, the error and its stack go to the error handler, ticked or not, and this
-- addon carries on. Returns true if it ran without error.
function ns.SafeCall(fn, ...)
    if type(fn) ~= "function" then return false end
    return (Guarded(fn, ...))
end

---------------------------------------------------------------------------
-- Windows out of the way in combat: hidden when it starts, back when it ends.
-- Only for plain frames: a secure one can't be shown or hidden in combat.
---------------------------------------------------------------------------
local combatWatched, combatHidden = {}, {}
ns.HidingForCombat = false -- true while windows are being hidden for combat: OnHide handlers check it

-- Watch a window. onRestore(frame), optional, reopens it instead of frame:Show(), and
-- may choose not to. A window opened during combat stays open.
function ns.HideInCombat(frame, onRestore)
    if combatWatched[frame] then return end
    combatWatched[frame] = onRestore or true
    frame:HookScript("OnShow", function(self) combatHidden[self] = nil end) -- opened again: not tucked away
end

local combatEvents = CreateFrame("Frame")
ns.RegisterEvents(combatEvents, "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED")
combatEvents:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
        ns.HidingForCombat = true
        for f in pairs(combatWatched) do
            if f:IsShown() then
                ns.Try(f.Hide, f)
                combatHidden[f] = true
            end
        end
        ns.HidingForCombat = false
        return
    end
    for f in pairs(combatHidden) do
        combatHidden[f] = nil
        local restore = combatWatched[f]
        if not f:IsShown() then
            if type(restore) == "function" then ns.SafeCall(restore, f) else f:Show() end
        end
    end
end)

---------------------------------------------------------------------------
-- Right-click menus, drawn like the hover tooltip (FOREVER.md). A menu's look
-- comes from its owner's menuMixin, so it's set only on frames of our own, never
-- on UIParent: that would restyle every addon's menus.
---------------------------------------------------------------------------
local TooltipMenuStyle = MenuStyleMixin and CreateFromMixins(MenuStyleMixin)
if TooltipMenuStyle then
    local inset = { left = 10, top = 10, right = 10, bottom = 10 }
    local padding = { width = 20, height = 0 }
    function TooltipMenuStyle:Generate()
        local ok, bg = ns.Try(self.AttachTemplate, self, "TooltipBackdropTemplate")
        if ok and bg then
            bg:SetAllPoints()
            bg:SetFrameLevel(self:GetFrameLevel()) -- under the menu's rows
        elseif MenuStyle1Mixin then
            MenuStyle1Mixin.Generate(self) -- the game's usual menu look
        end
    end
    function TooltipMenuStyle:GetInset() return inset end
    function TooltipMenuStyle:GetChildExtentPadding() return padding end
end

-- Stands in for UIParent as a menu's owner: shown whenever the UI is, never moved
local menuOwner = CreateFrame("Frame", nil, UIParent)
menuOwner:SetAllPoints()

-- Opens a right-click menu at the cursor. owner, optional, must be our own frame:
-- the menu closes when it hides. Returns the menu, or nil if the game has no menus.
function ns.ContextMenu(generator, owner)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return nil end
    owner = owner or menuOwner
    owner.menuMixin = TooltipMenuStyle
    return MenuUtil.CreateContextMenu(owner, generator)
end

---------------------------------------------------------------------------
-- The options page, under Options > AddOns. Options.lua builds it and hands
-- the builder to ns.RegisterOptions; every way in goes through ns.OpenOptions.
---------------------------------------------------------------------------
local category, buildOptions

-- A line of text under anchor. Returns it, to anchor the next one.
function ns.OptionsText(parent, font, anchor, y, text)
    local fs = parent:CreateFontString(nil, "OVERLAY", font)
    fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y)
    fs:SetPoint("RIGHT", parent, "RIGHT", -24, 0)
    fs:SetJustifyH("LEFT")
    fs:SetText(text)
    return fs
end

-- The top of the page: icon, title and version, tagline, and the description if
-- given. Returns the last line, to anchor what follows.
function ns.OptionsHeader(f, description)
    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetSize(40, 40)
    icon:SetPoint("TOPLEFT", 16, -16)
    icon:SetTexture(ns.ADDON_ICON)
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -2)
    title:SetText(ns.TITLE_VERSION)
    local tagline = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    tagline:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    tagline:SetText(ns.TAGLINE)

    if description then return ns.OptionsText(f, "GameFontHighlight", icon, -14, description) end
    return icon
end

-- The "Report all errors" tick box, at the bottom of the page (ETHOS 7). Every
-- options page has it: ns.RegisterOptions adds it.
function ns.OptionsErrors(f)
    local b = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    b:SetPoint("BOTTOMLEFT", 16, 36)
    local label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", b, "RIGHT", 6, 0)
    label:SetText("Report all errors")
    b:SetHitRectInsets(0, -label:GetStringWidth() - 6, 0, 0)
    local note = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    note:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -4)
    note:SetPoint("RIGHT", f, "RIGHT", -24, 0)
    note:SetJustifyH("LEFT")
    note:SetText("For finding bugs. Shows every error this addon catches, even harmless ones, in BugSack or with /console scriptErrors 1.")
    b:SetScript("OnShow", function(self) self:SetChecked(ns.ReportingErrors()) end)
    b:SetScript("OnClick", function(self) ns.SetReportingErrors(self:GetChecked()) end)
    return b
end

-- build() returns the page's frame. It runs once, at login.
function ns.RegisterOptions(build) buildOptions = build end

function ns.OpenOptions()
    if not category then return end
    if InCombatLockdown() then -- opening the panel is restricted in combat
        ns.Print("the options can't open in combat.")
        return
    end
    if Settings and Settings.OpenToCategory and category.GetID then
        Settings.OpenToCategory(category:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(category)
        InterfaceOptionsFrame_OpenToCategory(category) -- the old panel needs it twice
    end
end

local optionsEvents = CreateFrame("Frame")
ns.RegisterEvents(optionsEvents, "PLAYER_LOGIN")
optionsEvents:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    if not buildOptions then return end
    local ok = ns.SafeCall(function()
        local panel = buildOptions()
        ns.OptionsErrors(panel)
        panel.name = ns.TITLE
        if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
            category = Settings.RegisterCanvasLayoutCategory(panel, ns.TITLE)
            Settings.RegisterAddOnCategory(category)
        elseif InterfaceOptions_AddCategory then
            InterfaceOptions_AddCategory(panel)
            category = panel
        end
    end)
    if not ok then ns.Print("couldn't add the options page.") end
end)
