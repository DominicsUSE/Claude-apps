-- The far country runs on underneath the near one. Nowhere may its coarse tiles show above the
-- road, on any preset, nor inside a tunnel, where no land hides them, and hardly beside it.   lune run tests/farland
local process = require("@lune/process")
local Mock = require("./mock")
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
Mock.mount(Mock.service("StarterPlayer"), Mock.ROOT .. "/src/client", "Client")
local S = Mock.environment("server")
local fails = 0
require("@lune/task").spawn(function()
	local Courses, Realm, Track = S.require(shared.Courses), S.require(shared.Realm), S.require(shared.Track)
	Realm.load()
	local course = Courses.get("Alpine")
	local lanes = Realm.lanes(course)
	local Land = S.require(shared.Land)
	local ground = Land.forCourse(course, Land.Styles.Alpine)
	for _, step in { 32, 64, 128 } do
		local memo, heights = {}, {}
		local function corner(i, j)
			local k = i * 65536 + j
			memo[k] = memo[k] or Realm.far(Realm.low.X + i * step, Realm.low.Z + j * step, step, lanes, ground, heights)
			return memo[k]
		end
		local function sheet(p) -- the height of the squares, each cut in two as Country cuts them
			local u, w = (p.X - Realm.low.X) / step, (p.Z - Realm.low.Z) / step
			local a, b = math.floor(u), math.floor(w)
			local fx, fz = u - a, w - b
			return if fz >= fx then corner(a, b) * (1 - fz) + corner(a, b + 1) * (fz - fx) + corner(a + 1, b + 1) * fx else corner(a, b) * (1 - fx) + corner(a + 1, b) * (fx - fz) + corner(a + 1, b + 1) * fz
		end
		local worst, count, from, to = -math.huge, 0, math.huge, 0
		local paths = { course.main }
		for _, b in course.branches do table.insert(paths, b) end
		for n, path in paths do
			for i = 1, #path.P do
				for lat = -30, 30, 3 do
					local p = path.P[i] + path.R[i] * lat
					local over = sheet(p) - p.Y
					if over > worst then worst = over end
					if over > -5 then count += 1 if n == 1 then from, to = math.min(from, (i - 1) * 4), math.max(to, (i - 1) * 4) end end
				end
			end
		end
		-- Beside the road it may show in a spot here and there, where the ground folds within a square.
		local n, up = 0, 0
		for i = 3, course.n - 60, if step == 32 then 13 else 7 do
			for side = -1, 1, 2 do
				for d = 40, 220, 45 do
					local p = course.main.P[i] + course.main.R[i] * (side * d)
					local g, e = ground(p.X, p.Z)
					if e > 20 and e < 230 then
						n += 1
						if sheet(p) > g then up += 1 end
					end
				end
			end
		end
		if count > 0 or up > n * 0.01 then fails += 1 end
		print(string.format("  %s  of the land beside the road %.2f%% is covered by them", if up <= n * 0.01 then "ok   " else "FAIL ", up / n * 100))
		print(string.format("  %s  squares of %d studs stay %.1f studs under the road at least; %d places too high%s", if count == 0 then "ok   " else "FAIL ", step, -worst, count, if count > 0 and to > 0 then string.format(", s %d to %d", from, to) else ""))
	end
end)
Mock.run(30, 1 / 20)
for _, e in Mock.errors do print("ERROR " .. tostring(e)) fails += 1 end
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
