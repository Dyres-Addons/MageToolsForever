local _, MTF = ...

-- Portals: a small movable bar with a button for each teleport and portal you
-- know, teleports first, and the runes you carry for each (author-approved,
-- after PortalMage). "One button per city" (on by default; brainsenhh on
-- CurseForge, Dyre 2026-12-19) puts a city's teleport on left-click and its
-- portal on right-click, with the teleport runes in the bottom-left corner and
-- the portal runes in the bottom-right, each only while you know that spell.
-- The count is display only: the author's Mage uses legacy
-- talents that make portals free of reagents, so MTF never blocks a cast for
-- a rune count of zero; the game decides. With that talent (Reagent Economy)
-- the counts and the tooltip's rune lines are left out. The buttons are secure, so they
-- work in combat, but which spells they hold changes only out of combat.
-- When a portal opens, MTF can tell your group, and a teleport can emote
-- (Announce).

-- Classic IDs and the city each one goes to.
local TELEPORTS = {
    {spell = 3561, city = "Stormwind"},
    {spell = 3562, city = "Ironforge"},
    {spell = 3565, city = "Darnassus"},
    {spell = 3567, city = "Orgrimmar"},
    {spell = 3563, city = "Undercity"},
    {spell = 3566, city = "Thunder Bluff"},
}
local PORTALS = {
    {spell = 10059, city = "Stormwind"},
    {spell = 11416, city = "Ironforge"},
    {spell = 11419, city = "Darnassus"},
    {spell = 11417, city = "Orgrimmar"},
    {spell = 11418, city = "Undercity"},
    {spell = 11420, city = "Thunder Bluff"},
}
local RUNE_OF_TELEPORTATION = 17031
local RUNE_OF_PORTALS = 17032

-- Reagent Economy, a Legacy talent of every class: "Your class abilities no
-- longer require reagents purchaseable from vendors" (warcraft.wiki.gg). The
-- spell and its tree: TalentsForeverBook Data.lua and Wowhead Forever.
local REAGENT_ECONOMY = 1225503
local RESOURCEFULNESS_TREE = 1189

local BUTTON_SIZE = 36
local BUTTON_GAP = 6
local PADDING = 6
local GOLD = {1, 0.82, 0}
local BROWN = {0.28, 0.16, 0.07, 0.85}
local DEFAULT_POINT = {point = "CENTER", relativePoint = "CENTER", x = 260, y = -190}
local MAX_BUTTONS = #TELEPORTS + #PORTALS

local portals = {pending = false, buttons = {}, names = {}, teleports = {}, lastAnnounce = nil,
    reagentsFree = false}
local bar

local function Known(spellID)
    return C_SpellBook.IsSpellKnown(spellID) == true
end

local function Carried(itemID)
    return C_Item.GetItemCount(itemID) or 0
end

-- The client's own answer. Not confirmed in client for a Legacy talent.
local function KnowsTalent(spellID)
    return Known(spellID) or (type(IsPlayerSpell) == "function" and IsPlayerSpell(spellID) == true)
end

-- Whether the Legacy tree holds a rank of the talent, for a client whose
-- IsPlayerSpell does not count a Legacy talent (as Dyre's Buff Reminders'
-- Consumables.lua). False without C_Traits, as on Classic Era.
local TRAIT_CALLS = {"GetConfigIDByTreeID", "GetTreeNodes", "GetNodeInfo", "GetEntryInfo", "GetDefinitionInfo"}

local function TreeHasTalent(treeID, spellID)
    if type(C_Traits) ~= "table" then
        return false
    end
    for _, name in ipairs(TRAIT_CALLS) do
        if type(C_Traits[name]) ~= "function" then
            return false
        end
    end
    local config = C_Traits.GetConfigIDByTreeID(treeID)
    if MTF.IsSecret(config) or type(config) ~= "number" or config <= 0 then
        return false
    end
    for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
        local node = C_Traits.GetNodeInfo(config, nodeID)
        local rank = node and node.activeRank
        local entryID = node and (node.activeEntry and node.activeEntry.entryID or node.entryIDs and node.entryIDs[1])
        if entryID and not MTF.IsSecret(rank) and type(rank) == "number" and rank > 0 then
            local entry = C_Traits.GetEntryInfo(config, entryID)
            local definition = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
            if definition and not MTF.IsSecret(definition.spellID) and definition.spellID == spellID then
                return true
            end
        end
    end
    return false
end

-- What each shown button casts: `left` and `right` are {spell, rune}, or nil
-- for a click that does nothing.
local function Spell(entry, rune)
    if Known(entry.spell) then
        return {spell = entry.spell, rune = rune}
    end
end

-- One button per spell you know, teleports first; or, combined, one per city
-- with a known teleport or portal, the teleport on left-click and the portal on
-- right-click (TELEPORTS and PORTALS list the cities in the same order).
local function KnownButtons()
    local known = {}
    if MTF.db.portals.combine then
        for index, teleport in ipairs(TELEPORTS) do
            local left = Spell(teleport, RUNE_OF_TELEPORTATION)
            local right = Spell(PORTALS[index], RUNE_OF_PORTALS)
            if left or right then
                known[#known + 1] = {city = teleport.city, left = left, right = right}
            end
        end
        return known
    end
    for _, group in ipairs({{TELEPORTS, RUNE_OF_TELEPORTATION}, {PORTALS, RUNE_OF_PORTALS}}) do
        for _, entry in ipairs(group[1]) do
            local left = Spell(entry, group[2])
            if left then
                known[#known + 1] = {city = entry.city, left = left}
            end
        end
    end
    return known
end

local function RuneLine(prefix, cast)
    local rune = C_Item.GetItemInfo(cast.rune)
    return string.format("%s%s carried: %d", prefix, rune or "Runes", Carried(cast.rune))
end

local function ShowTooltip(button)
    local entry = button.entry
    if not entry then
        return
    end
    GameTooltip:SetOwner(button, MTF.BarTooltipAnchor(bar, MTF.portalWidget))
    if not portals.combined then
        GameTooltip:SetText(C_Spell.GetSpellName(entry.left.spell) or entry.city, GOLD[1], GOLD[2], GOLD[3])
        if not portals.reagentsFree then
            GameTooltip:AddLine(RuneLine("", entry.left), 1, 1, 1, true)
        end
        GameTooltip:Show()
        return
    end
    GameTooltip:SetText(entry.city, GOLD[1], GOLD[2], GOLD[3])
    for _, click in ipairs({{"Left-click", entry.left}, {"Right-click", entry.right}}) do
        local cast = click[2]
        if cast then
            GameTooltip:AddLine(string.format("%s: %s", click[1], C_Spell.GetSpellName(cast.spell) or entry.city),
                1, 1, 1, true)
            if not portals.reagentsFree then
                GameTooltip:AddLine(RuneLine("  ", cast), 0.8, 0.8, 0.8, true)
            end
        end
    end
    GameTooltip:Show()
end

-- A click's secure action: a spell, or none.
local function SetClick(button, number, cast)
    button:SetAttribute("type" .. number, cast and "spell" or nil)
    button:SetAttribute("spell" .. number, cast and cast.spell or nil)
end

-- Out of combat only: which spells the buttons hold, and the bar's size.
local function ApplySpells()
    if InCombatLockdown() then
        portals.pending = true
        return
    end
    portals.pending = false
    local known = KnownButtons()
    -- The buttons' shape, kept until the next out-of-combat apply.
    portals.combined = MTF.db.portals.combine == true
    for index, button in ipairs(portals.buttons) do
        local entry = known[index]
        button.entry = entry
        SetClick(button, 1, entry and entry.left)
        SetClick(button, 2, entry and entry.right)
        if entry then
            button.icon:SetTexture(C_Spell.GetSpellTexture((entry.left or entry.right).spell))
            button:Show()
        else
            button:Hide()
        end
    end
    -- One button per spell you know: the toolkit resizes the bar from its
    -- center. Dyre's Toolkit 2.18.0 lays the shown ones out as a row or a
    -- column; an older one, the row placed in CreateButton.
    if MTF.HasBarLayout() then
        local shown = {}
        for index = 1, #known do
            shown[index] = portals.buttons[index]
        end
        MTF.portalWidget:LayoutButtons(shown, {size = BUTTON_SIZE, gap = BUTTON_GAP, padding = PADDING})
    else
        local count = math.max(1, #known)
        bar:SetContentSize(PADDING * 2 + BUTTON_SIZE * count + BUTTON_GAP * (count - 1), PADDING * 2 + BUTTON_SIZE)
    end
    -- Shown while unlocked even with nothing known, so it can be placed.
    if MTF.db.portals.enabled and (#known > 0 or not MTF.db.locked) then
        bar:Show()
    else
        bar:Hide()
    end
end

-- Rune counts change with your bags, also in combat: plain text. A single
-- spell's count is bottom right; combined, the teleport's is bottom left and
-- the portal's bottom right, each only while you know that spell. None while
-- Reagent Economy makes the spells free: a 0 would look like you can't cast.
local function CountText(cast)
    return cast and not portals.reagentsFree and Carried(cast.rune) or ""
end

local function UpdateCounts()
    local combine = portals.combined
    for _, button in ipairs(portals.buttons) do
        local entry = button.entry
        if entry then
            if combine then
                button.countLeft:SetText(CountText(entry.left))
                button.count:SetText(CountText(entry.right))
            else
                button.countLeft:SetText("")
                button.count:SetText(CountText(entry.left))
            end
        end
    end
end

function MTF.RefreshPortals()
    if not bar then
        return
    end
    portals.reagentsFree = KnowsTalent(REAGENT_ECONOMY) or TreeHasTalent(RESOURCEFULNESS_TREE, REAGENT_ECONOMY)
    ApplySpells()
    UpdateCounts()
end


local function CreateButton(index)
    local button = CreateFrame("Button", "MageToolsForeverPortal" .. index, bar, "SecureActionButtonTemplate")
    button:SetSize(BUTTON_SIZE, BUTTON_SIZE)
    if not MTF.HasBarLayout() then
        button:SetPoint("LEFT", bar, "LEFT", PADDING + (index - 1) * (BUTTON_SIZE + BUTTON_GAP), 0)
    end
    button:RegisterForClicks("AnyUp", "AnyDown")
    button:SetAttribute("useOnKeyDown", false)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetAllPoints()
    button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    local border = CreateFrame("Frame", nil, button, "BackdropTemplate")
    border:SetPoint("TOPLEFT", -3, 3)
    border:SetPoint("BOTTOMRIGHT", 3, -3)
    border:SetBackdrop({edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 10})
    border:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3])
    button.count = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    button.count:SetPoint("BOTTOMRIGHT", -2, 2)
    button.countLeft = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    button.countLeft:SetPoint("BOTTOMLEFT", 2, 2)
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    button:Hide()
    return button
end

-- Announce ----------------------------------------------------------------------
-- A portal you open is told to your raid or party (author-approved), never to
-- Say: the game blocks Say from AddOns outdoors outside a key press or click.
-- A cast is announced once.

local ANNOUNCE_REPEAT_SECONDS = 5
-- The game blocks emotes from AddOns outside a key press or click, so the
-- teleport emote waits for your next one, as WTF's emotes do; a loading
-- screen comes first, so it waits longer than WTF's.
local EMOTE_INPUT_WAIT = 60

local function SendChat(message, chatType)
    -- Forever blocks chat from AddOns in some fights; a send then is
    -- ADDON_ACTION_BLOCKED, so the line is dropped.
    if MTF.ChatLocked() then
        return
    end
    local send = type(C_ChatInfo) == "table" and C_ChatInfo.SendChatMessage or SendChatMessage
    send(message, chatType)
end

-- Your full name, "Dyre Smith", as %T is everywhere else.
local function PlayerName()
    local first, last = UnitName("player")
    if type(last) == "string" and last ~= "" then
        return first .. " " .. last
    end
    return first
end

local function EmoteTeleport(entry)
    local announce = MTF.db.announce
    if not announce.teleportEmote then
        return
    end
    local castAt = GetTime()
    MTF.RunOnNextInput(function()
        if GetTime() - castAt <= EMOTE_INPUT_WAIT then
            local values = {D = entry.city, Z = GetZoneText(), T = PlayerName()}
            SendChat(MTF.FormatAnnouncement(announce.teleportEmoteText, values), "EMOTE")
        end
    end)
end

local function GroupChannel()
    if IsInRaid() then
        return "RAID"
    end
    if IsInGroup() then
        return "PARTY"
    end
end

local function OnCast(spellID)
    if MTF.IsSecret(spellID) or type(spellID) ~= "number" then
        return
    end
    local name = C_Spell.GetSpellName(spellID)
    if portals.teleports[name] then
        EmoteTeleport(portals.teleports[name])
        return
    end
    local entry = portals.names[name]
    local announce = MTF.db.announce
    if not entry or not announce.portalGroup then
        return
    end
    local channel = GroupChannel()
    local now = GetTime()
    if not channel or (portals.lastAnnounce and now - portals.lastAnnounce < ANNOUNCE_REPEAT_SECONDS) then
        return
    end
    portals.lastAnnounce = now
    SendChat(MTF.FormatAnnouncement(announce.portalGroupText, {D = entry.city}), channel)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local _, _, spellID = ...
        OnCast(spellID)
    elseif event == "BAG_UPDATE_DELAYED" then
        UpdateCounts()
    elseif event == "PLAYER_REGEN_ENABLED" then
        if portals.pending then
            MTF.RefreshPortals()
        end
    else
        MTF.RefreshPortals()
    end
end)

function MTF.InitializePortals()
    bar = CreateFrame("Frame", "MageToolsForeverPortals", UIParent, "BackdropTemplate")
    bar:SetBackdrop({bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
        insets = {left = 3, right = 3, top = 3, bottom = 3}})
    bar:SetBackdropColor(BROWN[1], BROWN[2], BROWN[3], BROWN[4])
    bar:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3])
    MTF.portalBar = bar
    for index = 1, MAX_BUTTONS do
        portals.buttons[index] = CreateButton(index)
    end
    -- A visible bar of buttons, so it takes clicks also while locked; it holds
    -- secure buttons, so the toolkit changes it only out of combat.
    MTF.portalWidget = MTF.toolkit.CreateWidget({
        addon = "MageToolsForever", key = "portals", title = "Portals", frame = bar, store = MTF.db.portals,
        width = PADDING * 2 + BUTTON_SIZE, height = PADDING * 2 + BUTTON_SIZE, point = DEFAULT_POINT,
        mouse = "always",
        sizes = {scale = {min = MTF.SCALE_MIN, max = MTF.SCALE_MAX, step = MTF.SCALE_STEP, default = MTF.DEFAULT_SCALE}},
    })
    -- The buttons cover most of the bar: a drag that starts on one moves it.
    for _, button in ipairs(portals.buttons) do
        MTF.portalWidget:AddDragHandle(button)
    end
    for _, group in ipairs({TELEPORTS, PORTALS}) do
        local names = group == PORTALS and portals.names or portals.teleports
        for _, entry in ipairs(group) do
            local name = C_Spell.GetSpellName(entry.spell)
            if name then
                names[name] = entry
            end
        end
    end
    for _, event in ipairs({"BAG_UPDATE_DELAYED", "SPELLS_CHANGED", "PLAYER_REGEN_ENABLED",
        "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP"}) do
        events:RegisterEvent(event)
    end
    -- A Legacy talent bought or removed.
    if type(C_EventUtils) == "table" and type(C_EventUtils.IsEventValid) == "function"
            and C_EventUtils.IsEventValid("TRAIT_CONFIG_UPDATED") then
        events:RegisterEvent("TRAIT_CONFIG_UPDATED")
    end
    events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    MTF.RefreshPortals()
end

-- /mtf debug_portals: each teleport and portal as the client knows it, and the runes.
function MTF.ReportPortalsDebug()
    for _, group in ipairs({{"teleport", TELEPORTS}, {"portal", PORTALS}}) do
        for _, entry in ipairs(group[2]) do
            -- The client returns no value for an unknown spell; tostring needs one.
            local name = C_Spell.GetSpellName(entry.spell)
            MTF.Report(string.format("debug_portals %s %s spell=%d name=%s known=%s", group[1], entry.city,
                entry.spell, tostring(name), tostring(Known(entry.spell))))
        end
    end
    MTF.Report(string.format("debug_portals runes teleportation=%d portals=%d bar=%s",
        Carried(RUNE_OF_TELEPORTATION), Carried(RUNE_OF_PORTALS), tostring(bar ~= nil and bar:IsShown())))
    MTF.Report(string.format("debug_portals reagentEconomy shown=%s known=%s tree=%s",
        tostring(portals.reagentsFree), tostring(KnowsTalent(REAGENT_ECONOMY)),
        tostring(TreeHasTalent(RESOURCEFULNESS_TREE, REAGENT_ECONOMY))))
end
