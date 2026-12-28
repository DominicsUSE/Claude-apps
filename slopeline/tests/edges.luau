-- The awkward moments: leaving during the countdown, dying mid-run, watching
-- someone who then quits, changing course from results, racing alone.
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
local a, b, c = G.join("Ada", 101), G.join("Bo", 202), G.join("Cy", 303)
G.waitFor("menu", function() return G.button(a, "PLAY") and G.button(b, "PLAY") and G.button(c, "PLAY") end, 30)
check(true, "three clients are in")
local function st(x) return x.mod("State") end
local function ride(x) return x.mod("Ride") end

for _, x in { a, b, c } do x.nav("play", "Neon", "Race") end
for _, x in { a, b, c } do G.click(x, "Go now") end
check(G.waitFor("grid", function() return st(a).scene == "ride" and st(b).scene == "ride" and st(c).scene == "ride" end, 20), "all three on the grid")
G.call(b.mod("UI/Router").nav.leave)
Mock.run(2, 1 / 30)
check(st(b).scene == "menu" and not ride(b).active and G.button(b, "PLAY") ~= nil, "leaving in the countdown goes home")
G.autopilot(a, { lat = -5 })
G.autopilot(c, { lat = 5 })
check(G.waitFor("live", function() return ride(a).phase == "live" end, 12), "the others still start")
b.nav("play", "Neon", "Free")
G.autopilot(b, {})
check(G.waitFor("free", function() return ride(b).phase == "live" end, 15), "the one who left can start another run at once")
check(ride(b).st.course.id == "Neon" and st(b).run.mode == "Free", "and it is the run they picked")

Mock.run(5, 1 / 60)
local s = ride(a).st.s
Mock.signalOf(a.player.Character.Humanoid, "Died"):Fire()
Mock.run(4, 1 / 60)
check(ride(a).active and ride(a).st.s > s - 1500 and a.player.Character:GetAttribute("Riding") == true and a.player.Character:FindFirstChild("Board") ~= nil, "dying mid-run puts you back on the board")
local before = ride(a).st.s
Mock.run(3, 1 / 60)
check(ride(a).st.s > before + 30 and not a.player.Character.HumanoidRootPart.Anchored, "and you can keep riding")

-- b quits from the pause screen while moving
st(b).fire("Pause")
Mock.run(0.3, 1 / 30)
G.click(b, "Return to lobby")
check(ride(b).active, "one stray press on the way out does nothing")
G.click(b, "Leave this run?")
Mock.run(2, 1 / 30)
check(st(b).scene == "menu" and not b.player.Character:GetAttribute("Riding"), "quitting from pause goes home, off the board")

-- c dawdles so a finishes first and watches
G.autopilot(c, { idle = true })
check(G.waitFor("a home", function() return st(a).scene == "results" end, 200), "first rider gets results while the other rides")
Mock.run(1, 1 / 30)
check(G.says(a, "1ST PLACE") and G.button(a, "Watch riders") == nil, "the winner gets a moment before the numbers")
G.click(a, "See results")
G.click(a, "Watch riders")
Mock.run(0.6, 1 / 30)
check(st(a).scene == "watch" and a.mod("CameraRig").watching == c.player and G.says(a, "Cy"), "watching the rider still on the road")
Mock.removePlayer(c.player)
Mock.run(4, 1 / 30)
check(st(a).scene ~= "watch" and a.mod("UI/Router").name == "Results", "when they quit, back to results")
G.click(a, "Change course")
Mock.run(0.5, 1 / 30)
check(a.mod("UI/Router").name == "Play", "change course opens the picker")
G.call(a.mod("UI/Router").back)
Mock.run(0.4, 1 / 30)
check(a.mod("UI/Router").name == "Results", "backing out returns to results")
a.nav("play", "Alpine", "Race")
Mock.run(1, 1 / 30)
G.click(a, "Go now")
check(G.waitFor("alone", function() return ride(a).phase == "live" end, 25), "a race with one rider still starts")
check(ride(a).st.course.id == "Alpine", "on the new course")
local ok, limit = G.waitFor("cooldown", function() return Mock.workspaceNow() > ride(a).cooldown end, 10)
Mock.run(3, 1 / 60)
st(a).fire("Reset")
Mock.run(1, 1 / 60)
check(ride(a).active and ride(a).st.vel.Magnitude > 5, "reset puts you back on the road moving")
b.nav("play", "Coastal", "Race")
b.nav("play", "Neon", "Race")
Mock.run(1, 1 / 30)
check(G.says(b, "Neon Downtown race") and not G.says(b, "Coastal Drop race"), "picking a second race moves you to it")
G.click(b, "Leave")
Mock.run(1.5, 1 / 30)
check(not G.says(b, "Neon Downtown race") and (st(b).scene == "menu" or st(b).scene == "walk"), "leaving a lobby clears it")
for _, w in Mock.warnings do print("  warn: " .. w) end
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
