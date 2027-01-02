--[[ Rally - raid buff assignments for all classes (WotLK 3.3.5)
     Paladins (blessings) and warriors (shouts) are assigned in the /rally
     window; every other buffer class casts its standard buff by presumption
     (druids add Thorns on top of Gift of the Wild). Assignments sync over
     addon messages (Sync.lua owns all message traffic, incl. PallyPower).
     One button casts the next buff that is missing
     (greater buffs, falling back to lesser buffs when out of reagents).
     It then uses drums and runescrolls (any group) and scrolls (10 or fewer)
     from the bags when someone lacks the equivalent buff.
     /rally        toggle the assignment window
     /rally auto   auto-assign everyone
     /rally reset  clear all assignments
     /rally log    log every sync message (sent and received) to chat
     /rally debug  fake raid of random classes to preview the window

     File layout: Data (buff tables) > Helpers > Debug raid > Assignment
     window > Cast button (scan, arming, list) > Events > Slash.
     A 1 Hz driver refreshes the button; everything else is
     event driven.
]]

Rally = Rally or {} -- Skin.lua adds Rally.Skin
local ME = UnitName("player")
local _, MY_CLASS = UnitClass("player") -- never changes, so looked up once
local assigns -- the assignment table in use: real RallyDB.assign, or fake in debug

function Rally.Assigns() return assigns end -- Sync.lua reads and writes the table in use
-- per-player exceptions, normal blessings: singles[paladin][player] = assign key
-- (an empty table is an explicit "none" and gets synced; nil is "don't know")
local singles
function Rally.Singles() return singles end

---------------------------------------------------------------------------
-- Logging
---------------------------------------------------------------------------
local TAG = "|cff33ff99Rally|r"
local ADDON_VERSION = GetAddOnMetadata("Rally", "Version") or "?"
local function Log(msg) DEFAULT_CHAT_FRAME:AddMessage(TAG .. " " .. msg) end
local function LogLoad(hint) Log("v" .. ADDON_VERSION .. " loaded." .. (hint and (" " .. hint) or "")) end

---------------------------------------------------------------------------
-- Data
---------------------------------------------------------------------------
-- Spells are given by id (rank 1); the localized names the API wants are looked
-- up once below, so nothing here depends on the client language.
-- spell  = greater/group version (needs reagents)
-- lesser = single-target fallback, used when reagents are missing
-- self   = true: cast on yourself (shouts, horn); others need a target
-- reach  = how far a self buff spreads from you (it hits the group around
--          the caster, so that radius matters, not the cast range)
-- classes = who gains anything from it, however little (nil: everyone); others
--          are never listed or buffed with it. By class only, so hybrids get
--          what any of their specs uses.
local function Set(words)
	local set = {}
	for word in words:gmatch("%u+") do set[word] = true end
	return set
end
local MANA = Set("PALADIN HUNTER PRIEST SHAMAN MAGE WARLOCK DRUID")
local PHYSICAL = Set("WARRIOR PALADIN HUNTER ROGUE DEATHKNIGHT SHAMAN DRUID") -- attack power, agility
local BUFFS = {
	KINGS   = { label = "Kings",  spell = 25898, lesser = 20217 },
	MIGHT   = { label = "Might",  spell = 25782, lesser = 19740, classes = PHYSICAL },
	WISDOM  = { label = "Wisdom", spell = 25894, lesser = 19742, classes = MANA },
	SANC    = { label = "Sanct",  spell = 25899, lesser = 20911 },
	FORT    = { label = "Fort",   spell = 21562, lesser = 1243, self = true, reach = 30 },
	SPIRIT  = { label = "Spirit", spell = 27681, lesser = 14752, self = true, reach = 30, classes = MANA },
	SHADOW  = { label = "ShadP",  spell = 27683, lesser = 976, self = true, reach = 30 },
	MARK    = { label = "Wild",   spell = 21849, lesser = 1126, self = true, reach = 30 },
	THORNS  = { label = "Thorns", spell = 467 },
	AI      = { label = "Int",    spell = 23028, lesser = 1459, self = true, reach = 30, classes = MANA },
	BSHOUT  = { label = "BShout", spell = 6673, self = true, reach = 100, classes = PHYSICAL },
	CSHOUT  = { label = "CShout", spell = 469, self = true, reach = 30 },
	HORN    = { label = "Horn",   spell = 57330, self = true, reach = 30, classes = PHYSICAL },
	-- resurrections: not assignable, only used for the dead check
	REZ_PALADIN = { label = "Redemption",       spell = 7328 },
	REZ_PRIEST  = { label = "Resurrection",     spell = 2006 },
	REZ_SHAMAN  = { label = "Ancestral Spirit", spell = 2008 },
	REZ_DRUID   = { label = "Revive",           spell = 50769 },
}
for _, buff in pairs(BUFFS) do
	buff.id = buff.spell
	buff.spell = GetSpellInfo(buff.id)
	buff.lesser = buff.lesser and GetSpellInfo(buff.lesser)
	buff.auras = buff.lesser and { buff.lesser, buff.spell } or { buff.spell }
end

-- Scrolls: item ids from rank 1 up, the scroll's own aura, then the class buffs
-- it does not stack with (Dalaran Intellect/Brilliance, Fel Intelligence,
-- Strength of Earth, Devotion Aura and the buffs above).
-- group = true: drums and runescrolls, one use covers the whole group (first in
-- the list, so each raider is checked for them first).
local SCROLLS = {
	{ key = "DRUM_KINGS",  group = true, items = { 49633 }, auras = { 69378, 20217, 25898 } },
	{ key = "DRUM_WILD",   group = true, items = { 49634 }, auras = { 69381, 1126, 21849 } },
	{ key = "RUNE_FORT",   group = true, items = { 49632 }, auras = { 69377, 69385, 1243, 21562 } },
	{ key = "SCROLL_STAMINA",    items = { 1180, 1711, 4422, 10307, 27502, 33461, 37093, 37094 }, auras = { 8099, 1243, 21562, 69377, 69385 } },
	{ key = "SCROLL_INTELLECT",  items = { 955, 2290, 4419, 10308, 27499, 33458, 37091, 37092 }, auras = { 8096, 1459, 23028, 61024, 61316, 54424 },
		classes = MANA },
	{ key = "SCROLL_SPIRIT",     items = { 1181, 1712, 4424, 10306, 27501, 33460, 37097, 37098 }, auras = { 8112, 14752, 27681, 54424 },
		classes = MANA },
	{ key = "SCROLL_STRENGTH",   items = { 954, 2289, 4426, 10310, 27503, 33462, 43465, 43466 }, auras = { 8118, 57330, 58646 },
		classes = PHYSICAL },
	{ key = "SCROLL_AGILITY",    items = { 3012, 1477, 4425, 10309, 27498, 33457, 43463, 43464 }, auras = { 8115, 57330, 58646 },
		classes = PHYSICAL },
	{ key = "SCROLL_PROTECTION", items = { 3013, 1478, 4421, 10305, 27500, 33459, 43467, 43468 }, auras = { 8091, 1126, 21849, 465, 69381 } },
}
local SCROLL_ITEMS = {} -- item id -> its scroll, rank and item string
local scrollHeld = {} -- scroll key -> name -> time: just clicked, the aura may not show yet
for _, scroll in ipairs(SCROLLS) do
	local auras = {}
	for _, id in ipairs(scroll.auras) do auras[#auras + 1] = GetSpellInfo(id) end -- no holes
	assert(not BUFFS[scroll.key], scroll.key) -- a scroll must not overwrite a buff
	BUFFS[scroll.key] = { auras = auras, classes = scroll.classes } -- icon comes from the bag item
	scrollHeld[scroll.key] = {}
	for rank, id in ipairs(scroll.items) do SCROLL_ITEMS[id] = { scroll = scroll, rank = rank, item = "item:" .. id } end
end

local function Benefits(key, class)
	local classes = BUFFS[key].classes
	return not classes or classes[class]
end

local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local ICON_CROP = { 0.07, 0.93, 0.07, 0.93 }

local function BuffIcon(key)
	local buff = BUFFS[key]
	if not buff.icon then
		buff.icon = select(3, GetSpellInfo(buff.id)) -- by id: works even if the spell isn't known
	end
	return buff.icon or FALLBACK_ICON
end

-- what a cell can be set to; each option casts one or more buffs
local ASSIGN = {
	KINGS  = { label = "Kings",  buffs = { "KINGS" } },
	MIGHT  = { label = "Might",  buffs = { "MIGHT" } },
	WISDOM = { label = "Wisdom", buffs = { "WISDOM" } },
	SANC   = { label = "Sanct",  buffs = { "SANC" } },
	PRIEST = { label = "All",    buffs = { "FORT", "SPIRIT", "SHADOW" } },
	MARK   = { label = "Wild",   buffs = { "MARK" } },
	DRUID  = { label = "Wild+",  buffs = { "MARK", "THORNS" } }, -- presumed druid combo
	AI     = { label = "Int",    buffs = { "AI" } },
	BSHOUT = { label = "BShout", buffs = { "BSHOUT" } },
	CSHOUT = { label = "CShout", buffs = { "CSHOUT" } },
	HORN   = { label = "Horn",   buffs = { "HORN" } },
}

-- spell options per buffer class. Paladins and warriors are listed and
-- assigned in the /rally window; for everyone else the standard buffs are
-- presumed.
local CASTERS = {
	PALADIN     = { "KINGS", "MIGHT", "WISDOM", "SANC" },
	PRIEST      = { "PRIEST" }, -- priests cast all three buffs
	DRUID       = { "DRUID" }, -- druids cast Wild and Thorns
	MAGE        = { "AI" },
	WARRIOR     = { "BSHOUT", "CSHOUT" },
	DEATHKNIGHT = { "HORN" },
}

-- classes that can resurrect; dead raiders come before any buff
local REZ = { PALADIN = "REZ_PALADIN", PRIEST = "REZ_PRIEST", SHAMAN = "REZ_SHAMAN", DRUID = "REZ_DRUID" }

-- classes that get a row (and a saved assignment) in the /rally window
local GRID = { PALADIN = true, WARRIOR = true }

-- target class columns (order matters for the sync message)
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "DEATHKNIGHT", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }

local BLESSINGS = {} -- what an exception can be
for _, key in ipairs(CASTERS.PALADIN) do BLESSINGS[key] = true end

Rally.GRID, Rally.CLASSES, Rally.ASSIGN, Rally.BLESSINGS = GRID, CLASSES, ASSIGN, BLESSINGS -- Sync.lua wire format

-- auto-assign: blessings per target class in order of priority.
-- Paladin #1 (by name) gets entry 1, paladin #2 gets entry 2, ...
local PALADIN_PRIORITY = {
	WARRIOR     = { "KINGS", "MIGHT", "SANC" },
	DEATHKNIGHT = { "KINGS", "MIGHT", "SANC" },
	ROGUE       = { "KINGS", "MIGHT" },
	HUNTER      = { "KINGS", "MIGHT", "WISDOM" },
	PALADIN     = { "KINGS", "WISDOM", "MIGHT", "SANC" },
	SHAMAN      = { "KINGS", "WISDOM", "MIGHT" },
	DRUID       = { "KINGS", "WISDOM", "MIGHT" },
	PRIEST      = { "KINGS", "WISDOM" },
	MAGE        = { "KINGS", "WISDOM" },
	WARLOCK     = { "KINGS", "WISDOM" },
}

local REBUFF_BELOW = 60 -- seconds left before a buff counts as "missing"

-- presumed standard buffs: priests cast all three prayers, druids cast
-- Wild and Thorns; unassigned warriors alternate the two shouts by position
local function PresumedRow(class, indexInClass)
	local key = CASTERS[class][1]
	if class == "WARRIOR" then key = (indexInClass % 2 == 1) and "BSHOUT" or "CSHOUT" end
	local row = {}
	for _, c in ipairs(CLASSES) do row[c] = key end
	return row
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Size(obj, w, h)
	obj:SetWidth(w)
	obj:SetHeight(h)
end

local function SetShown(obj, shown)
	if shown then obj:Show() else obj:Hide() end
end

-- Unit lists are built once per group size and shared: callers only read them,
-- so the per-second scans allocate no tables or "raidN" strings.
local raidLists, partyLists = {}, {}
local function Units()
	local n = GetNumRaidMembers()
	if n > 0 then
		local t = raidLists[n]
		if not t then
			t = {}
			for i = 1, n do t[i] = "raid" .. i end
			raidLists[n] = t
		end
		return t
	end
	n = GetNumPartyMembers()
	local t = partyLists[n]
	if not t then
		t = { "player" }
		for i = 1, n do t[i + 1] = "party" .. i end
		partyLists[n] = t
	end
	return t
end

Rally.Units = Units -- Sync.lua shares it

local function IsOfficer()
	if GetNumRaidMembers() > 0 then return IsRaidLeader() or IsRaidOfficer() end
	if GetNumPartyMembers() > 0 then return IsPartyLeader() end
	return true
end

local function SenderIsOfficer(name)
	local n = GetNumRaidMembers()
	if n > 0 then
		for i = 1, n do
			local rname, rank = GetRaidRosterInfo(i)
			if rname == name then return rank and rank > 0 end
		end
	else
		for i = 1, GetNumPartyMembers() do
			if UnitName("party" .. i) == name then return UnitIsPartyLeader("party" .. i) end
		end
	end
	return false
end
Rally.IsOfficer, Rally.SenderIsOfficer = IsOfficer, SenderIsOfficer -- Sync.lua authority checks

---------------------------------------------------------------------------
-- Debug: fake raid of random classes to preview the window (/rally debug)
---------------------------------------------------------------------------
local debugOn, fakeRoster = false
function Rally.DebugOn() return debugOn end -- Sync.lua ignores real traffic in debug
local SYL_A = { "Al", "Bra", "Cyn", "Drak", "Elu", "Fen", "Grim", "Hal", "Kor", "Lyr", "Mor", "Sel", "Thra", "Vor" }
local SYL_B = { "ad", "din", "gar", "ion", "ka", "mon", "rus", "sha", "tha", "var", "wyn", "zil" }

local function CanEdit(caster) return debugOn or caster == ME or IsOfficer() end

local function ByClassName(a, b)
	if a.class ~= b.class then return a.class < b.class end
	return a.name < b.name
end

local function MakeFakeRoster()
	local list, seen = {}, {}
	for i = 1, 25 do
		local name
		repeat
			name = SYL_A[math.random(#SYL_A)] .. SYL_B[math.random(#SYL_B)]
		until not seen[name]
		seen[name] = true
		-- first three slots are paladins so the window always has rows to show
		list[#list + 1] = { name = name, class = i <= 3 and "PALADIN" or CLASSES[math.random(#CLASSES)] }
	end
	table.sort(list, ByClassName)
	return list
end

local function Roster() -- the paladins and warriors in the group
	local list = {}
	if debugOn then
		for _, r in ipairs(fakeRoster) do
			if GRID[r.class] then list[#list + 1] = r end
		end
		return list -- already sorted
	end
	for _, u in ipairs(Units()) do
		local _, class = UnitClass(u)
		local name = GRID[class] and UnitName(u)
		if name then list[#list + 1] = { name = name, class = class } end
	end
	table.sort(list, ByClassName)
	return list
end

Rally.Roster = Roster -- Sync.lua enumerates grid casters for SyncAll

---------------------------------------------------------------------------
-- Assignment window
---------------------------------------------------------------------------
-- window layout: square cells with generous spacing
local NAME_W, CELL, GAP, PAD = 130, 40, 6, 26
local PITCH, ROW_H = CELL + GAP, CELL + 6
local ROWS_TOP = 84 -- distance from the window top to the first row
local frame, rows = nil, {}

-- let Skin.lua (Blizzard art or ElvUI) restyle a widget; never breaks the addon
local skinFailed
local function Skin(kind, ...)
	if not Rally.Skin or skinFailed then return end
	local ok, err = pcall(Rally.Skin, kind, ...)
	if not ok then
		skinFailed = true
		Log("skin error: " .. tostring(err))
	end
end

-- show the option's buff icons in a cell: one big icon, or a 2x2 mini grid
local function SetCellIcons(cell, key)
	local buffs = key and ASSIGN[key].buffs
	local n = buffs and #buffs or 0
	local half = (CELL - 4) / 2
	for i, tex in ipairs(cell.icons) do
		if i <= n then
			tex:SetTexture(BuffIcon(buffs[i]))
			tex:ClearAllPoints()
			if n == 1 then
				tex:SetPoint("TOPLEFT", 2, -2)
				tex:SetPoint("BOTTOMRIGHT", -2, 2)
			else
				Size(tex, half, half)
				tex:SetPoint("TOPLEFT", 2 + ((i - 1) % 2) * half, -2 - math.floor((i - 1) / 2) * half)
			end
			tex:Show()
		else
			tex:Hide()
		end
	end
end

local NO_ROW = {} -- read only

-- what a cell shows: a blessing the class gains nothing from (saved earlier or
-- sent by PallyPower) reads as unassigned
local function CellKey(caster, casterClass, class)
	local key = (assigns[caster] or NO_ROW)[class]
	if casterClass == "PALADIN" and key and not Benefits(key, class) then return nil end
	return key
end

local names = {}
-- the group's players of a class; one reused table, good until the next call
local function ClassNames(class)
	wipe(names)
	if debugOn then
		for _, r in ipairs(fakeRoster) do
			if r.class == class then names[#names + 1] = r.name end
		end
	else
		for _, u in ipairs(Units()) do
			local _, uclass = UnitClass(u)
			local name = uclass == class and UnitName(u)
			if name then names[#names + 1] = name end
		end
	end
	table.sort(names)
	return names
end

local function HasSingles(caster, class)
	local t = singles[caster]
	if not t or not next(t) then return false end
	for _, name in ipairs(ClassNames(class)) do
		if t[name] then return true end
	end
	return false
end

-- class nil: every exception of that paladin
local function DropSingles(caster, class)
	local t = singles[caster]
	if not t then return end
	if not class then wipe(t) return end
	for _, name in ipairs(ClassNames(class)) do t[name] = nil end
end
Rally.DropSingles = DropSingles -- Sync.lua: PallyPower reassigned a class

local function ShowCellTooltip(cell, row, class)
	local key = CellKey(row.caster, row.class, class)
	GameTooltip:SetOwner(cell, "ANCHOR_RIGHT")
	GameTooltip:SetText(row.caster .. " > " .. LOCALIZED_CLASS_NAMES_MALE[class])
	if key then
		for _, bkey in ipairs(ASSIGN[key].buffs) do
			GameTooltip:AddLine(BUFFS[bkey].spell, 1, 1, 1)
		end
	else
		GameTooltip:AddLine("Not assigned", 0.6, 0.6, 0.6)
	end
	for _, name in ipairs(ClassNames(class)) do
		local single = (singles[row.caster] or NO_ROW)[name]
		if single then GameTooltip:AddLine(name .. ": " .. BUFFS[ASSIGN[single].buffs[1]].lesser) end
	end
	GameTooltip:Show()
end

-- assigning a class (or the whole row) removes its exceptions
local function Assign(caster, casterClass, targetClass, value, wholeRow)
	if not CanEdit(caster) then return end
	local paladin = casterClass == "PALADIN"
	local row = assigns[caster]
	if not row then row = {}; assigns[caster] = row end
	if wholeRow then
		-- classes that gain nothing from the blessing get none
		for _, class in ipairs(CLASSES) do
			local none = paladin and value and not Benefits(value, class)
			row[class] = not none and value or nil
		end
	else
		row[targetClass] = value
	end
	if paladin then
		singles[caster] = singles[caster] or {}
		DropSingles(caster, not wholeRow and targetClass or nil)
	end
	Rally.SendRow(caster)
	Rally_Refresh()
end

local function Cycle(caster, casterClass, targetClass, dir, wholeRow)
	local list = {} -- blessings (only those this class gains from) or shouts
	for _, k in ipairs(CASTERS[casterClass]) do
		if casterClass ~= "PALADIN" or Benefits(k, targetClass) then list[#list + 1] = k end
	end
	local idx = 0
	for i, k in ipairs(list) do if (assigns[caster] or NO_ROW)[targetClass] == k then idx = i end end
	idx = idx + dir
	if idx > #list then idx = 0 elseif idx < 0 then idx = #list end
	Assign(caster, casterClass, targetClass, list[idx], wholeRow)
end

local function SetSingle(caster, name, key)
	if not CanEdit(caster) then return end
	singles[caster] = singles[caster] or {}
	singles[caster][name] = key
	Rally.SendRow(caster)
	Rally_Refresh()
end

-- right-click on a paladin cell
local menuFrame
local function ShowCellMenu(caster, class)
	if not CanEdit(caster) then return end
	menuFrame = menuFrame or CreateFrame("Frame", "RallyMenu", UIParent, "UIDropDownMenuTemplate")
	local function Pick(value, wholeRow)
		Assign(caster, "PALADIN", class, value, wholeRow)
		CloseDropDownMenus()
	end
	ClassNames(class)
	local menu = { { text = "Clear", notCheckable = true, func = function() Pick(nil) end },
		{ text = "Clear All", notCheckable = true, func = function() Pick(nil, true) end },
		{ text = "", notCheckable = true, disabled = true } }
	for _, key in ipairs(CASTERS.PALADIN) do
		if Benefits(key, class) then
			local sub = {
				{ text = LOCALIZED_CLASS_NAMES_MALE[class], notCheckable = true, func = function() Pick(key) end },
				{ text = "All", notCheckable = true, func = function() Pick(key, true) end },
			}
			if names[1] then sub[#sub + 1] = { text = "", notCheckable = true, disabled = true } end
			for _, name in ipairs(names) do
				sub[#sub + 1] = {
					text = name,
					keepShownOnClick = true,
					checked = function() return (singles[caster] or NO_ROW)[name] == key end,
					func = function(_, _, _, checked) SetSingle(caster, name, checked and key or nil) end,
				}
			end
			menu[#menu + 1] = { text = BUFFS[ASSIGN[key].buffs[1]].lesser, notCheckable = true, hasArrow = true, menuList = sub }
		end
	end
	GameTooltip:Hide()
	EasyMenu(menu, menuFrame, "cursor", 0, 0, "MENU")
end

-- 3.3.5 can leave children beneath their parent: take the leader's strata and level (one up
-- if it is the parent) and restack them all. leader == frame restacks in place.
local function Follow(frame, leader)
	local function Place(f, strata, level)
		local old, children, offsets = f:GetFrameLevel(), { f:GetChildren() }, {}
		for i, child in ipairs(children) do -- read before moving anything
			offsets[i] = child:GetFrameLevel() - old
			-- backdrops (ElvUI's, or marked .below) belong underneath
			if child ~= f.backdrop and not child.below then offsets[i] = math.max(offsets[i], 1) end
		end
		f:SetFrameStrata(strata)
		f:SetFrameLevel(level)
		for i, child in ipairs(children) do Place(child, strata, math.max(level + offsets[i], 0)) end
	end
	local strata, level = leader:GetFrameStrata(), leader:GetFrameLevel()
	if leader ~= frame then -- above everything in the leader's window, not only its panel
		local function Top(f)
			for _, child in ipairs({ f:GetChildren() }) do
				if child ~= frame and child:IsShown() and child:GetFrameStrata() == strata then
					level = math.max(level, child:GetFrameLevel())
					Top(child)
				end
			end
		end
		Top(leader)
		level = level + 1
	end
	Place(frame, strata, level)
end

local function GetRow(i)
	if rows[i] then return rows[i] end
	local row = CreateFrame("Frame", nil, frame)
	Size(row, NAME_W + PITCH * #CLASSES, ROW_H)
	row:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -ROWS_TOP - (i - 1) * ROW_H)
	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.name:SetPoint("LEFT", 0, 0)
	row.name:SetWidth(NAME_W - 8)
	row.name:SetJustifyH("LEFT")
	-- shown instead of the class cells for players running neither addon
	row.missing = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.missing:SetPoint("LEFT", NAME_W, 0)
	row.missing:SetText("Missing Rally or Pally power.")
	row.cells = {}
	for c, class in ipairs(CLASSES) do
		local b = CreateFrame("Button", nil, row)
		Size(b, CELL, CELL)
		b:SetPoint("LEFT", NAME_W + (c - 1) * PITCH, 0)
		b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
		b:SetBackdropColor(0, 0, 0, 0.5)
		b:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)
		b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
		b.icons = {}
		for i = 1, 4 do
			local tex = b:CreateTexture(nil, "ARTWORK")
			tex:SetTexCoord(unpack(ICON_CROP))
			b.icons[i] = tex
		end
		b:SetScript("OnEnter", function(self) ShowCellTooltip(self, row, class) end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		Skin("cell", b)
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b.dot = b:CreateTexture(nil, "OVERLAY") -- this cell has exceptions
		b.dot:SetTexture(1, 0.82, 0, 1)
		Size(b.dot, 7, 7)
		b.dot:SetPoint("BOTTOMRIGHT", -2, 2)
		b:SetScript("OnClick", function(self, button)
			if button == "RightButton" and row.class == "PALADIN" then
				ShowCellMenu(row.caster, class)
				return
			end
			-- warriors: a shout covers the whole raid, so any click fills the row
			Cycle(row.caster, row.class, class, button == "RightButton" and -1 or 1, IsShiftKeyDown() or row.class == "WARRIOR")
		end)
		row.cells[c] = b
	end
	rows[i] = row
	Follow(frame, frame)
	return row
end

-- a player who has never sent a Rally or PallyPower message cannot receive
-- assignments, so their row has nothing to show or edit
local function HasAddon(name)
	if debugOn then return true end -- the fake raid is always "synced"
	local known = Rally.HasAddon
	return not known or known(name) -- without Sync.lua, assume everyone can sync
end

function Rally_Refresh()
	if not frame or not frame:IsShown() then return end
	-- the window lists paladins and warriors; every other class casts its
	-- standard buffs without needing an assignment
	local roster = Roster()
	for i, r in ipairs(roster) do
		local row = GetRow(i)
		row.caster = r.name
		row.class = r.class
		local color = RAID_CLASS_COLORS[r.class]
		row.name:SetText(r.name)
		row.name:SetTextColor(color.r, color.g, color.b)
		local editable, synced = CanEdit(r.name), HasAddon(r.name)
		for c, class in ipairs(CLASSES) do
			local cell, key = row.cells[c], CellKey(r.name, r.class, class)
			SetShown(cell, synced)
			if synced then
				SetCellIcons(cell, key)
				cell:SetAlpha(editable and 1 or 0.5)
				SetShown(cell.dot, r.class == "PALADIN" and HasSingles(r.name, class))
			end
		end
		SetShown(row.missing, not synced)
		row:Show()
	end
	for i = #roster + 1, #rows do rows[i]:Hide() end
	frame:SetHeight(ROWS_TOP + frame.footer + math.max(#roster, 1) * ROW_H)
	SetShown(frame.empty, #roster == 0)
end

local function AutoAssign()
	if not IsOfficer() and not debugOn then
		Log("only the leader or an assistant can auto-assign.")
		return
	end
	local paladins, warriors = 0, 0
	for _, r in ipairs(Roster()) do
		if r.class == "PALADIN" then
			paladins = paladins + 1
			local row = {}
			for _, class in ipairs(CLASSES) do row[class] = PALADIN_PRIORITY[class][paladins] end
			assigns[r.name] = row
			singles[r.name] = {}
			Rally.SendRow(r.name)
		elseif r.class == "WARRIOR" then
			warriors = warriors + 1
			assigns[r.name] = PresumedRow("WARRIOR", warriors)
			Rally.SendRow(r.name)
		end
	end
	Rally_Refresh()
end

local function BuildWindow()
	frame = CreateFrame("Frame", "RallyFrame", UIParent)
	Size(frame, PAD * 2 + NAME_W + PITCH * #CLASSES - GAP, 150)
	frame:SetPoint("CENTER")
	frame:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		tile = true, tileSize = 32, edgeSize = 32,
		insets = { left = 11, right = 12, top = 12, bottom = 11 },
	})
	frame:EnableMouse(true) -- clicks must not fall through to the world
	frame:SetScript("OnShow", Rally_Refresh)
	frame:SetToplevel(true)
	frame:HookScript("OnShow", function(self) Follow(self, CharacterFrame) end)
	frame:Hide()
	tinsert(UISpecialFrames, "RallyFrame")

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOP", 0, -20)
	title:SetText("Rally")

	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -6, -6)

	local HEAD = CELL - 6 -- class icon size, a bit smaller than a cell
	frame.heads, frame.footer = {}, 70 -- footer: room below the rows; skins may change it
	for c, class in ipairs(CLASSES) do
		local h = CreateFrame("Frame", nil, frame)
		Size(h, HEAD, HEAD)
		h:SetPoint("TOPLEFT", PAD + NAME_W + (c - 1) * PITCH + (CELL - HEAD) / 2, -ROWS_TOP + 46)
		local t = h:CreateTexture(nil, "ARTWORK")
		t:SetAllPoints()
		t:SetTexture("Interface\\WorldStateFrame\\Icons-Classes")
		t:SetTexCoord(unpack(CLASS_ICON_TCOORDS[class]))
		h:EnableMouse(true)
		frame.heads[c] = h
		h:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(LOCALIZED_CLASS_NAMES_MALE[class])
		end)
		h:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end

	frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	frame.empty:SetPoint("TOP", 0, -ROWS_TOP - 10)
	frame.empty:SetText("No paladins or warriors in your group.")

	local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("BOTTOM", 0, 26)
	hint:SetJustifyH("CENTER")
	hint:SetText("Click: next   Shift-click: whole row   Right-click: menu (warriors: previous)")

	Skin("window", frame, close, title, hint)
end

---------------------------------------------------------------------------
-- Cast button: casts the next missing assigned buff
---------------------------------------------------------------------------
local btn

local function SetTimeLeft(fs, t) -- formats on the C side: no Lua string per update
	if t >= 3600 then fs:SetFormattedText("%dh", math.floor(t / 3600 + 0.5))
	elseif t >= 60 then fs:SetFormattedText("%dm", math.floor(t / 60 + 0.5))
	else fs:SetFormattedText("%ds", math.floor(t)) end
end

-- second and third results: seconds left and total duration (nil when absent or untimed)
local function HasBuff(unit, buff)
	for _, aura in ipairs(buff.auras) do
		local name, _, _, _, _, duration, expires = UnitBuff(unit, aura) -- lookup by name
		if name then
			if expires and expires > 0 then
				local left = expires - GetTime()
				return left >= REBUFF_BELOW, left, duration
			end
			return true
		end
	end
	return false
end

local function Known(spell) return GetSpellInfo(spell) ~= nil end

-- How far away a raider may stand and still be listed. 3.3.5 has no
-- yard-exact distance API, so we use the native distance checks:
-- CheckInteractDistance(unit, 1) is 28 yd, UnitInRange(unit) is the 40 yd
-- one. The range we have for the buff picks the bucket, so a 30 yd buff
-- is not offered for someone 35 yd away.
local function InRange(unit, range)
	if range and range < 40 then return CheckInteractDistance(unit, 1) end
	return (UnitInRange and UnitInRange(unit)) or CheckInteractDistance(unit, 1)
end

-- max range of a spell in yards (nil when the spell is unknown)
local function SpellRange(spell)
	local _, _, _, _, _, range = GetSpellInfo(spell)
	return range
end

-- greater version if we know it and have the reagents, else the lesser one
local function PickSpell(buff)
	if not buff.lesser then
		if Known(buff.spell) then return buff.spell end
		return nil
	end
	if Known(buff.spell) then
		local usable, noMana = IsUsableSpell(buff.spell) -- false without reagents
		if usable or noMana then return buff.spell end
	end
	if Known(buff.lesser) then return buff.lesser, true end
end

-- the row I cast from: saved assignment for paladins and warriors,
-- presumed otherwise (an unassigned warrior keeps alternating shouts)
local presumedRows = {} -- MyRow runs every scan, so its presumed rows are built once (read only)
local function MyRow()
	if not CASTERS[MY_CLASS] then return nil end
	if MY_CLASS == "PALADIN" then return RallyDB.assign[ME] end
	if debugOn then return nil end -- I am not part of the fake raid
	-- only grid classes read saved assignments; everyone else presumes
	local saved = GRID[MY_CLASS] and RallyDB.assign[ME]
	if saved and next(saved) then return saved end
	local index = 1 -- my position by name among the group's warriors
	if MY_CLASS == "WARRIOR" then
		for _, u in ipairs(Units()) do
			local name = UnitName(u)
			local _, class = UnitClass(u)
			if name and class == MY_CLASS and name < ME then index = index + 1 end
		end
	end
	local parity = index % 2
	presumedRows[parity] = presumedRows[parity] or PresumedRow(MY_CLASS, index)
	return presumedRows[parity]
end

local FAKE_KEYS = { "KINGS", "MIGHT", "WISDOM", "SANC", "FORT", "SPIRIT", "SHADOW", "MARK", "AI", "BSHOUT", "CSHOUT", "HORN" }
local function FakeScan() -- fake "missing buffs" list for the debug raid
	local list = {}
	for i = 1, #fakeRoster do
		local member, buffs, seen = fakeRoster[i], {}, {}
		for _ = 1, math.random(3) do
			local key = FAKE_KEYS[math.random(#FAKE_KEYS)]
			if not seen[key] then
				seen[key] = true
				buffs[#buffs + 1] = key
			end
		end
		if #buffs == 0 then buffs[1] = FAKE_KEYS[math.random(#FAKE_KEYS)] end
		list[#list + 1] = { name = member.name, class = member.class, buffs = buffs }
	end
	return list
end

-- Scan runs every second, so its list and entries are reused. An entry is only
-- good until the next Scan: keep values from it, never the table.
local scanList, recast = {}, {}
local pool, used = {}, 0
local function NewEntry(name, class)
	used = used + 1
	local e = pool[used]
	if not e then e = { buffs = {} }; pool[used] = e end
	wipe(e.buffs)
	e.name, e.class, e.key, e.spell, e.item, e.hold, e.unit, e.target, e.rez = name, class -- the rest nil
	return e
end

-- Walks everyone in the group for the buffs assigned to me. Dead, offline
-- and out-of-range raiders are skipped entirely (no list entry, no count).
-- Returns list = players missing something in two consecutive scans (each
-- with the buff keys missing), and cast = the first buff I can actually cast
-- right now (every listed unit is in range already). The two-scan rule is
-- there because a buff being overridden by someone else's cast vanishes
-- from the aura list for a frame or two; a scan landing in that gap must
-- not flash the missing-buff card over a buff the player actually has.
local seenMissing, nowMissing = {}, {} -- swapped after each scan
-- 3.3.5 has no line-of-sight check, so a raider behind a wall passes the
-- distance test and the button keeps aiming at them. When a cast fails for any
-- reason, that raider is passed over for a while so the next one is tried;
-- they stay on the missing list, the button just stops aiming at them.
local SKIP_FOR = 5
local skipUntil, rezSkipUntil, lastTarget, lastRez = {}, {}, nil, false
local rezPick -- name of the dead raider the button is aiming at, kept until it fails

-- Dead raiders in range, when I can resurrect. Fills list, returns the cast:
-- the pick is random, but sticks until it is resurrected or a cast on it fails,
-- then another random one is tried.
local function ScanDead(units, key, list)
	local spell = BUFFS[key].spell
	local range, now = SpellRange(spell), GetTime()
	local pick, kept, open = nil, nil, 0
	for _, u in ipairs(units) do
		if UnitIsDead(u) and not UnitIsGhost(u) and UnitIsConnected(u) and UnitIsVisible(u) and InRange(u, range) then
			local name = UnitName(u)
			local _, uclass = UnitClass(u)
			local e = NewEntry(name, uclass)
			e.buffs[1] = key
			e.key, e.spell, e.unit, e.target, e.rez = key, spell, u, name, true
			list[#list + 1] = e
			if (rezSkipUntil[name] or 0) < now and (skipUntil[name] or 0) < now then
				open = open + 1
				if name == rezPick then kept = e end
				if math.random(open) == 1 then pick = e end -- uniform over the open ones
			end
		end
	end
	pick = kept or pick
	rezPick = pick and pick.target
	return pick
end

local THORNS_MAX = 10 -- Thorns is only worth casting in groups this small
local function SkipBuff(bkey, class, size)
	return not Benefits(bkey, class) or (bkey == "THORNS" and size > THORNS_MAX)
end

local lowestLeft, lowestDur -- least time left on any of my buffs among the raiders scanned, and that buff's full duration

local people = {} -- scanned raiders for the button tooltip: name, class, least time left on my buffs, missing
local seenPeople, personPool = {}, {} -- reused between scans to avoid per-second garbage

local byName, byClass = {}, {} -- reused between scans (wiped / emptied each time)

-- the tooltip entry of a scanned raider, made on first use
local function Person(name, class)
	local p = seenPeople[name]
	if not p then
		local n = #people + 1
		p = personPool[n]
		if p then wipe(p) else p = {}; personPool[n] = p end
		p.name, p.class = name, class
		seenPeople[name] = p
		people[n] = p
	end
	return p
end

local SCROLL_MAX = 10 -- single-target scrolls are only spent in groups this small
local bagsDirty = true -- rescan only after the bags or my level change
local bagScrolls, bagRank = {}, {} -- scroll key -> item, rank of the best one carried

local function ScanBags()
	bagsDirty = false
	wipe(bagScrolls)
	wipe(bagRank)
	for bag = 0, 4 do
		for slot = 1, GetContainerNumSlots(bag) do
			local id = GetContainerItemID(bag, slot)
			local found = id and SCROLL_ITEMS[id]
			if found then
				local key = found.scroll.key
				local _, _, _, _, minLevel, _, _, _, _, icon = GetItemInfo(id)
				if not minLevel then bagsDirty = true -- item not cached yet: look again
				elseif minLevel <= UnitLevel("player") and found.rank > (bagRank[key] or 0) then
					bagScrolls[key], bagRank[key], BUFFS[key].icon = found.item, found.rank, icon
				end
			end
		end
	end
end

local function ScrollInRange(item, unit)
	if UnitIsUnit(unit, "player") then return true end
	local r = IsItemInRange(item, unit)
	if r == nil then return InRange(unit, 30) end
	return r == 1
end

-- once my class buffs are all up: who lacks a buff a carried scroll can give
local function ScanScrolls(units, list, small)
	if bagsDirty then ScanBags() end
	if not next(bagScrolls) then return end
	local now = GetTime()
	for _, u in ipairs(units) do
		if UnitIsConnected(u) and UnitIsVisible(u) and not UnitIsDeadOrGhost(u) then
			local name, entry = UnitName(u), nil
			local _, class = UnitClass(u)
			for _, s in ipairs(SCROLLS) do
				local key = s.key
				local item = bagScrolls[key]
				local hold = s.group and ME or name -- whose click hold applies
				if item and (small or s.group) and Benefits(key, class) and (scrollHeld[key][hold] or 0) < now then
					local has, left = HasBuff(u, BUFFS[key])
					-- an expiring class buff still blocks the scroll
					if not has and not left and ScrollInRange(item, u) then
						if not entry then
							entry = NewEntry(name, class)
							entry.key, entry.item, entry.hold = key, item, hold
							entry.unit, entry.target = s.group and "player" or u, not s.group and name or nil
							byName[name] = entry
							list[#list + 1] = entry
							-- the hover list must show the scroll, not a class buff's timer
							local p = Person(name, class)
							p.missing, p.key = true, key
						end
						entry.buffs[#entry.buffs + 1] = key
					end
				end
			end
		end
	end
end

-- with nobody missing: the buff with the least time left, to be recast
local reLeft, reKey, reSpell, reUnit, reTarget
local mine -- my exceptions, set by each scan

-- an exception I cannot cast leaves the player on the class blessing
local function Excepted(u, class)
	if not next(mine) then return end -- the usual case
	local key = mine[UnitName(u)]
	if key and Benefits(key, class) and Known(BUFFS[key].lesser) then return key end
end
-- one raider against one buff: the hover list, the missing list and the refresh pick
local function Check(u, class, bkey, spell, onSelf, range)
	local buff = BUFFS[bkey]
	local pname = UnitName(u)
	local p = Person(pname, class)
	if not UnitIsConnected(u) then p.off = true return end
	if UnitIsDeadOrGhost(u) then p.dead = true return end
	if not (UnitIsVisible(u) and InRange(u, range)) then p.oor = true return end
	local has, left, dur = HasBuff(u, buff)
	if not has and not p.missing then p.missing, p.key = true, bkey end
	if left and (not p.left or left < p.left) then
		p.left = left
		if not p.missing then p.key = bkey end
	end
	p.key = p.key or bkey
	if left and (not lowestLeft or left < lowestLeft) then lowestLeft, lowestDur = left, dur end
	if has and left and (not reLeft or left < reLeft) then
		local target = not onSelf and pname or nil
		if not target or (skipUntil[target] or 0) < GetTime() then
			reLeft, reKey, reSpell = left, bkey, spell
			reUnit, reTarget = onSelf and "player" or u, target
		end
	end
	if not has then
		local entry = byName[pname]
		if not entry then
			entry = NewEntry(pname, class)
			entry.key, entry.spell = bkey, spell
			entry.unit, entry.target = onSelf and "player" or u, not onSelf and pname or nil
			byName[pname] = entry
			scanList[#scanList + 1] = entry
		end
		entry.buffs[#entry.buffs + 1] = bkey
	end
end
local function Scan()
	lowestLeft, lowestDur = nil, nil
	used = 0
	wipe(byName)
	wipe(people)
	wipe(seenPeople)
	if debugOn then return FakeScan() end
	local list, cast = scanList, nil
	wipe(list)
	if UnitIsDeadOrGhost("player") then return list end
	local units = Units()
	local size = #units
	local rezKey = REZ[MY_CLASS]
	if rezKey and not InCombatLockdown() and Known(BUFFS[rezKey].spell) then
		local rez = ScanDead(units, rezKey, list)
		if #list > 0 then return list, rez, true end
	end
	local row = MyRow() or NO_ROW -- classes without buffs go straight to scrolls
	reLeft, reKey, reSpell, reUnit, reTarget = nil, nil, nil, nil, nil
	mine = MY_CLASS == "PALADIN" and RallyDB.single[ME] or NO_ROW
	local grouped -- byClass is filled on first use and shared by all buffs
	for _, class in ipairs(CLASSES) do
		local opt = row[class] and ASSIGN[row[class]]
		if opt or next(mine) then
			if not grouped then
				grouped = true
				for _, bucket in pairs(byClass) do wipe(bucket) end
				for _, u in ipairs(units) do
					local _, uclass = UnitClass(u)
					if uclass then
						local bucket = byClass[uclass]
						if not bucket then bucket = {}; byClass[uclass] = bucket end
						bucket[#bucket + 1] = u
					end
				end
			end
			local members = byClass[class]
			for _, bkey in ipairs(opt and opt.buffs or NO_ROW) do
				local buff = BUFFS[bkey]
				local spell, lesser
				if members and #members > 0 and not SkipBuff(bkey, class, size) then spell, lesser = PickSpell(buff) end
				-- the lesser version of a self buff is single-target
				local onSelf = buff.self and not lesser
				if spell then
					-- a self buff is cast on the player but still lands on
					-- everyone around them, so everyone is checked for it
					local range = onSelf and buff.reach or SpellRange(spell)
					for _, u in ipairs(members) do
						if not Excepted(u, class) then Check(u, class, bkey, spell, onSelf, range) end
					end
				end
			end
			-- exceptions come after the class, whose greater blessing would
			-- overwrite them
			for _, u in ipairs(members or NO_ROW) do
				local key = Excepted(u, class)
				if key then
					local spell = BUFFS[key].lesser
					Check(u, class, key, spell, false, SpellRange(spell))
				end
			end
		end
	end
	if #list == 0 and not InCombatLockdown() then ScanScrolls(units, list, size <= SCROLL_MAX) end
	local n, time = 0, GetTime()
	for i, e in ipairs(list) do -- keep, in place, those also missing last scan
		nowMissing[e.name] = true
		if seenMissing[e.name] then
			n = n + 1
			list[n] = e
			if not cast and (not e.target or (skipUntil[e.target] or 0) < time) then cast = e end
		end
	end
	local nothingMissing = #list == 0
	for i = #list, n + 1, -1 do list[i] = nil end
	seenMissing, nowMissing = nowMissing, seenMissing
	wipe(nowMissing)
	if nothingMissing and reLeft then
		recast.key, recast.spell, recast.unit, recast.target = reKey, reSpell, reUnit, reTarget
		cast = recast
	end
	return list, cast
end

-- missing-buffs list shown above the cast button
local BTN_W, LINE_H = 200, 17
local listFrame, listLines = nil, {}

local function GetListLine(i)
	if listLines[i] then return listLines[i] end
	local line = CreateFrame("Frame", nil, listFrame)
	Size(line, BTN_W - 16, LINE_H)
	line:SetPoint("TOPLEFT", listFrame, "TOPLEFT", 8, -8 - (i - 1) * LINE_H)
	line.name = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	line.name:SetPoint("LEFT", 21, 0) -- icon comes first, tiny gap
	line.name:SetWidth(BTN_W - 16 - 21)
	line.name:SetJustifyH("LEFT")
	-- one missing buff at a time; the next appears when it is applied
	line.time = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	line.time:SetPoint("RIGHT", 0, 0)
	line.icon = line:CreateTexture(nil, "ARTWORK")
	Size(line.icon, 16, 16)
	line.icon:SetPoint("LEFT", 0, 0)
	line.icon:SetTexCoord(unpack(ICON_CROP))
	listLines[i] = line
	Follow(listFrame, listFrame)
	return line
end

local function FinishList(n) -- hide the unused lines and fit the frame to n
	for i = n + 1, #listLines do listLines[i]:Hide() end
	listFrame:SetHeight(16 + n * LINE_H)
	SetShown(listFrame, n > 0)
end

local function UpdateList(list)
	local n = #list
	for i = 1, n do
		local line, entry = GetListLine(i), list[i]
		local color = RAID_CLASS_COLORS[entry.class]
		line.name:SetText(entry.name)
		line.name:SetTextColor(color.r, color.g, color.b)
		line.icon:SetTexture(BuffIcon(entry.buffs[1]))
		line.icon:Show()
		line.time:SetText("")
		line:Show()
	end
	FinishList(n)
end

-- Secure attributes can't change in combat, so the button is armed with what
-- needs no target choice just before combat starts: shouts and horn (cast on
-- yourself) and the priest prayers, Gift of the Wild and Arcane Brilliance, which hit the group
-- around the caster.
-- Several buffs go in a castsequence that walks through them click by click.
-- Paladins: each click puts an assigned blessing on the targeting cursor, to be
-- clicked onto a teammate; with several, each click (see the wrapped OnClick in
-- BuildButton) moves on to the next one.
-- Reagents must last 5 casts per buff about to be armed (GetSpellCount counts
-- casts left, and the buffs of a class share their reagent).
local REAGENT_CASTS = 5
local function HasReagents(spell, buffs) return (GetSpellCount(spell) or 0) >= REAGENT_CASTS * buffs end

local function ArmPaladin(row)
	local picks, seen, classes = {}, {}, {}
	for _, class in ipairs(CLASSES) do
		local opt = row[class] and ASSIGN[row[class]]
		local key = opt and opt.buffs[1]
		local spell = key and Benefits(key, class) and PickSpell(BUFFS[key])
		if spell then
			classes[class] = true
			if not seen[spell] then
				seen[spell] = true
				picks[#picks + 1] = { spell = spell, key = key }
			end
		end
	end
	local mine = RallyDB.single[ME] or NO_ROW
	for _, u in ipairs(Units()) do
		local key = mine[UnitName(u) or ""]
		local _, class = UnitClass(u)
		local spell = key and class and Benefits(key, class) and BUFFS[key].lesser
		if spell and Known(spell) then
			btn.armedKeys[key] = true
			if not seen[spell] then
				seen[spell] = true
				picks[#picks + 1] = { spell = spell, key = key }
			end
		end
	end
	if #picks == 0 then return false end
	for n, pick in ipairs(picks) do -- @none: always the cursor, never my target or myself
		btn:SetAttribute("rally-macro" .. n, "/cast [@none] " .. pick.spell)
	end
	btn.armedClasses, btn.armedSpells = classes, picks
	btn:SetAttribute("type", "macro")
	btn:SetAttribute("macrotext", btn:GetAttribute("rally-macro1"))
	btn:SetAttribute("rally-i", 0)
	btn:SetAttribute("rally-n", #picks)
	return true
end

local function ArmCombat()
	btn.armedKeys, btn.armedClasses, btn.armedSpells = {}, nil, nil
	btn:SetAttribute("rally-n", 0)
	local row = MyRow()
	if UnitIsDeadOrGhost("player") then return false end
	if MY_CLASS == "PALADIN" then return ArmPaladin(row or NO_ROW) end
	if not row then return false end
	local spells, seen, reagent, needs, keyOf = {}, {}, 0, {}, {}
	local present = {}
	for _, u in ipairs(Units()) do
		local _, uclass = UnitClass(u)
		if uclass then present[uclass] = true end
	end
	for _, class in ipairs(CLASSES) do
		local opt = row[class] and ASSIGN[row[class]]
		for _, bkey in ipairs(opt and opt.buffs or {}) do
			local buff = BUFFS[bkey]
			if not seen[bkey] and buff.self and present[class] and Benefits(bkey, class) then
				seen[bkey] = true
				-- a reagent buff needs the group version known; the reagents are
				-- checked below, otherwise it waits for out of combat
				local spell = PickSpell(buff)
				if spell and (not buff.lesser or spell == buff.spell) then
					spells[#spells + 1] = spell
					keyOf[spell] = bkey
					if buff.lesser then reagent = reagent + 1; needs[spell] = true end
				end
			end
		end
	end
	for i = #spells, 1, -1 do
		if needs[spells[i]] and not HasReagents(spells[i], reagent) then table.remove(spells, i) end
	end
	if #spells == 0 then return false end
	for _, spell in ipairs(spells) do btn.armedKeys[keyOf[spell]] = true end
	if #spells == 1 then
		btn:SetAttribute("type", "spell")
		btn:SetAttribute("spell", spells[1])
		btn:SetAttribute("unit", "player")
	else
		btn:SetAttribute("type", "macro")
		btn:SetAttribute("macrotext", "/castsequence [@player] reset=10 " .. table.concat(spells, ", "))
	end
	return true
end

local lastList = {}
local WHITE = { r = 1, g = 1, b = 1 }

local function SortKey(x) return x.missing and -1 or x.left or (x.off and 4e12 or x.dead and 3e12 or x.oor and 2e12 or 1e12) end
local function ByUrgency(a, b)
	local ka, kb = SortKey(a), SortKey(b)
	if ka ~= kb then return ka < kb end
	return a.name < b.name
end

-- hovering the button turns the list into everyone scanned, a timer or status on the right:
-- missing first, then the least time left; buffs without a timer, dead, offline and out of range last
local function ShowPeople()
	table.sort(people, ByUrgency)
	local n = math.min(#people, 25)
	for i = 1, n do
		local line, p = GetListLine(i), people[i]
		local c = RAID_CLASS_COLORS[p.class] or WHITE
		local tr, tg, tb = 0.6, 0.6, 0.6
		if p.missing then line.time:SetText("missing"); tr, tg, tb = 1, 0.15, 0.15
		elseif p.left then SetTimeLeft(line.time, p.left); tr, tg, tb = 0.1, 1, 0.1
		else line.time:SetText(p.off and "OFF" or p.dead and "DEAD" or p.oor and "OOR" or "") end
		line.icon:SetTexture(BuffIcon(p.key or "KINGS"))
		SetShown(line.icon, p.key ~= nil)
		line.name:SetText(p.name)
		line.name:SetTextColor(c.r, c.g, c.b)
		line.time:SetTextColor(tr, tg, tb)
		line:Show()
	end
	FinishList(n)
end

local function RenderList()
	if btn.hovered and #people > 0 then ShowPeople() else UpdateList(lastList) end
end

local function ShowButtonTip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText("Rally")
	GameTooltip:AddLine("Left-click: cast next missing buff", 1, 1, 1)
	GameTooltip:AddLine("Right-click: assignments", 1, 1, 1)
	GameTooltip:AddLine("Shift-drag: move", 1, 1, 1)
	GameTooltip:Show()
end

-- point the button at a cast (nil = nothing) and show its icon; out of combat only
local function Aim(cast)
	btn:SetAttribute("type", cast and cast.item and "item" or "spell")
	btn:SetAttribute("item", cast and cast.item)
	btn:SetAttribute("spell", cast and cast.spell)
	btn:SetAttribute("unit", cast and cast.unit)
	-- values, not the entry: the next scan reuses it
	if cast and cast.item then btn.scrollKey, btn.scrollHold = cast.key, cast.hold
	else btn.scrollKey = nil end
	if cast then
		btn.target, btn.rez = cast.target, cast.rez
		btn.icon:SetTexture(BuffIcon(cast.key))
		btn.iconFrame:Show()
	else
		btn.iconFrame:Hide()
	end
end

local tick = 0 -- seconds since the last scan
local function UpdateButton(entering) -- entering: combat starts, lockdown not up yet
	if not btn then return end
	tick = 0 -- an event-driven scan postpones the periodic one
	local list, cast, dead = Scan()
	if not lowestLeft then
		btn.left:SetText("")
	else
		SetTimeLeft(btn.left, lowestLeft)
		if lowestDur and lowestDur > 0 and lowestLeft < lowestDur * 0.1 then btn.left:SetTextColor(1, 0.15, 0.15)
		else btn.left:SetTextColor(0.1, 1, 0.1) end
	end
	local inCombat = entering or InCombatLockdown()
	if inCombat then -- only what the armed button can cast is listed; the rest is hidden
		local n = 0 -- filtered in place
		for i = 1, #list do
			local e = list[i]
			local buffs, k = e.buffs, 0
			local classArmed = btn.armedClasses and btn.armedClasses[e.class]
			for j = 1, #buffs do
				local key = buffs[j]
				buffs[j] = nil
				if classArmed or (btn.armedKeys and btn.armedKeys[key]) then
					k = k + 1
					buffs[k] = key
				end
			end
			if k > 0 then
				n = n + 1
				list[n] = e
			end
		end
		for i = #list, n + 1, -1 do list[i] = nil end
	end
	lastList = list
	RenderList()

	-- combat lockdown refuses Show/Hide/SetAttribute on a protected button, so
	-- only touch them out of combat; Enable/Disable and arming happen at the
	-- combat transitions (PLAYER_REGEN_DISABLED/ENABLED), not here
	if inCombat then -- the button only casts what ArmCombat armed, so say so
		local armed = btn.armedSpells
		if armed then -- the blessing the next click gives, not the one last cast
			local pick = armed[(btn:GetAttribute("rally-i") or 0) % #armed + 1] -- as the click wrapper
			btn:SetText(BUFFS[pick.key].label)
			btn.icon:SetTexture(BuffIcon(pick.key))
			btn.iconFrame:Show()
		else
			btn:SetText("In combat!")
			btn.iconFrame:Hide()
		end
		return
	end
	btn:Show() -- always visible; the text states how much is missing
	btn:Enable()
	-- with nobody missing, cast is the refresh of the buff that runs out first; with
	-- people missing it is nil when none can be cast right now (e.g. out of range)
	Aim(cast)
	if #list == 0 then -- everybody is buffed
		btn:SetText("All good.")
		return
	end
	local missing = 0
	for _, e in ipairs(list) do missing = missing + #e.buffs end
	btn:SetFormattedText(dead and "%d dead!" or "%d missing!", missing)
end

local function BuildList()
	listFrame = CreateFrame("Frame", "RallyList", UIParent)
	Size(listFrame, BTN_W, 40)
	listFrame:SetPoint("BOTTOM", btn, "TOP", 0, 4)
	listFrame:SetBackdrop({
		bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		tile = true, tileSize = 16, edgeSize = 12,
		insets = { left = 3, right = 3, top = 3, bottom = 3 },
	})
	listFrame:SetBackdropColor(0, 0, 0, 0.8)
	listFrame:Hide()
	Skin("list", listFrame)
	listFrame:HookScript("OnShow", function(self) Follow(self, btn) end)
end

local function BuildButton()
	btn = CreateFrame("Button", "RallyCastButton", UIParent, "SecureActionButtonTemplate, UIPanelButtonTemplate")
	Size(btn, BTN_W, 36)
	btn:SetPoint("CENTER", 0, -200)
	btn:SetAttribute("type", "spell")
	btn:SetAttribute("type2", "") -- right-click shows the assignments; only left-click may cast
	btn:RegisterForClicks("AnyUp")

	-- icon of the buff that will be cast (own frame so skins can't strip it)
	btn.iconFrame = CreateFrame("Frame", nil, btn)
	Size(btn.iconFrame, 26, 26)
	btn.iconFrame:SetPoint("LEFT", 6, 0)
	btn.icon = btn.iconFrame:CreateTexture(nil, "ARTWORK")
	btn.icon:SetAllPoints()
	btn.icon:SetTexCoord(unpack(ICON_CROP))
	btn.iconFrame:Hide()
	local fs = btn:GetFontString()
	fs:ClearAllPoints()
	fs:SetPoint("LEFT", 44, 0) -- leaves a gap after the 32px-wide icon
	fs:SetPoint("RIGHT", -44, 0)
	fs:SetJustifyH("LEFT")
	-- lowest time left on my buffs, rightmost
	btn.left = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	btn.left:SetPoint("RIGHT", -8, 0)

	-- in combat an armed paladin button steps through its representatives: this
	-- runs in the secure environment before each click casts
	local header = CreateFrame("Frame", nil, UIParent, "SecureHandlerBaseTemplate")
	SecureHandlerWrapScript(btn, "OnClick", header, [[
		local n = self:GetAttribute("rally-n") or 0
		if n == 0 or button ~= "LeftButton" then return end
		local i = (self:GetAttribute("rally-i") or 0) % n + 1
		self:SetAttribute("rally-i", i)
		self:SetAttribute("macrotext", self:GetAttribute("rally-macro" .. i))
	]])
	Skin("castbutton", btn)
	btn:SetMovable(true)
	btn:RegisterForDrag("LeftButton")
	btn:SetScript("OnDragStart", function(self)
		if IsShiftKeyDown() and not InCombatLockdown() then self:StartMoving() end
	end)
	btn:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local p, _, rp, x, y = self:GetPoint()
		RallyDB.pos = { p, rp, x, y }
	end)
	btn:HookScript("PreClick", function(self)
		lastTarget = self:GetAttribute("unit") and not InCombatLockdown() and btn.target or nil
		lastRez = btn.rez
	end)
	btn:HookScript("OnClick", function(_, button)
		-- don't offer the same scroll again (and waste it) before the aura shows up
		if button == "LeftButton" and btn.scrollKey and not InCombatLockdown() then
			scrollHeld[btn.scrollKey][btn.scrollHold] = GetTime() + 3
			UpdateButton()
		end
		if button == "LeftButton" and btn.armedSpells and InCombatLockdown() then UpdateButton() end
		if button == "RightButton" then
			if frame:IsShown() then frame:Hide() else frame:Show() end
		end
	end)
	btn:HookScript("OnEnter", function(self) self.hovered = true; ShowButtonTip(self); RenderList() end)
	btn:HookScript("OnLeave", function(self) self.hovered = nil; GameTooltip:Hide(); RenderList() end)
	if RallyDB.pos then
		btn:ClearAllPoints()
		btn:SetPoint(RallyDB.pos[1], UIParent, RallyDB.pos[2], RallyDB.pos[3], RallyDB.pos[4])
	end
	BuildList()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local driver = CreateFrame("Frame")

driver:SetScript("OnUpdate", function(_, elapsed)
	tick = tick + elapsed
	if tick > 1 then tick = 0; UpdateButton() end
end)

driver:RegisterEvent("PLAYER_LOGIN")
driver:RegisterEvent("BAG_UPDATE")
driver:RegisterEvent("PLAYER_LEVEL_UP")
driver:RegisterEvent("PLAYER_REGEN_DISABLED")
driver:RegisterEvent("PLAYER_REGEN_ENABLED")
driver:RegisterEvent("UNIT_SPELLCAST_FAILED")
driver:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
driver:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")

driver:SetScript("OnEvent", function(_, event, unit)
	if event == "PLAYER_LOGIN" then
		RallyDB = RallyDB or {}
		RallyDB.assign = RallyDB.assign or {}
		RallyDB.ids = nil -- leftover of the temporary id export
		assigns = RallyDB.assign
		RallyDB.single = RallyDB.single or {}
		singles = RallyDB.single
		BuildWindow()
		BuildButton()
		UpdateButton()
		LogLoad("/rally to assign buffs.")
	elseif event == "BAG_UPDATE" or event == "PLAYER_LEVEL_UP" then
		bagsDirty = true -- read at the next scan: UnitLevel still lags during the event
	elseif event ~= "PLAYER_REGEN_DISABLED" and event ~= "PLAYER_REGEN_ENABLED" then
		-- UNIT_SPELLCAST_* fires for every unit in the raid: bail on the cheap checks first
		if unit == "player" and lastTarget then
			if event ~= "UNIT_SPELLCAST_SUCCEEDED" then
				skipUntil[lastTarget] = GetTime() + SKIP_FOR
			elseif lastRez then -- they stay dead until they accept; don't recast on them meanwhile
				rezSkipUntil[lastTarget] = GetTime() + 60 -- separate, so buffing them isn't blocked
			end
			lastTarget = nil
			if btn then UpdateButton() end
		end
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- entering combat: Enable/Disable and SetAttribute are refused once the
		-- lockdown is up, and this event fires before that, so this is the last
		-- chance to make the button inert until combat ends
		if btn and not ArmCombat() then -- nothing castable without a target choice
			btn:Disable()
			btn:SetAttribute("type", nil) -- a stale pre-combat spell must not go off
		end
		UpdateButton(true)
	elseif event == "PLAYER_REGEN_ENABLED" then
		if btn then -- re-arm: UpdateButton sets a fresh spell/unit out of combat
			btn.armedSpells = nil
			btn:SetAttribute("rally-n", 0) -- stop the click wrapper rotating targets
			btn:SetAttribute("type", "spell")
			btn:SetAttribute("macrotext", nil)
			btn:Enable()
		end
		UpdateButton()
	end
end)

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
-- debug keeps everything fake in a local table: no syncs, real data
-- (RallyDB / saved variables) is never written to
local function ToggleDebug()
	debugOn = not debugOn
	if debugOn then
		fakeRoster = MakeFakeRoster()
		Log("debug raid active - real assignments are untouched.")
	else
		fakeRoster = nil
		Log("debug raid off.")
	end
	assigns = debugOn and {} or RallyDB.assign
	singles = debugOn and {} or RallyDB.single
	Rally_Refresh()
	if frame then
		frame:Show()
	end
	if debugOn then
		AutoAssign() -- pre-populate the grid so the layout is visible at once
		if btn then UpdateButton() end -- fake missing-buff list above the button
	end
end

SLASH_RALLY1 = "/rally"
SlashCmdList["RALLY"] = function(msg)
	msg = strlower(strtrim(msg or ""))
	if msg == "reset" then
		wipe(assigns)
		wipe(singles)
		-- an empty table is an explicit clear (SyncAll sends it as all "-");
		-- a missing row is not broadcast at all, so mark the roster's rows
		for _, r in ipairs(Roster()) do
			assigns[r.name] = {}
			if r.class == "PALADIN" then singles[r.name] = {} end
		end
		Rally.SyncAll()
		Rally_Refresh()
		Log("assignments cleared.")
	elseif msg == "log" then
		RallyDB = RallyDB or {}
		RallyDB.ppDebug = not RallyDB.ppDebug
		Log("sync log " .. (RallyDB.ppDebug and "on" or "off"))
	elseif msg == "debug" then
		ToggleDebug()
	elseif msg == "auto" then
		AutoAssign()
	elseif frame:IsShown() then
		frame:Hide()
	else
		frame:Show()
	end
end
