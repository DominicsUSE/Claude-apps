-- The country round the pass road as it is really made: how long it takes, and whether its trees stand
-- on something once the server's terrain, which reaches 1,536 studs, is out of sight.   lune run tests/pass [preset 2-5]
-- With `ride 15` somebody joins at the summit and is on the road 15 seconds later: they need land to look at by then.
-- With `bare` the owner has not allowed meshes: there are plain mountains all the same, and none come up through the ground.
local process = require("@lune/process")
local Mock = require("./mock")
local raw = Mock.raw
local level = tonumber(process.args[1]) or 2
Mock.meshApi = process.args[2] ~= "bare"
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local player = Mock.addPlayer("Ada", 101)
local client = Mock.mount(player.PlayerScripts, Mock.ROOT .. "/src/client", "Client")
local C = Mock.environment("client", player)
C.cache[shared.Net] = { Event = {}, Request = {} } -- nobody to talk to
local bare = process.args[2] == "bare"
local early = if process.args[2] == "ride" then tonumber(process.args[3]) or 15 else nil
local fails = 0
local function check(ok, what) print((if ok then "  ok    " else "  FAIL  ") .. what) if not ok then fails += 1 end end

-- The clock of the client runs on within a frame, so that whoever counts milliseconds gets to stop.
local now, wall = os.clock(), 0
C.env.os.clock = function() return Mock.clock + os.clock() - now end
local W = Mock.service("Workspace")
local points, lie = {}, nil
Mock.spawn(function()
	local State, Gfx, Country = C.require(client.State), C.require(client.Gfx), C.require(client.Country)
	State.scene = "menu"
	Gfx.level, Gfx.q, Gfx.ready = level, Gfx.Presets[level], true
	local real = State.setting -- the preset is one picked by hand
	State.setting = function(key) return if key == "graphics" then level else real(key) end
	Country.init()
	if early then
		C.env.task.wait(early)
		Country.show("Alpine")
		State.scene = "ride"
		return
	end
	Country.show("Alpine")
	local course = C.require(shared.Courses).get("Alpine")
	if bare then
		local Land, Realm = C.require(shared.Land), C.require(shared.Realm)
		Realm.load()
		local ground = Land.forCourse(course, Land.Styles.Alpine)
		lie = function(x, z) return Realm.lie(x, z, ground) end
	end
	for i = 1, course.n, 4 do table.insert(points, course.main.P[i]) end
end)
local function home() return W:FindFirstChild("SlopelineCountry") end
if bare then
	while wall < 120 and #Mock.errors == 0 and not (home() and home():GetAttribute("Stage") == "not allowed") do
		now = os.clock()
		Mock.step(1 / 60)
		wall += math.max(os.clock() - now, 1 / 60)
	end
	local n, seen, over, least, far = 0, 0, 0, math.huge, {}
	for _, p in home():GetChildren() do
		if p.Name ~= "Land" then continue end
		n += 1
		local h, V3 = p.Size / 2, C.env.Vector3
		local a, b, c = p.CFrame * V3.new(h.X, -h.Y, -h.Z), p.CFrame * V3.new(h.X, -h.Y, h.Z), p.CFrame * V3.new(h.X, h.Y, h.Z)
		local a2, b2, c2 = p.CFrame * V3.new(-h.X, -h.Y, -h.Z), p.CFrame * V3.new(-h.X, -h.Y, h.Z), p.CFrame * V3.new(-h.X, h.Y, h.Z)
		for u = 0, 8 do
			for v = 0, 8 - u do
				local at, under = (a * u + b * v + c * (8 - u - v)) / 8, (a2 * u + b2 * v + c2 * (8 - u - v)) / 8
				if under.Y > at.Y then at = under end
				local out = math.huge
				for k = 1, #points, 4 do out = math.min(out, (points[k].X - at.X) ^ 2 + (points[k].Z - at.Z) ^ 2) end
				if out < 980 ^ 2 then
					local room = lie(at.X, at.Z) - at.Y
					seen += 1
					least = math.min(least, room)
					if room < 1 then over += 1 end
				elseif out > 1100 ^ 2 then
					far[at.X // 512 * 64 + at.Z // 512] = true
				end
			end
		end
	end
	local all = 0
	for _ in far do all += 1 end
	check(n > 300 and n < 2500, `{n} wedges stand in for the land when meshes are not allowed, {wall // 1} s after joining`)
	check(all > 400, all .. " squares of 512 studs have some beyond the server's ground")
	check(seen > 500 and over == 0, string.format("they stay under the server's ground (%d of %d places too high, nearest %.1f studs)", over, seen, least))
	for _, e in Mock.errors do check(false, e) end
	process.exit(if fails == 0 then 0 else 1)
end
if early then
	local Atlas = C.require(shared.Realm).atlas
	local want = math.ceil(Atlas.nx * Atlas.grid / 2048) * math.ceil(Atlas.nz * Atlas.grid / 2048)
	local from, full, next, worst = nil, nil, 0, 0
	while wall < 400 and #Mock.errors + #Mock.warnings == 0 and not (from and (full or wall - from > 150)) do
		now = os.clock()
		Mock.step(1 / 45)
		local took = os.clock() - now
		wall += math.max(took, 1 / 45)
		if not home() then continue end
		from = from or wall
		worst = math.max(worst, took)
		local there, n = {}, 0
		for _, p in home():GetDescendants() do
			if p.Name ~= "Land" then continue end
			local key = p.Position.X // 2048 * 64 + p.Position.Z // 2048
			if not there[key] then there[key] = true n += 1 end
		end
		if n >= want then full = wall - from end
		if wall - from >= next then print(string.format("  %3d s into the ride: %d of %d blocks", next, n, want)) next += 5 end
	end
	check(full and full < 20, string.format("there is land all round %s s into a ride that began %d s after joining; longest frame %.0f ms", if full then tostring(full * 10 // 1 / 10) else "not even 150", early, worst * 1000))
	for _, list in { Mock.errors, Mock.warnings } do for _, e in list do check(false, e) end end
	process.exit(if fails == 0 then 0 else 1)
end
while wall < 400 and #Mock.errors + #Mock.warnings == 0 and not (home() and home():GetAttribute("Stage") == "done") do
	now = os.clock()
	Mock.step(1 / 60)
	wall += math.max(os.clock() - now, 1 / 60)
end
check(home() and home():GetAttribute("Stage") == "done", string.format("the country stands %.0f s after joining", wall))
for _, list in { Mock.errors, Mock.warnings } do for _, e in list do check(false, e) end end
if fails > 0 then process.exit(1) end

local SIDE = 64
local cells, feet = {}, {}
for _, p in home().Growth:GetChildren() do
	if p.Name ~= "Woods" then continue end
	local d = Mock.contentData(raw[p].props._mesh)
	local o = p.CFrame.Position
	local seen = {}
	for _, f in d.f do
		local a, b, c = d.v[f[1]], d.v[f[2]], d.v[f[3]]
		if math.max(a.Y, b.Y) - math.min(a.Y, b.Y) > 0.05 or c.Y < a.Y + 10 then continue end -- a strip of wood, on a slope
		local at = o + (a + b) / 2
		local name = `{at.X * 4 // 1} {at.Z * 4 // 1}`
		if seen[name] then continue end
		seen[name] = true
		local foot = { at = at, tall = c.Y - a.Y }
		local key = at.X // SIDE * 65536 + at.Z // SIDE
		cells[key] = cells[key] or {}
		table.insert(cells[key], foot)
		table.insert(feet, foot)
	end
end
local faces = 0
for _, p in home():GetChildren() do
	if p.Name ~= "Land" then continue end
	local d = Mock.contentData(raw[p].props._mesh)
	local o = p.CFrame.Position
	faces += #d.f
	for _, f in d.f do
		local a, b, c = o + d.v[f[1]], o + d.v[f[2]], o + d.v[f[3]]
		local area = (b.X - a.X) * (c.Z - a.Z) - (c.X - a.X) * (b.Z - a.Z)
		if math.abs(area) < 0.01 then continue end
		for i = math.min(a.X, b.X, c.X) // SIDE, math.max(a.X, b.X, c.X) // SIDE do
			for j = math.min(a.Z, b.Z, c.Z) // SIDE, math.max(a.Z, b.Z, c.Z) // SIDE do
				for _, foot in cells[i * 65536 + j] or {} do
					local x, z = foot.at.X, foot.at.Z
					local s = ((b.X - x) * (c.Z - z) - (c.X - x) * (b.Z - z)) / area
					local t = ((c.X - x) * (a.Z - z) - (a.X - x) * (c.Z - z)) / area
					if s >= -1e-6 and t >= -1e-6 and s + t <= 1 + 1e-6 then
						foot.land = math.max(foot.land or -math.huge, a.Y * s + b.Y * t + c.Y * (1 - s - t))
					end
				end
			end
		end
	end
end
print(string.format("  land %d triangles, %d trees", faces, #feet))
local bands = {}
for _, foot in feet do
	local best = math.huge
	for _, p in points do best = math.min(best, (p.X - foot.at.X) ^ 2 + (p.Z - foot.at.Z) ^ 2) end
	foot.out = math.sqrt(best)
	local k = if foot.out < 270 then 1 elseif foot.out < 400 then 2 elseif foot.out < 1000 then 3 else 4
	bands[k] = bands[k] or { n = 0, [12] = 0, [20] = 0, [40] = 0, [60] = 0, most = 0, none = 0, sum = 0 }
	local b = bands[k]
	b.n += 1
	if not foot.land then b.none += 1 continue end
	local gap = foot.at.Y - foot.land
	b.sum += gap
	b.most = math.max(b.most, gap)
	for _, q in { 12, 20, 40, 60 } do if gap > q then b[q] += 1 end end
end
for k, b in bands do
	print(string.format("  %s: %d trees, mean %.1f, over 12: %d, 20: %d, 40: %d, 60: %d, most %.0f, none %d", ({ "to 270", "to 400", "to 1000", "beyond" })[k], b.n, b.sum / b.n, b[12], b[20], b[40], b[60], b.most, b.none))
	check(b[20] <= b.n * 0.01 and b[40] == 0, "their feet are on the drawn land, or a little over it")
end
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
