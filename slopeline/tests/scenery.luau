-- The world round the road: every section of a course is there, the weathers differ, the
-- mountains grow, cabins and trains move, people gather at the finish, and the menu's
-- terrace is solid with nothing between the rider and the camera.
local process = require("@lune/process")
local G = require("./session")
local Mock = G.Mock
Mock.meshApi = process.args[2] ~= "off" -- the owner has let the game make meshes
local fails = 0
local function check(ok, msg)
	if not ok then fails += 1 end
	print((if ok then "  ok    " else "  FAIL  ") .. msg)
	for _, e in Mock.errors do print("  ERROR " .. tostring(e)) fails += 1 end
	table.clear(Mock.errors)
end
local id = process.args[1] or "Alpine"
local RS, WS = Mock.service("ReplicatedStorage"), Mock.service("Workspace")
G.waitFor("built", function() return RS:GetAttribute("Ready_" .. id) end, 200)
local a = G.join("Ada", 101)
G.waitFor("menu", function() return G.button(a, "Drop in") end, 30)
local State, Ride, Mood = a.mod("State"), a.mod("Ride"), a.mod("Mood")
local Life = a.mod("Life")
local Places, Weather, Track = a.C.require(G.shared.Places), a.C.require(G.shared.Weather), a.C.require(G.shared.Track)
local course = a.C.require(G.shared.Courses).get(id)
local V3 = a.C.env.Vector3
State.set("graphics", 4)

-- The terrace: ground under the feet, and nothing in the way of the camera.
local s = Places.Showroom
local floor, blocked = nil, {}
local function within(p, at)
	local o = p.CFrame:PointToObjectSpace(at)
	return math.abs(o.X) < p.Size.X / 2 and math.abs(o.Y) < p.Size.Y / 2 and math.abs(o.Z) < p.Size.Z / 2
end
local near = {}
for _, p in WS:GetDescendants() do
	-- A square of the far land has a box far larger than itself; tests/summit sees to it that it stays below.
	if p:IsA("BasePart") and p.Name ~= "Land" and p.Position and p.Transparency < 1 and (p.Position - s.Position).Magnitude < 40 + p.Size.Magnitude / 2 then table.insert(near, p) end
end
for _, p in near do
	if p.CanCollide and within(p, (s * a.C.env.CFrame.new(0, -0.1, 0)).Position) then floor = p end
	for out = 0, 15 do
		for _, x in { -2, 0, 2 } do
			for _, y in { 1, 3, 5.5 } do
				if within(p, (s * a.C.env.CFrame.new(x * (0.4 + out / 15), y, -out)).Position) and (p.Position - s.Position).Magnitude > 0.5 then
					blocked[p] = `{p.Name} {p.Parent.Name} at {out}`
				end
			end
		end
	end
end
check(floor, "a solid floor under the menu's rider")
local why = {}
for p, t in blocked do if not p:IsDescendantOf(a.mod("Showroom").folder or a.script) and not tostring(p:GetFullName()):find("Showroom") then table.insert(why, t) end end
check(#why == 0, `clear between rider and camera {table.concat(why, ", ")}`)
Mock.run(8, 1 / 20)
local land = 0
for _, p in WS.SlopelineSummit:GetChildren() do if p.Name == "Land" then land += 1 end end
if Mock.meshApi then
	check(land > 60 and WS.SlopelineSummit:GetAttribute("Stage") ~= "wedges", `{land} pieces of country stand round the village`)
else
	check(land > 300, `{land} plain wedges stand in for the country`)
end
check(Life.moving > 0, `{Life.moving} cabins on the village line`)

-- The sections.
local have = {}
for _, z in course.zones do have[z.kind] = (have[z.kind] or 0) + 1 end
local text = {}
for k, n in have do table.insert(text, `{k} {n}`) end
table.sort(text)
print("  zones: " .. table.concat(text, ", "))
for _, kind in if id == "Neon" then { "tunnel" } else { "town", "forest", "switchback", "tunnel", "vista" } do
	check(have[kind], "has a section: " .. kind)
end
local root = nil
for _, m in WS:GetDescendants() do if m.Name == id and m:FindFirstChild("Scenery", true) then root = m break end end
if root then print("  under " .. root:GetFullName()) end

State.set("graphics", 4)
a.nav("play", id, "Free")
G.autopilot(a, {})
check(G.waitFor("live", function() return Ride.phase == "live" end, 30), "riding")

-- Every weather looks its own way and none of them hides the road or burns the snow.
local Lighting = Mock.service("Lighting")
local air = Lighting:FindFirstChildOfClass("Atmosphere")
local seen = {}
local held = State.run and State.run.weather
for _, kind in Weather.Kinds do
	State.run.weather = if kind.id == "Live" then nil else kind.id
	Mood.set(id)
	Mock.run(1.2, 1 / 20)
	local look = string.format("clock %.1f light %.2f exposure %.2f air %.2f haze %.2f", Lighting.ClockTime, Lighting.Brightness, Lighting.ExposureCompensation, air.Density, air.Haze)
	print(string.format("    %-10s %s", kind.id, look))
	if kind.id ~= "Live" then check(not seen[look], kind.name .. " looks like no other") end
	seen[look] = true
	check(air.Density <= 0.62, "the road can still be read")
	check(Lighting.Brightness * 2 ^ Lighting.ExposureCompensation < (if id == "Neon" then 4.6 else 4.2), "nothing burnt out")
end
State.run.weather = held
Mood.set(id)

-- To the finish: people come when you are near, and are put away behind you.
local function go(to)
	local st = Ride.st
	local cf = Track.point(course.main, to, 0, 3)
	st.path, st.s, st.i, st.pos = course.main, to, (Track.split(course.main, to)), cf.Position
	st.vel, st.yaw = cf.LookVector * 20, math.atan2(cf.LookVector.X, -cf.LookVector.Z)
	a.mod("CameraRig").snap()
end
check(Life.fans == 0, "nobody dressed for the finish while you are at the top")
go(course.finishS - 90)
Mock.run(1.5, 1 / 30)
check(Life.fans >= 6, `{Life.fans} people at the finish`)
a.nav("leave")
Mock.run(4, 1 / 20)
check(Life.fans == 0, "and gone again")
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
