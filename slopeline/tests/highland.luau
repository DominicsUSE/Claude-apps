-- The big land beyond the roadside, as the server lays it: no slits one could look into, no step
-- where it meets the roadside, nothing over a road, and lakes that lie level.   lune run tests/highland
local process = require("@lune/process")
local Mock = require("./mock")
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local server = Mock.mount(Mock.service("ServerScriptService"), Mock.ROOT .. "/src/server", "Server")
local S = Mock.environment("server")
local fails = 0
local function check(ok, what) print((if ok then "  ok    " else "  FAIL  ") .. what) if not ok then fails += 1 end end
local tops, floors, wet, whose = {}, {}, {}, {} -- per column: top of the land, lowest solid cell under it, water over it, who laid it
local phase, finished = 1, false
Mock.onVoxels = function(region, mats, occs)
	local o = region.CFrame.Position - region.Size / 2
	for a = 1, 16 do for b = 1, 16 do
		local key = (o.X / 4 + a - 1) * 65536 + o.Z / 4 + b - 1
		for y = #mats[a], 1, -1 do
			local occ = occs[a][y][b]
			if occ > 0 and mats[a][y][b].Name == "Water" then wet[key] = math.max(wet[key] or -math.huge, o.Y + (y - 1 + occ) * 4) continue end
			if occ > 0 then
				local low = y
				while low > 1 and occs[a][low - 1][b] > 0 do low -= 1 end
				if not tops[key] then whose[key] = phase end
				if phase == 1 or whose[key] == 2 then tops[key], floors[key] = o.Y + (y - 1 + occ) * 4, o.Y + (low - 1) * 4 end
				break
			end
		end
	end end
end
Mock.environment("server").env.task.spawn(function()
	local Courses, Land, Realm = S.require(shared.Courses), S.require(shared.Land), S.require(shared.Realm)
	local course = Courses.get("Alpine")
	local style = Land.Styles.Alpine
	local ground, chunks = Land.forCourse(course, style)
	local t = os.clock()
	S.require(server.Terrain).fill(chunks, ground, Land.painter("Alpine", course.top, course.bottom), style.reach)
	print(string.format("  roadside laid in %.1fs", os.clock() - t))
	phase = 2
	t = os.clock()
	local High = S.require(server.Highlands)
	High.build(course, ground)
	local n = 0
	for _, w in whose do if w == 2 then n += 1 end end
	print(string.format("  %d squares, %d columns of high country laid in %.1fs", High.chunks, n, os.clock() - t))
	local slits, gap, where, steps, step, at = 0, 0, "", 0, 0, ""
	for key, top in tops do
		for _, way in { 65536, -65536, 1, -1 } do
			local beside = tops[key + way]
			if not beside then continue end
			local x, z = math.floor((key + 32768) / 65536), (key + 32768) % 65536 - 32768
			if floors[key] > beside + 0.5 and not (wet[key + way] and wet[key + way] > floors[key]) then
				if whose[key] == 2 or whose[key + way] == 2 then
					slits += 1
					if floors[key] - beside > gap then gap, where = floors[key] - beside, `{x * 4},{math.floor(beside)},{z * 4}` end
				end
			end
			if whose[key] ~= whose[key + way] and whose[key] == 1 then
				local a, b = ground(x * 4 + 2, z * 4 + 2), ground((x + (if math.abs(way) > 1 then math.sign(way) else 0)) * 4 + 2, (z + (if math.abs(way) == 1 then way else 0)) * 4 + 2)
				local more = math.abs((top - beside) - (a - b))
				if more > 6 then steps += 1 end
				if more > step then step, at = more, `{x * 4},{math.floor(top)},{z * 4}` end
			end
		end
	end
	check(slits == 0, string.format("open slits in the high country: %d (worst %.1f studs at %s)", slits, gap, where))
	check(steps == 0, string.format("steps where it meets the roadside: %d (worst %.1f studs at %s)", steps, step, at))
	local over, worst = 0, 0
	for _, path in course.paths do
		for i = path.i0, path.i1 do
			for f = -1.3, 1.3, 0.26 do
				local p = path.P[i] + path.R[i] * (f * path.half[i])
				local key = math.floor(p.X / 4) * 65536 + math.floor(p.Z / 4)
				if whose[key] == 2 and tops[key] > p.Y + 0.1 then over += 1 worst = math.max(worst, tops[key] - p.Y) end
			end
		end
	end
	check(over == 0, string.format("places where it lies over a road: %d (worst %.1f studs)", over, worst))
	local ripple, pools = 0, 0
	for key, y in wet do
		pools += 1
		for _, way in { 65536, 1 } do local b = wet[key + way] if b then ripple = math.max(ripple, math.abs(b - y)) end end
	end
	print(string.format("  %d columns of water, %.1f studs between neighbours at most", pools, ripple))
	-- What the world puts out there stands on it: every post reaches the ground.
	S.require(server.Terrain).fill = function() end
	local folder = S.require(server.CourseWorld).build(course, Mock.service("Workspace"))
	local posts, float, which, furthest = 0, 0, "", 0
	for _, p in folder:GetDescendants() do
		if not p:IsA("BasePart") then continue end
		local c, h = p.CFrame, p.Size / 2
		local up = math.abs(c.RightVector.Y) * h.X + math.abs(c.UpVector.Y) * h.Y + math.abs(c.LookVector.Y) * h.Z
		if up < 6 or up < p.Size.Magnitude * 0.45 then continue end -- whatever stands upright, whichever way its box is turned
		local at = p.Position
		local out = select(2, ground(at.X, at.Z))
		furthest = math.max(furthest, out)
		if out < Realm.EDGE then continue end
		posts += 1
		local gap = at.Y - up - Realm.lie(at.X, at.Z, ground)
		if gap > float then float, which = gap, `{p.Name} at {at.X // 1},{at.Y // 1},{at.Z // 1}` end
	end
	check(furthest > 100 and float < 1, string.format("the %d posts out there stand on it (worst %.1f studs above it %s); the furthest of all is %d studs from the road", posts, float, which, furthest))
	finished = true
end)
Mock.run(4000, 1 / 10)
check(finished, "the whole check ran")
for _, e in Mock.errors do check(false, e) end
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
