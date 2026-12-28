-- The roadside planting: on the ground, off the road, the same every time, and
-- recycled rather than rebuilt.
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
local id = process.args[1] or "Alpine"
local RS = Mock.service("ReplicatedStorage")
G.waitFor("built", function() return RS:GetAttribute("Ready_" .. id) end, 200)
local a = G.join("Ada", 101)
G.waitFor("menu", function() return G.button(a, "Drop in") end, 30)
local Ride, State = a.mod("Ride"), a.mod("State")
local Track = a.C.require(G.shared.Track)
local Land = a.C.require(G.shared.Land)
local course = a.C.require(G.shared.Courses).get(id)
local style = Land.Styles[course.def.theme]
local ground = style and Land.forCourse(course, style)
local folder = Mock.service("Workspace").SlopelineScatter
local function standing()
	local out = {}
	for _, p in folder:GetChildren() do if p.Position.Y < 10000 then table.insert(out, p) end end
	return out
end
local function print1(list)
	local keys = {}
	for _, p in list do table.insert(keys, string.format("%s %.2f %.2f %.2f", p.Name, p.Position.X, p.Position.Y, p.Position.Z)) end
	table.sort(keys)
	return table.concat(keys, "|")
end

check(#folder:GetChildren() == 0, "nothing planted at the menu")
State.set("graphics", 3) -- on automatic the preset would follow this test's own frame rate
a.nav("play", id, "Free")
G.autopilot(a, {})
check(G.waitFor("live", function() return Ride.phase == "live" end, 20), "riding")
local first = standing()
print(string.format("  %d planted at the start", #first))
check(#first > 60, "the roadside is planted before the start")
local s0 = Ride.st.s
local start = print1(first)

local most, off, high, onRoad = 0, 0, 0, 0
for _ = 1, 12 do
	Mock.run(4, 1 / 30)
	local list = standing()
	most = math.max(most, #list)
	for _, p in list do
		if ground then
			local h, edge = ground(p.Position.X, p.Position.Z)
			if math.abs(p.Position.Y - h) > 3.5 then high += 1 end
			if edge < 4 then onRoad += 1 end
		else
			for _, path in course.paths do
				for i = path.i0, path.i1, 2 do
					local d = p.Position - path.P[i]
					if math.abs(d:Dot(path.T[i])) < 6 and math.abs(d:Dot(path.R[i])) < path.half[i] + 1 and d:Dot(path.U[i]) > -2 and d:Dot(path.U[i]) < 14 then onRoad += 1 break end
				end
			end
		end
	end
end
local made = #folder:GetChildren()
print(string.format("  rode %d studs: %d parts exist, %d standing at most", Ride.st.s - s0, made, most))
check(onRoad == 0, "nothing stands on any road (" .. onRoad .. ")")
check(high == 0, "everything touches the ground (" .. high .. ")")
local kinds = {}
for _, p in folder:GetChildren() do
	local look = tostring(p.Size) .. p.Color:ToHex() .. p.Material.Name .. p.Shape.Name
	assert(not kinds[p.Name] or kinds[p.Name] == look) kinds[p.Name] = look
	if p.CanCollide or p.CanQuery or p.CanTouch or p.CastShadow or not p.Anchored then fails += 1 end
end
check(true, "every copy of a kind is identical")

State.set("scenery", false)
Mock.run(0.5, 1 / 30)
check(#standing() == 0, "the setting clears it")
State.set("scenery", true)
Mock.run(1.5, 1 / 30)
check(#standing() > 60, "and brings it back")
G.call(a.mod("UI/Router").nav.leave)
Mock.run(2, 1 / 30)
check(#standing() == 0, "nothing left behind at the summit")
a.nav("play", id, "Free")
G.waitFor("again", function() return Ride.phase == "live" end, 20)
check(print1(standing()) == start, "the same place grows the same way twice")
Mock.run(48, 1 / 30)
check(#folder:GetChildren() <= made * 1.05, "a second run makes next to nothing new (" .. #folder:GetChildren() .. ")")
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
