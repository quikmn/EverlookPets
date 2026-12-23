-- Offline tests for EverlookDB Pets: the rank logic and the bestiary's search, filters, chips, "still to learn" and map
-- pins on fake data, then the whole addon loaded in TOC order against wowmock.lua with a fake hunter and pet: what it
-- shows, when it speaks up in chat, the badge, the chat commands, the tameable tooltip lines, the Bestiary and beast
-- pages, the wishlist and near alerts, "tamed by you", waypoints and the world map pins.
local ROOT = ...
local ADDON = "EverlookPets"
local ns = {}
local failures, passes = {}, 0

local function step(name, fn)
	local ok, err = pcall(fn)
	if ok then passes = passes + 1; print("  ok   " .. name)
	else failures[#failures + 1] = name .. ": " .. tostring(err); print("  FAIL " .. name .. "\n         " .. tostring(err)) end
end
local function check(cond, msg) if not cond then error(msg, 2) end end
local function eq(a, b, what) if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function flush() MOCK.RunTimers() end
local function slash(msg) SlashCmdList.EVERLOOKPETS(msg) end
local function strip(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function logSince(n)
	local out = {}
	for i = n + 1, #MOCK.log do out[#out + 1] = strip(MOCK.log[i]) end
	return out
end
local function has(lines, s)
	for _, l in ipairs(lines) do if l:find(s, 1, true) then return true end end
	return false
end
local function set(...) local t = {}; for _, v in ipairs({ ... }) do t[v] = true end; return t end

-- Taint guard: our own files may only write these globals.
local ALLOWED = { EverlookPetsDB = true, EverlookPetsCharDB = true, SLASH_EVERLOOKPETS1 = true, SLASH_EVERLOOKPETS2 = true }
local globalWrites, missingReads = {}, {}
local addonEnv = setmetatable({}, {
	__index = function(_, k) local v = _G[k]; if v == nil then missingReads[k] = true end; return v end,
	__newindex = function(_, k, v) globalWrites[k] = true; _G[k] = v end,
})

step("load TOC files", function()
	local toc = assert(io.open(ROOT .. "/EverlookPets.toc")):read("*a")
	for line in toc:gmatch("[^\r\n]+") do
		if not line:match("^%s*#") and line:match("%.lua%s*$") then
			local rel = line:gsub("\\", "/"):gsub("%s+$", "")
			local chunk, err = loadfile(ROOT .. "/" .. rel)
			if not chunk then error("syntax: " .. err) end
			if not rel:find("^Libs/") then setfenv(chunk, addonEnv) end
			chunk(ADDON, ns)
		end
	end
	check(ns.Logic and ns.Data and ns.app, "addon tables missing")
end)

step("load the pin template (MapPins.xml)", function()
	local xml = assert(io.open(ROOT .. "/MapPins.xml")):read("*a"):gsub("<!%-%-.-%-%->", "")
	for attrs, body in xml:gmatch("<Frame%s+([^>]-)>(.-)</Frame>") do
		local scripts = {}
		for script, method in body:gmatch('<(On%a+)%s+method="([%w_]+)"') do scripts[script] = method end
		MOCK.pinTemplates[attrs:match('name="([%w_]+)"')] =
			{ mixin = attrs:match('mixin="([%w_]+)"'), mouse = attrs:find('enableMouse="true"', 1, true) ~= nil, scripts = scripts }
	end
	local def = MOCK.pinTemplates[ns.MapPins.TEMPLATE]
	check(def and def.mixin == "EverlookPetsBeastPinMixin", "the template and its mixin")
end)

------------------------------------------------------------------------
-- The rank logic, on fake data
------------------------------------------------------------------------
local L = ns.Logic
local BITE = { name = "Bite", trainer = false, forever = false,
	ranks = { { rank = 1, level = 1, spell = 101 }, { rank = 2, level = 8, spell = 102 }, { rank = 3, level = 16, spell = 103 }, { rank = 4, level = 24, spell = 104 } } }
local GROWL = { name = "Growl", trainer = true, forever = false,
	ranks = { { rank = 1, level = 1, spell = 201 }, { rank = 2, level = 10, spell = 202 }, { rank = 3, level = 20, spell = 203 } } }
local DASH = { name = "Dash", trainer = false, forever = false,
	ranks = { { rank = 1, level = 30, spell = 301 }, { rank = 2, level = 40, spell = 302 } } }
local PINCH = { name = "Pinch", trainer = false, forever = true,
	ranks = { { rank = 1, level = 12, spell = 401, forever = true }, { rank = 2, level = 24, spell = 402, forever = true } } }
local FAKE = {
	foods = { "Meat", "Fish", "Cheese", "Bread", "Fungus", "Fruit", "Raw meat", "Raw fish" },
	families = { [2] = { key = "Cat", slug = "cat", diet = 3, abilities = { "Bite", "Growl", "Dash", "Pinch", "Missing" } } },
	abilities = { Bite = BITE, Growl = GROWL, Dash = DASH, Pinch = PINCH },
}
local function knows(t) return function(spell) return t[spell] == true end end

step("logic: rank window (best for the level, the next one)", function()
	local best, nxt = L.RankWindow(BITE, 10)
	eq(best.rank, 2, "best at 10"); eq(nxt.rank, 3, "next at 10")
	best, nxt = L.RankWindow(BITE, 24)
	eq(best.rank, 4, "best at 24"); eq(nxt, nil, "maxed")
	best, nxt = L.RankWindow(DASH, 20)
	eq(best, nil, "nothing yet"); eq(nxt.rank, 1)
	eq(L.HighestKnown(BITE, knows(set(101, 103))).rank, 3, "highest known")
	eq(L.HighestKnown(BITE, knows(set(101, 103)), 2).rank, 1, "capped")
end)

step("logic: each state and what it says", function()
	local r = L.Ability(DASH, 20, {})
	eq(r.state, "locked"); check(not r.actionable, "locked isn't actionable")
	check(L.Describe(r):find("Opens at pet level 30", 1, true), L.Describe(r))

	r = L.Ability(BITE, 10, { petKnows = knows(set(101, 102)) })
	eq(r.state, "trained"); eq(r.haveRank, 2)
	check(L.Describe(r):find("rank 3 at pet level 16", 1, true), L.Describe(r))
	r = L.Ability(BITE, 30, { petKnows = knows(set(104)) })
	check(L.Describe(r):find("highest rank", 1, true), "maxed text")

	r = L.Ability(BITE, 10, { petKnows = knows(set(101)), hunterKnows = knows(set(101, 102)) })
	eq(r.state, "train"); eq(r.target.rank, 2); check(r.actionable, "train is actionable")
	check(L.Describe(r):find("Train now: you know rank 2, your pet has rank 1", 1, true), L.Describe(r))

	-- the hunter knows rank 3 but the pet is too low for it: nothing to train beyond rank 2
	r = L.Ability(BITE, 10, { petKnows = knows(set(102)), hunterKnows = knows(set(103)) })
	eq(r.state, "trained", "rank 3 waits for pet level 16")
	r = L.Ability(BITE, 10, { petKnows = knows(set(101)), hunterKnows = knows(set(103)) })
	eq(r.state, "tame", "a rank the pet can't use yet doesn't count")

	r = L.Ability(GROWL, 10, { petKnows = knows(set(201)) })
	eq(r.state, "trainer"); eq(r.target.rank, 2)
	check(L.Describe(r):find("Buy rank 2 from a pet trainer (your pet has rank 1)", 1, true), L.Describe(r))
	r = L.Ability(GROWL, 10, { petKnows = knows(set(201)), hunterKnows = knows(set(202)) })
	eq(r.state, "train", "bought already: train it")

	r = L.Ability(BITE, 10, { petKnows = knows(set(101)), otherPet = function(s) return s == 102 and "Fang" or nil end })
	eq(r.state, "otherpet"); eq(r.otherName, "Fang"); eq(r.target.rank, 2)

	r = L.Ability(BITE, 10, { petKnows = knows(set(101)) })
	eq(r.state, "tame"); eq(r.target.rank, 2); check(r.actionable)
	check(L.Describe(r):find("Tame a beast that knows rank 2 (your pet has rank 1)", 1, true), L.Describe(r))
	r = L.Ability(BITE, 10, {})
	check(L.Describe(r):find("your pet has none", 1, true), "none")

	r = L.Ability(PINCH, 12, {})
	eq(r.state, "forever"); check(not r.actionable, "forever isn't actionable: we don't know how")
end)

step("logic: a pet's whole family, things to do first, links", function()
	local res = L.Evaluate(FAKE, { familyId = 2, petLevel = 10, playerLevel = 15,
		petKnows = knows(set(101, 201)), hunterKnows = knows(set()), otherPet = function() return nil end })
	eq(#res.rows, 4, "unknown ability names are skipped")
	eq(res.rows[1].state, "trainer"); eq(res.rows[2].state, "tame"); eq(res.rows[4].state, "locked")
	eq(res.todo, 2); eq(res.lag, 5)
	eq(L.Evaluate(FAKE, { familyId = 99, petLevel = 1 }).family, nil, "unknown family")
	eq(L.SiteLink(FAKE.families[2], 48), "https://everlookdb.com/pets.html?family=cat&level=48")
	eq(L.SiteLink(nil, nil), "https://everlookdb.com/pets.html")
	eq(table.concat(L.Foods(FAKE, 3), ","), "Meat,Fish")
	eq(table.concat(L.Foods(FAKE, 48), ","), "Fungus,Fruit")
end)

step("logic: alerts only for what changed", function()
	local s = { familyId = 2, petLevel = 10, petKnows = knows(set(101, 201)) }
	local res = L.Evaluate(FAKE, s)
	local news, now = L.Diff(nil, res.rows)
	eq(#news, 2, "first look: both")
	news = L.Diff(now, L.Evaluate(FAKE, s).rows)
	eq(#news, 0, "nothing changed: quiet")
	s.petLevel = 16 -- Bite rank 3 opens: tame:2 becomes tame:3
	news, now = L.Diff(now, L.Evaluate(FAKE, s).rows)
	eq(#news, 1); eq(news[1].key, "Bite"); eq(news[1].target.rank, 3)
	check(L.ChatLine(news[1]):find("Bite rank 3 is open: tame a beast", 1, true), L.ChatLine(news[1]))
	eq(L.LagText(5, 3), "Your pet is 5 levels below you")
	eq(L.LagText(1, 1), "Your pet is 1 level below you")
	eq(L.LagText(2, 3), nil); eq(L.LagText(9, 0), nil, "0 means never")
end)

step("bestiary: who teaches a rank, best for you first", function()
	local NEW = { name = "Swipe", trainer = false, forever = true,
		ranks = { { rank = 1, level = 12, spell = 301, forever = true } } }
	local D = {
		abilities = { Bite = BITE, Swipe = NEW },
		families = { [2] = { key = "Cat", abilities = { "Bite", "Swipe" } } },
		zones = { [10] = { "Elwynn Forest", 1 }, [11] = { "Westfall", 1 }, [20] = { "Durotar", 2 } },
		beasts = {
			[1] = { 15, 16, 20, "Far Cat", { 103, 3 }, 1.5 },            -- confirmed, other continent
			[2] = { 14, 15, 11, "Near Cat", { 103, 1, 101, 2 }, 2.0 },     -- classic, same continent
			[3] = { 15, 15, 10, "Here Cat", { 103, 2, 104, 3 }, 0 },       -- seen, your zone
			[4] = { 30, 31, 10, "Big Cat", { 103, 3 }, 0 },               -- confirmed but too high for you
			[5] = { 16, 16, 10, "Zone Cat", { 103, 3 }, 0 },              -- confirmed, your zone
		},
		teachers = { [103] = { 1, 4, 5, 3, 2 }, [301] = { 3 } },
	}
	local top, all = L.Teachers(D, 103, { level = 16, zone = 10, continent = 1 }, 5)
	eq(all, 5, "all known")
	eq(top[1].name, "Zone Cat", "confirmed and in your zone first")
	eq(top[2].name, "Far Cat", "then confirmed elsewhere")
	eq(top[3].name, "Here Cat", "then seen")
	eq(top[4].name, "Near Cat", "then classic")
	eq(top[5].name, "Big Cat", "too high for you last")
	check(top[5].tooHigh, "flagged too high")
	eq(top[2].zoneName, "Durotar")
	eq(L.TeacherLine(top[3]), "Here Cat  15 · Elwynn Forest · seen in WoW Forever")
	eq(#L.Teachers(D, 103, nil, 2), 2, "at most n")
	eq(#L.Teachers(D, 999), 0, "nobody known")
	-- one beast: "Teaches" text and the weakest state it rests on
	local text, st = L.TeachesText(D, 2)
	eq(text, "Bite 1 · Bite 3"); eq(st, "classic")
	text, st = L.TeachesText(D, 5, function(ab) return ab.name:upper() end)
	eq(text, "BITE 3"); eq(st, "confirmed")
	eq(L.TeachesText(D, 99), nil, "unknown beast")
	-- a Forever-only rank that players have seen taught becomes a tame to do
	local res = L.Evaluate(D, { familyId = 2, petLevel = 16, playerLevel = 16 })
	for _, r in ipairs(res.rows) do
		if r.key == "Swipe" then eq(r.state, "tame", "forever rank with a known beast"); check(r.actionable, "actionable") end
	end
	D.teachers[301] = nil
	res = L.Evaluate(D, { familyId = 2, petLevel = 16, playerLevel = 16 })
	for _, r in ipairs(res.rows) do if r.key == "Swipe" then eq(r.state, "forever", "no beast known") end end
end)

------------------------------------------------------------------------
-- The bestiary browser's logic (Bestiary.lua), on fake data
------------------------------------------------------------------------
local Bst = ns.Bestiary
local CLAW = { name = "Claw", trainer = false, forever = false,
	ranks = { { rank = 1, level = 1, spell = 501 }, { rank = 2, level = 8, spell = 502 }, { rank = 3, level = 16, spell = 503 } } }
local HOWL = { name = "Furious Howl", trainer = false, forever = false,
	ranks = { { rank = 1, level = 10, spell = 601 }, { rank = 2, level = 24, spell = 602 } } }
local BD = {
	foods = FAKE.foods,
	families = {
		[1] = { key = "Wolf", icon = 1, diet = 1, abilities = { "Bite", "Furious Howl", "Growl" } },
		[2] = { key = "Cat", icon = 2, diet = 3, abilities = { "Bite", "Claw", "Growl", "Dash" } },
	},
	abilities = { Bite = BITE, Claw = CLAW, Growl = GROWL, Dash = DASH, ["Furious Howl"] = HOWL },
	zones = { [10] = { "Elwynn Forest", 1 }, [11] = { "Stranglethorn Vale", 1 }, [20] = { "Durotar", 2 } },
	tameable = {
		[1] = { 2, 9, 10 }, [2] = { 2, 30, 31 }, [3] = { 1, 12, 13 }, [4] = { 2, 37, 37 }, [5] = { 1, 1, 2 }, [6] = { 2, 14, 15 },
	},
	wild = {
		[1] = { "Prowler", 0, 100, 1, { { 10, 450, 500, 2, 470, 520, 2 } } },
		[2] = { "Stranglethorn Tiger", 0, 101, 0, { { 11, 300, 140, 0 } } },
		[3] = { "Gray Wolf", 0, 102, 0, { { 20, 400, 400, 0 } } },
		[4] = { "Broken Tooth", 2, 103, 0, { { 11, 500, 500, 0 } } },
		[5] = { "Raptor", 0, 104, 0, {} },                     -- nothing known: hidden until searched
		[6] = { "Elwynn Cat", 0, 105, 0, { { 10, 100, 100, 0 } } },
	},
	beasts = {
		[1] = { 9, 10, 10, "Prowler", { 102, 3, 502, 2 }, 1.5 },
		[2] = { 30, 31, 11, "Stranglethorn Tiger", { 104, 1 }, 2.0 },
		[3] = { 12, 13, 20, "Gray Wolf", { 103, 3, 601, 2 }, 0 },
		[4] = { 37, 37, 11, "Broken Tooth", { 104, 3 }, 1.0 },
		[6] = { 14, 15, 10, "Elwynn Cat", { 103, 1 }, 0 },
	},
	teachers = { [102] = { 1 }, [103] = { 3, 6 }, [104] = { 4, 2 }, [502] = { 1 }, [601] = { 3 } },
	training = { [101] = 1, [102] = 4, [103] = 7, [104] = 10, [502] = 4, [503] = 7 },
}

step("bestiary: entries from the data, sorted by level", function()
	local list, by = Bst.Entries(BD)
	eq(#list, 6, "every tameable beast with a family")
	eq(list[1].name, "Raptor"); eq(list[2].name, "Prowler")
	local p = by[1]
	eq(p.famKey, "Cat"); eq(p.display, 100); eq(#p.spots, 2); eq(p.spots[1].map, 10)
	check(math.abs(p.spots[1].x - 0.45) < 1e-9 and math.abs(p.spots[1].y - 0.5) < 1e-9, "spot in 0-1")
	check(Bst.Fast(p), "1.5 s is fast"); check(not Bst.Fast(by[2]), "2.0 s isn't")
	check(by[4].rare and not by[4].elite, "rare")
	check(not by[5].known, "nothing known about the raptor")
	eq(Bst.Levels(by[2]), "30-31"); eq(Bst.Levels(by[4]), "37")
	eq(Bst.ZoneName(BD, 11), "Stranglethorn Vale")
	eq(Bst.ZoneName(BD, 11, function() return "Vallée de Strangleronce" end), "Vallée de Strangleronce")
	eq(Bst.ZoneName(BD, "Wailing Caverns"), "Wailing Caverns")
end)

step("bestiary: a level nobody reported goes last; known teachers first among the same level", function()
	local D2 = {}
	for k, v in pairs(BD) do D2[k] = v end
	D2.tameable, D2.wild = {}, {}
	for k, v in pairs(BD.tameable) do D2.tameable[k] = v end
	for k, v in pairs(BD.wild) do D2.wild[k] = v end
	D2.tameable[7] = { 1, 0, 0 }; D2.wild[7] = { "Galestrider", 0, 0, 1, { { 10, 500, 500, 1 } } } -- no level known
	D2.tameable[8] = { 2, 9, 10 }; D2.wild[8] = { "Aaa Lynx", 0, 0, 0, { { 10, 200, 200, 0 } } } -- level 9, teaches nothing known
	local list = Bst.Entries(D2)
	eq(list[#list].name, "Galestrider", "level ? last")
	eq(Bst.Levels(list[#list]), "?")
	local prowler, lynx
	for i, e in ipairs(list) do if e.name == "Prowler" then prowler = i elseif e.name == "Aaa Lynx" then lynx = i end end
	check(prowler < lynx, "Prowler (teaches Bite 2) before Aaa Lynx (nothing reported) at level 9")
	Bst.Entries(BD) -- back to the shared fake data
end)

step("bestiary: search words (ability rank, ability, family, zone, rare, level, name)", function()
	local p = Bst.Parse(BD, "Bite 3 cat stranglethorn")
	eq(#p.abilities, 1); eq(p.abilities[1].key, "Bite"); eq(p.abilities[1].rank, 3)
	eq(table.concat(p.words, ","), "cat,stranglethorn")
	p = Bst.Parse(BD, "furious howl 2")
	eq(p.abilities[1].key, "Furious Howl", "two-word ability"); eq(p.abilities[1].rank, 2)
	p = Bst.Parse(BD, "biss 3", function(ab) return ab.name == "Bite" and "Biss" or nil end)
	eq(p.abilities[1].key, "Bite", "the game's own name for it"); eq(p.abilities[1].rank, 3)
	p = Bst.Parse(BD, "bitey 30")
	eq(#p.abilities, 0, "not inside another word"); eq(p.levels[1], 30); eq(p.words[1], "bitey")
	local list = Bst.Entries(BD)
	local function names(f, ctx)
		local t = {}
		for _, e in ipairs((Bst.Filter(BD, list, f, ctx or {}))) do t[#t + 1] = e.name end
		return table.concat(t, ",")
	end
	eq(names({}), "Prowler,Gray Wolf,Elwynn Cat,Stranglethorn Tiger,Broken Tooth", "the unknown raptor stays out")
	eq(names({ query = "raptor" }), "Raptor", "until you search for it")
	eq(names({ query = "bite 3" }), "Gray Wolf,Elwynn Cat")
	eq(names({ query = "bite" }), "Prowler,Gray Wolf,Elwynn Cat,Stranglethorn Tiger,Broken Tooth")
	eq(names({ query = "cat" }), "Prowler,Elwynn Cat,Stranglethorn Tiger,Broken Tooth", "family, and Elwynn Cat by name")
	eq(names({ query = "strangle" }), "Stranglethorn Tiger,Broken Tooth", "zone, from a word's start")
	eq(names({ query = "rare" }), "Broken Tooth")
	eq(names({ query = "fast" }), "Prowler,Broken Tooth")
	eq(names({ query = "13" }), "Gray Wolf", "a level in its range")
	eq(names({ query = "bite 4 rare" }), "Broken Tooth")
	eq(names({ query = "tiger 31" }), "Stranglethorn Tiger")
	eq(names({ query = "nothing like it" }), "")
end)

step("bestiary: filter chips (family, zone, near your level, rare, fast, untamed, wishlist)", function()
	local list = Bst.Entries(BD)
	local function names(f, ctx)
		local t = {}
		for _, e in ipairs((Bst.Filter(BD, list, f, ctx or {}))) do t[#t + 1] = e.name end
		return table.concat(t, ",")
	end
	eq(names({ family = 1 }), "Gray Wolf")
	eq(names({ zone = 10 }), "Prowler,Elwynn Cat")
	eq(names({ zone = "here" }, { zone = 11 }), "Stranglethorn Tiger,Broken Tooth")
	eq(names({ zone = "continent" }, { continent = 2 }), "Gray Wolf")
	eq(names({ near = true }, { level = 12 }), "Prowler,Gray Wolf,Elwynn Cat", "7 to 15")
	eq(names({ rare = true }), "Broken Tooth")
	eq(names({ fast = true }), "Prowler,Broken Tooth")
	eq(names({ untamed = true }, { tamed = { [1] = 1, [3] = 2 } }), "Elwynn Cat,Stranglethorn Tiger,Broken Tooth")
	eq(names({ wish = true }, { wish = { [4] = true } }), "Broken Tooth")
	eq(names({ wish = true, query = "tiger" }, { wish = { [4] = true } }), "", "chips and words together")
	eq(names({ family = 2, near = true, query = "elwynn" }, { level = 11 }), "Prowler,Elwynn Cat")
end)

step("bestiary: rank chips against your pet", function()
	local e = Bst.Get(BD, 3) -- Gray Wolf: Bite 2 (confirmed), Furious Howl 2 (seen)
	local cat = { pet = { familyId = 2, level = 16, have = function(k) return k == "Bite" and 1 or 0 end } }
	local chips = Bst.Chips(BD, e, cat)
	eq(chips[1].text, "Bite 3"); eq(chips[1].rel, "gain"); eq(chips[1].state, "confirmed")
	eq(chips[2].text, "Furious Howl 1"); eq(chips[2].rel, "other", "cats don't howl")
	local lowCat = { pet = { familyId = 2, level = 10, have = function() return 1 end } }
	eq(Bst.Chips(BD, e, lowCat)[1].rel, "later", "rank 3 needs pet level 16")
	local strongCat = { pet = { familyId = 2, level = 40, have = function() return 4 end } }
	eq(Bst.Chips(BD, e, strongCat)[1].rel, "have")
	eq(Bst.Chips(BD, e, {})[1].rel, "other", "no pet")
	check(Bst.Teaches(BD, e, cat), "it teaches the cat something")
	local named = Bst.Chips(BD, e, { abilityName = function(ab) return ab.name:upper() end })
	eq(named[1].text, "BITE 3", "the game's names")
end)

step("your pet: still to learn, most worth it first, with the 3 nearest beasts and costs", function()
	-- a level 16 cat in Elwynn (zone 10, continent 1), Bite 1 and Claw 1; you know Claw 2
	local res = ns.Logic.Evaluate(BD, { familyId = 2, petLevel = 16, playerLevel = 16,
		petKnows = knows(set(101, 501, 201, 202, 203)), hunterKnows = knows(set(502)) })
	local items = Bst.StillToLearn(BD, res, { level = 16, zone = 10, continent = 1 }, 5)
	eq(items[1].row.key, "Claw", "you know Claw 2: train it first"); eq(items[1].kind, "train")
	eq(items[1].cost, 4); eq(items[1].net, 4 - 0, "Claw 1 has no known cost"); check(items[1].fits, "4 of 5 points")
	eq(items[2].row.key, "Bite"); eq(items[2].kind, "tame"); eq(items[2].gain, 2, "Bite 1 to 3")
	eq(items[2].cost, 7); eq(items[2].net, 6, "7 minus Bite 1's 1"); eq(items[2].fits, false, "6 is more than 5")
	-- Bite 3: Elwynn Cat (your zone, classic) before Gray Wolf (Durotar, confirmed): nearer first
	eq(items[2].beasts[1].name, "Elwynn Cat"); eq(items[2].beasts[2].name, "Gray Wolf"); eq(items[2].beastCount, 2)
	-- the Where? order still puts confirmed first
	eq(ns.Logic.Teachers(BD, 103, { level = 16, zone = 10, continent = 1 }, 3)[1].name, "Gray Wolf")
	for _, it in ipairs(items) do check(it.row.state ~= "trained" and it.row.state ~= "locked", "only what's left") end
	-- costs: none known
	eq(Bst.Cost(BD, DASH, 1, 0), nil)
	-- a tame whose beasts are all too high for you comes after one you can do
	local res2 = ns.Logic.Evaluate(BD, { familyId = 2, petLevel = 24, playerLevel = 24, petKnows = knows(set(101, 501, 502, 503, 201, 202, 203)) })
	local items2 = Bst.StillToLearn(BD, res2, { level = 24 }, nil)
	eq(items2[1].row.key, "Bite"); eq(items2[1].kind, "tamehigh", "Bite 4: the only beasts are level 30 and 37")
	eq(items2[1].fits, nil, "points unknown")
end)

step("map pins: beasts on a map that teach what your pet lacks", function()
	local res = ns.Logic.Evaluate(BD, { familyId = 2, petLevel = 16, playerLevel = 16, petKnows = knows(set(101, 501)) })
	local missing = Bst.Missing(BD, res)
	check(missing[102] and missing[103] and missing[502] and missing[503], "Bite 2-3 and Claw 2-3")
	check(not missing[104], "Bite 4 is above the pet's level"); check(not missing[202], "Growl is sold by trainers")
	local pins = Bst.PinsOn(BD, 10, missing, 16)
	eq(#pins, 3, "Prowler's two spots and Elwynn Cat's one")
	eq(pins[1].entry.name, "Prowler"); eq(#pins[1].ranks, 2)
	eq(#Bst.PinsOn(BD, 11, missing, 16), 0, "Stranglethorn's beasts teach nothing it lacks")
	eq(#Bst.PinsOn(BD, 10, Bst.Missing(BD, res, function(s) return s == 102 or s == 103 or s == 502 or s == 503 end), 16), 0,
		"ranks you know yourself are training, not a tame")
	eq(#Bst.PinsOn(BD, 10, missing, 9), 2, "at level 9 only the Prowler (9) can be tamed")
	-- the waypoint spot: nearest on your map, else on your continent, else the first
	local prowler = Bst.Get(BD, 1)
	eq(Bst.BestSpot(BD, prowler, { map = 10, x = 0.48, y = 0.53 }).x, 0.47)
	eq(Bst.BestSpot(BD, prowler, { map = 11, continent = 1 }).x, 0.45)
	eq(Bst.BestSpot(BD, Bst.Get(BD, 5), {}), nil, "no spot")
end)

------------------------------------------------------------------------
-- The addon in the (fake) game, with the real data
------------------------------------------------------------------------
-- Rufus, a level 10 cat: Bite 1, Claw 2, Growl 2, Cower 1 (spell ids from Data.lua)
MOCK.pet = { name = "Rufus", family = "Cat", familyId = 2, level = 10, knows = set(17253, 16828, 14916, 1742) }

local function row(key)
	for _, r in ipairs(ns.state.result.rows) do if r.key == key then return r end end
end

step("waypoint spot: player-seen beats classic-db, lone sightings skipped, classic only says older data", function()
	local D3 = { families = BD.families, abilities = BD.abilities, zones = BD.zones, beasts = {}, teachers = {},
		tameable = { [1] = { 2, 9, 10 }, [2] = { 2, 9, 10 }, [3] = { 2, 9, 10 } },
		wild = {
			-- seen 5 times at 70/60, once at 78/15; classic-db says 38/74 and 45/47
			[1] = { "Lasher", 0, 0, 1, { { 10, 700, 600, 5, 780, 150, 1, 380, 740, 0, 450, 470, 0 } } },
			-- classic-db only
			[2] = { "Old Cat", 0, 0, 0, { { 10, 300, 300, 0, 600, 600, 0 } } },
			-- player-seen only in Stranglethorn, classic-db in Elwynn
			[3] = { "Wanderer", 0, 0, 1, { { 11, 500, 500, 3 }, { 10, 200, 200, 0 } } },
		},
	}
	local lasher = Bst.Get(D3, 1)
	eq(#lasher.spots, 4); eq(lasher.spots[1].n, 5); check(Bst.OldSpot(lasher.spots[3]), "n 0 is older data")
	-- from anywhere on the map: the player-seen spot, even standing on a classic-db one or next to the lone sighting
	for _, p in ipairs({ { 0.38, 0.74 }, { 0.45, 0.47 }, { 0.78, 0.16 }, { 0.1, 0.9 }, { 0.7, 0.6 } }) do
		local s = Bst.BestSpot(D3, lasher, { map = 10, x = p[1], y = p[2], continent = 1 })
		check(s.x == 0.7 and s.y == 0.6, ("from %.2f, %.2f: got %.2f, %.2f"):format(p[1], p[2], s.x, s.y))
	end
	-- no position: the most seen
	eq(Bst.BestSpot(D3, lasher, { map = 10 }).n, 5)
	-- classic-db only: still a spot, the nearest
	local old = Bst.BestSpot(D3, Bst.Get(D3, 2), { map = 10, x = 0.55, y = 0.55 })
	check(old and old.x == 0.6 and Bst.OldSpot(old), "classic-db spot")
	-- player-seen on your continent beats classic-db on your map
	local w = Bst.BestSpot(D3, Bst.Get(D3, 3), { map = 10, x = 0.2, y = 0.2, continent = 1 })
	eq(w.map, 11, "player-seen in Stranglethorn first")
	-- on another continent: player-seen anywhere first
	eq(Bst.BestSpot(D3, Bst.Get(D3, 3), { map = 20, x = 0.5, y = 0.5, continent = 2 }).map, 11)
	-- the waypoint line says when it is older data
	local _, spot, text = ns.Browser.Waypoint(Bst.Get(D3, 2), old)
	check(spot == old and text:find("Older data", 1, true), text)
	_, _, text = ns.Browser.Waypoint(lasher, lasher.spots[1])
	check(not text:find("Older data", 1, true), text)
end)

step("data: generated file is sane", function()
	local D = ns.Data
	check(D.families[2] and D.families[2].key == "Cat", "cat")
	eq(D.abilities.Bite.ranks[7].spell, 17260, "Bite 7")
	eq(D.abilities.Bite.ranks[7].level, 48, "Bite 7 level")
	check(D.abilities.Growl.trainer and not D.abilities.Bite.trainer, "trainer flags")
	local n = 0
	for _ in pairs(D.tameable) do n = n + 1 end
	check(n > 500, "tameable beasts: " .. n)
end)

local mark
step("login: reads the pet, one summary line in chat", function()
	mark = #MOCK.log
	MOCK.Fire("ADDON_LOADED", ADDON)
	MOCK.loggedIn = true
	MOCK.Fire("PLAYER_LOGIN")
	MOCK.Fire("PLAYER_ENTERING_WORLD")
	flush()
	check(EverlookPetsDB == ns.db and EverlookPetsCharDB == ns.cdb, "saved variables bound")
	local st = ns.state
	check(st.hunter, "hunter")
	eq(st.pet.name, "Rufus"); eq(st.pet.level, 10); eq(st.result.family.key, "Cat")
	eq(row("Bite").state, "tame"); eq(row("Bite").target.rank, 2)
	eq(row("Claw").state, "trained")
	eq(row("Growl").state, "trained")
	eq(row("Great Stamina").state, "trainer")
	eq(row("Dash").state, "locked")
	eq(st.result.todo, 3, "Bite to tame, Great Stamina and Natural Armor to buy")
	eq(st.result.lag, 10)
	local out = logSince(mark)
	check(has(out, "Rufus: 3 things to do"), "summary line: " .. table.concat(out, " / "))
	check(has(out, "Your pet is 10 levels below you"), "lag line")
	eq(ns.Alerts:Unseen(), 3, "badge")
	check(ns.Alerts:Summary():find("3 new", 1, true), ns.Alerts:Summary())
end)

step("taint guard: only our own globals written", function()
	for k in pairs(globalWrites) do check(ALLOWED[k], "wrote global " .. k) end
end)

step("no reads of globals the client doesn't have", function()
	for k in pairs(missingReads) do error("read missing global " .. k) end
end)

step("quiet when nothing changed; one line when you learn a rank", function()
	mark = #MOCK.log
	ns:Update()
	eq(#logSince(mark), 0, "no repeat")
	MOCK.hunterKnows[17255] = true -- you learned Bite 2 (from another beast)
	MOCK.Fire("SPELLS_CHANGED")
	flush()
	eq(row("Bite").state, "train")
	local out = logSince(mark)
	eq(#out, 1, "one line: " .. table.concat(out, " / "))
	check(has(out, "Rufus: Bite rank 2: you know it, teach it with Beast Training."), out[1])
end)

step("pet levels up: new ranks open, said once", function()
	MOCK.pet.knows[17255] = true -- trained Bite 2
	MOCK.pet.level = 12
	mark = #MOCK.log
	MOCK.Fire("UNIT_LEVEL", "pet")
	flush()
	local out = logSince(mark)
	-- Great Stamina and Natural Armor go from rank 1 to rank 2 at 12: two lines
	eq(#out, 2, table.concat(out, " / "))
	check(has(out, "Great Stamina rank 2 is open: buy it from a pet trainer."), out[1])
	mark = #MOCK.log
	MOCK.Fire("UNIT_LEVEL", "pet")
	flush()
	eq(#logSince(mark), 0, "said once")
end)

step("another of your pets knows a rank (from the stable)", function()
	MOCK.stabled = { { name = "Fang", familyName = "Cat", level = 20, petAbilities = { 17256 } } } -- Bite 3
	MOCK.stableActive = { { name = "Rufus", familyName = "Cat", level = 12, petAbilities = { 17253, 17255 } } }
	MOCK.pet.level = 16
	MOCK.Fire("PET_STABLE_SHOW")
	flush()
	eq(row("Bite").state, "otherpet"); eq(row("Bite").otherName, "Fang")
	-- Fang abandoned: the stable no longer lists it
	MOCK.stabled = {}
	MOCK.Fire("PET_STABLE_UPDATE")
	flush()
	eq(row("Bite").state, "tame")
end)

step("opening the window clears the badge; rows and links", function()
	check(ns.Alerts:Unseen() > 0, "something new before")
	slash("")
	check(ns.app:IsShown(), "window open")
	eq(ns.Alerts:Unseen(), 0, "seen")
	local rows = ns.Options.Rows()
	check(#rows > 5, "rows listed")
	local tip = ns.Options.RowTooltip(row("Bite"))
	-- beasts that teach Bite 3 are known, so the tooltip names them
	check(has(tip, "Taught by"), table.concat(tip, " / "))
	check(not has(tip, "Petopia:"), table.concat(tip, " / "))
	check(has(tip, "EverlookDB: https://everlookdb.com/pets.html?family=cat&level=16"), table.concat(tip, " / "))
	-- a tame nobody has reported a beast for: the tooltip points to EverlookDB, no other site
	local lone = setmetatable({ target = setmetatable({ spell = 999999 }, { __index = row("Bite").target }) }, { __index = row("Bite") })
	tip = ns.Options.RowTooltip(lone)
	check(has(tip, "No beast known yet"), table.concat(tip, " / "))
	check(has(tip, "EverlookDB: https://everlookdb.com/pets.html?family=cat"), table.concat(tip, " / "))
	for _, l in ipairs(tip) do check(not l:lower():find("petopia", 1, true), l) end
	ns.db.showLocked = false
	for _, r in ipairs(ns.Options.Rows()) do check(r.state ~= "locked", "locked hidden") end
	ns.db.showLocked = true
	slash("")
	check(not ns.app:IsShown(), "bare command toggles")
end)

step("chat commands: help, check, a setting, status, a typo", function()
	mark = #MOCK.log
	slash("help")
	local out = logSince(mark)
	check(has(out, "/epets check"), "help lists check")
	mark = #MOCK.log
	slash("check")
	out = logSince(mark)
	check(has(out, "Bite: Tame a beast that knows rank 3"), table.concat(out, " / "))
	slash("lag 5")
	eq(ns.db.lagWarn, 5)
	slash("minimap off")
	eq(ns.db.minimap, false)
	mark = #MOCK.log
	slash("status")
	check(has(logSince(mark), "Rufus, level 16"), "status line")
	mark = #MOCK.log
	slash("chek")
	check(has(logSince(mark), "Did you mean /epets check"), table.concat(logSince(mark), " / "))
	mark = #MOCK.log
	slash("reset")
	check(has(logSince(mark), "again within 10"), "reset asks first")
	slash("reset")
	eq(ns.db.lagWarn, 3, "reset done")
	eq(ns.db.minimap, "auto", "minimap back to automatic")
	check(ns.ShowMinimapButton(), "auto without EverlookDB Bar: shown")
	MOCK.loaded.EverlookBar = true
	check(not ns.ShowMinimapButton(), "auto with EverlookDB Bar: off (its plugin shows the count)")
	slash("minimap on")
	check(ns.ShowMinimapButton() and ns.db.minimap == true, "switched on by hand: shown even with EverlookDB Bar")
	MOCK.loaded.EverlookBar = nil
	ns.db.minimap = "auto"
end)

step("tooltip: tameable beasts", function()
	eq(ns.NpcId("Creature-0-1-0-1-681-0000ABCDEF"), 681)
	eq(ns.NpcId("Player-1-0ABC"), nil)
	eq(ns.NpcId(nil), nil)
	local any
	for id in pairs(ns.Data.tameable) do any = id break end
	local lines = ns.TameLines(any, nil, 60)
	check(lines and lines.label == "Tameable", "tameable line")
	check(lines.learns ~= "", "family abilities")
	local cat = ns.TameLines(681, "Cat", 20) -- Young Stranglethorn Tiger, level 30-31
	if cat then
		eq(cat.value, "Cat"); eq(cat.note, "level 30-31"); eq(cat.tooHigh, 30)
		check(cat.learns:find("Bite", 1, true) and not cat.learns:find("Growl", 1, true), cat.learns)
	end
	eq(ns.TameLines(999999, nil, 60), nil, "not tameable")
	-- 505 Greater Tarantula: its tames (EG Link, BeastScout) agree on Bite 3
	local spider = ns.TameLines(505, "Spider", 20)
	check(spider and spider.teaches, "teaches line")
	check(spider.teaches:find("Bite 3", 1, true), spider.teaches)
	eq(spider.teachesFrom, "confirmed")
end)

step("Where? lists the beasts for the rank from the real data, the site only when none is known", function()
	local bite = row("Bite")
	eq(bite.state, "tame"); eq(bite.target.rank, 3)
	local lines, url = ns.Options:ShowWhere(bite)
	check(lines and #lines >= 2, "a list")
	check(lines[1]:find("Bite rank 3", 1, true), lines[1])
	check(url:find("https://everlookdb.com/npc.html?id=", 1, true), url)
	local top = ns.Logic.Teachers(ns.Data, bite.target.spell, ns.Where(), 6)
	check(strip(lines[2]):find(top[1].name, 1, true), strip(lines[2]))
	-- the mock puts you in map 1424 (Hillsbrad Foothills): its continent is known from the data
	local w = ns.Where()
	eq(w.level, MOCK.level or w.level)
	if ns.Data.zones[1424] then eq(w.zone, 1424); eq(w.continent, ns.Data.zones[1424][2]) end
	-- no beast known: the site's pet page
	local saved = ns.Data.teachers[bite.target.spell]
	ns.Data.teachers[bite.target.spell] = nil
	local none, site = ns.Options:ShowWhere(bite)
	eq(none, nil)
	check(site:find("https://everlookdb.com/pets.html", 1, true), site)
	ns.Data.teachers[bite.target.spell] = saved
	local tip = ns.Options.RowTooltip(bite)
	check(has(tip, "Taught by"), table.concat(tip, " / "))
end)

step("bestiary page: search the real data, chips, the wishlist star and command", function()
	local Br = ns.Browser
	slash("beasts bite 3")
	check(ns.app:IsShown(), "window open")
	eq(ns.app.current, "bestiary")
	eq(Br.filter.query, "bite 3")
	local items = Br.Items()
	check(#items >= 3, "beasts that teach Bite 3: " .. #items)
	for _, e in ipairs(items) do
		local ok = false
		for _, t in ipairs(e.teaches) do if t.key == "Bite" and t.rank == 3 then ok = true end end
		check(ok, e.name .. " teaches Bite 3")
	end
	eq(Br.list.total, #items, "the cards list them")
	-- Greater Tarantula: Bite 3 confirmed, and Rufus (Bite 2, level 16) would gain it
	local spider = ns.Bestiary.Get(ns.Data, 505)
	local chips = Br.ChipList(spider, Br.Ctx())
	eq(chips[1].text, "Bite 3")
	eq(chips[1].edge, ns.app.T.ok, "confirmed: green edge")
	eq(chips[1].color[1], 1, "your pet would gain it: gold")
	check(strip(Br.Title(spider)):find("Greater Tarantula  level 19-20", 1, true), strip(Br.Title(spider)))
	check(strip(Br.Sub(spider)):find("Spider · Redridge Mountains", 1, true), strip(Br.Sub(spider)))
	-- the chips
	Br.filter.query, Br.filter.rare = "", true
	local rares = Br.Items()
	check(#rares > 5, "rare beasts: " .. #rares)
	for _, e in ipairs(rares) do check(e.rare, e.name .. " is rare") end
	Br.filter.rare, Br.filter.wish = nil, true
	eq(#Br.Items(), 0, "empty wishlist")
	ns.SetWished(505, true)
	ns.SetWished(14279, true)
	eq(#Br.Items(), 2, "two starred")
	Br.filter.wish = nil
	mark = #MOCK.log
	slash("wishlist")
	local out = logSince(mark)
	check(has(out, "Greater Tarantula, level 19-20, Redridge Mountains"), table.concat(out, " / "))
	check(has(out, "Creepthess"), table.concat(out, " / "))
	-- the star on a card
	Br.filter.query = "greater tarantula"
	Br.list:Refresh()
	local row
	for _, r in ipairs(Br.list.rows) do if r.item and r.item.id == 505 then row = r end end
	check(row, "Greater Tarantula's card")
	-- what it looks like: its portrait in the row, a 3D model while the mouse is on it
	if (spider.display or 0) > 0 then
		eq(row.icon.__portrait, spider.display, "the row shows the beast's portrait")
		row.__scripts.OnEnter(row)
		local pv = ns.CardsPreview()
		check(pv and pv:IsShown() and pv.shown == spider.display, "hover: its 3D model")
		row.__scripts.OnLeave(row)
		check(not pv:IsShown(), "gone when the mouse leaves")
		ns.db.models = false
		Br.list:Refresh()
		check(row.icon.__portrait == spider.display and true, "(the texture kept its last portrait)")
		ns.db.models = true
		Br.list:Refresh()
	else
		check(false, "Greater Tarantula has no display id in the data")
	end
	row.star.__scripts.OnClick(row.star)
	check(not ns.IsWished(505), "star off")
	row.star.__scripts.OnClick(row.star)
	check(ns.IsWished(505), "star on")
	Br.filter.query = ""
end)

step("a beast's page: Back and Escape go to the page you came from", function()
	local Br = ns.Browser
	ns.app:Open("pet")
	check(Br.OpenBeast(505), "opens from Your pet")
	eq(Br.BackTo(), "pet", "it knows where you came from")
	check(Br.backButton:GetText():find("Your pet", 1, true), "the button says so: " .. tostring(Br.backButton:GetText()))
	-- another beast from the beast page: still back to Your pet
	Br.OpenBeast(505)
	eq(Br.BackTo(), "pet", "a second beast keeps the way back")
	Br.backButton.__scripts.OnClick(Br.backButton)
	eq(ns.app.current, "pet", "Back: Your pet again")
	-- Escape does the same
	Br.OpenBeast(505)
	local s = ns.app.sections.beast
	check(type(s.escape) == "function", "the page takes Escape")
	check(s.escape(), "Escape is used")
	eq(ns.app.current, "pet", "Escape: Your pet again")
	check(not s.escape(), "on another page it isn't ours")
	-- from the Bestiary: back to the Bestiary
	ns.app:Open("bestiary")
	Br.OpenBeast(505)
	eq(Br.BackTo(), "bestiary")
	check(Br.backButton:GetText():find("Bestiary", 1, true), "the button says Bestiary")
	Br.Back()
	eq(ns.app.current, "bestiary")
end)

step("a waypoint comes off again: the same button twice, and the map pin you had is back", function()
	local real = { C_Map.SetUserWaypoint, C_Map.ClearUserWaypoint, C_Map.HasUserWaypoint, C_Map.GetUserWaypoint, rawget(_G, "TomTom") }
	TomTom = nil
	local way = "mine"
	C_Map.SetUserWaypoint = function(p) way = p end
	C_Map.ClearUserWaypoint = function() way = nil end
	C_Map.HasUserWaypoint = function() return way ~= nil end
	C_Map.GetUserWaypoint = function() return way end
	ns.ClearWaypoint()
	way = "mine"
	eq(ns.SetWaypoint(1433, 0.3, 0.4, "A"), "game")
	check(way ~= "mine" and way ~= nil, "our waypoint is set")
	check(ns.WaypointAt(1433, 0.3, 0.4), "known as ours")
	eq(ns.SetWaypoint(1433, 0.3, 0.4, "A"), "removed", "asked again: off")
	eq(way, "mine", "the pin you had is back")
	-- two of ours in a row, then off: yours again
	ns.SetWaypoint(1433, 0.3, 0.4, "A")
	eq(ns.SetWaypoint(1433, 0.5, 0.6, "B"), "game", "another spot replaces it")
	eq(ns.SetWaypoint(1433, 0.5, 0.6, "B"), "removed")
	eq(way, "mine", "yours again after two of ours")
	-- you cleared it on the map yourself: the button sets it again
	ns.SetWaypoint(1433, 0.3, 0.4, "A")
	way = nil
	eq(ns.SetWaypoint(1433, 0.3, 0.4, "A"), "game", "set again after you cleared it")
	ns.ClearWaypoint()
	-- the beast page says what happened, and how to take it off
	local Br = ns.Browser
	Br.OpenBeast(505)
	local spot = Br.current.spots[1]
	local how, _, text = Br.Waypoint(Br.current, spot)
	check(how == "game" and text:find("Click again to take it off", 1, true), tostring(text))
	how, _, text = Br.Waypoint(Br.current, spot)
	check(how == "removed" and text:find("Waypoint removed", 1, true), tostring(text))
	-- TomTom: its waypoint is removed
	local removed = 0
	TomTom = { AddWaypoint = function() return { 1 } end, RemoveWaypoint = function() removed = removed + 1 end }
	eq(ns.SetWaypoint(1433, 0.3, 0.4, "A"), "tomtom")
	eq(ns.SetWaypoint(1433, 0.3, 0.4, "A"), "removed")
	eq(removed, 1, "TomTom's waypoint taken off")
	C_Map.SetUserWaypoint, C_Map.ClearUserWaypoint, C_Map.HasUserWaypoint, C_Map.GetUserWaypoint, TomTom = real[1], real[2], real[3], real[4], real[5]
end)

step("beast page: facts, what it teaches with costs, waypoints (the game's and TomTom's)", function()
	local Br = ns.Browser
	check(Br.OpenBeast(505), "opens")
	eq(ns.app.current, "beast")
	local nav = ns.app.window.navButtons
	check(not nav.beast:IsShown(), "no sidebar entry of its own")
	check(nav.bestiary.bar:IsShown(), "Bestiary stays lit")
	local facts = strip(Br.Facts(Br.current))
	check(facts:find("Attack speed  2.0 s attack", 1, true), facts)
	check(facts:find("Eats  Meat", 1, true), facts)
	check(facts:find("Where  Redridge Mountains", 1, true), facts)
	check(facts:find("Tamed by you  not yet", 1, true), facts)
	check(facts:find("Wishlist  yes", 1, true), facts)
	local rows = Br.TeachRows(Br.current, Br.Ctx())
	eq(rows[1].chip.text, "Bite 3")
	eq(rows[1].cost, 7, "Bite 3 costs 7")
	eq(rows[1].net, 3, "minus Bite 2's 4")
	eq(Br.teachList.total, #rows)
	eq(Br.spotList.total, #Br.current.spots)
	-- the one filled button: Set waypoint (the game's own waypoint, super-tracked)
	MOCK.waypoint, MOCK.superTracked = nil, nil
	mark = #MOCK.log
	Br.beastButtons.buttons[1].__scripts.OnClick(Br.beastButtons.buttons[1])
	check(MOCK.waypoint and MOCK.waypoint.uiMapID == 1433, "waypoint in Redridge")
	eq(MOCK.superTracked, true)
	eq(#logSince(mark), 0, "no chat line for a waypoint: " .. table.concat(logSince(mark), " / "))
	check(ns.Browser.waypointNote and ns.Browser.waypointNote.text:find("Waypoint: Greater Tarantula, Redridge Mountains", 1, true), "the page says it")
	-- TomTom when it is loaded
	TomTom = { AddWaypoint = function(self, m, x, y, opt) MOCK.tt = { m, x, y, opt.title }; return {} end }
	local how = Br.Waypoint(Br.current, Br.current.spots[2])
	eq(how, "tomtom")
	eq(MOCK.tt[1], 1433); eq(MOCK.tt[4], "Greater Tarantula")
	TomTom = nil
	-- the wishlist button
	Br.beastButtons.buttons[2].__scripts.OnClick(Br.beastButtons.buttons[2])
	check(not ns.IsWished(505), "removed")
	eq(Br.beastButtons.buttons[2]:GetText(), "Add to wishlist")
	ns.SetWished(505, true)
	-- the site link
	Br.beastButtons.buttons[3].__scripts.OnClick(Br.beastButtons.buttons[3])
	-- the model (on) and with models off
	ns.db.models = false
	ns.app:Refresh()
	ns.db.models = true
	-- back
	ns.app:ShowSection("bestiary")
	eq(ns.app.current, "bestiary")
	check(not ns.Browser.OpenBeast(999999), "unknown beast")
end)

step("real data: waypoints go where WoW Forever players see a beast; classic-db only as older data", function()
	local D, Br = ns.Data, ns.Browser
	-- Scorpashi Lasher (Desolace): players see it around 70/59; classic-db's 37/74 and 45/47 come after
	local lasher = Bst.Get(D, 4697)
	check(lasher and #lasher.spots > 0, "Scorpashi Lasher has spots")
	check(not Bst.OldSpot(lasher.spots[1]), "player-seen spot first")
	local cont = Bst.Continent(D, 1443)
	for x = 0.05, 0.96, 0.1 do
		for y = 0.05, 0.96, 0.1 do
			local s = Bst.BestSpot(D, lasher, { map = 1443, x = x, y = y, continent = cont })
			check(s.map == 1443 and math.abs(s.x - 0.70) <= 0.04 and math.abs(s.y - 0.59) <= 0.04 and not Bst.OldSpot(s),
				("from %.2f, %.2f: %d %.3f, %.3f"):format(x, y, s.map, s.x, s.y))
		end
	end
	-- from elsewhere on Kalimdor and from another continent: still Desolace's player-seen spot
	local s = Bst.BestSpot(D, lasher, { map = 1413, x = 0.5, y = 0.5, continent = cont })
	check(s.map == 1443 and not Bst.OldSpot(s), "from the Barrens")
	s = Bst.BestSpot(D, lasher, { map = 1429, x = 0.5, y = 0.5, continent = Bst.Continent(D, 1429) })
	check(s.map == 1443 and not Bst.OldSpot(s), "from Elwynn")
	-- the waypoint line from Desolace (the game says where you are)
	local realMap, realPos = C_Map.GetBestMapForUnit, MOCK.pos
	C_Map.GetBestMapForUnit = function() return 1443 end
	MOCK.pos = { 0.40, 0.73 }
	local _, spot, text = Br.Waypoint(lasher)
	C_Map.GetBestMapForUnit, MOCK.pos = realMap, realPos
	check(spot and math.abs(spot.x - 0.70) <= 0.04, "waypoint near 70/59: " .. tostring(text))
	check(not text:find("Older data", 1, true), text)
	-- every beast: on a map with player-seen spots the waypoint never picks a classic-db one; a beast with only
	-- classic-db spots still gets one, and its line says it is older data
	local oldOnly
	for _, e in ipairs((Bst.Entries(D))) do
		local seenOn = {}
		for _, p in ipairs(e.spots) do if not Bst.OldSpot(p) then seenOn[p.map] = true end end
		for _, p in ipairs(e.spots) do
			local b = Bst.BestSpot(D, e, { map = p.map, x = p.x, y = p.y, continent = Bst.Continent(D, p.map) })
			check(b, e.name .. ": a spot")
			if seenOn[p.map] then check(not Bst.OldSpot(b), e.name .. ": player-seen first on " .. p.map) end
		end
		if #e.spots > 0 and not next(seenOn) and not oldOnly then oldOnly = e end
	end
	check(oldOnly, "a beast with classic-db spots only")
	_, spot, text = Br.Waypoint(oldOnly)
	check(spot and Bst.OldSpot(spot), oldOnly.name .. ": classic-db spot")
	check(text:find("Older data", 1, true), text)
end)

step("your pet page: still to learn, most worth it first, with beasts and training points", function()
	local items = ns.Options.LearnItems()
	check(#items > 0, "something to learn")
	for i = 2, #items do
		check(ns.Bestiary.LEARN_ORDER[items[i - 1].kind] <= ns.Bestiary.LEARN_ORDER[items[i].kind], "sorted by kind")
	end
	local line = strip(ns.Options.PointsLine())
	check(line:find("75 training points free", 1, true), line)
	local bite
	for _, it in ipairs(items) do if it.row.key == "Bite" then bite = it end end
	check(bite, "Bite is still to learn")
	eq(bite.row.target.rank, 3); eq(bite.cost, 7); eq(bite.net, 3); check(bite.fits, "3 of 75 points")
	check(#bite.beasts >= 1 and #bite.beasts <= 3, "up to 3 beasts")
	for _, b in ipairs(bite.beasts) do check(not b.tooHigh, b.name .. " can be tamed at 20") end
	check(strip(ns.Options.LearnTitle(bite)):find("Bite 3  your pet has 2 · 3 TP", 1, true), strip(ns.Options.LearnTitle(bite)))
	local chips = ns.Options.LearnChips(bite)
	check(#chips >= #bite.beasts, "a chip per beast")
	chips[1].onClick(chips[1])
	eq(ns.app.current, "beast", "a beast chip opens its page")
	eq(ns.Browser.current.id, bite.beasts[1].id)
	ns.app:ShowSection("pet")
	eq(ns.Options.learn.total, #items, "the cards on the pet page")
end)

step("near alert: rare and wishlisted beasts, once in 5 minutes, with a sound", function()
	MOCK.sounds = 0
	MOCK.units.nameplate1 = { guid = "Creature-0-1-0-1-14279-0000AAAA", class = "rare" }
	mark = #MOCK.log
	MOCK.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	local out = logSince(mark)
	eq(#out, 1, table.concat(out, " / "))
	check(out[1]:find("Creepthess (rare Spider, level", 1, true) and out[1]:find("on your wishlist", 1, true), out[1])
	check(not out[1]:find("/tar ", 1, true), "no /tar to retype: " .. out[1])
	check(out[1]:find("|Haddon:EverlookPets:beast:14279|h[Beast page]|h", 1, true), "a beast page link: " .. out[1])
	check(out[1]:find("Key Bindings > AddOns > EverlookDB Pets", 1, true), "says once how to target it with a key")
	eq(MOCK.sounds, 1, "a sound")
	eq(MOCK.lastSound, ns.Alerts.SOUND_SOFT, "a soft one by default")
	-- the key binding's secure button targets that beast
	eq(EverlookPetsTargetButton:GetAttribute("type"), "macro")
	eq(EverlookPetsTargetButton:GetAttribute("macrotext"), "/targetexact Creepthess")
	-- the links work: the beast page, a waypoint (no chat line when it is set)
	check(ns.Alerts.OnLink("addon:EverlookPets:beast:505"), "link handled")
	eq(ns.app.current, "beast"); eq(ns.Browser.current.id, 505)
	ns.app:Close()
	MOCK.waypoint = nil
	local before = #MOCK.log
	check(ns.Alerts.OnLink("addon:EverlookPets:wp:505"), "waypoint link handled")
	check(MOCK.waypoint and MOCK.waypoint.uiMapID == 1433, "waypoint set from the link")
	eq(#MOCK.log, before, "no chat line for the waypoint")
	check(not ns.Alerts.OnLink("addon:OtherAddon:wp:505"), "another addon's link is not ours")
	MOCK.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	eq(#logSince(mark), 1, "once in 5 minutes")
	-- a normal beast on your wishlist: your target
	MOCK.units.target = { guid = "Creature-0-1-0-1-505-0000BBBB", class = "normal" }
	MOCK.Fire("PLAYER_TARGET_CHANGED")
	out = logSince(mark)
	check(has(out, "Greater Tarantula (Spider, level 19-20) is near, and it's on your wishlist"), table.concat(out, " / "))
	-- neither rare nor wished: quiet
	MOCK.units.mouseover = { guid = "Creature-0-1-0-1-1131-0000CCCC", class = "normal" }
	MOCK.Fire("UPDATE_MOUSEOVER_UNIT")
	eq(#logSince(mark), 2, "a plain wolf says nothing")
	-- a rare that isn't tameable: quiet
	MOCK.units.mouseover = { guid = "Creature-0-1-0-1-61-0000CCCC", class = "rare" }
	MOCK.Fire("UPDATE_MOUSEOVER_UNIT")
	eq(#logSince(mark), 2, "not tameable")
	-- the setting off; dead ones
	MOCK.time = MOCK.time + 400
	ns.db.wishAlert = false
	MOCK.Fire("PLAYER_TARGET_CHANGED")
	eq(#logSince(mark), 2, "wishlist alert off")
	ns.db.wishAlert = true
	MOCK.units.nameplate1.dead = true
	MOCK.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	eq(#logSince(mark), 2, "dead")
	ns.db.alertSound = false
	MOCK.units.nameplate1.dead = nil
	MOCK.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	eq(#logSince(mark), 3, "alive again")
	eq(MOCK.sounds, 2, "no sound when off")
	ns.db.alertSound = true
	-- the loud one, when picked; an alert in combat changes the target key's beast after combat
	ns.db.alertLoud = true
	MOCK.time = MOCK.time + 400
	MOCK.combat = true
	MOCK.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	eq(MOCK.lastSound, ns.Alerts.SOUND_LOUD, "raid warning when picked")
	MOCK.combat = false
	MOCK.Fire("PLAYER_REGEN_ENABLED")
	eq(EverlookPetsTargetButton:GetAttribute("macrotext"), "/targetexact Creepthess", "set after combat")
	ns.db.alertLoud = false
	-- hidden values (combat, instances): skipped, no error
	MOCK.time = MOCK.time + 400
	MOCK.units.nameplate2 = { guid = MOCK.Secret("Creature-0-1-0-1-14279-0000AAAA"), class = "rare" }
	MOCK.Fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
	MOCK.units.nameplate3 = { guid = "Creature-0-1-0-1-14279-0000AAAA", class = "rare", dead = MOCK.Secret(false) }
	MOCK.Fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
	eq(#logSince(mark), 4, "secret guid or dead state: skipped")
	for _, l in ipairs(MOCK.log) do check(not l:find("ERRORHANDLER", 1, true), l) end
	-- the line itself, too high for you
	local line = ns.Alerts.NearLine(14279, "rare", 1, false)
	check(line:find("Too high for you until level", 1, true), line)
	eq(ns.Alerts.NearLine(505, "normal", 60, false), nil, "not rare, not wished")
end)

step("tamed by you: your pet's own beast, and Tame Beast followed by a new pet", function()
	MOCK.petGUID = "Pet-0-4372-1-14-681-0200ABCDEF" -- Young Stranglethorn Tiger
	ns:Update()
	eq(ns.cdb.tamed[681], 1, "the pet you have")
	MOCK.units.target = { guid = "Creature-0-1-0-1-1131-0000DDDD" }
	MOCK.Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "cast-1", 1515)
	MOCK.petGUID = "Pet-0-4372-1-14-1131-0200ABCDEF"
	MOCK.Fire("UNIT_PET", "player")
	flush()
	eq(ns.cdb.tamed[1131], 1, "the tame")
	-- another spell, or a pet much later: not a tame
	MOCK.units.target = { guid = "Creature-0-1-0-1-505-0000EEEE" }
	MOCK.Fire("UNIT_SPELLCAST_CHANNEL_START", "player", "cast-2", 6197)
	MOCK.Fire("UNIT_PET", "player")
	eq(ns.cdb.tamed[505], nil, "Eagle Eye isn't Tame Beast")
	eq(ns.PetNpcId("Player-1-0ABC"), nil)
	-- the bestiary knows
	local Br = ns.Browser
	Br.filter.untamed = true
	for _, e in ipairs(Br.Items()) do check(e.id ~= 681 and e.id ~= 1131, "untamed only: " .. e.name) end
	Br.filter.untamed = nil
	check(strip(Br.Title(ns.Bestiary.Get(ns.Data, 681))):find("tamed by you", 1, true), "card says so")
	local lines = ns.TameLines(681, "Cat", 20)
	check(lines.tamed, "tooltip knows")
	MOCK.petGUID = nil
	ns:Update()
end)

step("world map pins: beasts that teach what your pet lacks, the switch on the map", function()
	local MP = ns.MapPins
	check(MP.provider, "a data provider on the world map")
	check(MP.switch, "the switch")
	WorldMapFrame.mapID = 1433 -- Redridge: Greater Tarantula teaches Bite 3, which Rufus lacks
	WorldMapFrame:Show()
	MP:Refresh()
	local found
	for _, pin in ipairs(WorldMapFrame.pins) do
		if pin.info.entry.id == 505 then found = pin end
		for _, t in ipairs(pin.info.ranks) do check(t.rank > 0, "a rank") end
		check(pin.info.entry.lo <= ns.state.playerLevel, pin.info.entry.name .. " can be tamed")
	end
	check(found, "Greater Tarantula pinned (" .. #WorldMapFrame.pins .. " pins)")
	check(found.normalizedX > 0 and found.normalizedX < 1, "placed on the map")
	found.__scripts.OnEnter(found)
	check(has(MOCK.tip, "Bite 3"), table.concat(MOCK.tip, " / "))
	eq(found.__passThrough and found.__passThrough[1], "RightButton", "right clicks reach the map")
	local before = ns.Browser.current
	found.__scripts.OnMouseUp(found, "LeftButton", false)
	eq(ns.Browser.current, before, "released outside the pin: nothing")
	found.__scripts.OnMouseUp(found, "LeftButton", true)
	eq(ns.Browser.current.id, 505, "a click opens its page")
	-- the map opened in combat: every pin comes, without the call that is blocked then
	local n = #WorldMapFrame.pins
	MOCK.combat = true
	MP.provider:RefreshAllData()
	MOCK.combat = false
	eq(#WorldMapFrame.pins, n, "the same pins in combat")
	-- Elwynn's map has no Bite 3 teacher Rufus can use? Whatever it has, every pin teaches something missing
	MP.switch.__scripts.OnClick(MP.switch)
	eq(ns.db.mapPins, false)
	eq(#WorldMapFrame.pins, 0, "off: no pins")
	eq(MP.switch:GetText(), "Tameable beasts: off")
	MP.switch.__scripts.OnClick(MP.switch)
	check(#WorldMapFrame.pins > 0, "on again")
	check(MP:Status():find("ready", 1, true), MP:Status())
	WorldMapFrame:Hide()
end)

step("EverlookDB home page: status, badge, rows and the gold button open the right page", function()
	local UI = LibStub("EverlookUI-1")
	local page = UI.homePages.EverlookPets
	check(page, "registered")
	check(UI.HomePageOf("EverlookPets").title == "Pets", "title from the family")
	local labels = {}
	for _, r in ipairs(page.rows) do labels[#labels + 1] = r.label end
	eq(table.concat(labels, ","), "Your pet,Bestiary,Wishlist,Recent", "rows")
	local n = ns.state.result.todo
	check(n > 0, "something to learn")
	eq(page.status(), ("%s, level %s: %d thing%s to learn"):format(ns.state.pet.name, ns.state.pet.level, n, n == 1 and "" or "s"))
	eq(page.badge(), tostring(n), "badge = to-do count")
	check(page.rows[1].shown(), "hunter: Your pet shown")
	if ns.app:IsShown() then ns.app:Close() end
	page.rows[1].onClick(); eq(ns.app.current, "pet"); ns.app:Close()
	page.rows[2].onClick(); eq(ns.app.current, "bestiary"); ns.app:Close()
	ns.Browser.filter.wish = nil
	page.rows[3].onClick(); eq(ns.app.current, "bestiary"); check(ns.Browser.filter.wish, "wishlist filter on"); ns.app:Close()
	ns.Browser.filter.wish = nil
	page.rows[4].onClick(); eq(ns.app.current, "recent"); ns.app:Close()
	page.settings(); eq(ns.app.current, "settings"); ns.app:Close()
	-- the gold button: Where? for the top thing to learn when it is a tame, else the pet page
	local top = ns.Options.TopWhere()
	local shown
	local real = ns.Options.ShowWhere
	ns.Options.ShowWhere = function(_, row) shown = row end
	page.primary.onClick()
	ns.Options.ShowWhere = real
	if top then
		eq(shown, top, "Where? for the top row")
		eq(page.primary.label(), ("Where to get %s %d?"):format(top.name, top.target.rank))
	else
		eq(page.primary.label(), "Your pet"); eq(ns.app.current, "pet"); ns.app:Close()
	end
	-- no pet: still a page; not a hunter: the bestiary for everyone, no Your pet row
	local saved = MOCK.pet
	MOCK.pet = nil
	ns:Update()
	check(page.status():find("No pet out", 1, true), page.status())
	eq(page.badge(), nil, "no badge without a pet")
	MOCK.pet = saved
	MOCK.class = "MAGE"
	ns:Update()
	eq(page.status(), "The bestiary works for every class.")
	eq(page.badge(), nil)
	check(not page.rows[1].shown(), "no Your pet row")
	eq(page.primary.label(), "Open the bestiary")
	page.primary.onClick(); eq(ns.app.current, "bestiary"); ns.app:Close()
	MOCK.class = "HUNTER"
	ns:Update()
end)

step("in the EverlookDB window every Pets tab draws its page inside it (none does nothing)", function()
	local UI = LibStub("EverlookUI-1")
	if ns.app:IsShown() then ns.app:Close() end
	local home = CreateFrame("Frame", "PetsTestHome", UIParent)
	home:SetSize(860, 620)
	home.eluiTheme = UI.MakeTheme({ 1, 0.824, 0 })
	local view = UI.HomeView(home, {})
	view:SetSize(680, 540)
	home:Show()
	view:ShowAddon("EverlookPets")
	local n = 0
	for i, d in ipairs(view.tabDefs) do
		view.tabs[i]:GetScript("OnClick")(view.tabs[i])
		check(view.hosted ~= nil and view.hosted.tab == i, tostring(d.label) .. ": drawn inside the window")
		check(not ns.app:IsShown(), tostring(d.label) .. ": no window of its own")
		n = n + 1
	end
	eq(n, 4, "four tabs")
	-- the pages are drawn without the Pets window, so without its title bar (the home's own bar is the one)
	local win = ns.app.window
	check(win and win.titleBar, "the Pets window has the title bar")
	check(not win:IsShown() and not win.titleBar:IsVisible(), "no Pets title bar inside the EverlookDB window")
	view:Hide()
	home:Hide()
	check(ns.app.hostIn == nil, "the page is given back when the window closes")
	ns.app:Open("bestiary")
	check(ns.app:IsShown() and ns.app.current == "bestiary", "and the Pets window works as before")
	check(win.titleBar:IsShown() and win.titleBar:IsVisible(), "its title bar shows again on its own")
	check(win.titleBar.title:GetText() == ns.NAME, "the bar carries the name")
	check(win.eluiClose == win.titleBar.close, "one close button: the bar's")
	-- the whole window drawn inside another: its bar hides and comes back when it's given back
	local box = CreateFrame("Frame", nil, UIParent)
	box:SetSize(700, 560)
	box:Show()
	UI.HostFrame(win, box)
	check(not win.titleBar:IsShown(), "hosted: the title bar is hidden")
	UI.UnhostFrame(win)
	ns.app:Open("settings")
	check(win.titleBar:IsShown() and win.titleBar:IsVisible(), "given back: the title bar shows again")
	box:Hide()
	ns.app:Close()
	ns.Browser.filter.wish = nil
end)

step("no pet, then not a hunter", function()
	local saved = MOCK.pet
	MOCK.pet = nil
	ns:Update()
	eq(ns.state.pet, nil)
	check(ns.Alerts:Summary():find("No pet", 1, true), ns.Alerts:Summary())
	MOCK.pet = saved
	MOCK.class = "MAGE"
	ns:Update()
	check(not ns.state.hunter, "mage")
	eq(ns.Alerts:Summary(), "Hunters only")
	-- a non-hunter never starts the unit watching or the bar plugin
	local was = ns.Alerts.watching
	ns.Alerts.watching = nil
	check(ns.Alerts:StartWatching() == false and not ns.Alerts.watching, "mage watches nameplates")
	ns.Alerts.watching = was
	check(was, "the hunter watches")
	MOCK.class = "HUNTER"
	ns:Update()
end)

step("world map: a continent says to open a zone's map; zones don't", function()
	local MPx = ns.MapPins
	eq(MPx.Hint(2, true), "Open a zone's map to see tameable beasts.", "continent")
	eq(MPx.Hint(1, true), "Open a zone's map to see tameable beasts.", "world")
	eq(MPx.Hint(3, true), nil, "zone")
	eq(MPx.Hint(2, false), nil, "pins off: no note")
end)

step("renaming your pet moves what was saved about it (no orphans under the old name)", function()
	local saved = { name = MOCK.pet.name, guid = MOCK.petGUID }
	MOCK.petGUID = "Pet-0-4372-1-14-681-0200ABCDEF"
	ns:Update()
	local oldKey = ns.state.pet.key
	ns.cdb.alerted[oldKey] = ns.cdb.alerted[oldKey] or { x = true }
	ns.cdb.lagNoted[oldKey] = true
	MOCK.pet.name = "Whiskers"
	ns:Update()
	local newKey = ns.state.pet.key
	check(newKey ~= oldKey, "new key")
	eq(ns.cdb.pets[oldKey], nil, "old pet entry")
	eq(ns.cdb.alerted[oldKey], nil, "old alerted entry")
	eq(ns.cdb.lagNoted[oldKey], nil, "old lag note")
	check(ns.cdb.pets[newKey] and ns.cdb.pets[newKey].name == "Whiskers", "new entry")
	check(ns.cdb.lagNoted[newKey], "lag note moved")
	MOCK.pet.name, MOCK.petGUID = saved.name, saved.guid
	ns.cdb.pets[newKey], ns.cdb.alerted[newKey], ns.cdb.lagNoted[newKey], ns.cdb.unseen[newKey] = nil, nil, nil, nil
	ns:Update()
end)

step("in combat: happiness, pet bar and spell events wait for the end of the fight; map pins too", function()
	flush()
	local refreshes = 0
	local real = ns.MapPins.Refresh
	ns.MapPins.Refresh = function(self) refreshes = refreshes + 1; return real(self) end
	local n = ns.updates or 0
	MOCK.combat = true
	for _ = 1, 20 do
		MOCK.Fire("UNIT_HAPPINESS", "pet"); MOCK.Fire("PET_BAR_UPDATE"); MOCK.Fire("SPELLS_CHANGED")
	end
	flush()
	eq(ns.updates or 0, n, "no updates mid-fight")
	-- a pet summoned mid-fight still updates, but its map pins wait
	MOCK.Fire("UNIT_PET", "player"); flush()
	eq(ns.updates, n + 1, "UNIT_PET updates")
	eq(refreshes, 0, "no pin refresh in combat")
	MOCK.combat = false
	MOCK.Fire("PLAYER_REGEN_ENABLED"); flush()
	eq(ns.updates, n + 2, "one update after the fight")
	eq(refreshes, 1, "pins once after the fight")
	ns.MapPins.Refresh = real
end)

step("settings: every setting is on a page, so the settings search finds it", function()
	if not ns.app:IsShown() then slash("") end
	for _, def in ipairs(ns.app.settingOrder) do
		local found = ns.app:Search(def.label)
		check(#found > 0, "the search finds \"" .. def.label .. "\"")
	end
	check(#ns.app:Search("raid warning") > 0, "the louder sound")
	ns.app:Search("")
	ns.app:Close()
end)

step("a pet whose name the game hasn't given yet: nothing saved, nothing said", function()
	local saved = MOCK.pet.name
	MOCK.pet.name = "Unknown"
	mark = #MOCK.log
	ns:Update()
	eq(ns.state.pet.name, nil, "no name yet")
	for key in pairs(ns.cdb.pets) do check(not key:find("^Unknown|") and not key:find("^%?|"), "saved as " .. key) end
	for key in pairs(ns.cdb.alerted) do check(not key:find("^Unknown|") and not key:find("^%?|"), "alerted as " .. key) end
	eq(#logSince(mark), 0, "no chat line: " .. table.concat(logSince(mark), " / "))
	MOCK.pet.name = saved
	MOCK.Fire("UNIT_NAME_UPDATE", "pet")
	flush()
	eq(ns.state.pet.name, saved, "the name arrives")
end)

step("the stable: half a list (still loading) forgets none of your pets", function()
	MOCK.stabled = { { name = "Fang", familyName = "Cat", level = 20, petAbilities = { 17256 } } }
	MOCK.stableActive = { { name = MOCK.pet.name, familyName = "Cat", level = 16, petAbilities = { 17253 } } }
	MOCK.Fire("PET_STABLE_SHOW"); flush()
	check(ns.cdb.pets["Fang|2"], "Fang saved")
	MOCK.stableActive = nil -- the active list isn't there yet
	MOCK.stabled = { { name = "Other", familyName = "Cat", level = 5, petAbilities = {} } }
	MOCK.Fire("PET_STABLE_UPDATE"); flush()
	check(ns.cdb.pets["Fang|2"], "Fang kept while a list is missing")
	-- a family name in another language: the family saved for that pet
	MOCK.stableActive = { { name = MOCK.pet.name, familyName = "Cat", level = 16, petAbilities = { 17253 } } }
	MOCK.stabled = { { name = "Fang", familyName = "Katze", level = 20, petAbilities = { 17256 } } }
	MOCK.Fire("PET_STABLE_UPDATE"); flush()
	check(ns.cdb.pets["Fang|2"] and not ns.cdb.pets["Fang|0"], "Fang stays a cat")
	MOCK.stabled, MOCK.stableActive = {}, nil
	ns.cdb.pets["Fang|2"], ns.cdb.pets["Other|2"], ns.cdb.pets["Other|0"] = nil, nil, nil
	ns:Update(); flush()
end)

step("rough edges: level ? on tooltips, a failing waypoint, the map pin's edge", function()
	-- a tameable beast whose level nobody reported: no "level 0"
	local id
	for npc, t in pairs(ns.Data.tameable) do if (t[2] or 0) == 0 then id = npc break end end
	if id then
		local lines = ns.TameLines(id, nil, 20)
		check(lines and lines.note == nil and lines.tooHigh == nil, "no level line for " .. id)
	end
	-- the game's waypoint call errors: a miss, not "waypoint set"
	local real = C_Map.SetUserWaypoint
	C_Map.SetUserWaypoint = function() error("not on this map") end
	eq(ns.SetWaypoint(1433, 0.5, 0.5, "x"), nil)
	C_Map.SetUserWaypoint = real
	-- a pin's edge: the surest of its ranks
	local c, st = ns.MapPins.Edge({ { state = "classic" }, { state = "confirmed" } })
	eq(st, "confirmed")
	local _, st2 = ns.MapPins.Edge({ { state = "classic" } })
	eq(st2, "classic")
end)

step("no links to other pet sites: every link is EverlookDB", function()
	local toc = assert(io.open(ROOT .. "/EverlookPets.toc")):read("*a")
	for line in toc:gmatch("[^\r\n]+") do
		local rel = line:gsub("\\", "/"):gsub("%s+$", "")
		if not line:match("^%s*#") and rel:match("%.lua$") and not rel:find("^Libs/") then
			local src = assert(io.open(ROOT .. "/" .. rel)):read("*a"):lower()
			check(not src:find("petopia", 1, true), rel .. " mentions Petopia")
		end
	end
end)

------------------------------------------------------------------------
-- The level-up card
------------------------------------------------------------------------
local LU = ns.LevelUp
local function kinds(list)
	local t = {}
	for _, it in ipairs(list) do t[#t + 1] = it.kind .. ":" .. it.key .. " " .. it.rank.rank end
	return table.concat(t, ", ")
end
local function findItem(list, key) for _, it in ipairs(list) do if it.key == key then return it end end end

step("level up: the hunter trainer's new spells (talent ranks only when you have the talent)", function()
	local D = ns.Data
	local list = LU.HunterSpells(D, 36, 35, function() return false end)
	local names = {}
	for _, h in ipairs(list) do names[h.name .. " " .. h.rank] = h end
	check(names["Viper Sting 1"] and names["Arcane Shot 5"] and names["Mend Pet 4"] and names["Immolation Trap 3"], "level 36 spells")
	check(not names["Aimed Shot 3"], "Aimed Shot needs the talent")
	eq(names["Viper Sting 1"].cost, 14000, "cost")
	eq(LU.Money(14000), "1g 40s")
	list = LU.HunterSpells(D, 36, 35, function(s) return s == 19434 or s == 3034 end)
	names = {}
	for _, h in ipairs(list) do names[h.name .. " " .. h.rank] = true end
	check(names["Aimed Shot 3"], "with the talent: Aimed Shot 3")
	check(not names["Viper Sting 1"], "a spell you know isn't new")
	-- two levels at once (a level skipped while the card was off): both levels' spells
	eq(#LU.HunterSpells(D, 38, 36, function() return false end), 2, "level 37 has none, 38 two")
	eq(#LU.HunterSpells(D, 37, 36), 0, "nothing at an odd level")
end)

step("level up: your pet's new ranks, by family; teach before tame; trainer ranks apart", function()
	local D = ns.Data
	local where = { level = 40, continent = 1415 }
	-- a level 40 cat: Claw 6 opens, tame a beast that knows it (with a spawn spot to pin)
	local pet, tr = LU.PetNews(D, { level = 40, familyId = 2, petLevel = 40, petName = "Shadowclaw", where = where,
		petKnows = knows(set(16831, 17258)) })
	local claw = findItem(pet, "Claw")
	check(claw and claw.kind == "tame" and claw.rank.rank == 6, kinds(pet))
	check(claw.beast and claw.spot and claw.beasts[1] and not claw.beasts[1].tooHigh, "a beast to pin")
	check(LU.PetTitle(claw, { petName = "Shadowclaw" }):find("Claw rank 6", 1, true), LU.PetTitle(claw, {}))
	local sub = strip(LU.PetSub(claw, { petName = "Shadowclaw" }))
	check(sub:find("^Tame a .+ %(level %d+") and sub:find("to learn it", 1, true), sub)
	check(findItem(tr, "Growl") and findItem(tr, "Growl").kind == "trainer", "Growl 5 at a pet trainer: " .. kinds(tr))
	check(not findItem(pet, "Growl"), "trainer ranks aren't in the pet list")
	-- the hunter already knows Claw 6 (from another pet): teach it, first in the list
	pet = LU.PetNews(D, { level = 40, familyId = 2, petLevel = 40, petName = "Shadowclaw", where = where,
		petKnows = knows(set(16831)), hunterKnows = knows(set(16832)), free = 100 })
	eq(pet[1].key, "Claw", "teach comes first: " .. kinds(pet))
	eq(pet[1].kind, "teach")
	check(strip(LU.PetSub(pet[1], { petName = "Shadowclaw" })):find("teach it to Shadowclaw", 1, true), LU.PetSub(pet[1], {}))
	-- another pet knows it
	pet = LU.PetNews(D, { level = 40, familyId = 2, petLevel = 40, where = where,
		otherPet = function(s) return s == 16832 and "Mittens" or nil end })
	eq(findItem(pet, "Claw").kind, "otherpet")
	-- a pet that has it already: nothing about Claw
	pet = LU.PetNews(D, { level = 40, familyId = 2, petLevel = 40, where = where, petKnows = knows(set(16832)) })
	check(not findItem(pet, "Claw"), kinds(pet))
	-- a wolf can't learn Claw
	pet = LU.PetNews(D, { level = 40, familyId = 1, petLevel = 40, where = where })
	check(not findItem(pet, "Claw") and findItem(pet, "Furious Howl"), kinds(pet))
	-- a level 36 cat: only the pet trainer's ranks
	pet, tr = LU.PetNews(D, { level = 36, familyId = 2, petLevel = 36, where = where })
	eq(#pet, 0, kinds(pet))
	check(findItem(tr, "Great Stamina") and findItem(tr, "Natural Armor"), kinds(tr))
	-- the pet below the rank's level: it says when
	pet = LU.PetNews(D, { level = 40, familyId = 2, petLevel = 38, petName = "Shadowclaw", where = where })
	check(findItem(pet, "Claw").petLow, "pet too low")
	check(strip(LU.PetSub(findItem(pet, "Claw"), { petName = "Shadowclaw" })):find("once Shadowclaw is level 40", 1, true), "when")
end)

step("level up: nothing new at a level, the nearest trainer for your faction", function()
	local D = ns.Data
	local c = LU.Compute(D, { level = 37, familyId = 2, petLevel = 37, where = { level = 37 } })
	check(c.empty, "level 37: nothing new")
	c = LU.Compute(D, { level = 38, familyId = 2, petLevel = 38, where = { level = 38 } })
	check(not c.empty and #c.hunter == 2 and #c.pet == 0 and #c.trainer == 0, "level 38: only trainer spells")
	-- Horde in the Barrens (Kalimdor): a Horde trainer on Kalimdor
	local t = LU.Trainer(D, "hunter", 38, { map = 1413, x = 0.5, y = 0.5, continent = 1414 }, "h")
	check(t and t.side == "h" and t.continent == 1414, "Horde Kalimdor trainer: " .. tostring(t and t.name))
	-- in Orgrimmar: the nearest one on that map
	t = LU.Trainer(D, "hunter", 38, { map = 1454, x = 0.67, y = 0.20, continent = 1414 }, "h")
	eq(t.name, "Xor'juul", "nearest in Orgrimmar")
	-- Alliance in Dun Morogh: never a Horde trainer; a starter trainer (up to level 6) doesn't count at 38
	t = LU.Trainer(D, "hunter", 38, { map = 1426, x = 0.29, y = 0.67, continent = 1415 }, "a")
	check(t.side == "a" and t.top >= 38 and t.name ~= "Thorgas Grimson", t.name)
	-- with the game's continent positions the nearest across zones wins
	local fake = { [1453] = { 0, 0 }, [1455] = { 100, 0 }, [1432] = { 900, 0 }, [1426] = { 120, 0 } }
	local function pos(map, x, y) local p = fake[map]; if p then return 1415, p[1] + x, p[2] + y end end
	t = LU.Trainer(D, "pet", 38, { map = 1426, x = 0.5, y = 0.5, continent = 1415 }, "a", pos)
	eq(t.name, "Peria Lamenur", "same map first")
	t = LU.Trainer(D, "pet", 38, { map = 1437, x = 0.5, y = 0.5, continent = 1415 }, "a", function(map, x, y)
		if map == 1437 then return 1415, 880, 0 end
		return pos(map, x, y)
	end)
	eq(t.name, "Claude Erksine", "Loch Modan's is nearest to the Wetlands")
	eq(LU.Trainer(D, "pet", 38, {}, "h").side, "h", "faction only")
end)

step("level up card: shows after PLAYER_LEVEL_UP, pins, Escape, the chat-instead setting", function()
	local saved = { pet = MOCK.pet, level = MOCK.playerLevel, knows = MOCK.hunterKnows }
	MOCK.pet = { name = "Shadowclaw", family = "Cat", familyId = 2, level = 40, knows = set(16831, 17259, 23109, 24452, 14918, 4191) }
	MOCK.playerLevel = 40
	MOCK.hunterKnows = {}
	ns.cdb.alerted["Shadowclaw|2"] = {}
	-- every part of the card on (the defaults show only your pet's ranks: the next step)
	slash("levelhunter on"); slash("levelhunterpin on"); slash("levelpettrainer on")
	ns:Update(); flush()
	local sounds = MOCK.sounds or 0
	mark = #MOCK.log
	MOCK.Fire("PLAYER_LEVEL_UP", 40)
	flush()
	local f = LU.frame
	check(f and f:IsShown(), "the card shows")
	eq(MOCK.sounds or 0, sounds, "no sound")
	eq(strip(f.title:GetText()), "Level 40!")
	check(f.sub:GetText():find("Shadowclaw", 1, true), f.sub:GetText())
	check(f:IsMovable(), "movable")
	eq(f.__points[1][1], "TOP", "top centre")
	local c = f.content
	check(findItem(c.pet, "Claw") and #c.hunter > 0 and c.hunterTrainer, "pet, hunter and trainer parts")
	-- the Claw row's Pin: a waypoint to a beast's spawn spot
	local clawRow
	for _, r in ipairs(f.rows) do if r:IsShown() and r.item and r.item.key == "Claw" then clawRow = r end end
	check(clawRow and clawRow.pin:IsShown(), "Claw row with a Pin")
	MOCK.waypoint = nil
	clawRow.pin.__scripts.OnClick(clawRow.pin)
	check(MOCK.waypoint and MOCK.waypoint.uiMapID == findItem(c.pet, "Claw").spot.map, "waypoint to the beast")
	check(strip(f.noteText or ""):find("Waypoint:", 1, true), tostring(f.noteText))
	-- the one primary button: the nearest hunter trainer (Alliance)
	MOCK.waypoint = nil
	f.primary.__scripts.OnClick(f.primary)
	check(MOCK.waypoint and MOCK.waypoint.uiMapID == c.hunterTrainer.map, "waypoint to the trainer")
	check(c.hunterTrainer.side ~= "h", "an Alliance trainer")
	-- dragging remembers where it is
	-- (the family's own mover, EverlookUI 30: never the game's; the card is held by its top left corner afterwards)
	rawset(f, "StartMoving", function() error("the game's mover must not be used") end)
	f.__scripts.OnDragStart(f)
	check(ns.UI.IsMoving(f) == "move", "a drag moves the card with our mover")
	f.__points = { { "TOPLEFT", UIParent, "BOTTOMLEFT", 40, 600 } }
	f.__scripts.OnDragStop(f)
	rawset(f, "StartMoving", nil)
	check(not ns.UI.IsMoving(), "letting go ends the move")
	eq(ns.db.levelCardPos[1], "TOPLEFT"); eq(ns.db.levelCardPos[2], "BOTTOMLEFT")
	eq(ns.db.levelCardPos[3], 40); eq(ns.db.levelCardPos[4], 600)
	-- Escape closes it (and only it)
	local appShown = ns.app:IsShown()
	f.__scripts.OnKeyDown(f, "ESCAPE")
	check(not f:IsShown(), "Escape closes the card")
	eq(ns.app:IsShown(), appShown, "the main window is untouched")
	-- /epets levelup shows it again, where you left it
	slash("levelup")
	check(f:IsShown(), "shown again")
	eq(f.__points[1][1], "TOPLEFT", "held by its top left"); eq(f.__points[1][4], 40, "remembered x"); eq(f.__points[1][5], 600, "remembered y")
	f:Hide()
	-- the chat-instead setting: one line, no card
	slash("levelchat on")
	eq(ns.db.levelChat, true)
	mark = #MOCK.log
	MOCK.Fire("PLAYER_LEVEL_UP", 40); flush()
	check(not f:IsShown(), "no card")
	local out = logSince(mark)
	eq(#out, 1, table.concat(out, " / "))
	check(out[1]:find("Level 40!", 1, true) and out[1]:find("for Shadowclaw", 1, true) and out[1]:find("at the hunter trainer", 1, true), out[1])
	slash("levelchat off")
	-- card off: nothing at all
	slash("levelcard off")
	mark = #MOCK.log
	MOCK.Fire("PLAYER_LEVEL_UP", 40); flush()
	check(not f:IsShown() and #logSince(mark) == 0, "card off: quiet")
	slash("levelcard on")
	slash("levelhunter off"); slash("levelhunterpin off"); slash("levelpettrainer off")
	MOCK.pet, MOCK.playerLevel, MOCK.hunterKnows = saved.pet, saved.level, saved.knows
	ns.cdb.pets["Shadowclaw|2"], ns.cdb.alerted["Shadowclaw|2"], ns.cdb.unseen["Shadowclaw|2"], ns.cdb.lagNoted["Shadowclaw|2"] = nil, nil, nil, nil
	ns:Update(); flush()
end)

step("level up card parts: the defaults, each part on and off, the chat line follows", function()
	eq(ns.DEFAULTS.levelPet, true, "pet ranks on by default")
	eq(ns.DEFAULTS.levelPetTrainer, false, "pet trainer off by default")
	eq(ns.DEFAULTS.levelHunter, false, "hunter trainer off by default")
	eq(ns.DEFAULTS.levelHunterPin, false, "trainer pin off by default")
	local d = LU.Sections()
	check(d.pet and not d.petTrainer and not d.hunter and not d.hunterPin, "saved defaults")
	-- LU.Pick on made-up content
	local full = { level = 40, pet = { { name = "Claw" } }, hunter = { { name = "Aimed Shot" } }, trainer = { { name = "Growl" } },
		hunterTrainer = { name = "H" }, petTrainer = { name = "P" }, lag = "behind", empty = false }
	local c = LU.Pick(full, LU.SECTION_DEFAULTS)
	check(#c.pet == 1 and #c.hunter == 0 and #c.trainer == 0 and not c.hunterTrainer and not c.petTrainer and not c.hunterPin and not c.empty, "defaults: pet only")
	eq(c.lag, "behind", "the lag note stays with the pet part")
	eq(#full.hunter, 1, "the content itself is untouched")
	c = LU.Pick(full, { pet = false, petTrainer = true })
	check(#c.pet == 0 and c.lag == nil and #c.trainer == 1 and c.petTrainer and #c.hunter == 0, "pet trainer only")
	c = LU.Pick(full, { hunter = true })
	check(#c.hunter == 1 and c.hunterTrainer and not c.hunterPin, "hunter trainer, no pin")
	c = LU.Pick(full, { hunter = true, hunterPin = true })
	check(c.hunterPin, "hunter trainer with its pin")
	c = LU.Pick(full, { hunterPin = true })
	check(not c.hunterPin and #c.hunter == 0, "the pin needs the hunter part")
	c = LU.Pick(full, {})
	check(c.empty, "nothing ticked: empty")
	-- in the game: Shadowclaw at 40, defaults
	local saved = { pet = MOCK.pet, level = MOCK.playerLevel, knows = MOCK.hunterKnows }
	MOCK.pet = { name = "Shadowclaw", family = "Cat", familyId = 2, level = 40, knows = set(16831, 17259, 23109, 24452, 14918, 4191) }
	MOCK.playerLevel = 40
	MOCK.hunterKnows = {}
	ns:Update(); flush()
	LU.Hide()
	MOCK.Fire("PLAYER_LEVEL_UP", 40); flush()
	local f = LU.frame
	check(f:IsShown(), "the card shows with the defaults")
	c = f.content
	check(findItem(c.pet, "Claw") and #c.hunter == 0 and #c.trainer == 0, "only the pet's ranks")
	check(not f.primary:IsShown(), "no trainer pin by default")
	local heads = {}
	for _, h in ipairs(f.heads) do if h:IsShown() then heads[#heads + 1] = strip(h.text:GetText()) end end
	eq(#heads, 1, table.concat(heads, " / "))
	check(heads[1]:find("For Shadowclaw", 1, true), heads[1])
	-- the hunter part on: its header, no pin until that is ticked too
	slash("levelhunter on")
	slash("levelup")
	c = f.content
	check(#c.hunter > 0 and not f.primary:IsShown(), "hunter spells, no pin")
	slash("levelhunterpin on")
	slash("levelup")
	check(f.primary:IsShown() and strip(f.primary:GetText()) == "Pin nearest trainer", "the pin")
	-- only the pet trainer
	slash("levelhunter off"); slash("levelhunterpin off"); slash("levelpet off"); slash("levelpettrainer on")
	slash("levelup")
	c = f.content
	check(#c.pet == 0 and #c.hunter == 0, "no pet, no hunter part")
	-- nothing ticked: no card, no chat line
	slash("levelpettrainer off")
	f:Hide()
	mark = #MOCK.log
	MOCK.Fire("PLAYER_LEVEL_UP", 40); flush()
	check(not f:IsShown(), "nothing ticked: no card")
	eq(#logSince(mark), 0, "and no line")
	-- the chat line follows the choices
	slash("levelpet on"); slash("levelchat on")
	mark = #MOCK.log
	MOCK.Fire("PLAYER_LEVEL_UP", 40); flush()
	local out = logSince(mark)
	eq(#out, 1, table.concat(out, " / "))
	check(out[1]:find("for Shadowclaw", 1, true) and not out[1]:find("hunter trainer", 1, true), out[1])
	slash("levelchat off")
	MOCK.pet, MOCK.playerLevel, MOCK.hunterKnows = saved.pet, saved.level, saved.knows
	ns.cdb.pets["Shadowclaw|2"], ns.cdb.alerted["Shadowclaw|2"], ns.cdb.unseen["Shadowclaw|2"], ns.cdb.lagNoted["Shadowclaw|2"] = nil, nil, nil, nil
	ns:Update(); flush()
end)

step("level up families: which pets and families the ranks are for (LU.Targets)", function()
	local D = ns.Data
	local pets = {
		["Shadowclaw|2"] = { name = "Shadowclaw", family = 2, level = 40, spells = set(16831) },
		["Rex|1"] = { name = "Rex", family = 1, level = 30, spells = {} },
	}
	local cur = { key = "Shadowclaw|2", familyId = 2, name = "Shadowclaw", level = 40, knows = knows(set(16831)) }
	local t = LU.Targets(D, "current", nil, pets, cur, "Rex|1")
	check(#t == 1 and t[1].familyId == 2 and t[1].current, "current: the pet out")
	t = LU.Targets(D, "current", nil, pets, nil, "Rex|1")
	check(#t == 1 and t[1].familyId == 1 and t[1].name == "Rex", "no pet out: the last one out")
	eq(#LU.Targets(D, "current", nil, pets, nil, nil), 0, "no pet known: nothing")
	eq(#LU.Targets(D, "current", nil, {}, nil, "Gone|3"), 0, "a last pet you no longer have: nothing")
	-- these: the pet out first, then families you have a pet of, then by name
	local spiderId
	for id, f in pairs(D.families) do if f.key == "Spider" then spiderId = id end end
	t = LU.Targets(D, "these", { [1] = true, [2] = true, [spiderId] = true }, pets, cur)
	eq(#t, 3, "three ticked")
	check(t[1].familyId == 2 and t[2].familyId == 1 and t[2].name == "Rex" and t[3].familyId == spiderId and t[3].key == nil, "order")
	eq(#LU.Targets(D, "these", {}, pets, cur), 0, "nothing ticked: nothing")
	local n = 0
	for _ in pairs(D.families) do n = n + 1 end
	eq(#LU.Targets(D, "all", nil, pets, nil), n, "all families")
	-- the ranks, by family: Cat's Claw for Shadowclaw only when it lacks it; a family without a pet counts every rank
	local function news(mode, chosen, curPet)
		return LU.Compute(D, { level = 40, where = { level = 40, continent = 1415 }, multi = mode ~= "current", pets = pets,
			targets = LU.Targets(D, mode, chosen, pets, curPet, "Rex|1"), petName = curPet and curPet.name })
	end
	local c = news("these", { [2] = true, [spiderId] = true }, cur)
	local claw = findItem(c.pet, "Claw")
	check(claw and claw.famName == "Cat" and claw.petName == "Shadowclaw", "Claw for the cat")
	check(strip(LU.PetTitle(claw, c)):find("^Cat: Claw rank 6"), strip(LU.PetTitle(claw, c)))
	local web
	for _, it in ipairs(c.pet) do if it.famName == "Spider" then web = it end end
	check(web and web.petName == nil, "a spider rank, no pet of yours")
	check(strip(LU.PetSub(web, c)):find("Spider", 1, true) or web.kind == "tame" or web.kind == "tameunknown", strip(LU.PetSub(web, c)))
	local catKnows = { key = "Shadowclaw|2", familyId = 2, name = "Shadowclaw", level = 40, knows = knows(set(16831, 16832)) }
	c = news("these", { [2] = true }, catKnows)
	check(not findItem(c.pet, "Claw"), "Shadowclaw has Claw 6: not listed")
	c = news("current", nil, cur)
	claw = findItem(c.pet, "Claw")
	check(claw and claw.famName == nil, "current: no family prefix")
	check(strip(LU.PetTitle(claw, c)):find("^New: Claw rank 6"), strip(LU.PetTitle(claw, c)))
	c = news("current", nil, nil)
	for _, it in ipairs(c.pet) do eq(it.famId, 1, "no pet out: the last one's family (wolf)") end
end)

step("level up families in the game: no pet out, these families, all families and the cap", function()
	local saved = { pet = MOCK.pet, level = MOCK.playerLevel, knows = MOCK.hunterKnows }
	local savedPets, savedLast = ns.cdb.pets, ns.cdb.lastPet
	MOCK.pet = { name = "Shadowclaw", family = "Cat", familyId = 2, level = 40, knows = set(16831, 17259, 23109, 24452, 14918, 4191) }
	MOCK.playerLevel = 40
	MOCK.hunterKnows = {}
	ns:Update(); flush()
	eq(ns.cdb.lastPet, "Shadowclaw|2", "the last pet out is remembered")
	eq(ns.DEFAULTS.levelFamilies, "current", "current pet's family by default")
	-- no pet out: the last one's ranks
	MOCK.pet = nil
	ns:Update(); flush()
	LU.Hide()
	slash("levelup")
	local f = LU.frame
	check(f:IsShown() and findItem(f.content.pet, "Claw"), "no pet out: Shadowclaw's Claw")
	check(f.sub:GetText():find("Shadowclaw", 1, true), f.sub:GetText())
	-- no pet known at all: nothing for a pet
	ns.cdb.pets, ns.cdb.lastPet = {}, nil
	f:Hide()
	eq(#LU.Pick(LU.Build(), LU.Sections()).pet, 0, "no known pet: no pet ranks")
	eq(LU.Show(nil, true), "none", "and so no card (the other parts are off)")
	check(not f:IsShown(), "no card")
	ns.cdb.pets, ns.cdb.lastPet = savedPets, "Shadowclaw|2"
	-- these families: Cat and Wolf, with the pet out
	MOCK.pet = { name = "Shadowclaw", family = "Cat", familyId = 2, level = 40, knows = set(16831, 17259, 23109, 24452, 14918, 4191) }
	ns:Update(); flush()
	slash("levelfamilies these")
	eq(ns.db.levelFamilies, "these")
	ns.db.levelFamilyList = { [1] = true, [2] = true }
	slash("levelup")
	local c = f.content
	check(c.multi and findItem(c.pet, "Claw").famName == "Cat" and findItem(c.pet, "Furious Howl").famName == "Wolf", kinds(c.pet))
	local heads = {}
	for _, h in ipairs(f.heads) do if h:IsShown() then heads[#heads + 1] = strip(h.text:GetText()) end end
	eq(heads[1], "New ranks for your pets")
	local titled = false
	for _, r in ipairs(f.rows) do if r:IsShown() and strip(r.title:GetText()):find("^Cat: Claw rank 6") then titled = true end end
	check(titled, "a row says Cat: Claw rank 6")
	-- the family list on the Settings page: your pets' families first, marked
	local order = ns.Options.FamilyOrder()
	check(order[1].pets and order[1].pets:find("Shadowclaw", 1, true), "Shadowclaw's family first")
	-- all families: the card keeps to 4 rows, then "and N more"
	slash("levelfamilies all")
	slash("levelup")
	c = f.content
	check(#c.pet > LU.MAX_PET, "more ranks than room: " .. #c.pet)
	local rows = 0
	for _, r in ipairs(f.rows) do if r:IsShown() then rows = rows + 1 end end
	eq(rows, LU.MAX_PET, "4 rows")
	local more
	for _, h in ipairs(f.heads) do if h:IsShown() and strip(h.text:GetText()):find("^and %d+ more") then more = strip(h.text:GetText()) end end
	check(more and more:find(("and %d more"):format(#c.pet - LU.MAX_PET), 1, true) and more:find("/epets recent", 1, true), tostring(more))
	-- the settings search finds the family choice
	f:Hide()
	-- the settings search: family, cat, bear, trainer, hunter skills, pet ranks, claw
	if not ns.app:IsShown() then slash("") end
	for _, w in ipairs({ "family", "cat", "bear", "trainer", "hunter skills", "pet ranks", "claw" }) do
		check(#ns.app:Search(w) > 0, "the search finds " .. w)
	end
	ns.app:Search("")
	ns.app:Close()
	slash("levelfamilies current")
	ns.db.levelFamilyList = {}
	MOCK.pet, MOCK.playerLevel, MOCK.hunterKnows = saved.pet, saved.level, saved.knows
	ns.cdb.pets["Shadowclaw|2"], ns.cdb.alerted["Shadowclaw|2"], ns.cdb.unseen["Shadowclaw|2"], ns.cdb.lagNoted["Shadowclaw|2"] = nil, nil, nil, nil
	ns:Update(); flush()
end)

step("level up card: waits for the end of a fight; nothing new shows nothing; not for other classes", function()
	local saved = MOCK.playerLevel
	LU.Hide()
	slash("levelhunter on") -- level 36: new hunter spells only
	MOCK.playerLevel = 36
	MOCK.combat = true
	MOCK.Fire("PLAYER_LEVEL_UP", 36); flush()
	check(not LU.frame:IsShown(), "not in combat")
	check(LU.pending, "waiting")
	MOCK.combat = false
	MOCK.Fire("PLAYER_REGEN_ENABLED"); flush()
	check(LU.frame:IsShown(), "after the fight")
	eq(LU.pending, nil)
	LU.Hide()
	-- nothing new at 37: no card, no chat line
	MOCK.playerLevel = 37
	mark = #MOCK.log
	MOCK.Fire("PLAYER_LEVEL_UP", 37); flush()
	check(not LU.frame:IsShown(), "no card at 37")
	eq(#logSince(mark), 0, "and no chat line")
	-- asked for: one line saying so
	slash("levelup")
	check(has(logSince(mark), "nothing new for you or your pet"), table.concat(logSince(mark), " / "))
	-- a mage: never
	MOCK.class = "MAGE"
	ns:Update()
	eq(LU.Show(40), nil, "not for a mage")
	check(not LU.frame:IsShown(), "no card for a mage")
	MOCK.class = "HUNTER"
	slash("levelhunter off")
	MOCK.playerLevel = saved
	ns:Update(); flush()
end)

------------------------------------------------------------------------
-- The Recent page: everything the addon told you
------------------------------------------------------------------------
local R = ns.Recent

step("recent: the times read like a person says them", function()
	local at = os.time({ year = 2026, month = 11, day = 21, hour = 22, min = 30, sec = 0 })
	eq(R.Ago(at - 20, at), "just now")
	eq(R.Ago(at - 12 * 60, at), "12m ago")
	eq(R.Ago(at - 3 * 3600, at), "3h ago")
	eq(R.Ago(os.time({ year = 2026, month = 11, day = 21, hour = 9, min = 5 }), at), "today 09:05")
	eq(R.Ago(os.time({ year = 2026, month = 11, day = 20, hour = 21, min = 14 }), at), "yesterday 21:14")
	check(R.Ago(os.time({ year = 2026, month = 11, day = 18, hour = 21, min = 14 }), at):find("^%a%a%a 21:14$"), "a weekday")
	eq(R.Ago(os.time({ year = 2026, month = 11, day = 2, hour = 8, min = 0 }), at), "2 Nov 08:00")
	eq(R.Plain("|cffffd200Rare|r |cff71d5ff|Haddon:EverlookPets:wp:5|h[Waypoint]|h|r"), "Rare [Waypoint]")
end)

step("recent: keeps what the addon told you, newest 100, nothing about where a spawn is", function()
	R.Clear()
	eq(#R.List(), 0)
	eq(R.Unread(), 0)
	if ns.app:IsShown() then ns.app:Close() end
	-- a beast near you: kept with its npc id only
	MOCK.time = MOCK.time + 1000
	ns.db.wishAlert, ns.db.rareAlert = true, true
	MOCK.units.nameplate1 = { guid = "Creature-0-1-0-1-14279-0000AAAA", class = "rare" }
	MOCK.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	local list = R.List()
	eq(#list, 1, "the near alert is kept")
	local e = list[1]
	eq(e.k, "beast"); eq(e.npc, 14279)
	check(e.x:find("Creepthess (rare Spider", 1, true) and not e.x:find("|H", 1, true) and not e.x:find("Waypoint", 1, true), e.x)
	check(type(e.t) == "number" and e.t > 0, "a time")
	for k in pairs(e) do check(({ t = 1, k = 1, x = 1, npc = 1 })[k], "only time, kind, text, npc: " .. k) end
	eq(R.Unread(), 1, "one unread")
	check(not ns.app:IsShown(), "it never opens the window by itself")
	-- a waypoint that can't be set: kept too
	local saved = ns.Bestiary.BestSpot
	ns.Bestiary.BestSpot = function() return nil end
	ns.Alerts.OnLink("addon:EverlookPets:wp:505")
	ns.Bestiary.BestSpot = saved
	eq(#R.List(), 2)
	eq(R.List()[2].k, "beast"); eq(R.List()[2].npc, 505)
	check(R.List()[2].x:find("No spawn point known", 1, true), R.List()[2].x)
	-- command output is not kept
	local n = #R.List()
	slash("check"); slash("wishlist"); slash("help"); slash("status")
	eq(#R.List(), n, "command echo and help are left out")
	-- never more than 100, the oldest go
	for i = 1, 120 do R.Add("pet", "line " .. i, { pet = "Rex" }) end
	eq(#R.List(), R.MAX)
	eq(R.List()[R.MAX].x, "line 120", "newest last in the saved list")
	eq(R.List()[1].x, "line 21", "the oldest dropped")
	eq(R.Items()[1].x, "line 120", "the page lists the newest first")
	eq(R.Unread(), R.MAX, "the count stops at 100")
	-- odd data is not kept: a GUID, a position
	e = R.Add("beast", "x", { npc = 505, guid = "Creature-0-1-0-1-505-0000BBBB", map = 1433, x = 0.5, spawn = "abc" })
	check(e.guid == nil and e.map == nil and e.x == "x" and e.spawn == nil, "only the npc id")
	R.Clear()
	eq(#R.List(), 0); eq(R.Unread(), 0)
end)

step("recent: pet lines and the level-up card are kept; asked-for cards are not", function()
	R.Clear()
	local saved = { pet = MOCK.pet, level = MOCK.playerLevel, knows = MOCK.hunterKnows }
	MOCK.pet = { name = "Shadowclaw", family = "Cat", familyId = 2, level = 40, knows = set(16831, 17259, 23109, 24452, 14918, 4191) }
	MOCK.playerLevel = 40
	MOCK.hunterKnows = {}
	ns.cdb.alerted["Shadowclaw|2"] = nil
	ns:Update(); flush()
	local pets = R.Items("pet")
	check(#pets >= 1 and pets[1].pet == "Shadowclaw", "the pet's chat line is kept: " .. tostring(pets[1] and pets[1].x))
	LU.Hide()
	MOCK.Fire("PLAYER_LEVEL_UP", 40); flush()
	check(LU.frame:IsShown(), "the card")
	eq(strip(LU.frame.hint:GetText()), "Missed it? /epets recent", "the card's hint")
	local lv = R.Items("levelup")
	eq(#lv, 1, "the card is kept")
	eq(lv[1].lv, 40)
	check(lv[1].x:find("Level 40!", 1, true) and lv[1].x:find("Claw", 1, true), lv[1].x)
	check(lv[1].more and #lv[1].more >= 1, "every rank for the tooltip")
	-- asked for (/epets levelup) or Show card: not kept again
	slash("levelup")
	eq(#R.Items("levelup"), 1, "asked for: not kept")
	LU.Hide()
	-- Show card: the card for that level again
	check(lv[1].card and lv[1].card.saved, "the card itself is kept")
	local before = LU.frame.content
	eq(R.ShowCard(lv[1]), "card")
	check(LU.frame:IsShown() and LU.frame.content.level == 40, "shown again")
	LU.Hide()
	-- the pet stabled since: still the card as it was, not one built from now
	local petWas = MOCK.pet
	MOCK.pet = nil
	ns:Update(); flush()
	eq(R.ShowCard(lv[1]), "card", "a stabled pet doesn't change the kept card")
	local now_ = LU.frame.content
	eq(#now_.pet, #before.pet, "the same rows")
	check(now_.pet[1] and now_.pet[1].name == before.pet[1].name and now_.pet[1].rank.rank == before.pet[1].rank.rank
		and now_.pet[1].ab == before.pet[1].ab, "the same first row, its ability from the data")
	eq(now_.petName, before.petName, "the pet's name as it was")
	MOCK.pet = petWas
	ns:Update(); flush()
	eq(#R.Items("levelup"), 1)
	LU.Hide()
	-- the chat line instead of the card: kept the same way
	slash("levelchat on")
	MOCK.Fire("PLAYER_LEVEL_UP", 40); flush()
	eq(#R.Items("levelup"), 2, "the chat line is kept")
	slash("levelchat off")
	MOCK.pet, MOCK.playerLevel, MOCK.hunterKnows = saved.pet, saved.level, saved.knows
	ns.cdb.pets["Shadowclaw|2"], ns.cdb.alerted["Shadowclaw|2"], ns.cdb.unseen["Shadowclaw|2"], ns.cdb.lagNoted["Shadowclaw|2"] = nil, nil, nil, nil
	ns:Update(); flush()
end)

step("recent page: high in the sidebar, cards with buttons, chips, the count, Clear", function()
	-- a beast with spots, a level-up, a pet line
	R.Clear()
	R.Add("levelup", "Level 40! Claw 6 for Shadowclaw", { level = 40 })
	R.Add("pet", "Shadowclaw: Bite 7 opens", { pet = "Shadowclaw" })
	R.Add("beast", "Greater Tarantula (Spider, level 19-20) is near.", { npc = 505 })
	eq(R.Unread(), 3)
	if ns.app:IsShown() then ns.app:Close() end
	slash("")
	ns.app:ShowSection("pet")
	local nav = ns.app.window.navButtons
	check(nav.recent, "a sidebar entry")
	-- near the top: right after Your pet
	eq(ns.app.order[1], "pet"); eq(ns.app.order[2], "recent")
	check(nav.recent.count and nav.recent.count:IsShown(), "the count shows")
	eq(nav.recent.count.text:GetText(), "3")
	-- /epets recent: the page, and the count goes
	slash("recent")
	eq(ns.app.current, "recent")
	eq(R.Unread(), 0, "seen")
	check(not nav.recent.count:IsShown(), "no count once seen")
	-- a new message while you look at it: not unread
	R.Add("pet", "while looking", { pet = "Shadowclaw" })
	eq(R.Unread(), 0, "seen at once")
	R.List()[#R.List()] = nil
	ns.app:Refresh()
	local list = R.list
	eq(list.shownCount, 3, "three cards")
	local rows = list.rows
	check(strip(rows[1].title:GetText()):find("Greater Tarantula", 1, true), "newest first")
	check(strip(rows[1].sub:GetText()):find("just now", 1, true) and strip(rows[1].sub:GetText()):find("Beast nearby", 1, true), strip(rows[1].sub:GetText()))
	-- buttons by kind: beast Waypoint + Open beast; pet: Your pet; level-up: Show card
	local function shown(r)
		local t = {}
		for _, b in ipairs(r.buttons) do if b:IsShown() then t[#t + 1] = strip(b:GetText()) end end
		return table.concat(t, ",")
	end
	eq(shown(rows[1]), "Waypoint,Open beast")
	eq(shown(rows[2]), "Your pet")
	eq(shown(rows[3]), "Show card")
	-- Waypoint: set again, said on the page (no chat line)
	MOCK.waypoint = nil
	local before = #MOCK.log
	rows[1].buttons[2].__scripts.OnClick(rows[1].buttons[2])
	check(MOCK.waypoint and MOCK.waypoint.uiMapID == 1433, "waypoint set again")
	eq(#MOCK.log, before, "no chat line")
	check(R.note and R.note.text:find("Waypoint", 1, true), "the page says so")
	-- Open beast
	rows[1].buttons[3].__scripts.OnClick(rows[1].buttons[3])
	eq(ns.app.current, "beast"); eq(ns.Browser.current.id, 505)
	slash("recent")
	-- Show card
	LU.Hide()
	rows[3].buttons[1].__scripts.OnClick(rows[3].buttons[1])
	check(LU.frame:IsShown() and LU.frame.content.level == 40, "Show card")
	check(ns.app:IsShown(), "the window stays open")
	LU.Hide()
	-- Your pet
	rows[2].buttons[4].__scripts.OnClick(rows[2].buttons[4])
	eq(ns.app.current, "pet")
	slash("recent")
	-- the chips
	local chips = R.chips.chips
	eq(#chips, 4)
	check(strip(chips[1].text:GetText()):find("^All"), "All first")
	chips[3].__scripts.OnClick(chips[3]) -- Beasts nearby
	eq(R.filter, "beast")
	eq(list.shownCount, 1, "one beast")
	chips[2].__scripts.OnClick(chips[2])
	eq(list.shownCount, 1, "one level-up")
	chips[4].__scripts.OnClick(chips[4])
	eq(list.shownCount, 1, "one pet line")
	chips[1].__scripts.OnClick(chips[1])
	eq(list.shownCount, 3)
	-- Clear: plain, asks first
	local clear = R.chips.clear
	clear.__scripts.OnClick(clear)
	eq(#R.List(), 3, "the first click only asks")
	clear.__scripts.OnClick(clear)
	eq(#R.List(), 0, "cleared")
	eq(list.shownCount, 0)
	-- the settings search finds the page
	for _, w in ipairs({ "recent", "missed", "messages", "history" }) do
		check(#ns.app:Search(w) > 0, "the search finds " .. w)
	end
	ns.app:Search("")
	ns.app:Close()
end)

step("recent: right-click on the bar plugin and the minimap button; the command's aliases", function()
	local LDB = LibStub("LibDataBroker-1.1")
	local obj = LDB:GetDataObjectByName("EverlookPets")
	check(obj, "the plugin")
	if ns.app:IsShown() then ns.app:Close() end
	obj.OnClick(nil, "RightButton")
	check(ns.app:IsShown() and ns.app.current == "recent", "right-click: Recent")
	ns.app:Close()
	obj.OnClick(nil, "LeftButton")
	check(ns.app:IsShown() and ns.app.current ~= "recent" or ns.app:IsShown(), "left-click: the window")
	ns.app:Close()
	local b = _G.EverlookPetsMinimapButton
	if b then
		b.__scripts.OnClick(b, "RightButton")
		check(ns.app:IsShown() and ns.app.current == "recent", "minimap right-click: Recent")
		ns.app:Close()
	end
	slash("missed")
	check(ns.app:IsShown() and ns.app.current == "recent", "/epets missed")
	ns.app:Close()
	mark = #MOCK.log
	slash("help")
	check(has(logSince(mark), "/epets recent"), "help lists it")
end)

step("after everything: still no reads of missing globals, no stray writes", function()
	for k in pairs(missingReads) do error("read missing global " .. k) end
	for k in pairs(globalWrites) do check(ALLOWED[k], "wrote global " .. k) end
end)

print(("%d passed, %d failed"):format(passes, #failures))
return #failures
