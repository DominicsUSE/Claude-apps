--!nonstrict
--!native
--!optimize 2
-- The Alpine country as one sees it from afar. The server lays real terrain near the road and
-- under the summit village; this draws everything past it: the ranges and the great lake as one
-- worn landscape with a painted skin, the woods, the towns and ruins, the falls, and what moves
-- among them. Heights and names come from Shared/Realm. Built once, while the player is in the
-- menu, and twice over: for the pass road, and for the view from the summit, which comes first.

local AssetService = game:GetService("AssetService")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Courses = require(Shared.Courses)
local Land = require(Shared.Land)
local Noise = require(Shared.Noise)
local Places = require(Shared.Places)
local Realm = require(Shared.Realm)
local Gfx = require(script.Parent.Gfx)
local Hamlets = require(script.Parent.Hamlets)
local Paint = require(script.Parent.Paint)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)

local Country = {}

local V, V2 = Vector3.new, Vector2.new
local rgb = Color3.fromRGB
local M = Enum.Material
local Atlas = Realm.atlas
local X0, Z0, G, NX, NZ = Atlas.x0, Atlas.z0, Atlas.grid, Atlas.nx, Atlas.nz

local SKIN, PIXEL = 1024, 8 -- pixels across a painted skin, studs across a pixel
local SPAN = SKIN * PIXEL
local TOP = Z0 + 128 -- where the first skin starts; two of them reach the far end
local TILE = 1024
local RIM = 90 -- the grid's own edge, where the water ran off it, is left out

Country.trees = 0

-- One view of the country. The land lies in blocks of 2048 studs, which come one by one, the first
-- in `blocks` first.
type Set = {
	folder: Folder,
	growth: Folder, -- its woods and what lives there: away while the preset has no meshes
	at: CFrame, -- where its map lies in the world
	blocks: { Block },
	left: number, -- how many of them are still to come in full
	rise: (number, number, number, number) -> (number, number, number) -> number, -- for a square: how high its corners go
}
type Block = {
	set: Set, x: number, z: number,
	squares: { { number } }, -- x, z, size, step
	first: number, -- its place in the queue
	left: number, -- squares still to come
	parts: { BasePart }, wears: { number }, -- and which skin each one wears
	stand: BasePart?, -- what stands there until all of them have come
	done: boolean?,
}

local folder: Folder = nil :: any
local summit: Set, pass: Set = nil :: any, nil :: any
local place = "Hub"
local vapours: { [ParticleEmitter]: number } = {} -- smoke and spray, and how much of it there is in full
local road: { Vector3 } = {}
local lanes: { Vector3 } = {}
local ground: any = nil -- the roadside's own land
-- What stands near the road stands on the ground the server laid there.
local laid: any = setmetatable({
	height = function(x: number, z: number): number
		return Realm.lie(x, z, ground)
	end,
}, { __index = Realm })
local movers: { (number, number) -> () } = {}
local moved: { BasePart }, ways: { CFrame } = {}, {}
local function put(part: BasePart, cf: CFrame)
	table.insert(moved, part)
	table.insert(ways, cf)
end

-- How far the drawing has come, for tests and for anyone looking in the Explorer.
local function stage(name: string)
	folder:SetAttribute("Stage", name)
end

-- Several threads draw side by side; together they get one slice of each frame.
local frame, opened, since = 0, -1, 0
RunService.Heartbeat:Connect(function()
	frame += 1
end)
local function breathe()
	while true do
		if opened ~= frame then
			opened, since = frame, os.clock()
		end
		if os.clock() - since < (if State.scene == "ride" then 0.002 else 0.006) then
			return
		end
		task.wait()
	end
end

local function apart(x: number, z: number): number
	local best = math.huge
	for _, p in road do
		local d = (p.X - x) ^ 2 + (p.Z - z) ^ 2
		if d < best then
			best = d
		end
	end
	return math.sqrt(best)
end

---------------------------------------------------------------- the skin

-- The colour of a spot: rock in its layers, snow where it can lie, woods, meadows, beaches and
-- water, darker in every gully. `level` is that of the lake there, or far below everything.
local function hue(px: number, z: number, high: number, slope: number, shade: number, wood: number, level: number): (number, number, number)
	if high < level + 0.5 then
		local deep = math.clamp((level - high) / 26, 0, 1)
		return 74 - deep * 44, 136 - deep * 58, 142 - deep * 44
	end
	local r, g, bl
	if high < level + 7 then
		r, g, bl = 178, 164, 128
	else
		local grain = math.noise(px / 23, z / 23, 4.7)
		local lies = math.clamp((1.28 + grain * 0.35 - slope) * 3, 0, 1) -- how much snow the slope can hold
		if lies == 1 and high > 1210 and wood <= 0.3 then -- above any snow line: most of the high country
			return math.min(234 * shade, 255), math.min(240 * shade, 255), math.min(248 * shade, 255)
		end
		local broad = math.noise(px / 210, z / 210, 1.9)
		-- meadow, drier and browner as it climbs
		local t = math.clamp((high - 420) / 700 + broad * 0.35, 0, 1)
		r, g, bl = 98 + t * 36 + grain * 14, 120 - t * 8 + grain * 12, 52 + t * 22 + grain * 6
		if wood > 0.12 then
			local k = math.clamp((wood + grain * 0.5) * 1.5, 0, 1)
			local young = math.clamp((broad + math.noise(px / 95, z / 95, 7.7)) * 1.6 - 0.25, 0, 1) * (if high < 960 then 1 else 0)
			r += (44 + young * 34 - r) * k
			g += (62 + young * 28 - g) * k
			bl += (48 + young * 8 - bl) * k
		end
		local snowy = if lies == 0 or high < 610 then 0 else math.clamp((high - Realm.snowline(px, z)) / 90 + 0.5, 0, 1) * lies
		if wood > 0.3 then
			snowy *= 0.62
		end
		local rock = math.clamp((slope - 0.92 - grain * 0.25) * 3.4, 0, 1)
		if rock > 0 then
			local layer = math.sin((high + broad * 90) / 34) * 0.6 + math.noise(px / 90, high / 95, z / 90) * 1.4
			r += (112 + layer * 15 + grain * 14 - r) * rock
			g += (111 + layer * 13 + grain * 13 - g) * rock
			bl += (116 + layer * 10 + grain * 13 - bl) * rock
		end
		r += (234 - r) * snowy
		g += (240 - g) * snowy
		bl += (248 - bl) * snowy
	end
	return math.clamp(r * shade, 0, 255), math.clamp(g * shade, 0, 255), math.clamp(bl * shade, 0, 255)
end

-- One square of the painted map.
local function paint(z0: number): any?
	local grid, waters, woods = Realm.grids()
	local pixels = buffer.create(SKIN * SKIN * 4)
	local function h(i: number, j: number): number
		return buffer.readf32(grid, (math.clamp(j, 0, NZ - 1) * NX + math.clamp(i, 0, NX - 1)) * 4)
	end
	-- Rows of the grid as they lie under one row of the picture, two cells more at either end.
	local rows = { table.create(NX + 4, 0), table.create(NX + 4, 0), table.create(NX + 4, 0) }
	local steep, hollow = table.create(NX, 0), table.create(NX, 0)
	for y = 0, SKIN - 1 do
		local z = z0 + (y + 0.5) * PIXEL
		local w = (z - Z0) / G - 0.5
		local j = math.floor(w)
		local b = w - j
		for k, row in rows do
			for i = -2, NX + 1 do
				row[i + 3] = h(i, j + k - 2) * (1 - b) + h(i, j + k - 1) * b
			end
		end
		local n, mid, south = rows[1], rows[2], rows[3]
		for i = 1, NX do -- slope and hollows along this row
			local q = i + 2
			steep[i] = math.sqrt((mid[q + 1] - mid[q - 1]) ^ 2 + (south[q] - n[q]) ^ 2) / (2 * G)
			hollow[i] = math.clamp((mid[q] * 4 - n[q] - south[q] - mid[q - 2] - mid[q + 2]) / 90, -0.42, 0.24)
		end
		for x = 0, SKIN - 1 do
			local px = X0 + (x + 0.5) * PIXEL
			local u = (px - X0) / G - 0.5
			local i = math.floor(u)
			local a = u - i
			local i1, i2 = math.clamp(i, 0, NX - 1) + 1, math.clamp(i + 1, 0, NX - 1) + 1
			local q = math.min(i, NX) + 3
			local high = mid[q] * (1 - a) + mid[q + 1] * a
			local at = math.clamp(math.floor(w + 0.5), 0, NZ - 1) * NX + math.clamp(math.floor(u + 0.5), 0, NX - 1)
			local lake = buffer.readu8(waters, at)
			-- The woods are known to 16 studs only: looked up a little beside the spot, their edge frays.
			local fray = math.clamp(math.floor(w + 0.5 + ((x * 29 + y * 17) % 7 - 3) / 5), 0, NZ - 1) * NX + math.clamp(math.floor(u + 0.5 + ((x * 13 + y * 31) % 7 - 3) / 5), 0, NX - 1)
			local r, g, bl = hue(px, z, high, steep[i1] * (1 - a) + steep[i2] * a, 1 + hollow[i1] * (1 - a) + hollow[i2] * a, buffer.readu8(woods, fray) % 16 / 15, if lake > 0 then Atlas.levels[lake] else -1e9)
			buffer.writeu32(pixels, (y * SKIN + x) * 4, 0xFF000000 + r // 1 + g // 1 * 256 + bl // 1 * 65536)
			if x % 128 == 127 then
				breathe()
			end
		end
	end
	-- the rivers, white where they fall
	for _, run in Atlas.rivers do
		for k = 1, #run - 7, 4 do
			local x1, z1, y1, w1, x2, z2, y2 = run[k], run[k + 1], run[k + 2], run[k + 3], run[k + 4], run[k + 5], run[k + 6]
			if z1 > z0 and z1 < z0 + SPAN then
				local long = math.max(math.sqrt((x2 - x1) ^ 2 + (z2 - z1) ^ 2), 0.1)
				local white = math.clamp((y1 - y2) / long * 1.5 - 0.15, 0, 1)
				local out = math.max(w1 / PIXEL, 0.55)
				for t = 0, 1, PIXEL * 0.5 / long do
					local cx, cz = (x1 + (x2 - x1) * t - X0) / PIXEL, (z1 + (z2 - z1) * t - z0) / PIXEL
					for yy = math.floor(cz - out), math.floor(cz + out) do
						for xx = math.floor(cx - out), math.floor(cx + out) do
							if xx >= 0 and yy >= 0 and xx < SKIN and yy < SKIN and (xx + 0.5 - cx) ^ 2 + (yy + 0.5 - cz) ^ 2 <= out * out + 0.3 then
								buffer.writeu32(pixels, (yy * SKIN + xx) * 4, 0xFF000000 + (64 + white * 160) // 1 + (126 + white * 112) // 1 * 256 + (142 + white * 104) // 1 * 65536)
							end
						end
					end
				end
			end
		end
		breathe()
	end
	local image = AssetService:CreateEditableImage({ Size = V2(SKIN, SKIN) })
	if not image then
		return nil
	end
	image:WritePixelsBuffer(Vector2.zero, V2(SKIN, SKIN), pixels)
	local live = Content.fromObject(image)
	local ok, result, fixed = pcall(AssetService.CreateDataModelContentAsync, AssetService, live)
	if ok and result == Enum.CreateContentResult.Success then
		image:Destroy()
		return fixed
	end
	return live
end

---------------------------------------------------------------- the land

-- Past the rim of the grid the country goes on as its own mirror image, so that nobody looks over
-- a cut edge. Answers where in the grid a place is looked up, and whether it runs backwards there.
local function fold(v: number, low: number, high: number): (number, number)
	if v < low then
		return low * 2 - v, -1
	elseif v > high then
		return high * 2 - v, -1
	end
	return v, 1
end

local function inside(x: number, z: number): (number, number, number, number)
	local cx, sx = fold(x, X0 + RIM, X0 + NX * G - RIM)
	local cz, sz = fold(z, Z0 + RIM, Z0 + NZ * G - RIM)
	return cx, cz, sx, sz
end

-- Which of the two skins a square wears.
local function skinned(z: number, size: number): number
	return if select(2, inside(0, z + size / 2)) < TOP + SPAN then 1 else 2
end

-- One square of land. `inked` gives it the colours of its corners instead of a place on a skin.
local function tile(set: Set, ox: number, oz: number, size: number, step: number, inked: boolean): any
	local s: any = { p = {}, n = {}, t = {}, f = {}, c = if inked then {} else nil }
	local n = size // step
	local ids = {}
	local z0 = TOP + (skinned(oz, size) - 1) * SPAN
	local rise = set.rise(ox, oz, size, step)
	local e = math.max(step * 0.5, 16)
	local function put(x: number, z: number, sunk: number): number
		local cx, cz, sx, sz = inside(x, z)
		local normal = V((Realm.height(cx - e, cz) - Realm.height(cx + e, cz)) * sx, e * 2, (Realm.height(cx, cz - e) - Realm.height(cx, cz + e)) * sz).Unit
		local lake, h = Realm.lake(cx, cz), Realm.height(cx, cz)
		if lake and h < lake + 0.5 then
			normal = Vector3.yAxis
		end
		local k = #s.p + 1
		s.p[k], s.n[k] = V(x, rise(cx, cz) - sunk, z), normal
		if inked then
			local r, g, b = hue(cx, cz, h, math.sqrt(1 / normal.Y ^ 2 - 1), 1, (Realm.wood(cx, cz)), lake or -1e9)
			s.c[k] = math.floor(r / 1.275) * 65536 + math.floor(g / 1.275) * 256 + math.floor(b / 1.275) -- 200 is plain
		else
			s.t[k] = V2((cx - X0) / SPAN, math.clamp((cz - z0) / SPAN, 0.0005, 0.9995))
		end
		return k
	end
	for b = 0, n do
		for a = 0, n do
			local rim = a == 0 or b == 0 or a == n or b == n
			ids[b * (n + 1) + a] = put(ox + a * step, oz + b * step, 0)
			if rim then -- a hem below the edge closes the gap to a coarser neighbour
				ids[-(b * (n + 1) + a) - 1] = put(ox + a * step, oz + b * step, 46)
			end
		end
		breathe()
	end
	local function quad(a: number, b: number, c: number, d: number)
		local f = s.f
		local m = #f
		f[m + 1], f[m + 2], f[m + 3], f[m + 4], f[m + 5], f[m + 6] = a, b, c, a, c, d
	end
	for b = 0, n - 1 do
		for a = 0, n - 1 do
			local k = b * (n + 1) + a
			quad(ids[k], ids[k + n + 1], ids[k + n + 2], ids[k + 1])
		end
	end
	local function hem(p: number, q: number)
		quad(ids[p], ids[q], ids[-q - 1], ids[-p - 1])
	end
	for a = 0, n - 1 do
		hem(a, a + 1)
		hem(n * (n + 1) + a + 1, n * (n + 1) + a)
		hem((a + 1) * (n + 1), a * (n + 1))
		hem(a * (n + 1) + n, (a + 1) * (n + 1) + n)
	end
	return s
end

-- Makes a square and hands each part of it to `take`, with the skin it wears. What there was no
-- room for is added to `missed`.
local function lay(set: Set, x: number, z: number, size: number, step: number, inked: boolean, take: (BasePart, number) -> (), missed: { any })
	local shape = tile(set, x, z, size, step, inked)
	local low, high = math.huge, -math.huge
	for _, p in shape.p do
		low, high = math.min(low, p.Y), math.max(high, p.Y)
	end
	if high - low > 2000 and size > 128 then
		-- A mesh may be 2048 studs tall at most, so the sheerest squares go in four.
		local half = size / 2
		for k = 0, 3 do
			lay(set, x + k % 2 * half, z + k // 2 * half, half, step, inked, take, missed)
		end
		return
	end
	local part, offset = Shapes.bake(shape, nil, inked)
	if not part then
		table.insert(missed, { x, z, size, step })
		return
	end
	part.Name = "Land"
	part.Material = M.SmoothPlastic
	part.Color = rgb(255, 255, 255)
	part.CastShadow, part.DoubleSided = false, false
	part.CFrame = set.at * CFrame.new(offset)
	take(part, skinned(z, size))
end

local painted: { any } = {} -- each skin as it is done; false when there was no room for it

-- Shows as much of a block as is ready. Where something stands in for it, that goes all at once.
local function settle(block: Block)
	local whole, worn = block.left == 0, true
	for _, which in block.wears do
		whole = whole and painted[which] ~= nil
		worn = worn and painted[which]
	end
	if block.stand and not whole then
		return
	elseif block.stand and not worn then -- its colours are a better sight than finer land in grey
		for _, part in block.parts do
			part:Destroy()
		end
		table.clear(block.parts)
		table.clear(block.wears)
	end
	for k, part in block.parts do
		local skin = painted[block.wears[k]]
		if skin ~= nil and not part.Parent then
			if skin then
				part.TextureContent = skin
			else
				part.Color = rgb(120, 128, 128)
			end
			part.Parent = block.set.folder
		end
	end
	if block.stand and worn then
		block.stand:Destroy()
		block.stand = nil
	end
	if whole and not block.done then
		local set = block.set
		block.done = true
		set.left -= 1
		if set.left == 0 then
			set.folder:SetAttribute("Whole", true)
		end
	end
end

-- Lays block after block, those of the place one is in before the others.
local begun: { Block } = {}
local waiting: { Block } = {} -- blocks that miss squares there was no room for
local function work()
	while not Shapes.failed do
		local set = if place == "Alpine" then pass else summit
		local block = table.remove(set.blocks, 1) or table.remove((if set == pass then summit else pass).blocks, 1)
		if not block then
			break
		end
		table.insert(begun, block)
		local again = {}
		for _, t in block.squares do
			lay(block.set, t[1], t[2], t[3], t[4], false, function(part, which)
				table.insert(block.parts, part)
				table.insert(block.wears, which)
			end, again)
		end
		block.squares, block.left = again, #again
		if #again > 0 then
			table.insert(waiting, block)
		end
		settle(block)
	end
end

local BLOCK = TILE * 2

-- The blocks of a view, the first to be made first.
local function plan(set: Set, from: number, first: (number, number) -> number)
	for x = X0, X0 + NX * G - 1, BLOCK do
		for z = from, Z0 + NZ * G - 1, BLOCK do
			table.insert(set.blocks, { set = set, x = x, z = z, squares = {}, first = first(x + TILE, z + TILE), left = 0, parts = {}, wears = {} })
		end
		breathe()
	end
	table.sort(set.blocks, function(a, b)
		return a.first < b.first
	end)
	set.left = #set.blocks
end

-- Cuts them into squares. `detail` says how fine the square of 1024 studs at a place is to be.
local function divide(set: Set, detail: (number, number) -> number)
	for _, block in set.blocks do
		breathe()
		local least = math.huge
		for k = 0, 3 do
			local x, z = block.x + k % 2 * TILE, block.z + k // 2 * TILE
			local step = detail(x, z)
			least = math.min(least, step)
			block.squares[k + 1] = { x, z, TILE, step }
		end
		if least > 32 then -- far off, four squares are one thing to draw
			block.squares = { { block.x, block.z, BLOCK, least } }
		end
		block.left = #block.squares
	end
end

---------------------------------------------------------------- the view from the summit

local EYE = Places.Land:PointToObjectSpace(Places.Hub) -- the village, on the country's own map
local GAZE = Places.Land:VectorToObjectSpace(-Places.Showroom.LookVector) -- where the menu looks

-- How far a square of land is from the village, and whether it lies behind it, where the village's own
-- crest hides all but the tops.
local function seen(x: number, z: number, size: number): (number, boolean)
	local dx, dz = math.max(x - EYE.X, EYE.X - x - size, 0), math.max(z - EYE.Z, EYE.Z - z - size, 0)
	local way = Places.Land:VectorToWorldSpace(V(x + size / 2 - EYE.X, 0, z + size / 2 - EYE.Z))
	return math.sqrt(dx * dx + dz * dz), way.Z > size * 0.7 and way.Z > math.abs(way.X) * 0.25
end

-- Whether anyone on the plaza can see a place.
local function open(x: number, y: number, z: number): boolean
	local dx, dz = x - EYE.X, z - EYE.Z
	local d = math.sqrt(dx * dx + dz * dz)
	for t = 130, d - 40, 48 do
		if Realm.height(EYE.X + dx * t / d, EYE.Z + dz * t / d) > EYE.Y + 8 + (y - EYE.Y - 8) * t / d then
			return false
		end
	end
	return true
end

-- Low land made of wedges, for where Roblox does not allow meshes made in the game.
local function facets()
	local STEP = 512
	local function corner(i: number, j: number): Vector3
		local x, z = X0 + i * STEP, Z0 + j * STEP
		local cx, cz = inside(x, z)
		local out = (V(x, 0, z) - V(EYE.X, 0, EYE.Z)).Magnitude
		local lake = Realm.lake(cx, cz)
		return V(x, math.max(Realm.height(cx, cz), lake or 0) - math.clamp(900 - out, 0, 400) * 0.4, z)
	end
	local function facet(a: Vector3, b: Vector3, c: Vector3)
		local mid = (a + b + c) / 3
		local cx, cz = inside(mid.X, mid.Z)
		local up = (b - a):Cross(c - a).Unit
		if up.Y < 0 then
			up = -up
		end
		local lake, h = Realm.lake(cx, cz), Realm.height(cx, cz)
		local slope = math.sqrt(1 / up.Y ^ 2 - 1)
		local r, g, bl = hue(cx, cz, h, slope, 1, (Realm.wood(cx, cz)), if lake then lake else -1e9)
		local material = if lake and h < lake + 0.5 then M.SmoothPlastic elseif r > 170 then M.Snow elseif slope > 0.9 then M.Rock else M.Grass
		local ab, bc, ca = (b - a).Magnitude, (c - b).Magnitude, (a - c).Magnitude
		if bc >= ab and bc >= ca then
			a, b, c = c, a, b
		elseif ab >= ca then
			a, b, c = b, c, a
		end
		-- Now the longest side runs from c to a, and b stands over it: two wedges back to back.
		local along = (a - c).Unit
		local foot = c + along * (b - c):Dot(along)
		local back = (b - foot).Unit
		for _, tip in { a, c } do
			local long = (tip - foot).Magnitude
			if long > 1 then
				local w = Instance.new("WedgePart")
				w.Name = "Land"
				w.Anchored, w.CanCollide, w.CanQuery, w.CanTouch, w.CastShadow = true, false, false, false, false
				w.Size = V(3, (b - foot).Magnitude, long)
				-- Its flat side lies on the face of the land, its body below.
				local z = (foot - tip).Unit
				w.CFrame = Places.Land * CFrame.fromMatrix((tip + b) / 2 - up * 1.5, back:Cross(z), back, z)
				w.Color, w.Material = rgb(r // 1, g // 1, bl // 1), material
				w.Parent = summit.folder
			end
		end
	end
	for i = 0, math.ceil(NX * G / STEP) - 1 do
		for j = -8, math.ceil(NZ * G / STEP) - 1 do
			local out, behind = seen(X0 + i * STEP, Z0 + j * STEP, STEP)
			if not behind or out < 2500 then
				local a, b, c, d = corner(i, j), corner(i + 1, j), corner(i + 1, j + 1), corner(i, j + 1)
				-- Split along the ridge, not across it.
				if math.abs(a.Y - c.Y) < math.abs(b.Y - d.Y) then
					facet(a, b, c)
					facet(a, c, d)
				else
					facet(a, b, d)
					facet(b, c, d)
				end
			end
		end
		breathe()
	end
end

-- The whole of it at once, in the colours of its corners: enough to look at while the skins are
-- painted and the finer squares are made. False if there can be no meshes.
local function outline(): boolean
	local next, busy = 0, 3
	local function sketch()
		while next < #summit.blocks and not Shapes.failed do
			next += 1
			local block = summit.blocks[next]
			local out, behind = seen(block.x, block.z, BLOCK)
			lay(summit, block.x, block.z, BLOCK, if out < 3000 and not behind then 64 else 128, true, function(part)
				part.Parent = block.stand or summit.folder -- one that is too tall comes in several
				block.stand = block.stand or part
			end, {}) -- the finer squares close what is missed here
		end
	end
	for _ = 1, busy do
		task.spawn(function()
			local ok, err = pcall(sketch)
			if not ok then
				warn("Slopeline country: " .. tostring(err))
			end
			busy -= 1
		end)
	end
	while busy > 0 do
		task.wait()
	end
	return not Shapes.failed
end

---------------------------------------------------------------- the woods

local function ink(c: Color3): number
	return math.min(math.floor(c.R * 222), 200) * 65536 + math.min(math.floor(c.G * 222), 200) * 256 + math.min(math.floor(c.B * 222), 200)
end

-- Every tree is a card or two cut from one painted sheet, the recipe `woods` in client/PaintLeaves: a
-- triangle holds a conifer. Who sees the woods stands or rides where we know, so each tree is given
-- the picture whose size suits its distance, and across a valley a strip of wood stands for several.
local SHEET = 512
local sheet: any = nil -- once it is painted; it is never painted again
local BROAD = 8 -- from this kind on they are broadleaves; before it 0 to 2 spruce, 3 fir, 4 a young spruce, 5 and 6 larch, 7 a dead one

local function card(s: any, left: Vector3, right: Vector3, face: Vector3, tall: number, x: number, y: number, w: number, h: number, pointed: boolean, turned: boolean)
	local base, along, up = #s.p, (right - left).Unit * 0.7, V(0, tall, 0)
	local u0, u1, v0, v1 = (x + 0.6) / SHEET, (x + w - 0.6) / SHEET, (y + 0.4) / SHEET, (y + h - 0.6) / SHEET
	if turned then
		u0, u1 = u1, u0
	end
	local front = face * 0.5
	local function put(p: Vector3, n: Vector3, u: number, v: number)
		local k = #s.p + 1
		s.p[k], s.n[k], s.t[k] = p, n.Unit, V2(u, v)
	end
	-- Lit as the round body it stands for
	put(left, front - along + V(0, 0.25, 0), u0, v1)
	put(right, front + along + V(0, 0.25, 0), u1, v1)
	local m = #s.f
	s.f[m + 1], s.f[m + 2], s.f[m + 3] = base + 1, base + 2, base + 3
	if pointed then
		put((left + right) / 2 + up, front + V(0, 0.7, 0), (u0 + u1) / 2, v0)
	else
		put(right + up, front + along + V(0, 0.6, 0), u1, v0)
		put(left + up, front - along + V(0, 0.6, 0), u0, v0)
		s.f[m + 4], s.f[m + 5], s.f[m + 6] = base + 1, base + 3, base + 4
	end
end

-- One tree on so many cards that cross in its trunk. `both`: it is seen from behind as well.
local function tree(s: any, at: Vector3, kind: number, white: boolean, tall: number, yaw: number, cards: number, large: boolean, both: boolean)
	local x, y, w, h
	if kind >= BROAD then
		x, y, w, h = (kind - BROAD) * 64, 256, 64, 80
		if not large then
			x, y, w, h = x / 2, 340, 32, 40
		end
	elseif large then
		x, y, w, h = kind * 64, if white then 0 else 128, 64, 128
	else
		x, y, w, h = 256 + kind * 32, if white then 256 else 328, 32, 64
	end
	for k = 0, cards - 1 do
		local a = yaw + k / cards * math.pi
		local face = V(math.sin(a), 0, math.cos(a))
		local out = V(face.Z, 0, -face.X) * tall * w / h / 2
		card(s, at - out, at + out, face, tall, x, y, w, h, kind < BROAD, k % 2 == 1)
		if both then
			card(s, at + out, at - out, -face, tall, x, y, w, h, kind < BROAD, k % 2 == 0)
		end
	end
end

local town: any = nil
for _, site in Atlas.sites do
	town = if site.kind == "town" then site else town
end

-- How thick the wood is at a spot, without the steps of its map; frayed, and torn open along the
-- gullies of steep ground, where the avalanches run.
local function thickness(x: number, z: number, h: number): (number, number)
	local sum, near = 0, 0
	for k = 0, 3 do
		local a, b = Realm.wood(x + (k % 2 - 0.5) * 22, z + (k // 2 - 0.5) * 22)
		sum += a / 4
		near = math.max(near, b)
	end
	if sum == 0 then
		return 0, near
	end
	local e, w, n, so = Realm.height(x + 26, z), Realm.height(x - 26, z), Realm.height(x, z - 26), Realm.height(x, z + 26)
	local slope = math.sqrt((e - w) ^ 2 + (n - so) ^ 2) / 52
	local hollow = math.clamp(((e + w + n + so) / 4 - h) / 5, -0.4, 1) * math.clamp(slope * 1.6 - 0.5, 0, 1)
	return sum * 1.15 + math.noise(x / 41, z / 41, 9.1) * 0.3 - hollow * 0.8 - math.clamp(slope - 1.15, 0, 1), near
end

-- The trees of a square. `far` tells how far off a spot is seen from, `lie` how high the ground is there,
-- or nothing where no tree is wanted. `eye`: from where alone it is seen, if from one place. Further
-- off than `strips` the inside of a wood comes by the strip.
local PLOT = 128
local function grow(x0: number, z0: number, wide: number, wider: number, strips: number, far: (number, number) -> number, lie: (number, number) -> number?, eye: Vector3?): any
	local rng = Random.new(x0 * 7 + z0)
	local s: any = { p = {}, n = {}, t = {}, f = {} }
	local d = 0
	-- Something at a spot if the woods want it there. False when that is a strip and the wood too thin for one.
	local function sow(x: number, z: number, strip: boolean): boolean
		local roll, pick, turn, size = rng:NextNumber(), rng:NextNumber(), rng:NextNumber(0, 6.28), rng:NextNumber()
		local thick, near = thickness(x, z, Realm.height(x, z))
		-- Shoulder to shoulder within; at the edge fewer and smaller ones, and a few on their own beyond it
		local full = math.clamp((thick - 0.2) / 0.35, 0, 1)
		if near <= 0.12 or thick < 0.08 or #s.f > 57000 then
			return true
		elseif strip and full < 0.7 then
			return false
		elseif roll > math.max(full * full, 0.04) then
			return true
		end
		local h = lie(x, z)
		local lake = if h then Realm.lake(x, z) else nil
		if not h or lake and h < lake + 5 then
			return true
		end
		local hue = Noise.fbm(x / 260, z / 260, 12.4, 2) + (pick - 0.5) * 0.5
		local white = h > Realm.snowline(x, z) - 20
		local low = h < 560 + hue * 160 -- where broadleaves grow
		if strip then
			local kind = if low then 12 + (pick * 4) // 1 elseif white then (pick * 8) // 1 elseif hue > 0.12 and pick > 0.6 then 14 else 8 + (pick * 4) // 1
			local down = V(Realm.height(x - 20, z) - Realm.height(x + 20, z), 0, Realm.height(x, z - 20) - Realm.height(x, z + 20)) / 40
			if down.Magnitude > 1 then
				return false -- it would hang over the edge
			end
			local face = if eye then ((eye - V(x, 0, z)) * V(1, 0, 1)).Unit else V(math.sin(turn), 0, math.cos(turn))
			if down.Magnitude > 0.1 then -- it runs along the slope
				face = (face * (if eye then 1 else 0.35) + down.Unit * math.min(down.Magnitude, 1)).Unit
			end
			-- and has each end on its own ground
			local out = V(face.Z, 0, -face.X) * (34 + size * 12)
			local a, b = V(x, 0, z) - out, V(x, 0, z) + out
			a, b = V(a.X, Realm.height(a.X, a.Z) - 3, a.Z), V(b.X, Realm.height(b.X, b.Z) - 3, b.Z)
			local left, top, turned = kind % 8 * 64, 400 + kind // 8 * 52, roll < 0.5
			card(s, a, b, face, out.Magnitude * 1.5, left, top, 64, 48, false, turned)
			if not eye then
				card(s, b, a, -face, out.Magnitude * 1.5, left, top, 64, 48, false, not turned)
			end
			Country.trees += 7
			return true
		end
		local kind
		local second = roll * 97 % 1
		if low and pick < 0.72 then
			local blooms = town and (x - town.x) ^ 2 + (z - town.z) ^ 2 < 620 ^ 2 and hue > 0.05
			kind = BROAD + (if blooms then 3 else second * 3 // 1)
		elseif hue > 0.14 and pick < 0.8 then
			kind = 5 + second * 2 // 1
		elseif pick * 13 % 1 < 0.025 then
			kind = 7
		elseif full < 0.6 and size < 0.5 then
			kind = 4
		else
			kind = ({ 0, 1, 0, 1, 3, 0, 1, 2 })[second * 8 // 1 + 1]
		end
		local tall = if kind >= BROAD then 27 + size * 14 else (40 + size * 34) * (0.55 + 0.45 * full) * (if kind == 4 then 0.7 else 1)
		local yaw = if eye then math.atan2(eye.X - x, eye.Z - z) + (turn - 3.14) * 0.15 else turn
		tree(s, V(x, h - 2, z), kind, white, tall, yaw, if eye then 1 elseif d < 800 then 3 else 2, d < 650, eye == nil)
		Country.trees += 1
		return true
	end
	local function spread(x1: number, z1: number, size: number, n: number, strip: boolean)
		for k = 0, n * n - 1 do
			local a, b = x1 + k % n * size / n, z1 + k // n * size / n
			if not sow(a + rng:NextNumber() * size / n, b + rng:NextNumber() * size / n, strip) then
				spread(a, b, size / n, 2, false)
			end
		end
	end
	for x1 = x0, x0 + wide - 1, PLOT do
		for z1 = z0, z0 + wide - 1, PLOT do
			d = far(x1 + PLOT / 2, z1 + PLOT / 2)
			if d < 3200 or eye then
				local strip = d > strips
				spread(x1, z1, PLOT, math.max(math.round(PLOT / (if strip then 42 elseif d < 800 then 14 else 17) / wider), 1), strip)
			end
			breathe()
		end
	end
	return s
end

-- Turns them into one thing to draw. False when it is no use to go on.
local function plant(set: Set, s: any, shadow: boolean): boolean
	if #s.f >= 30 then
		local part, offset = Shapes.bake(s)
		if part then
			part.Name = "Woods"
			part.DoubleSided = false
			part.CastShadow = shadow
			part.CFrame = set.at * CFrame.new(offset)
			sheet:Clone().Parent = part
			part.Parent = set.growth
		end
	end
	return not Shapes.failed
end

local function woods(share: number)
	local list = {}
	local WIDE = 512
	local function plot(x: number, z: number, wide: number)
		local d = apart(x + wide / 2, z + wide / 2)
		if wide > WIDE and d < 1700 then
			for k = 0, 3 do
				plot(x + k % 2 * WIDE, z + k // 2 * WIDE, WIDE)
			end
		elseif d < 3000 then
			table.insert(list, { x, z, d, wide })
		end
	end
	for x = X0, X0 + NX * G - 1, WIDE * 2 do
		for z = Z0, Z0 + NZ * G - 1, WIDE * 2 do
			plot(x, z, WIDE * 2) -- each square is one thing to draw, so far off they are larger
		end
	end
	table.sort(list, function(a, b)
		return a[3] < b[3]
	end)
	for _, spot in list do
		while not Gfx.q.meshes do -- turned down meanwhile
			task.wait(1)
		end
		local d = spot[3]
		if not plant(pass, grow(spot[1], spot[2], spot[4], if share < 1 then 1.2 else 1, 1300, apart, if d < 800 then laid.height else Realm.height), d < 700) then
			return
		end
	end
end

-- Seen from the summit: only the trees that anyone up there can see, so a few squares do for all of them.
local function slopes(dense: boolean)
	local WIDE = 1536
	for a = -3, 2 do
		for b = -3, 2 do
			local x0, z0 = math.floor(EYE.X) + a * WIDE, math.floor(EYE.Z) + b * WIDE
			local _, behind = seen(x0, z0, WIDE)
			if not behind then
				if not plant(summit, grow(x0, z0, WIDE, if dense then 0.85 else 1, 2000, function(x, z)
					return math.sqrt((x - EYE.X) ^ 2 + (z - EYE.Z) ^ 2)
				end, function(x, z)
					if x < X0 + RIM or z < Z0 + RIM or x > X0 + NX * G - RIM or z > Z0 + NZ * G - RIM or (x - EYE.X) ^ 2 + (z - EYE.Z) ^ 2 < (Realm.CROWN + 30) ^ 2 then
						return nil
					end
					local h = Realm.height(x, z)
					return if open(x, h + 45, z) then h else nil
				end, EYE), false) then
					return
				end
			end
		end
	end
end

---------------------------------------------------------------- falling water

local function smoke(at: Vector3, props: any): ParticleEmitter
	local holder = Instance.new("Part")
	holder.Name = "Breath"
	holder.Anchored, holder.CanCollide, holder.CanQuery, holder.CanTouch, holder.CastShadow = true, false, false, false, false
	holder.Transparency = 1
	holder.Size = props.Box or V(1, 1, 1)
	holder.CFrame = props.CF or CFrame.new(at)
	local p = Instance.new("ParticleEmitter")
	p.Texture = "rbxasset://textures/particles/smoke_main.dds"
	for k, v in props do
		if k ~= "Box" and k ~= "CF" then
			(p :: any)[k] = v
		end
	end
	vapours[p] = p.Rate
	p.Rate *= Gfx.q.particles
	p.Parent = holder
	holder.Parent = folder
	return p
end

local function falls()
	for _, f in Atlas.falls do
		local way = V(f.dx, 0, f.dz)
		local side = way:Cross(Vector3.yAxis)
		local lip = V(f.x, f.top + 1, f.z)
		local tall = f.top - f.foot
		local s: any = { p = {}, n = {}, t = {}, f = {}, c = {} }
		local rng = Random.new(f.x // 1)
		local rows, cols = 9, 10
		local rag = {}
		for c = 0, cols do
			rag[c] = rng:NextNumber(-1, 1)
		end
		for r = 0, rows do
			local t = r / rows
			for c = 0, cols do
				local u = c / cols * 2 - 1
				local out = 3 + math.sqrt(t) * 13 + rag[c] * 2.6 * t
				s.p[#s.p + 1] = lip + way * out + side * (u * f.half * (0.8 + t * 0.45)) - V(0, tall * t + (if r == 0 then 0 else math.abs(u) * 2), 0)
				s.n[#s.n + 1] = (way + V(0, 0.4, 0)).Unit
				local bright = math.clamp(0.8 + rag[c] * 0.16 + rng:NextNumber(-0.05, 0.07), 0, 1)
				s.c[#s.c + 1] = ink(Color3.new(bright * 0.95, bright * 0.985, bright))
			end
		end
		for r = 0, rows - 1 do
			for c = 0, cols - 1 do
				local k = r * (cols + 1) + c + 1
				local m = s.f
				for _, i in { k, k + cols + 1, k + 1, k + 1, k + cols + 1, k + cols + 2 } do
					m[#m + 1] = i
				end
			end
		end
		local part, offset = Shapes.bake(s)
		if part then
			part.Name = f.name
			part.Material, part.CastShadow = M.SmoothPlastic, false
			part.Transparency = 0.08
			part.CFrame = CFrame.new(offset)
			part.Parent = folder
		end
		local foot = lip + way * 18 - V(0, tall, 0)
		smoke(foot, {
			Box = V(f.half * 2, 4, 14), CF = CFrame.lookAt(foot, foot + way),
			Rate = 5, Lifetime = NumberRange.new(5, 8), Speed = NumberRange.new(5, 11), SpreadAngle = V2(50, 50), EmissionDirection = Enum.NormalId.Top,
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 12), NumberSequenceKeypoint.new(1, 46) }),
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.75), NumberSequenceKeypoint.new(0.3, 0.72), NumberSequenceKeypoint.new(1, 1) }),
			Color = ColorSequence.new(rgb(236, 244, 250)), LightInfluence = 1, Acceleration = V(0.6, -0.4, 0), RotSpeed = NumberRange.new(-8, 8), Rotation = NumberRange.new(0, 360),
		})
		smoke(lip, {
			Box = V(f.half * 1.7, 1, 3), CF = CFrame.lookAt(lip + way * 6, lip + way * 7),
			Rate = 14, Lifetime = NumberRange.new(math.sqrt(tall / 22)), Speed = NumberRange.new(2, 5), EmissionDirection = Enum.NormalId.Front,
			Size = NumberSequence.new(5, 12), Squash = NumberSequence.new(1.2),
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0.85) }),
			Color = ColorSequence.new(rgb(248, 252, 255)), LightInfluence = 1, Acceleration = V(0, -44, 0),
		})
		breathe()
	end
end

---------------------------------------------------------------- places and what moves

local function show(shape: any, name: string, material: Enum.Material, cast: boolean, into: Instance?): BasePart?
	if #shape.f < 3 then
		return nil
	end
	local part, offset = Shapes.bake(shape)
	if part then
		part.Name, part.Material, part.CastShadow = name, material, cast
		part.CFrame = CFrame.new(offset)
		part.Parent = into or folder
	end
	return part
end

local function places()
	for _, site in Atlas.sites do
		local made = Hamlets.build(site, laid)
		local solid = show(made.solid, site.name, M.Plaster, true)
		show(made.glow, site.name .. " lights", M.Neon, false)
		local out = math.sqrt((site.x - EYE.X) ^ 2 + (site.z - EYE.Z) ^ 2)
		if solid and out < 5500 and open(site.x, site.y + 40, site.z) then -- the same again for the view from the summit
			local twin = solid:Clone()
			twin.CastShadow = false
			twin.CFrame = summit.at * solid.CFrame
			twin.Parent = summit.folder
		end
		for _, at in made.smoke do
			smoke(at, {
				Rate = 0.9, Lifetime = NumberRange.new(9, 14), Speed = NumberRange.new(3, 5), SpreadAngle = V2(6, 6),
				Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 20) }),
				Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 1) }),
				Color = ColorSequence.new(rgb(226, 226, 230)), LightInfluence = 1, Acceleration = V(0.9, 0.1, 0.4), RotSpeed = NumberRange.new(-10, 10),
			})
		end
		breathe()
	end
end

local function life()
	-- sails on the great lake, each on its own slow round
	for k = 1, 9 do
		local boat = show(Hamlets.boat(k), "Boat", M.SmoothPlastic, false, pass.growth)
		if boat then
			local rng = Random.new(k * 17)
			local mid = V(-5750 + rng:NextNumber(-500, 500), 296, -6050 - rng:NextNumber(0, 700))
			local r, pace, from = rng:NextNumber(90, 260), rng:NextNumber(0.008, 0.016), rng:NextNumber(0, 6.28)
			table.insert(movers, function(now)
				local a = from + now * pace
				local at = mid + V(math.cos(a) * r, 5.4 + math.sin(now * 0.8 + k) * 0.35, math.sin(a) * r * 0.6)
				put(boat, CFrame.lookAt(at, at + V(-math.sin(a), 0, math.cos(a) * 0.6)) * CFrame.Angles(0, 0, math.sin(now * 0.7 + k) * 0.04))
			end)
		end
	end
	-- birds: a flock over each stretch where the land opens
	local first = show(Hamlets.bird(), "Bird", M.SmoothPlastic, false, pass.growth) -- one mesh for all, drawn in one go
	if not first then
		return
	end
	for k, spot in { { -6200, 1010, -2300 }, { -5600, 900, -700 }, { -6700, 1500, 1900 }, { -5500, 640, -4200 } } do
		local birds = {}
		for b = 1, 9 do
			local bird = if k + b == 2 then first else first:Clone()
			bird.Parent = pass.growth
			birds[b] = bird
		end
		table.insert(movers, function(now)
			local a = now * 0.09 + k * 1.7
			local lead = V(spot[1] + math.cos(a) * 260, spot[2] + math.sin(now * 0.13 + k) * 22, spot[3] + math.sin(a) * 340)
			local way = V(-math.sin(a) * 260, 0, math.cos(a) * 340).Unit
			local side = way:Cross(Vector3.yAxis)
			for b, bird in birds do
				local arm = (b // 2) * (if b % 2 == 0 then 1 else -1)
				local at = lead - way * math.abs(arm) * 9 + side * arm * 8 + V(0, math.sin(now * 1.1 + b) * 1.5, 0)
				put(bird, CFrame.lookAt(at, at + way) * CFrame.Angles(0, 0, math.sin(now * 5.2 + b * 1.3) * 0.35))
			end
		end)
	end
	-- flocks and herds at pasture
	for _, herd in { { -6860, 1395, 16, "sheep" }, { -6110, -2010, 14, "sheep" }, { -6650, 2350, 9, "deer" }, { -5090, -4700, 14, "sheep" } } do
		show(Hamlets.herd(herd[1], herd[2], herd[3], herd[4], laid), "Herd", M.SmoothPlastic, false, pass.growth)
	end
end

----------------------------------------------------------------

local function build()
	stage("unpacking")
	Realm.load()
	task.wait() -- that was enough for one frame
	summit.rise = function()
		return function(x: number, z: number): number
			local lake, y = Realm.lake(x, z), Realm.height(x, z)
			if lake and y < lake + 0.5 then
				return lake - 0.7
			end
			return y - (Realm.hem(math.sqrt((x - EYE.X) ^ 2 + (z - EYE.Z) ^ 2)))
		end
	end
	plan(summit, Z0 - BLOCK * 4, function(x, z)
		local way = V(x - EYE.X, 0, z - EYE.Z)
		return way.Magnitude * (1.6 - (if way.Magnitude > 1 then way.Unit:Dot(GAZE) else 1))
	end)
	if not outline() then
		facets()
		stage("not allowed")
		summit.folder:SetAttribute("Stage", "wedges")
		return
	end
	summit.folder:SetAttribute("Stage", "outlined")
	while not Gfx.ready or State.scene == "loading" do
		task.wait(0.2)
	end
	-- Built once and for good. Auto may start on High and fall in the first ride, so only High picked by hand gets it dense.
	local dense = Gfx.q.far >= 400 and (State.setting("graphics") or 0) > 0
	local sharp, plain = if dense then 900 else 200, if dense then 4200 else 2800
	divide(summit, function(x, z)
		local out, behind = seen(x, z, TILE)
		return if behind then (if out < 3000 then 64 else 128) elseif out < sharp then 16 elseif out < plain then 32 elseif out < 7000 then 64 else 128
	end)
	local course = Courses.get("Alpine")
	ground = Land.forCourse(course, Land.Styles.Alpine)
	pass.rise = function(ox, oz, size, step)
		local close = {} -- the road, as far as it matters here
		for _, p in lanes do
			if math.abs(p.X - ox - size / 2) < size / 2 + 1000 and math.abs(p.Z - oz - size / 2) < size / 2 + 1000 then
				table.insert(close, p)
			end
		end
		return function(x: number, z: number): number
			return Realm.far(x, z, step, close, ground)
		end
	end
	local function away(x: number, z: number, half: number): number
		return math.max(apart(x, z) - half * 1.2, 0)
	end
	plan(pass, Z0, function(x, z)
		return away(x, z, TILE)
	end)
	divide(pass, function(x, z)
		local d = away(x + TILE / 2, z + TILE / 2, TILE / 2)
		return if d < 900 then (if dense then 32 else 64) elseif d < 2400 then 64 else 128
	end)
	stage("land")
	Paint.skin("woods")
	local began = os.clock()
	local busy = 3
	task.spawn(function()
		for k = 2, 1, -1 do -- the summit stands on the second
			local ok, skin = pcall(paint, TOP + (k - 1) * SPAN)
			painted[k] = ok and skin or false
			if not ok then
				warn("Slopeline country: " .. tostring(skin))
			end
			for _, block in begun do
				settle(block)
			end
		end
		busy -= 1
	end)
	for _ = 1, 2 do
		task.spawn(function()
			local ok, err = pcall(work)
			if not ok then
				warn("Slopeline country: " .. tostring(err))
			end
			busy -= 1
		end)
	end
	while busy > 0 do
		task.wait(0.1)
	end
	folder:SetAttribute("Took", os.clock() - began)
	-- Whatever there was no room for is asked for again a little later. A square that never fits
	-- leaves a gap; it does not take the rest along.
	for _ = 1, 4 do
		if #waiting == 0 or Shapes.failed then
			break
		end
		task.wait(10)
		for _, block in waiting do
			table.insert(block.set.blocks, block)
		end
		table.clear(waiting)
		work()
	end
	stage("places")
	places()
	falls()
	stage("no woods")
	while not Gfx.q.meshes do -- until the player, or Auto, turns it up
		task.wait(1)
	end
	stage("woods")
	for _ = 1, 300 do -- asked for with the land, it is there by now
		while not Gfx.q.meshes do
			task.wait(1)
		end
		sheet = Paint.skin("woods")
		if sheet or Paint.failed then
			break
		end
		task.wait(0.2)
	end
	if sheet then -- no trees at all, rather than cards with nothing on them
		slopes(dense)
	end
	summit.folder:SetAttribute("Stage", "done")
	if sheet then
		woods(if dense then 1 else 0.5)
	end
	life()
	stage("done")
	folder:SetAttribute("Trees", Country.trees)
end

-- The country round the pass road has a hole where the road runs, and the one round the summit has none:
-- each is there only while one is in it, and neither on the other courses.
function Country.show(name: string)
	place = name
	folder.Parent = if name == "Alpine" then workspace else nil
	summit.folder.Parent = if name == "Hub" then workspace else nil
end

function Country.init()
	local function set(name: string, at: CFrame): Set
		local home = Instance.new("Folder")
		home.Name = name
		local growth = Instance.new("Folder")
		growth.Name = "Growth"
		return { folder = home, growth = growth, at = at, blocks = {}, left = 0, rise = nil :: any }
	end
	pass, summit = set("SlopelineCountry", CFrame.identity), set("SlopelineSummit", Places.Land)
	folder = pass.folder
	stage("waiting")
	Country.show("Hub")
	local course = Courses.get("Alpine")
	for i = 1, course.n, 16 do
		table.insert(road, course.main.P[i])
	end
	lanes = Realm.lanes(course)
	local function adapt()
		for _, set in { pass, summit } do
			set.growth.Parent = if Gfx.q.meshes then set.folder else nil
		end
		for p, rate in vapours do
			p.Rate = rate * Gfx.q.particles
		end
	end
	State.on("Graphics", adapt)
	adapt()
	task.spawn(function()
		local ok, err = pcall(build)
		if not ok then
			stage("failed")
			warn("Slopeline country: " .. tostring(err))
		end
	end)
	local clock = 0
	RunService.Heartbeat:Connect(function(dt)
		clock += dt
		if #movers > 0 then
			local eye = workspace.CurrentCamera.CFrame.Position
			if eye.X < -3000 then
				for _, move in movers do
					move(clock, dt)
				end
				workspace:BulkMoveTo(moved, ways, Enum.BulkMoveMode.FireCFrameChanged)
				table.clear(moved)
				table.clear(ways)
			end
		end
	end)
end

return Country
