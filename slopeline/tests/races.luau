-- Things that go wrong only when two events overlap: saving while leaving,
-- leaving while starting, somebody readying up while you shop.
local process = require("@lune/process")
local G = require("./session")
local Mock = G.Mock
local fails = 0
local function check(ok, msg)
	if not ok then fails += 1 end
	print((if ok then "  ok    " else "  FAIL  ") .. msg)
	for _, e in Mock.errors do print("  ERROR " .. tostring(e)) fails += 1 end
	table.clear(Mock.errors)
end
local RS = Mock.service("ReplicatedStorage")
G.waitFor("built", function() return RS:GetAttribute("Ready_Neon") end, 200)
local Profiles = G.server.require(G.serverScript.Profiles)
local Sessions = G.server.require(G.serverScript.Sessions)
local Config = G.server.require(G.shared.Config)
local function saved(id)
	for _, store in Mock.stores do
		for key, value in store do
			if type(value) == "table" and value.bolts and tostring(key):find(tostring(id), 1, true) then return value end
		end
	end
	return nil
end
local a, b, c = G.join("Ada", 101), G.join("Bo", 202), G.join("Cy", 303)
G.waitFor("menu", function() return G.button(a, "PLAY") and G.button(b, "PLAY") and G.button(c, "PLAY") end, 30)
local function st(x) return x.mod("State") end
local function ride(x) return x.mod("Ride") end
local function router(x) return x.mod("UI/Router") end

-- Shopping in a lobby
a.nav("play", "Neon", "Race")
b.nav("play", "Neon", "Race")
Mock.run(0.5, 1 / 30)
check(not a.player.Character.HumanoidRootPart.Anchored and st(a).scene == "walk", "the lobby leaves you free to walk")
a.nav("home")
G.click(a, "CHARACTER")
c.nav("play", "Neon", "Race")
G.click(b, "Go now")
check(router(a).name == "Character", "someone else getting ready does not close the page you are on")
a.nav("walk")
Mock.run(0.3, 1 / 30)
st(a).fire("LobbyKey", true)
Mock.run(0.3, 1 / 30)
check(Sessions.of(a.player).ready, "the gamepad button readies you up")
if not Sessions.of(a.player).ready then G.call(a.ask, "Ready") end
G.call(c.ask, "Ready")

-- Leave crossing with the start
G.waitFor("start", function() return Sessions.of(a.player).session.state == "countdown" end, 10)
G.call(a.ask, "Leave")
Mock.run(2, 1 / 30)
check(not ride(a).active and st(a).scene ~= "ride", "leaving as the race starts does not strand you on a ride")
G.call(c.ask, "Leave")
G.waitFor("live", function() return ride(b).phase == "live" end, 15)
Mock.run(0.3, 1 / 30)
check(Sessions.of(b.player).session.field == 1 and G.says(b, "of 1 "), "riders who left in the countdown are not counted")

-- Leave when the server thinks you are home already
a.nav("walk")
a.nav("leave")
Mock.run(1.5, 1 / 30)
local function dark()
	local sheet = a.player.PlayerGui.Curtain:FindFirstChild("Sheet", true)
	return sheet ~= nil and math.abs(sheet.Position.X.Scale) < 0.9
end
check(G.button(a, "Menu") ~= nil and not dark(), "leaving nothing still lifts the curtain")

-- The summit has left the device of whoever rode far from it
Mock.streamTime = 2
a.nav("play", "Neon", "Free")
G.waitFor("riding", function() return ride(a).phase == "live" end, 15)
a.nav("leave")
Mock.run(1.5, 1 / 30)
local shut = dark()
Mock.run(1.5, 1 / 30)
check(shut and not dark() and G.button(a, "PLAY") ~= nil, "the curtain stays down until the summit has streamed in")
a.nav("play", "Neon", "Free")
G.waitFor("riding", function() return ride(a).phase == "live" end, 15)
a.nav("play", "Neon", "Race")
Mock.run(1.5, 1 / 30)
shut = dark()
Mock.run(1.5, 1 / 30)
check(shut and not dark() and st(a).scene == "walk", "and so it does for whoever races again from the hill")
Mock.streamTime = 30
a.nav("leave")
Mock.run(6, 1 / 30)
check(not dark(), "but not for ever")
Mock.streamTime = nil

-- An impossible time earns nothing
local s = Sessions.of(b.player)
local data = Profiles.get(b.player).data
local bolts, best = data.bolts, data.best.Neon
s.session.mode = "Race"
s.ms = 20000
G.call(b.ask, "Leave")
check(data.best.Neon == best and data.bolts - bolts < 40, "a run faster than the speed cap sets no time")

-- Saves
Mock.storeDelay = 3
data = Profiles.get(a.player).data
data.bolts = 777
Mock.storeDelay = 0.05
Mock.removePlayer(b.player)
Mock.removePlayer(c.player)
Mock.run(2, 1 / 30)
Mock.storeDelay = 3
Mock.removePlayer(a.player)
Mock.run(0.5, 1 / 30)
local closed = false
Mock.spawn(function() Mock.onClose() closed = true end)
Mock.run(1, 1 / 30)
check(not closed, "shutdown waits for the save of someone who just left")
G.waitFor("closed", function() return closed end, 20)
check(closed and saved(101).bolts == 777 and saved(101).lock == nil, "and it lands, unlocked")

-- Rejoin the same server while the old save is being retried
Mock.storeDelay = 0.05
a = G.join("Ada", 101)
G.waitFor("again", function() return Profiles.get(a.player) end, 20)
Profiles.get(a.player).data.bolts = 888
Mock.storeFail = true
Mock.removePlayer(a.player)
Mock.run(0.2, 1 / 30)
Mock.storeFail = false
a = G.join("Ada", 101)
G.waitFor("third", function() return Profiles.get(a.player) end, 30)
check(Profiles.get(a.player) and Profiles.get(a.player).data.bolts == 888, "rejoining at once loads the newest save")

-- Another server took over and let go
Mock.storeDelay = 0.05
local row = saved(101)
row.lock, row.bolts = nil, 999
Mock.run(Config.Data and Config.Data.AutosaveSeconds * 2 or 200, 1 / 5)
check(saved(101).bolts == 999 and Profiles.get(a.player).notice ~= nil, "a save another server moved on is not overwritten")
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
