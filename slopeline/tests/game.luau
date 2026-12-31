-- Two real clients against the real server: menu, lobby, race, results,
-- wardrobe, goals, settings, quitting mid-run, and a save that never loads.
local process = require("@lune/process")
local G = require("./session")
local Mock = G.Mock
local fails = 0
local function check(ok, msg)
	if not ok then fails += 1 end
	print((if ok then "  ok    " else "  FAIL  ") .. msg)
end
local function errors(where)
	for _, e in Mock.errors do print("  ERROR in " .. where .. ": " .. tostring(e)) fails += 1 end
	table.clear(Mock.errors)
	for _, w in Mock.warnings do print("  warn: " .. w) end
	table.clear(Mock.warnings)
end
local RS = Mock.service("ReplicatedStorage")

local ok, t = G.waitFor("boot", function() return RS:GetAttribute("Boot") == "Ready" or #Mock.errors > 0 end, 60)
check(ok and #Mock.errors == 0, "summit is ready")
errors("boot")
local a = G.join("Ada", 101)
local b = G.join("Bo", 202)
check(G.waitFor("menu", function() return G.button(a, "PLAY") ~= nil and G.button(b, "PLAY") ~= nil or #Mock.errors > 0 end, 20), "both clients reach the menu")
errors("client start")
check(G.waitFor("courses", function() return RS:GetAttribute("Ready_Neon") end, 200), "all three courses are built")
errors("course build")

-- What can be seen from far along the pass is always loaded for those riding there, and for nobody at the summit.
local function sights(who)
	local n, all = 0, 0
	for _, m in Mock.service("Workspace").World.Alpine:GetDescendants() do
		local mode = if m:IsA("Model") and m.ModelStreamingMode then m.ModelStreamingMode.Name else ""
		if mode:find("Persistent") then
			all += 1
			if mode == "Persistent" or table.find(m:GetPersistentPlayers(), who.player) then n += 1 end
		end
	end
	return n, all
end
check(sights(a) == 0 and select(2, sights(a)) > 20, `{sights(a)} of the pass's {select(2, sights(a))} far sights are loaded at the summit`)

G.autopilot(a, { tricks = true, lat = -6 })
G.autopilot(b, { lat = 8 })
G.click(a, "PLAY")
check(G.button(a, "Find a race") ~= nil and G.button(a, "CourseNeon") ~= nil, "the play page opens")
errors("play page")
local course = process.args[1] or "Neon"
a.nav("play", course, "Race")
b.nav("play", course, "Race")
Mock.run(1.5, 1 / 30)
check(G.says(a, course) and G.button(a, "Go now") ~= nil, "lobby shows the race")
G.click(a, "Go now")
G.click(b, "Go now")
errors("lobby")
check(G.waitFor("start", function() return a.mod("State").scene == "ride" end, 20), "race starts early when all are ready")
check(G.waitFor("live", function() return a.mod("Ride").phase == "live" end, 12), "countdown ends")
errors("start")
if course == "Alpine" then
	check(sights(a) == select(2, sights(a)) and sights(b) == sights(a), "and all of them on the pass")
end
local started = Mock.clock
Mock.run(6, 1 / 60)
errors("first seconds")
a.mod("State").fire("Pause")
Mock.run(0.4, 1 / 60)
check(G.says(a, "The clock is still running."), "pause says the race goes on")
G.click(a, "Resume")
check(a.mod("Ride").phase == "live" and a.mod("Input").enabled, "resume gives control back")
errors("pause")
local done = G.waitFor("results", function() return (a.mod("State").scene == "results" and b.mod("State").scene == "results") or #Mock.errors > 0 end, 320)
errors("race")
check(done, "both riders reach results")
local ra, rb = a.mod("State"), b.mod("State")
print("  profile", a.name, ra.profile.bolts, "bolts", ra.profile.xp, "xp best", ra.profile.best[course], "|", b.name, rb.profile.bolts, rb.profile.best[course])
check(ra.profile.best[course] and math.abs(ra.profile.best[course] / 1000 - 100) < 60, "server recorded a sane time")
check(ra.profile.bolts > 0, "bolts were paid")
Mock.run(6, 1 / 30)
check(G.button(b, "Race again") ~= nil and G.button(a, "Race again") ~= nil, "results offer another race")
errors("results")
G.click(a, "Back to lobby")
Mock.run(2, 1 / 30)
check(ra.scene == "menu" and G.button(a, "PLAY") ~= nil and sights(a) == 0, "back at the menu, with none of the pass's sights loaded")
errors("leave")
for button, s in { CHARACTER = "Character", SKATEBOARD = "Skateboard", COURSES = "Courses", SHOP = "Shop", Goals = "Goals", Times = "Times", SETTINGS = "Settings" } do
	-- The race may have left something to claim, which the button counts
	for n = 1, 4 do if not G.button(a, button) and G.button(a, `{button} ({n})`) then button = `{button} ({n})` end end
	G.click(a, button)
	Mock.run(1, 1 / 30)
	errors(s)
	check(a.mod("UI/Router").name == s, s .. " opens")
	G.call(a.mod("UI/Router").back)
	Mock.run(0.5, 1 / 30)
end
errors("screens")

-- Buying: server prices, server balance.
local Profiles = G.server.require(G.serverScript.Profiles)
local data = Profiles.get(a.player).data
local Catalog = G.server.require(G.shared.Catalog)
local cheap
for _, i in Catalog.BySlot.Deck do if i.price > 0 and i.level <= 1 and (not cheap or i.price < cheap.price) then cheap = i end end
data.bolts = cheap.price
local good = a.ask("Buy", { id = cheap.id })
check(good and data.bolts == 0 and data.owned[cheap.id], "buying takes the exact price")
good = a.ask("Buy", { id = cheap.id })
check(not good and data.bolts == 0, "buying twice is refused")
local dear
for _, i in Catalog.BySlot.Board do if i.price > 0 then dear = i end end
check(not a.ask("Buy", { id = dear.id }), "cannot buy without bolts")
check(not a.ask("Equip", { id = dear.id }), "cannot wear what you do not own")

-- Nonsense from a tampered client
for _, junk in { { "Join", 5 }, { "Join", { course = "Moon", mode = "Race" } }, { "Join", { course = "Neon", mode = {} } }, { "Join", { course = "Neon", mode = "Race", weather = {} } }, { "Wear", { id = {} } }, { "Dye", { id = 4 } }, { "Trick", { ids = "x" } }, { "Trick", { ids = { "Kickflip" }, clean = true } }, { "Settings", { sensitivity = 0 / 0, hudScale = 1e9, bolts = 99 } }, { "Claim", { id = "nope" } }, { "Watch", { id = {} } }, { "Buy", nil }, { "Nope", {} }, { 7, 7 }, { "Times", { course = {} } } } do
	local fine = pcall(a.ask, junk[1], junk[2])
	Mock.run(0.4, 1 / 30)
	check(fine, "junk request handled: " .. tostring(junk[1]))
end
check(data.settings.hudScale <= 1.3 and data.settings.sensitivity == data.settings.sensitivity and data.bolts == 0, "junk settings are clamped")
errors("junk")

-- Teleporting down the mountain must not make a time.
a.nav("play", course, "Time")
check(G.waitFor("solo", function() return a.mod("Ride").phase == "live" end, 20), "time trial starts")
errors("time trial start")
local Courses = G.server.require(G.shared.Courses)
local c = Courses.get(course)
local best = data.best[course]
local Track = G.server.require(G.shared.Track)
a.mod("Ride").st = nil
a.mod("Ride").active = false
for k = 1, 60 do
	a.player.Character.HumanoidRootPart.CFrame = Track.point(c.main, c.startS + (c.finishS + 30 - c.startS) * k / 60, 0) * Mock.CFrame.new(0, 4, 0)
	Mock.run(0.1, 1 / 30)
end
check(data.best[course] == best and a.mod("State").scene ~= "results", "teleporting does not finish the run")
errors("teleport")
Mock.removePlayer(a.player)
Mock.run(3, 1 / 30)
errors("disconnect mid-run")

Mock.storeFail = true
local z = G.join("Cy", 303)
check(G.waitFor("menu", function() return G.button(z, "PLAY") ~= nil end, 60), "menu still opens when saves are down")
check(z.mod("State").profile and z.mod("State").profile.notice ~= nil, "and it says progress will not be kept")
errors("save outage")
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
