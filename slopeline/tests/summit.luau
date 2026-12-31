-- The view from the summit village: how soon it stands, what it costs to draw, whether the village's
-- own ground runs into it without a gap, and what is there when meshes are not allowed.
--   lune run tests/summit [preset 1-5] [bare]
local process = require("@lune/process")
local Mock = require("./mock")
local raw = Mock.raw
local level = tonumber(process.args[1]) or 2
local bare = table.find(process.args, "bare") ~= nil
Mock.meshApi = not bare
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local server = Mock.mount(Mock.service("ServerScriptService"), Mock.ROOT .. "/src/server", "Server")
local player = Mock.addPlayer("Ada", 101)
local client = Mock.mount(player.PlayerScripts, Mock.ROOT .. "/src/client", "Client")
local C = Mock.environment("client", player)
C.cache[shared.Net] = { Event = {}, Request = {} } -- nobody to talk to
local fails = 0
local function check(ok, what) print((if ok then "  ok    " else "  FAIL  ") .. what) if not ok then fails += 1 end end

-- The clock of the client runs on within a frame, so that whoever counts milliseconds gets to stop.
local now = os.clock()
C.env.os.clock = function() return Mock.clock + os.clock() - now end
local wall, slow = 0, 0
local function run(until_, limit)
	local from = wall
	while wall - from < limit and #Mock.errors == 0 and not until_() do
		now = os.clock()
		Mock.step(1 / 60)
		local took = os.clock() - now
		wall += math.max(took, 1 / 60)
		slow = math.max(slow, took)
	end
	return wall - from
end

local Country, Gfx, State, Places
local W = Mock.service("Workspace")
Mock.spawn(function()
	State, Gfx, Country, Places = C.require(client.State), C.require(client.Gfx), C.require(client.Country), C.require(shared.Places)
	State.scene = "menu"
	Gfx.level, Gfx.q, Gfx.ready = level, Gfx.Presets[level], true
	local real = State.setting -- the preset is one picked by hand
	State.setting = function(key) return if key == "graphics" then level else real(key) end
	Country.init()
end)
local function home() return W:FindFirstChild("SlopelineSummit") end
local function stage() return home() and home():GetAttribute("Stage") end
local function land()
	local list = {}
	for _, p in home():GetChildren() do if p.Name == "Land" then table.insert(list, p) end end
	return list
end

-- Notes in `top` how high a triangle lies over each place of a grid round the village.
local CELL, NEAR = 12, 520
local V3, CF, mid = C.env.Vector3, C.env.CFrame, nil
local function lay(top, a, b, c)
	local x0, x1, z0, z1 = math.min(a.X, b.X, c.X), math.max(a.X, b.X, c.X), math.min(a.Z, b.Z, c.Z), math.max(a.Z, b.Z, c.Z)
	x0, x1, z0, z1 = math.max(x0, mid.X - NEAR), math.min(x1, mid.X + NEAR), math.max(z0, mid.Z - NEAR), math.min(z1, mid.Z + NEAR)
	local area = (b.X - a.X) * (c.Z - a.Z) - (c.X - a.X) * (b.Z - a.Z)
	if math.abs(area) < 0.01 then return end -- the hem hangs straight down
	for i = math.ceil(x0 / CELL), math.floor(x1 / CELL) do
		for j = math.ceil(z0 / CELL), math.floor(z1 / CELL) do
			local x, z = i * CELL, j * CELL
			local u = ((b.X - x) * (c.Z - z) - (c.X - x) * (b.Z - z)) / area
			local v = ((c.X - x) * (a.Z - z) - (a.X - x) * (c.Z - z)) / area
			if u >= -1e-6 and v >= -1e-6 and u + v <= 1 + 1e-6 then
				local key = i * 65536 + j
				top[key] = math.max(top[key] or -math.huge, a.Y * u + b.Y * v + c.Y * (1 - u - v))
			end
		end
	end
end

if bare then
	run(function() return stage() == "wedges" end, 30)
	mid = Places.Hub
	local n, top = 0, {}
	for _, p in land() do
		n += 1
		local h = p.Size / 2
		for _, x in { -h.X, h.X } do
			lay(top, (p.CFrame * CF.new(x, -h.Y, -h.Z)).Position, (p.CFrame * CF.new(x, -h.Y, h.Z)).Position, (p.CFrame * CF.new(x, h.Y, h.Z)).Position)
		end
	end
	check(stage() == "wedges" and n > 300 and n < 2500, `{n} wedges stand in for the land when meshes are not allowed`)
	local S = Mock.environment("server")
	local seen, over, least = 0, 0, math.huge
	Mock.spawn(function()
		S.require(shared.Realm).load()
		local Hub = S.require(server.Hub)
		for key, y in top do
			local x, z = key // 65536 * CELL, key % 65536 * CELL
			if z > mid.Z + NEAR then x, z = x + CELL, z - 65536 * CELL end
			if (V3.new(x, 0, z) - V3.new(mid.X, 0, mid.Z)).Magnitude < 325 then
				local room = (Hub.ground(x, z)) - y
				seen += 1
				least = math.min(least, room)
				if room < 0.5 then over += 1 end
			end
		end
	end)
	run(function() return seen > 0 end, 30)
	check(seen > 2000 and over == 0, string.format("they stay under the village's ground (%d of %d places too high, nearest %.1f studs)", over, seen, least))
	for _, e in Mock.errors do check(false, e) end
	print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
	process.exit(if fails == 0 then 0 else 1)
end

local first = run(function() return stage() == "outlined" end, 60)
check(stage() == "outlined", string.format("the whole horizon stands %.1f s after the client starts (longest frame %.0f ms)", first, slow * 1000))
slow = 0
local rest = run(function() return home():GetAttribute("Whole") end, 120)
check(home():GetAttribute("Whole"), string.format("and in full %.1f s later (longest frame %.0f ms)", rest, slow * 1000))

if fails > 0 then print(Mock.errors[1]) process.exit(1) end

if level > 1 then
	rest = run(function() return stage() == "done" end, 240)
	local trees, sites = 0, 0
	for _, p in home():GetChildren() do if p:IsA("BasePart") and p.Name ~= "Land" then sites += 1 end end
	for _, p in home().Growth:GetChildren() do trees += #Mock.contentData(raw[p].props._mesh).f end
	check(stage() == "done" and trees > 3000 and sites > 5, string.format("woods of %d triangles and %d pieces of the places in sight %.1f s after that", trees, sites, rest))

	-- The land is drawn with ribs and in pieces of many sizes; the trees must stand on that, not on what it was made from.
	local SIDE = 64
	local cells, feet = {}, {}
	for _, p in home().Growth:GetChildren() do
		local d = Mock.contentData(raw[p].props._mesh)
		for _, f in d.f do
			local a, b, c = d.v[f[1]], d.v[f[2]], d.v[f[3]]
			if math.max(a.Y, b.Y) - math.min(a.Y, b.Y) > 0.05 or c.Y < a.Y + 10 then continue end -- a strip of wood, on a slope
			local at = (p.CFrame * CF.new((a + b) / 2)).Position
			local foot = { at = at }
			local key = at.X // SIDE * 65536 + at.Z // SIDE
			cells[key] = cells[key] or {}
			table.insert(cells[key], foot)
			table.insert(feet, foot)
		end
	end
	for _, p in land() do
		local d = Mock.contentData(raw[p].props._mesh)
		local o, r, u, l = p.CFrame.Position, p.CFrame.RightVector, p.CFrame.UpVector, p.CFrame.LookVector
		local v = {}
		for k, q in d.v do v[k] = o + r * q.X + u * q.Y - l * q.Z end
		for _, f in d.f do
			local a, b, c = v[f[1]], v[f[2]], v[f[3]]
			local area = (b.X - a.X) * (c.Z - a.Z) - (c.X - a.X) * (b.Z - a.Z)
			if math.abs(area) < 0.01 then continue end
			for i = math.min(a.X, b.X, c.X) // SIDE, math.max(a.X, b.X, c.X) // SIDE do
				for j = math.min(a.Z, b.Z, c.Z) // SIDE, math.max(a.Z, b.Z, c.Z) // SIDE do
					for _, foot in cells[i * 65536 + j] or {} do
						local x, z = foot.at.X, foot.at.Z
						local s = ((b.X - x) * (c.Z - z) - (c.X - x) * (b.Z - z)) / area
						local t = ((c.X - x) * (a.Z - z) - (a.X - x) * (c.Z - z)) / area
						if s >= 0 and t >= 0 and s + t <= 1 then
							foot.land = math.max(foot.land or -math.huge, a.Y * s + b.Y * t + c.Y * (1 - s - t))
						end
					end
				end
			end
		end
	end
	local over, most = 0, -math.huge
	for _, foot in feet do
		local gap = foot.at.Y - (foot.land or -math.huge)
		if gap > 5 then over += 1 end
		most = math.max(most, gap)
	end
	check(#feet > 1000 and over < #feet * 0.01 and most < 16, string.format("%d trees stand on the land as it is drawn (%d more than 5 studs over it, at most %.1f)", #feet, over, most))
end

-- What a camera has to draw: every part whose box is not wholly outside the picture.
local function cost(name, cam, fov)
	local ty = math.tan(math.rad(fov) / 2)
	local tx = ty * 16 / 9
	local draws, faces, by = 0, 0, {}
	for _, p in home():GetDescendants() do
		if not p:IsA("BasePart") then continue end
		local out = { 0, 0, 0, 0, 0 }
		for k = 0, 7 do
			local h = p.Size / 2
			local at = cam:PointToObjectSpace((p.CFrame * CF.new(if k % 2 == 0 then h.X else -h.X, if k // 2 % 2 == 0 then h.Y else -h.Y, if k // 4 == 0 then h.Z else -h.Z)).Position)
			local z = -at.Z
			if at.X > tx * z then out[1] += 1 end
			if at.X < -tx * z then out[2] += 1 end
			if at.Y > ty * z then out[3] += 1 end
			if at.Y < -ty * z then out[4] += 1 end
			if z < 0 then out[5] += 1 end
		end
		if math.max(table.unpack(out)) < 8 then
			local n = #Mock.contentData(raw[p].props._mesh).f
			draws += 1
			faces += n
			local kind = if p.Name == "Land" or p.Name == "Woods" then p.Name:lower() else "places"
			by[kind] = by[kind] or { 0, 0 }
			by[kind][1] += 1
			by[kind][2] += n
		end
	end
	local parts = {}
	for kind, n in by do table.insert(parts, `{kind} {n[1]}/{n[2]}`) end
	check(draws <= (if level <= 2 then 70 else 110) and faces <= (if level <= 2 then 110000 else 220000), `{name}: {draws} draws, {faces} triangles ({table.concat(parts, ", ")})`)
end
mid = Places.Hub
local s = Places.Showroom
local eye = (s * CF.new(0, 3.85, -13.6)).Position
cost("the menu", CF.lookAt(eye, (s * CF.new(0, 3.15, 0)).Position), 34)
cost("the spawn", CF.lookAt(mid + V3.new(0, 8, 58), mid + V3.new(0, 5, 0)), 70)
cost("the left gate", CF.lookAt(mid + V3.new(-42, 6, -60), mid + V3.new(-100, 2, -140)), 70)
cost("the right gate", CF.lookAt(mid + V3.new(42, 6, -60), mid + V3.new(100, 2, -140)), 70)

-- The far land as it was really made, looked up from above, against the village's own ground.
local S = Mock.environment("server")
local rim, buried, holes, columns = 0, 0, 0, 0
local worst, deepest = -math.huge, -math.huge
Mock.spawn(function()
	local Realm = S.require(shared.Realm)
	Realm.load()
	local Hub = S.require(server.Hub)
	local top = {}
	for _, p in land() do
		local d = Mock.contentData(raw[p].props._mesh)
		if (p.Position - mid).Magnitude - p.Size.Magnitude / 2 > 600 then continue end
		for _, f in d.f do
			local a, b, c = (p.CFrame * CF.new(d.v[f[1]])).Position, (p.CFrame * CF.new(d.v[f[2]])).Position, (p.CFrame * CF.new(d.v[f[3]])).Position
			lay(top, a, b, c)
		end
	end
	for i = math.ceil((mid.X - 440) / CELL), math.floor((mid.X + 440) / CELL) do
		for j = math.ceil((mid.Z - 440) / CELL), math.floor((mid.Z + 440) / CELL) do
			local x, z = i * CELL, j * CELL
			local out = math.sqrt((x - mid.X) ^ 2 + (z - mid.Z) ^ 2)
			if out > Realm.CROWN + 10 then continue end
			local far, near = top[i * 65536 + j], (Hub.ground(x, z))
			columns += 1
			if not far then holes += 1 continue end
			if out > Realm.CROWN - 12 then
				worst = math.max(worst, near - far) -- the rim of the voxels must be under the far land
				if near > far - 1 then rim += 1 end
			elseif out < 325 then
				deepest = math.max(deepest, far - near)
				if far > near - 0.5 then buried += 1 end
			end
		end
	end
end)
run(function() return columns > 0 end, 60)
check(holes == 0 and columns > 3000, `the far land is there under all of the {columns} places round the village, {holes} missing`)
check(rim == 0, string.format("the rim of the village's ground lies under it everywhere (%d places too high, nearest %.1f studs)", rim, -worst))
check(buried == 0, string.format("nearer in it stays under the village's ground (%d places too high, nearest %.1f studs)", buried, -deepest))
for _, e in Mock.errors do check(false, e) end
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
