-- Skins for Rally: Blizzard art by default, ElvUI's templates when it is present.
-- Loaded after Rally.lua.
Rally = Rally or {}

-- nine-slice of the character window art, which only ships as a fixed-size frame
local ART = "Interface\\PaperDollInfoFrame\\UI-Character-General-"
local LEFT_W, RIGHT_W, TOP_H, BOTTOM_H = 80, 84, 80, 48
local function CharacterBorder(f)
	local function Row(v, y0, y1, side)
		local function Corner(h, file, fileW, x0, x1, w)
			local t = f:CreateTexture(nil, "BORDER")
			t:SetTexture(ART .. v .. file)
			t:SetTexCoord(x0 / fileW, x1 / fileW, y0 / 256, y1 / 256)
			t:SetWidth(w)
			t:SetHeight(y1 - y0)
			t:SetPoint(side .. h, f, side .. h)
			return t
		end
		local l = Corner("LEFT", "Left", 256, 0, LEFT_W, LEFT_W)
		local r = Corner("RIGHT", "Right", 128, 24, 24 + RIGHT_W, RIGHT_W)
		local m = f:CreateTexture(nil, "BORDER")
		m:SetTexture(ART .. v .. "Left")
		m:SetTexCoord(100 / 256, 220 / 256, y0 / 256, y1 / 256)
		m:SetPoint("TOPLEFT", l, "TOPRIGHT")
		m:SetPoint("BOTTOMRIGHT", r, "BOTTOMLEFT")
		return l, m, r
	end
	local tl, tm, tr = Row("Top", 0, TOP_H, "TOP")
	local bl, bm, br = Row("Bottom", 144, 144 + BOTTOM_H, "BOTTOM")
	-- the sides and the middle stretch between the two rows
	for _, s in ipairs({ { "Left", 256, 0, LEFT_W, tl, bl }, { "Left", 256, 100, 220, tm, bm },
		{ "Right", 128, 24, 24 + RIGHT_W, tr, br } }) do
		local t = f:CreateTexture(nil, "BORDER")
		t:SetTexture(ART .. "Top" .. s[1])
		t:SetTexCoord(s[3] / s[2], s[4] / s[2], 100 / 256, 240 / 256)
		t:SetPoint("TOPLEFT", s[5], "BOTTOMLEFT")
		t:SetPoint("BOTTOMRIGHT", s[6], "TOPRIGHT")
	end
end

-- action bar slot art around a square icon of the given size
local function SlotTexture(parent, layer, file, size)
	local t = parent:CreateTexture(nil, layer)
	t:SetTexture("Interface\\Buttons\\" .. file)
	t:SetWidth(size * 1.8)
	t:SetHeight(size * 1.8)
	t:SetPoint("CENTER", 0, 0)
	return t
end

-- kind is one of "window", "cell", "castbutton", "list" (see Skin() calls in Rally.lua)
function Rally.Skin(kind, a, b, c)
	if kind == "window" then -- a = frame, b = close button, c = title
		a:SetBackdrop(nil)
		a:SetHitRectInsets(12, 15, 13, 12) -- the art has a transparent margin
		local portrait = a:CreateTexture("RallyFramePortrait", "BACKGROUND")
		portrait:SetWidth(60)
		portrait:SetHeight(60)
		portrait:SetPoint("TOPLEFT", 7, -5)
		SetPortraitToTexture("RallyFramePortrait", "Interface\\Icons\\Spell_Magic_GreaterBlessingofKings")
		CharacterBorder(a)
		a:SetWidth(a:GetWidth() + 8) -- this border is thicker on the right
		b:ClearAllPoints()
		b:SetWidth(30) -- 32px overlaps the rim of the corner socket
		b:SetHeight(30)
		b:SetPoint("CENTER", a, "TOPRIGHT", -26, -24)
		c:SetFontObject(GameFontNormal)
		c:ClearAllPoints()
		c:SetPoint("CENTER", a, "TOP", 0, -24)
	elseif kind == "cell" then -- a = grid cell button
		a:SetBackdrop(nil)
		local size = a:GetWidth()
		SlotTexture(a, "BACKGROUND", "UI-Quickslot", size)
		SlotTexture(a, "OVERLAY", "UI-Quickslot2", size)
		a:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
	elseif kind == "castbutton" then -- a = secure cast button
		SlotTexture(a.iconFrame, "OVERLAY", "UI-Quickslot2", a.iconFrame:GetWidth())
	end
end

local E = ElvUI and unpack(ElvUI)
local S = E and E:GetModule("Skins", true)
if not S then return end

function Rally.Skin(kind, a, b)
	if kind == "window" then -- a = frame, b = close button
		a:SetTemplate("Transparent")
		S:HandleCloseButton(b)
	elseif kind == "cell" then
		a:SetTemplate("Default")
		a:StyleButton()
	elseif kind == "castbutton" then
		S:HandleButton(a)
	elseif kind == "list" then -- a = missing-buffs list frame
		a:SetTemplate("Transparent")
	end
end
