-- EverlookDB Pets: the window (/epets), its settings (also from chat) and the chat commands.
-- Pages: "Your pet" (status, what it can still learn best first, every ability with what to do next), "Bestiary"
-- and the beast page (Browser.lua), "Settings", "Data and links".
local ADDON, ns = ...
local UI = ns.UI
local Logic = ns.Logic
local O = {}
ns.Options = O

local app = UI:NewApp({
	name = ns.NAME,
	addon = ADDON,
	banner = "Interface\\AddOns\\" .. ADDON .. "\\Media\\PetsBanner", -- the night picture on top of the first page and on its /edb page
	slash = ns.SLASH,
	aliases = { "/everlookpets" },
	subtitle = "Pet abilities",
	feedbackURL = "https://everlookdb.com/everlook-pets.html#feedback",
	frameName = ns.PREFIX,
	accent = { 0.671, 0.831, 0.451 }, -- hunter green (#abd473), the class colour
	tagline = "Your hunter pet's abilities: what it has, what its level allows, and how to get the next rank.",
	position = function() return ns.db end,
	onShow = function() ns:Update(); ns.Alerts:MarkSeen(); ns.Browser.LightBestiary() end,
})
ns.app = app
local T = app.T

local function rgbaOf(c) return c[1], c[2], c[3], c[4] or 1 end
local function hexOf(c) return ("|cff%02x%02x%02x"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5)) end
local COLORS = {
	train = hexOf(T.ok), trainer = "|cffffd200", otherpet = "|cffffd200", tame = "|cffffd200",
	forever = hexOf(T.accent), trained = hexOf(T.text), locked = hexOf(T.muted),
}

------------------------------------------------------------------------
-- Settings (window and chat)
------------------------------------------------------------------------
app:Setting({ key = "chat", type = "bool", label = "Tell me in chat when something becomes actionable",
	desc = "One line when a new rank opens for your pet or you learned a rank it lacks; once per change.",
	keywords = { "alert", "announce", "message", "notify" },
	get = function() return ns.db.chat end, set = function(v) ns.db.chat = v end })
app:Setting({ key = "lag", type = "number", label = "Note when my pet is this many levels below me (0 = never)", min = 0, max = 10,
	keywords = { "behind", "level", "lag", "catch up" },
	get = function() return ns.db.lagWarn end, set = function(v) ns.db.lagWarn = v end,
	after = function() ns:Update() end })
app:Setting({ key = "minimap", type = "bool", label = "Minimap button (with a count of what's new)",
	desc = "Off by default while EverlookDB Bar is loaded: its EverlookDB Pets plugin on the bar shows the same count.",
	keywords = { "icon", "badge", "button" },
	get = function() return ns.ShowMinimapButton() end, set = function(v) ns.db.minimap = v and true or false end,
	after = function() ns.Alerts:Draw() end })
app:Setting({ key = "tooltip", type = "bool", label = "Show \"Tameable\" on wild beasts' tooltips",
	desc = "The beast's family and level, what it teaches when tamed and what its family learns.",
	keywords = { "tame", "beast", "mouseover" },
	get = function() return ns.db.tooltip end, set = function(v) ns.db.tooltip = v end })
-- the shared EverlookTooltip switch: an opaque tooltip background
do
	local Tip = LibStub("EverlookTooltip-1", true)
	if Tip and Tip.SolidSetting then Tip:SolidSetting(app, function() return ns.db end) end
end
app:Setting({ key = "rare", type = "bool", label = "Tell me when a rare tameable beast is near",
	desc = "One chat line (once in 5 minutes per beast) when its nameplate, your target or your mouse-over shows it. Turn on enemy nameplates to hear about it from afar.",
	keywords = { "rare", "alert", "nameplate", "spawn", "camp" },
	get = function() return ns.db.rareAlert end, set = function(v) ns.db.rareAlert = v end })
app:Setting({ key = "wish", type = "bool", label = "Tell me when a beast on my wishlist is near",
	desc = "Star beasts on the Bestiary page; you hear about them the same way as rare ones.",
	keywords = { "wishlist", "star", "favorite", "alert" },
	get = function() return ns.db.wishAlert end, set = function(v) ns.db.wishAlert = v end })
app:Setting({ key = "sound", type = "bool", label = "Play a sound with those lines",
	desc = "A soft ping. Target the beast with a key: Key Bindings > AddOns > EverlookDB Pets.",
	keywords = { "sound", "audio", "warning", "target", "key", "binding" },
	get = function() return ns.db.alertSound end, set = function(v) ns.db.alertSound = v end })
app:Setting({ key = "loud", type = "bool", label = "Use the raid warning sound instead (louder)",
	keywords = { "sound", "loud", "raid warning", "audio" },
	disabled = function() return not ns.db.alertSound end,
	get = function() return ns.db.alertLoud end, set = function(v) ns.db.alertLoud = v end })
app:Setting({ key = "models", type = "bool", label = "Beast pictures and 3D models",
	desc = "Each beast's portrait in the Bestiary list, a turning 3D model while the mouse is on one, and the model on its page. Off saves a little memory and time.",
	keywords = { "model", "3d", "performance", "picture" },
	get = function() return ns.db.models end, set = function(v) ns.db.models = v end })
app:Setting({ key = "map", type = "bool", label = "Tameable beasts on the world map",
	desc = "Pins for beasts that teach a rank your pet lacks and that you can tame at your level; the edge colour says how sure the rank is. The world map has the same switch.",
	keywords = { "map", "pins", "world map", "spawn", "where" },
	get = function() return ns.db.mapPins end, set = function(v) ns.db.mapPins = v end,
	after = function() if ns.MapPins then ns.MapPins:Refresh() end end })
app:Setting({ key = "levelcard", type = "bool", label = "Show the level-up card when I level up",
	desc = "A card near the top of the screen: new ranks for your pet (and where to tame a beast that teaches them), and if you tick them below, the hunter trainer's new spells and the pet trainer's new ranks. It waits for the end of a fight. /epets levelup shows it again.",
	keywords = { "level up", "ding", "card", "trainer", "new spells", "celebrate", "levelup" },
	get = function() return ns.db.levelCard end, set = function(v) ns.db.levelCard = v end,
	after = function() app:Refresh() end })
app:Setting({ key = "levelchat", type = "bool", label = "Level up: one chat line instead of the card",
	desc = "What's new at your level in one chat line; /epets levelup still shows the card.",
	keywords = { "level up", "ding", "chat", "message", "levelup" },
	get = function() return ns.db.levelChat end, set = function(v) ns.db.levelChat = v end,
	after = function() app:Refresh() end })
-- The card's parts (also the chat line's): only what's ticked shows; nothing ticked left for a level, no card.
local function levelOff() return not (ns.db.levelCard or ns.db.levelChat) end
app:Setting({ key = "levelpet", type = "bool", label = "New ranks your pet can learn (where to tame them)",
	desc = "\"New: Claw rank 6 for your pet. Tame a Silt Crawler to learn it\", with a Pin to the beast.",
	keywords = { "pet ranks", "claw", "bite", "tame", "rank", "level up", "card", "levelup" },
	disabled = levelOff,
	get = function() return ns.db.levelPet end, set = function(v) ns.db.levelPet = v end })
-- Which families the pet ranks part covers; "These families" ticks them in a list (O.FamilyGrid).
local FAMILY_WORDS = { "family", "families" }
for _, f in pairs(ns.Data.families) do FAMILY_WORDS[#FAMILY_WORDS + 1] = f.key:lower() end
table.sort(FAMILY_WORDS)
app:Setting({ key = "levelfamilies", type = "choice", label = "New ranks for", width = 240,
	desc = "Your current pet's family (no pet out: the last one you had out), the families you tick, or every family. A rank shows only when that family's pet of yours lacks it.",
	choices = { { value = "current", text = "My current pet's family" }, { value = "these", text = "These families" }, { value = "all", text = "All families" } },
	keywords = FAMILY_WORDS,
	disabled = function() return not (ns.db.levelCard or ns.db.levelChat) or not ns.db.levelPet end,
	get = function() return ns.db.levelFamilies or "current" end, set = function(v) ns.db.levelFamilies = v end,
	after = function() app:Refresh() end })
app:Setting({ key = "levelpettrainer", type = "bool", label = "Pet trainer ranks (Growl, Great Stamina, resistances)",
	desc = "The ranks a pet trainer sells that opened at your level.",
	keywords = { "trainer", "pet trainer", "growl", "stamina", "resistance", "level up", "card", "levelup" },
	disabled = levelOff,
	get = function() return ns.db.levelPetTrainer end, set = function(v) ns.db.levelPetTrainer = v end })
app:Setting({ key = "levelhunter", type = "bool", label = "Hunter trainer: new spells and ranks",
	desc = "The hunter trainer's spells and ranks from your new level, with what they cost in all.",
	keywords = { "trainer", "hunter trainer", "hunter skills", "spells", "class", "level up", "card", "levelup" },
	disabled = levelOff,
	get = function() return ns.db.levelHunter end, set = function(v) ns.db.levelHunter = v end,
	after = function() app:Refresh() end })
app:Setting({ key = "levelhunterpin", type = "bool", label = "Nearest hunter trainer pin",
	desc = "A \"Pin nearest trainer\" button on the card (with the hunter trainer part on).",
	keywords = { "trainer", "hunter trainer", "pin", "waypoint", "level up", "card", "levelup" },
	disabled = function() return levelOff() or not ns.db.levelHunter end,
	get = function() return ns.db.levelHunterPin end, set = function(v) ns.db.levelHunterPin = v end })
app:Setting({ key = "locked", type = "bool", label = "List abilities that open at a higher pet level",
	keywords = { "later", "future", "hide" },
	get = function() return ns.db.showLocked end, set = function(v) ns.db.showLocked = v end,
	after = function() app:Refresh() end })

------------------------------------------------------------------------
-- The family tick list ("These families"): your pets' families first, marked with their names; then the rest by
-- name. Three columns of small tick boxes; shown only while "These families" is picked.
------------------------------------------------------------------------
-- The families in list order: { { id, name, pets = "Shadowclaw, Rex" or nil } }.
function O.FamilyOrder()
	local mine = {}
	for _, rec in pairs(ns.cdb and ns.cdb.pets or {}) do
		if type(rec) == "table" and rec.family and rec.name then
			mine[rec.family] = mine[rec.family] or {}
			table.insert(mine[rec.family], rec.name)
		end
	end
	local out = {}
	for id in pairs(ns.Data.families) do
		local names = mine[id]
		if names then table.sort(names) end
		out[#out + 1] = { id = id, name = ns.FamilyName(id) or ns.Data.families[id].key, pets = names and table.concat(names, ", ") or nil,
			first = names and names[1], n = names and #names or 0 }
	end
	table.sort(out, function(a, b)
		if (a.pets ~= nil) ~= (b.pets ~= nil) then return a.pets ~= nil end
		return a.name < b.name
	end)
	return out
end

function O.SetFamily(id, on)
	ns.db.levelFamilyList = type(ns.db.levelFamilyList) == "table" and ns.db.levelFamilyList or {}
	ns.db.levelFamilyList[id] = on and true or nil
end

function O.FamilyGrid(stack)
	local U = UI.Util
	local f = CreateFrame("Frame")
	f:SetParent(stack.parent)
	f.boxes = {}
	local COLS, ROWH = 3, 24
	local function box(i)
		local b = f.boxes[i]
		if b then return b end
		b = CreateFrame("Button", nil, f)
		b:SetHeight(ROWH - 2)
		b.sq = CreateFrame("Frame", nil, b)
		b.sq:SetSize(14, 14)
		b.sq:SetPoint("LEFT", 2, 0)
		U.Solid(b.sq, "BACKGROUND", T.surfaceHi[1], T.surfaceHi[2], T.surfaceHi[3], 1):SetAllPoints()
		b.edge = U.Border(b.sq, 1, T.border[1], T.border[2], T.border[3], 1)
		-- ticked: a filled square in the accent colour
		b.tick = U.Solid(b.sq, "ARTWORK", T.accent[1], T.accent[2], T.accent[3], 1)
		b.tick:SetPoint("TOPLEFT", 3, -3)
		b.tick:SetPoint("BOTTOMRIGHT", -3, 3)
		b.text = UI.Text(b, T.font, T.text)
		b.text:SetPoint("LEFT", b.sq, "RIGHT", 8, 0)
		b.text:SetPoint("RIGHT", -4, 0)
		b.text:SetWordWrap(false)
		b:SetScript("OnClick", function(self)
			O.SetFamily(self.fam.id, not (ns.db.levelFamilyList or {})[self.fam.id])
			f:Refresh()
		end)
		b:SetScript("OnEnter", function(self)
			if not self.fam.pets then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine(self.fam.name, 1, 1, 1)
			GameTooltip:AddLine("Your pets: " .. self.fam.pets, nil, nil, nil, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		f.boxes[i] = b
		return b
	end
	function f:Refresh()
		local on = ns.db.levelFamilies == "these"
		if not on then
			for _, b in ipairs(f.boxes) do b:Hide() end
			f:Hide()
			stack:SetHeightOf(f, 1)
			return
		end
		f:Show()
		local list, chosen = O.FamilyOrder(), ns.db.levelFamilyList or {}
		local w = math.floor(stack.width / COLS)
		for i, fam in ipairs(list) do
			local b = box(i)
			b.fam = fam
			b:SetWidth(w - 6)
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", ((i - 1) % COLS) * w, -math.floor((i - 1) / COLS) * ROWH)
			b.text:SetText(fam.name .. (fam.pets and ("  |cff8d94a3" .. fam.first .. (fam.n > 1 and (" +" .. (fam.n - 1)) or "") .. "|r") or ""))
			b.tick:SetShown(chosen[fam.id] and true or false)
			b.edge:SetColor(rgbaOf(chosen[fam.id] and T.accent or T.border))
			b:Show()
		end
		for i = #list + 1, #f.boxes do f.boxes[i]:Hide() end
		stack:SetHeightOf(f, math.ceil(#list / COLS) * ROWH + 4)
	end
	f.searchInfo = { label = "Families for new pet ranks", desc = "Tick the families the level-up card covers (with \"These families\").",
		keywords = FAMILY_WORDS }
	stack:Add(f, 1, 6)
	f:Refresh()
	return f
end

------------------------------------------------------------------------
-- Links (an addon can't open a browser: a window with the address to copy)
------------------------------------------------------------------------
local linkWin
function O:ShowLink(intro, url)
	if not linkWin then linkWin = UI.LinkWindow(ns.PREFIX .. "LinkWindow", T, intro, url) end
	linkWin:SetLink(intro .. "\nPress Ctrl+C to copy, then paste it in your browser.", url)
	linkWin:SetHeight(132)
	linkWin.box:ClearAllPoints()
	linkWin.box:SetPoint("TOP", 0, -54)
	linkWin:Hide()
	linkWin:Show()
end

local function siteURL()
	local st = ns.state
	local fam = st.result and st.result.family
	return Logic.SiteLink(fam, st.pet and st.pet.level)
end

------------------------------------------------------------------------
-- Page: your pet
------------------------------------------------------------------------
local HAPPY = { "Unhappy", "Content", "Happy" }

local function petLine(f) return function() local p = ns.state.pet; return p and f(p) or "-" end end

-- The rows the ability list shows.
function O.Rows()
	local res = ns.state.result
	local out = {}
	for _, row in ipairs(res and res.rows or {}) do
		if ns.db.showLocked or row.state ~= "locked" then out[#out + 1] = row end
	end
	return out
end

function O.RowTitle(row)
	return row.name .. (row.haveRank > 0 and ("  |cff8d94a3rank " .. row.haveRank .. "|r") or "")
end

function O.RowDetail(row)
	local status = Logic.Describe(row)
	return (COLORS[row.state] or "") .. status .. "|r"
end

function O.RowTooltip(row)
	local status, how = Logic.Describe(row)
	local lines = { row.name, status, how }
	local fam = ns.state.result and ns.state.result.family
	if row.next then lines[#lines + 1] = ("Next: rank %d at pet level %d."):format(row.next.rank, row.next.level) end
	if row.state == "tame" or row.state == "forever" then
		local top, all = Logic.Teachers(ns.Data, row.target.spell, ns.Where(), 3)
		if #top > 0 then
			lines[#lines + 1] = ("Taught by (%d known; Where? for more):"):format(all)
			for _, t in ipairs(top) do lines[#lines + 1] = "  " .. Logic.TeacherLine(t) end
		elseif row.state == "tame" then
			lines[#lines + 1] = "No beast known yet; EverlookDB's pet page has the latest:"
		end
		lines[#lines + 1] = "EverlookDB: " .. Logic.SiteLink(fam, row.target.level)
	end
	return lines
end

-- Where?: the best beasts for the rank, near your level and where you are; the site's link when none is known.
-- Returns what it showed (for the tests): the lines and the link.
function O:ShowWhere(row)
	local t = row.target
	local top, all = Logic.Teachers(ns.Data, t.spell, ns.Where(), 6)
	if #top == 0 then
		local url = Logic.SiteLink(ns.state.result and ns.state.result.family, t.level)
		self:ShowLink(("No beast known yet for %s rank %d. EverlookDB's pet page has the latest."):format(row.name, t.rank), url)
		return nil, url
	end
	local lines = { ("|cffffd100%s rank %d|r: %d beast%s known, best for you first"):format(row.name, t.rank, all, all == 1 and "" or "s") }
	for _, b in ipairs(top) do
		local c = b.state == "confirmed" and "|cff62cf88" or b.state == "seen" and "|cffffffff" or "|cff8d94a3"
		lines[#lines + 1] = c .. Logic.TeacherLine(b) .. "|r" .. (b.tooHigh and ("  |cffef5d5d(level " .. b.lo .. "+)|r") or "")
	end
	lines[#lines + 1] = "The first one's EverlookDB page (map and spawns):"
	local url = Logic.NPC_URL .. top[1].id
	self:ShowLink(table.concat(lines, "\n"), url)
	-- the link window is sized for one line: make room for the list
	if linkWin then
		linkWin:SetHeight(110 + 14 * #lines)
		linkWin.box:ClearAllPoints()
		linkWin.box:SetPoint("BOTTOM", 0, 50)
	end
	return lines, url
end

------------------------------------------------------------------------
-- Your pet: what it can still learn (Bestiary.lua sorts it)
------------------------------------------------------------------------
function O.FreePoints()
	local p = ns.state.pet
	if not (p and p.tpTotal) then return nil end
	return p.tpTotal - (p.tpUsed or 0)
end

function O.LearnItems()
	return ns.Bestiary.StillToLearn(ns.Data, ns.state.result, ns.Where(), O.FreePoints())
end

-- "75 training points free. Next: Bite 4 costs 10 (3 for your pet, which has rank 3)."
function O.PointsLine()
	local st = ns.state
	if not (st.pet and st.result and st.result.family) then return "" end
	local free = O.FreePoints()
	local s = free and (("%d training point%s free."):format(free, free == 1 and "" or "s")) or "Training points: not known."
	for _, it in ipairs(O.LearnItems()) do
		if it.cost then
			s = s .. (" Next: %s %d costs %d"):format(it.row.name, it.row.target.rank, it.cost)
			if it.net and it.net ~= it.cost then s = s .. (" (%d for your pet, which has rank %d)"):format(it.net, it.row.haveRank) end
			if it.fits == false then s = s .. ", |cffef5d5dmore than you have|r" end
			return s .. "."
		end
	end
	return s .. " What these ranks cost isn't known yet."
end

function O.LearnTitle(it)
	local row = it.row
	local s = ("%s %d"):format(row.name, row.target.rank)
	s = s .. "  |cff8d94a3" .. (row.haveRank > 0 and ("your pet has " .. row.haveRank) or "new for your pet")
	if it.cost then s = s .. " · " .. (it.net or it.cost) .. " TP" end
	s = s .. "|r"
	if it.fits == false then s = s .. "  |cffef5d5d(not enough points)|r" end
	return s
end

function O.LearnSub(it)
	local s = (COLORS[it.row.state] or "") .. (Logic.Describe(it.row)) .. "|r"
	if it.row.state == "tame" and (it.beastCount or 0) == 0 then s = s .. "  |cff8d94a3(no beast known yet)|r" end
	return s
end

function O.LearnChips(it)
	local out = {}
	for _, b in ipairs(it.beasts or {}) do
		local edge = (b.state == "confirmed" and T.ok) or (b.state == "seen" and T.text) or T.border
		local lv = b.lo > 0 and (b.hi > b.lo and (b.lo .. "-" .. b.hi) or tostring(b.lo)) or "?"
		local zone = b.zone and b.zone ~= 0 and ns.Bestiary.ZoneName(ns.Data, b.zone, ns.MapName) or nil
		out[#out + 1] = { text = b.name .. " " .. lv .. (zone and (" · " .. zone) or ""), edge = edge,
			color = b.tooHigh and T.danger or T.text,
			tip = { b.name, Logic.TeacherLine(b), b.tooHigh and ("Too high for you until level " .. b.lo) or "Click for its page." },
			onClick = function() ns.Browser.OpenBeast(b.id) end }
	end
	if it.beastCount and it.beastCount > #out then
		out[#out + 1] = { text = ("+%d more"):format(it.beastCount - #out), color = T.muted, edge = T.border,
			tip = { "Every beast that teaches it", "Opens the Bestiary with this rank searched." },
			onClick = function() ns.Browser.OpenSearch(it.row.name .. " " .. it.row.target.rank) end }
	end
	return out
end

app:Section("pet", "Your pet", function(stack)
	UI.Header(stack, "Your pet")
	UI.Note(stack, function()
		local st = ns.state
		if not st.hunter then return "EverlookDB Pets is for hunters: log in on a hunter to see your pet." end
		if not st.pet then return "No pet out. Call your pet to see its abilities." end
		if not (st.result and st.result.family) then return "This pet's family isn't in our data." end
		local lag = Logic.LagText(st.result.lag, ns.db.lagWarn)
		if lag then return "|cffff9f40" .. lag .. ".|r Pets learn faster from kills near their own level." end
		return "Pets can't be above your level; a pet that keeps up learns its new ranks as you level."
	end)
	UI.Stat(stack, "Name and family", petLine(function(p) return (p.name or "?") .. "  |cff8d94a3" .. (p.familyName or "") .. "|r" end))
	UI.Stat(stack, "Level", function()
		local st = ns.state
		if not st.pet then return "-" end
		return (st.pet.level or "?") .. "  |cff8d94a3(you: " .. (st.playerLevel or "?") .. ")|r"
	end)
	UI.Stat(stack, "Loyalty", petLine(function(p)
		local s = p.loyalty or "-"
		if p.loyaltyRate and p.loyaltyRate > 0 then s = s .. "  |cff62cf88(gaining)|r" elseif p.loyaltyRate and p.loyaltyRate < 0 then s = s .. "  |cffef5d5d(losing)|r" end
		return s
	end))
	UI.Stat(stack, "Training points", petLine(function(p)
		if not p.tpTotal then return "-" end
		return (p.tpTotal - (p.tpUsed or 0)) .. " free  |cff8d94a3(" .. (p.tpUsed or 0) .. " of " .. p.tpTotal .. " used)|r"
	end))
	UI.Stat(stack, "Happiness", petLine(function(p)
		local s = HAPPY[p.happiness or 0] or "-"
		if p.damagePct then s = s .. "  |cff8d94a3(" .. p.damagePct .. "% damage)|r" end
		return s
	end))
	UI.Stat(stack, "Eats", petLine(function(p)
		if p.foods and #p.foods > 0 then return table.concat(p.foods, ", ") end
		local fam = ns.Data.families[p.familyId or 0]
		return fam and table.concat(Logic.Foods(ns.Data, fam.diet), ", ") or "-"
	end))
	-- the page's one filled button
	UI.ButtonRow(stack, {
		{ label = "This family on EverlookDB", width = 200, style = "accent",
			desc = "The site's pet page for your pet's family at its level: every rank, and beasts to tame near that level.",
			keywords = { "site", "link", "web" },
			onClick = function() O:ShowLink("EverlookDB: this family's abilities and beasts to tame.", siteURL()) end },
	})

	UI.Header(stack, "Still to learn", "Most worth it first: what you can do right now, then the biggest jump in rank, then the fewest "
		.. "training points. For a tame, the 3 nearest beasts you can tame (confirmed first); click one for its page.")
	UI.Note(stack, O.PointsLine)
	O.learn = ns.Cards(stack, {
		items = O.LearnItems,
		icon = function(it) return ns.AbilityIcon(it.row.ability, it.row.target) end,
		title = O.LearnTitle,
		sub = O.LearnSub,
		chips = O.LearnChips,
		tooltip = function(it) return O.RowTooltip(it.row) end,
		onClick = function(it) ns.Browser.OpenSearch(it.row.name .. " " .. it.row.target.rank) end,
		buttons = {
			{ label = "Where?", width = 70, shown = function(it) return it.row.state == "tame" or it.row.state == "forever" end,
				onClick = function(it) O:ShowWhere(it.row) end },
		},
		empty = function()
			local st = ns.state
			if not (st.pet and st.result and st.result.family) then return "Call your pet to see what it can still learn." end
			return "Nothing: every ability is as good as your pet's level allows."
		end,
		page = 30,
	})

	UI.Header(stack, "Every ability", "What your pet has, the best rank its level allows, and how to get it. Things to do come first; hover a row for more.")
	O.list = UI.List(stack, {
		rowHeight = 44,
		items = O.Rows,
		icon = function(row) return ns.AbilityIcon(row.ability, row.have or row.target or row.best) end,
		title = O.RowTitle,
		detail = O.RowDetail,
		tooltip = O.RowTooltip,
		empty = "Nothing to show yet.",
		buttons = {
			{ label = "Where?", width = 70, shown = function(row) return row.state == "tame" or row.state == "forever" end,
				onClick = function(row) O:ShowWhere(row) end },
		},
	})
end)

------------------------------------------------------------------------
-- Page: recent (Recent.lua), high in the sidebar; then the bestiary (Browser.lua)
------------------------------------------------------------------------
ns.Recent.AddPage(app)
ns.Browser.AddBestiary(app)

------------------------------------------------------------------------
-- Page: settings
------------------------------------------------------------------------
app:Section("settings", "Settings", function(stack)
	UI.Header(stack, "Alerts")
	UI.ButtonRow(stack, {
		{ label = "Recent messages", width = 150,
			desc = "Everything " .. ns.NAME .. " told you (level-up cards, beasts near you, your pet), newest first, with buttons to show the card or set the waypoint again. Also " .. ns.SLASH .. " recent, or right-click the minimap button or the bar plugin.",
			onClick = function() app:ShowSection("recent") end },
		keywords = { "recent", "missed", "messages", "history", "log", "alerts", "chat lines" },
	})
	app:Widget(stack, "chat")
	app:Widget(stack, "lag")
	app:Widget(stack, "minimap")
	UI.Header(stack, "Level up")
	app:Widget(stack, "levelcard")
	app:Widget(stack, "levelchat")
	app:Widget(stack, "levelpet")
	app:Widget(stack, "levelfamilies")
	O.FamilyGrid(stack)
	app:Widget(stack, "levelpettrainer")
	app:Widget(stack, "levelhunter")
	app:Widget(stack, "levelhunterpin")
	UI.Header(stack, "Beasts near you")
	app:Widget(stack, "rare")
	app:Widget(stack, "wish")
	app:Widget(stack, "sound")
	app:Widget(stack, "loud")
	UI.Header(stack, "Window, map and tooltips")
	app:Widget(stack, "locked")
	app:Widget(stack, "models")
	app:Widget(stack, "map")
	app:Widget(stack, "tooltip")
	if app:GetSetting("tipsolid") then app:Widget(stack, "tipsolid") end
	UI.Header(stack, "Chat commands")
	UI.Note(stack, ns.SLASH .. "  this window\n" .. ns.SLASH .. " check  what to do now, in chat\n" .. ns.SLASH
		.. " chat off, lag 5, minimap off, tooltip off  change a setting\n" .. ns.SLASH .. " get  every setting\n"
		.. ns.SLASH .. " levelup  what's new at your level, on the level-up card\n" .. ns.SLASH .. " recent  everything the addon told you (missed a message?)\n" .. ns.SLASH .. " beasts <words>  the Bestiary with that search (bite 6, cat, rare)\n" .. ns.SLASH .. " wishlist  your starred beasts\n"
		.. ns.SLASH .. " search <words>  find a setting\n" .. ns.SLASH .. " status, version, help")
end)

------------------------------------------------------------------------
-- Page: data and links
------------------------------------------------------------------------
app:Section("data", "Data and links", function(stack)
	UI.Header(stack, "Where the data comes from")
	UI.Note(stack, "Families, abilities, ranks and spell names come from WoW Forever itself. Which beast teaches which rank "
		.. "and where beasts spawn come from EverlookDB: what hunters tamed and saw in WoW Forever, with older classic "
		.. "data where nobody has reported a beast yet.")
	UI.Note(stack, "Each rank says how sure it is: |cff62cf88confirmed|r (two sources agree, or several tames), seen in WoW "
		.. "Forever (one source), or |cff8d94a3classic data|r (WoW Forever may differ). Tamed by you and your wishlist stay "
		.. "on your computer, per character.")
	UI.Note(stack, "Credits: classic-db (CMaNGOS, GPL-3.0), EG Link (Efficient Games, CC BY 4.0), Forever Hunter Pets (MIT), "
		.. "BeastScout (GPL-3.0), VMaNGOS (GPL-2.0-or-later).")
	UI.CopyBox(stack, "EverlookDB pets", function() return siteURL() end)
end)

------------------------------------------------------------------------
-- Chat commands
------------------------------------------------------------------------
app:Command("check", "check", "what to do for your pet now, in chat", function()
	local st = ns.state
	if not st.hunter then ns:Print("for hunters only.") return end
	if not st.pet then ns:Print("no pet out.") return end
	local res = st.result
	local n = 0
	for _, row in ipairs(res and res.rows or {}) do
		if row.actionable then n = n + 1; ns:Print(row.name .. ": " .. Logic.Describe(row)) end
	end
	if n == 0 then ns:Print((st.pet.name or "Your pet") .. ": nothing to do, every ability is as good as its level allows.") end
	local lag = res and Logic.LagText(res.lag, ns.db.lagWarn)
	if lag then ns:Print(lag .. ".") end
end, { "todo" })

app:Command("levelup", "levelup", "what's new for you and your pet at your level, on the level-up card", function()
	ns:Update()
	ns.LevelUp.Show(nil, true)
end, { "lvl", "ding" })

app:Command("recent", "recent", "everything the addon told you lately, with buttons to show the card or set the waypoint again", function()
	ns.Recent.Open()
end, { "missed", "messages", "history", "log" })

app:Command("beasts", "beasts [words]", "the Bestiary, with a search (bite 6, cat, stranglethorn, rare)", function(rest)
	ns.Browser.OpenSearch(tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end, { "bestiary", "find" })

app:Command("wishlist", "wishlist", "the beasts you starred, in chat", function()
	local list = {}
	for id in pairs(ns.cdb and ns.cdb.wishlist or {}) do
		local e = ns.Bestiary.Get(ns.Data, id)
		if e then list[#list + 1] = e end
	end
	-- by level, a level nobody reported yet last
	table.sort(list, function(a, b)
		local la, lb = a.lo > 0 and a.lo or 999, b.lo > 0 and b.lo or 999
		if la ~= lb then return la < lb end
		return a.name < b.name
	end)
	if #list == 0 then ns:Print("your wishlist is empty: star beasts on the Bestiary page (" .. ns.SLASH .. " beasts).") return end
	for _, e in ipairs(list) do
		ns:Print(("%s, level %s, %s"):format(e.name, ns.Bestiary.Levels(e), ns.Bestiary.ZoneName(ns.Data, e.zones[1] or "where it lives isn't known yet", ns.MapName)))
	end
end, { "wish" })

app:StatusLines(function()
	local st = ns.state
	if not st.hunter then return { "Not a hunter: nothing to track." } end
	if not st.pet then return { "No pet out.", ns.MapPins:Status() } end
	return { ("%s, level %s: %d thing%s to do."):format(st.pet.name or "Pet", st.pet.level or "?", st.result and st.result.todo or 0,
		(st.result and st.result.todo or 0) == 1 and "" or "s"), ns.MapPins:Status() }
end)

app:Reset(nil, "every " .. ns.NAME .. " setting", function()
	for k in pairs(ns.db) do ns.db[k] = nil end
	for k, v in pairs(ns.DEFAULTS) do ns.db[k] = v end
	ns.Alerts:Draw()
	app:Refresh()
end)

------------------------------------------------------------------------
-- Page: one beast (Browser.lua), last: it has no sidebar entry
------------------------------------------------------------------------
ns.Browser.AddBeast(app)

------------------------------------------------------------------------
-- The page in the EverlookDB window (/edb): your pet's to-do in one line, a click to each page
------------------------------------------------------------------------
-- The first thing still to learn that Where? can answer (a tame or a WoW Forever rank), else nil.
function O.TopWhere()
	local st = ns.state
	if not (st.hunter and st.pet and st.result and st.result.family) then return nil end
	local it = O.LearnItems()[1]
	if it and it.row and it.row.target and (it.row.state == "tame" or it.row.state == "forever") then return it.row end
	return nil
end

function O.HomeStatus()
	local st = ns.state
	if not st.hunter then return "The bestiary works for every class." end
	if not st.pet then return "No pet out. Call your pet to see what it can learn." end
	local n = st.result and st.result.todo or 0
	local what = n == 0 and "nothing to learn right now" or ("%d thing%s to learn"):format(n, n == 1 and "" or "s")
	return ("%s, level %s: %s"):format(st.pet.name or "Your pet", st.pet.level or "?", what)
end

function O.HomeBadge()
	local st = ns.state
	local n = st.hunter and st.pet and st.result and st.result.todo or 0
	return n > 0 and tostring(n) or nil
end

function O.OpenWishlist()
	ns.Browser.filter.wish = true
	if ns.Browser.list then ns.Browser.list:ResetPage() end
	app:Open("bestiary")
end

if UI.RegisterHomePage then
	O.home = UI.RegisterHomePage({
		addon = ADDON,
		status = O.HomeStatus,
		badge = O.HomeBadge,
		rows = {
			{ label = "Your pet", icon = "paw", desc = "What your pet has and what it can still learn, best first.",
				value = function() return ns.state.pet and ns.state.pet.name or "no pet out" end,
				shown = function() return ns.state.hunter end,
				onClick = function() app:Open("pet") end },
			{ label = "Bestiary", icon = "book", desc = "Every tameable beast: search, filters and where it lives.",
				onClick = function() ns.Browser.OpenSearch(nil) end },
			{ label = "Wishlist", icon = "star", desc = "The beasts you starred. You hear about them when one is near.",
				value = function()
					local n = 0
					for _ in pairs(ns.cdb and ns.cdb.wishlist or {}) do n = n + 1 end
					return n > 0 and tostring(n) or nil
				end,
				onClick = O.OpenWishlist },
			{ label = "Recent", icon = "clock", desc = "Everything " .. ns.NAME .. " told you lately.",
				value = function()
					local n = ns.cdb and ns.cdb.recentUnread or 0
					return n > 0 and (n .. " new") or nil
				end,
				onClick = function() ns.Recent.Open() end },
		},
		primary = {
			label = function()
				local row = O.TopWhere()
				if row then return ("Where to get %s %d?"):format(row.name, row.target.rank) end
				return ns.state.hunter and "Your pet" or "Open the bestiary"
			end,
			onClick = function()
				local row = O.TopWhere()
				if row then O:ShowWhere(row) return end
				if ns.state.hunter then app:Open("pet") else ns.Browser.OpenSearch(nil) end
			end,
		},
		open = function() app:Open() end,
		settings = function() app:Open("settings") end,
	})
end

-- Runs once the saved settings are loaded (Core.lua, ADDON_LOADED).
function ns.OnLoaded()
	app:RegisterSlash(ns.SLASH_ID)
	-- the shared tooltip switch (solid background) as last chosen in any EverlookDB addon
	local Tip = LibStub("EverlookTooltip-1", true)
	if Tip and Tip.LoadSolid then Tip:LoadSolid(ns.db) end
	ns.Alerts:SetupBroker()
end
