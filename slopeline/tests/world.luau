-- Builds hub and courses through the mock and dumps parts + terrain for viewing,
-- then checks that nothing pokes through the road.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Mock = require("./mock")
local OUT = process.args[1]
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local server = Mock.mount(Mock.service("ServerScriptService"), Mock.ROOT .. "/src/server", "Server")
local S = Mock.environment("server")
local raw = Mock.raw
local round = function(n) return math.floor(n * 1000 + 0.5) / 1000 end

local fails = 0
local writes = {} -- file IO yields to Lune, so it waits for the main thread
local function export(folder, columns, name, course)
	local parts = {}
	for _, d in folder:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			local c = { d.CFrame:GetComponents() }
			for k = 1, 12 do c[k] = round(c[k]) end
			local shape = if d.ClassName == "WedgePart" then "Wedge" elseif d.ClassName == "CornerWedgePart" then "Corner" elseif d.ClassName == "Part" then d.Shape.Name else "Block"
			local text
			for _, g in d:GetChildren() do if g:IsA("SurfaceGui") then local l = g:FindFirstChildOfClass("TextLabel") if l then text = { l.Text, g.Face.Name, l.TextColor3:ToHex() } end end end
			table.insert(parts, { c = c, s = { round(d.Size.X), round(d.Size.Y), round(d.Size.Z) }, h = d.Color:ToHex(), m = d.Material.Name, a = d.Transparency, k = shape, t = text })
		end
	end
	local path = {}
	if course then for i = 1, course.n, 10 do local p, t = course.main.P[i], course.main.T[i] table.insert(path, { p.X, p.Y, p.Z, t.X, t.Y, t.Z }) end end
	if OUT and OUT ~= "-" then table.insert(writes, { OUT .. "/" .. name .. ".json", { parts = parts, columns = columns, path = path } }) end
	print(name, "parts", #parts, "terrain columns", #columns / 4)
	return parts
end

-- Walks everywhere a player can get to from the middle of the plaza. Nobody may leave it, sink in on the way,
-- or be stopped on the open terrace.
local function enclosed(hub, Places)
	local C, N = Places.Hub, 230 -- half a stud to a step
	local shut, floor = {}, {}
	for _, d in hub:GetDescendants() do
		if not (d:IsA("BasePart") and d.CanCollide) then continue end
		local flat = d.ClassName == "Part" and d.Shape.Name == "Cylinder" and math.abs(d.CFrame.XVector.Y) > 0.99 -- a disc
		local half = d.Size / 2
		local reach = math.min(half.Magnitude, 110)
		local at = d.Position - C
		for i = math.max(math.floor((at.X - reach) * 2), -N), math.min(math.ceil((at.X + reach) * 2), N) do
			for j = math.max(math.floor((at.Z - reach) * 2), -N), math.min(math.ceil((at.Z + reach) * 2), N) do
				local key = i * 1000 + j
				if flat then
					if (i / 2 - at.X) ^ 2 + (j / 2 - at.Z) ^ 2 < half.Y ^ 2 and math.abs(at.Y + half.X) < 0.6 then floor[key] = true end
					continue
				end
				local q = d.CFrame:PointToObjectSpace(C + S.env.Vector3.new(i / 2, 3, j / 2))
				if math.abs(q.X) <= half.X + 0.3 and math.abs(q.Y) <= half.Y and math.abs(q.Z) <= half.Z + 0.3 then shut[key] = true end
				if d.CFrame.YVector.Y > 0.99 and math.abs(q.X) <= half.X and math.abs(q.Z) <= half.Z and math.abs(at.Y + half.Y) < 0.6 then floor[key] = true end
			end
		end
	end
	local been, edge, out, sunk = { [0] = true }, { { 0, 0 } }, 0, 0
	while #edge > 0 do
		local c = table.remove(edge)
		local r = math.sqrt(c[1] ^ 2 + c[2] ^ 2) / 2
		if r > 103 then out += 1 continue end
		if not floor[c[1] * 1000 + c[2]] and -c[2] / 2 < r * 0.25 then sunk += 1 end -- in front the walls leave no such strip
		for _, w in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
			local i, j = c[1] + w[1], c[2] + w[2]
			if not been[i * 1000 + j] and not shut[i * 1000 + j] then been[i * 1000 + j] = true table.insert(edge, { i, j }) end
		end
	end
	local rail = Places.Showroom * S.env.Vector3.new(0, 0, 11) - C
	local free = been[math.floor(rail.X * 2) * 1000 + math.floor(rail.Z * 2)] == true
	print(string.format("  a walk round the plaza: %d ways out, %d steps without paving, the terrace open to its railing: %s", out, sunk, tostring(free)))
	if out + sunk > 0 or not free then fails += 1 end
end

local columns = {}
local under = {} -- where a hill has a hollow in it: { roof, floor }
Mock.onVoxels = function(region, mats, occs)
	local o = region.CFrame.Position - region.Size / 2
	for a = 1, #mats do for b = 1, 16 do
		for y = #mats[a], 1, -1 do
			local occ = occs[a][y][b]
			if occ > 0 then
				table.insert(columns, o.X + a * 4 - 2)
				table.insert(columns, round(o.Y + (y - 1 + occ) * 4))
				table.insert(columns, o.Z + b * 4 - 2)
				table.insert(columns, mats[a][y][b].Name)
				local low = y
				while low > 1 and occs[a][low - 1][b] > 0 do low -= 1 end
				local floor = -math.huge
				for k = low - 1, 1, -1 do if occs[a][k][b] > 0 then floor = o.Y + (k - 1 + occs[a][k][b]) * 4 break end end
				under[math.floor((o.X + a * 4 - 2) / 4) * 65536 + math.floor((o.Z + b * 4 - 2) / 4)] = { o.Y + (low - 1) * 4, floor }
				break
			end
		end
	end end
end
local DRAWN = { Palm = true, Rock = true, Fan = true, Sitter = true } -- shapes that Foliage draws by code
for _, f in fs.readDir(Mock.ROOT .. "/src/client/Alps") do DRAWN[(string.gsub(f, "%.luau$", ""))] = true end
local want = process.args[2]
local Courses = S.require(shared.Courses)
local done = 0
local env = S.env
env.task.spawn(function()
	if not want or want == "Hub" then
		S.require(server.Hub).build(Mock.service("Workspace"))
		export(Mock.service("Workspace").Hub, columns, "Hub")
		enclosed(Mock.service("Workspace").Hub, S.require(shared.Places))
	end
	columns = {}
	local Track = S.require(shared.Track)
	for _, id in Courses.Order do
		if want and want ~= id then continue end
		columns, under = {}, {}
		local course = Courses.get(id)
		local t = os.clock()
		S.require(server.CourseWorld).build(course, Mock.service("Workspace"))
		print(string.format("%s built in %.1fs", id, os.clock() - t))
		local parts = export(Mock.service("Workspace")[id], columns, id, course)
		if course.def.theme == "Coastal" then
			local level, wet, bad, low = S.require(shared.Land).seaLevel(course), 0, 0, 0
			for k = 4, #columns, 4 do
				if columns[k] == "Water" then wet += 1 if columns[k - 2] > level + 0.1 then bad += 1 end low = math.min(low, columns[k - 2] - level) end
			end
			print(string.format("  sea: %d columns and %d open tiles, %d above the surface, lowest top %d", wet, #(Mock.water or {}), bad, low))
			-- Boxes that end lower are covered by the tiles, which reach 8 studs down.
			assert(wet > 1000 and bad == 0 and low >= -8 and level < course.bottom - 10)
		end
		-- Terrain must stay under every piece of road, props must stay off it.
		local poke, worst = 0, 0
		local grid, sea = {}, {}
		for k = 1, #columns, 4 do
			local key = math.floor(columns[k] / 4) * 65536 + math.floor(columns[k + 2] / 4)
			grid[key], sea[key] = columns[k + 1], columns[k + 3] == "Water"
		end
		for _, path in course.paths do
			for i = path.i0, path.i1 do
				for f = -1, 1, 0.25 do
					local p = path.P[i] + path.R[i] * (path.half[i] * f)
					local key = math.floor(p.X / 4) * 65536 + math.floor(p.Z / 4)
					local h = grid[key]
					-- A hill may stand over a tunnel, as long as its bore is clear.
					if h and h > p.Y - 0.8 and (under[key][1] < p.Y + 29 or under[key][2] > p.Y - 0.8) then poke += 1 worst = math.max(worst, h - p.Y) end
				end
			end
		end
		-- The plain stand-in of a model, near enough to a road to reach into it
		local function beside(d)
			if course.def.theme ~= "Alpine" or not d.Parent:HasTag("Grown") then return false end -- palms lean over the coast road
			local p, far = d.CFrame.Position, d.Size.Magnitude / 2 + 34
			for _, path in course.paths do
				for i = path.i0, path.i1, 12 do local q = path.P[i] if (q.X - p.X) ^ 2 + (q.Z - p.Z) ^ 2 < far * far + 576 then return true end end
			end
			return false
		end
		local blocked = {}
		for _, d in Mock.service("Workspace")[id]:GetDescendants() do
			if d:IsA("BasePart") and (d.Parent.Name == "Scenery" or d.Parent.Name == "Supports" or d.Parent.Name == "Bridge" or d.Parent.Name == "Gallery" or d.Parent.Name == "Signs" or d.Parent.Name == "Backdrop" or beside(d)) then
				-- sample points of the part against the ride corridor
				local s = d.Size / 2
				for _, o in { { 0, 0, 0 }, { 1, 1, 1 }, { -1, 1, 1 }, { 1, 1, -1 }, { -1, 1, -1 }, { 1, -1, 1 }, { -1, -1, 1 }, { 1, -1, -1 }, { -1, -1, -1 }, {0.5,0,0.5}, {-0.5,0,-0.5}, {0, 0.5, 0}, {0,-0.5,0} } do
					local p = (d.CFrame * env.CFrame.new(s.X * o[1], s.Y * o[2], s.Z * o[3])).Position
					for _, path in course.paths do
						-- nearest sample by brute force on a coarse grid
						local bi, bd = nil, 90 ^ 2
						for i = path.i0, path.i1, 12 do local q = path.P[i] local dd = (q.X - p.X) ^ 2 + (q.Z - p.Z) ^ 2 if dd < bd then bi, bd = i, dd end end
						if bi then
							local i, _, lat, h, ok = Track.locate(path, p, bi)
							if ok and math.abs(lat) < path.half[i] - 1 and h > 0.5 and h < 11 then blocked[d.Parent.Name] = (blocked[d.Parent.Name] or 0) + 1 if process.env.SHOW then print(d.Parent.Name, d.Size, string.format("s=%d lat=%.1f h=%.1f half=%.1f", i * 4, lat, h, path.half[i])) end end
						end
					end
				end
			end
		end
		print(string.format("  terrain above road: %d (worst %.1f)", poke, worst))
		if poke > 0 then fails += 1 end
		-- The land is hollow deep down: a column has to reach the top of its lowest neighbour, or one
		-- looks in. Over open sea is the far rim of the land, which nobody sees from outside.
		local slits, gap = 0, 0
		for key, own in under do
			for _, way in { 65536, -65536, 1, -1 } do
				local beside = grid[key + way]
				if beside and not sea[key + way] and own[2] == -math.huge and own[1] > beside + 0.5 then slits += 1 gap = math.max(gap, own[1] - beside) end
			end
		end
		print(string.format("  open slits in the land: %d (worst %.1f)", slits, gap))
		if slits > 0 then fails += 1 end
		for k, v in blocked do print("  BLOCKING corridor:", k, v) fails += 1 end
		-- Every model the client is to swap for a mesh must have one, or its plain stand-in stays for good.
		local lost = {}
		for _, m in Mock.service("Workspace")[id]:GetDescendants() do
			if m:HasTag("Grown") and not DRAWN[m.Name] then lost[m.Name] = (lost[m.Name] or 0) + 1 end
		end
		for k, v in lost do print("  NO MESH for", k, v) fails += 1 end
	end
	done = 1
end)
local started = os.clock()
while done == 0 and #Mock.errors == 0 do
	Mock.step(1 / 60)
	if os.clock() - started > 600 then print("HUNG") fails += 1 break end
end
for _, e in Mock.errors do print("ERROR", e) end
for _, w in writes do fs.writeFile(w[1], serde.encode("json", w[2])) end
print("voxels", Mock.voxels)
process.exit(if fails + #Mock.errors == 0 then 0 else 1)
