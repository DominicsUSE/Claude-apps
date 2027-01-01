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
local Crags = require(script.Parent.Crags)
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

local TILE = 1024
local BLOCK = TILE * 2
local HEM = 46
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
	rise: (number, number, number, number) -> (number, number, number, number) -> number, -- for a square: how high its corners go
	weigh: (number, number) -> number, -- how much it matters there when the drawn land is a stud off
}
type Block = {
	set: Set, x: number, z: number,
	squares: { { any } }, -- x, z, size, cells across, whether all of one size
	first: number, -- its place in the queue
	left: number, -- squares still to come
	parts: { BasePart }, wears: { number }, -- and which skin each one wears
	stand: BasePart?, -- what stands there until all of them have come
	kept: boolean?, -- and stays
	done: boolean?,
}

local folder: Folder = nil :: any
local summit: Set, pass: Set = nil :: any, nil :: any
local place = "Hub"
local vapours: { [ParticleEmitter]: number } = {} -- smoke and spray, and how much of it there is in full
local road: { Vector3 } = {}
local lanes: { Vector3 } = {}
local ground: any = nil -- the roadside's own land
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

local distances: { [number]: number } = {}
local function remote(x: number, z: number): number -- the same to 90 studs, for whoever asks often
	local i, j = x // 128, z // 128
	local key = i * 4096 + j
	local d = distances[key]
	if not d then
		d = apart(i * 128 + 64, j * 128 + 64)
		distances[key] = d
	end
	return d
end

-- The server lays ground as far as 1000 studs from the road. There this land takes over, a little lower, and within
-- 150 studs more its walls are as broken as Crags makes them. `d` is how far off the road is, `up` what Crags adds.
local function sunk(h: number, up: number, d: number): number
	return h - 11 + up * math.clamp((d - 1010) / 150, 0, 1)
end

-- What is drawn under the server's ground round the road, by squares of 512 studs: x, z, size, cells across, heights.
local under: { [number]: { any } } = {}

-- What stands near the road stands on the ground the server laid there.
local laid: any = setmetatable({
	height = function(x: number, z: number): number
		return Realm.lie(x, z, ground)
	end,
	-- The same, and further off the land as this draws it. Then how deep under that ground this one lies: whoever is
	-- too far off for the server's sees what stands there over the drop.
	drawn = function(x: number, z: number): (number, number)
		local d = remote(x, z)
		d = if d < 1350 then apart(x, z) else d
		if d > 1000 then
			return sunk(Realm.height(x, z), Crags.up(x, z), d), 0
		end
		local h = if d < 400 then Realm.lie(x, z, ground) else Realm.height(x, z)
		local q = under[(x - X0) // 512 * 64 + (z - Z0) // 512]
		if not q then
			return h, 0
		end
		local n, sheet = q[4], q[5]
		local a, b = (x - q[1]) / q[3] * n, (z - q[2]) / q[3] * n
		local i, j = math.min(a // 1, n - 1), math.min(b // 1, n - 1)
		a -= i
		b -= j
		local function at(k: number, l: number): number
			return buffer.readf32(sheet, ((j + l + 1) * (n + 3) + i + k + 1) * 4)
		end
		local low = at(0, 0) * (1 - math.max(a, b)) + at(1, 1) * math.min(a, b) + (if a > b then at(1, 0) else at(0, 1)) * math.abs(a - b)
		return h, math.max(h - low, 0)
	end,
}, { __index = Realm })

---------------------------------------------------------------- the skins

-- The painted skins are pages of patches: what players look at from near by gets a large patch, the
-- back of a far range a small one. The pass and the summit look at the same land and share them.
type Patch = Crags.Patch
local PAGE = Crags.PAGE
local HALF = TILE // 2
local ACROSS, ALONG = NX * G // TILE * 2 + 2, NZ * G // TILE * 2
local patches: { [number]: Patch } = {} -- by square of 512 studs
local pages: { { Patch } } = {}

local function numbered(x: number, z: number): number
	return math.clamp((x - X0) // HALF, 0, ACROSS - 1) * 64 + math.clamp((z - Z0) // HALF, 0, ALONG - 1)
end

-- Shares the pages out by what is seen from the summit and from the road. What the summit looks at comes first, in
-- the order of `first`: the lower, the sooner it is painted. Then what is large to a rider, near the `start` above all.
local function share(hub: any, ride: any, room: number, first: (number, number) -> number, start: Vector3)
	local CELL = 64 -- patches are cut to a multiple of this
	local side = PAGE // CELL
	-- How much of the pictures from there a square fills, how much of those from the summit, and how large a stud
	-- in it looks from there.
	local function want(x: number, z: number, size: number): (number, number, number)
		local sum, own, near = 0, 0, 0
		for a = 32, size - 32, 64 do
			for b = 32, size - 32, 64 do
				local stud, e = Crags.seen(hub, x + a, z + b)
				local _, f = Crags.seen(ride, x + a, z + b)
				own += e
				sum += math.max(e, f * 0.7) -- past the road one rides
				near = math.max(near, if e > 0 then stud else 0)
			end
		end
		return sum, own, near
	end
	local blocks = {}
	for x = X0, X0 + NX * G - 1, BLOCK do
		for z = Z0, Z0 + NZ * G // BLOCK * BLOCK - 1, BLOCK do
			local block: any = { x = x, z = z, all = 0, own = false, parts = {}, first = first(x + TILE, z + TILE), far = math.sqrt((x + TILE - start.X) ^ 2 + (z + TILE - start.Z) ^ 2) }
			for k = 0, 3 do
				local tx, tz = x + k % 2 * TILE, z + k // 2 * TILE
				local sum, own, near = want(tx, tz, TILE)
				block.all += sum
				block.own = block.own or own > 400
				if near > 0.8 and own > 15000 then -- so near by, its parts are looked at quite differently
					for q = 0, 3 do
						local hx, hz = tx + q % 2 * HALF, tz + q // 2 * HALF
						table.insert(block.parts, { hx, hz, HALF, (want(hx, hz, HALF)) })
					end
				else
					table.insert(block.parts, { tx, tz, TILE, sum })
				end
			end
			table.insert(blocks, block)
			breathe()
		end
	end
	local wants = {}
	local function cut(keen: number): number -- answers how many cells it takes
		table.clear(wants)
		local sum = 0
		for _, block in blocks do
			local list: any = { own = block.own, due = block.all / (block.far + 1000), first = block.first }
			if block.all * keen < (2 * CELL) ^ 2 then
				list[1] = { block.x, block.z, BLOCK, math.max(math.ceil(math.sqrt(block.all * keen) / CELL), 1) }
			else
				for k, w in block.parts do
					list[k] = { w[1], w[2], w[3], math.clamp(math.round(math.sqrt(w[4] * keen) / CELL), 1, side) }
				end
				table.sort(list, function(a, b)
					return a[4] > b[4]
				end)
			end
			for _, w in ipairs(list) do
				sum += w[4] ^ 2
			end
			table.insert(wants, list)
		end
		return sum
	end
	-- Finds every patch its place. Those of a block go on one page if they can, so that its land can be one part.
	local function deal(): boolean
		table.sort(wants, function(a, b)
			if a.own ~= b.own then
				return a.own
			end
			return if a.own then a.first < b.first else a.due > b.due
		end)
		local taken = table.create(room * side * side, false)
		local function fit(w: any, page: number): boolean
			local n = w[4]
			local from = (page - 1) * side * side
			for v = 0, side - n do
				for u = 0, side - n do
					local free = true
					for q = 0, n * n - 1 do
						if taken[from + (v + q // n) * side + u + q % n + 1] then
							free = false
							break
						end
					end
					if free then
						for q = 0, n * n - 1 do
							taken[from + (v + q // n) * side + u + q % n + 1] = true
						end
						w[5], w[6], w[7] = page, u * CELL, v * CELL
						return true
					end
				end
			end
			return false
		end
		for _, list in wants do
			breathe()
			local found = false
			for page = 1, room do
				local were = table.clone(taken)
				found = true
				for _, w in ipairs(list) do
					found = found and fit(w, page)
				end
				if found then
					break
				end
				taken = were
			end
			for _, w in ipairs(if found then {} else list) do
				found = false
				for page = 1, room do
					found = found or fit(w, page)
				end
				if not found then
					return false
				end
			end
		end
		return true
	end
	local keen = 4
	while cut(keen) > room * side * side do
		keen *= 0.95
		breathe()
	end
	while not deal() do
		keen *= 0.97
		cut(keen)
		breathe()
	end
	for _, list in wants do
		for _, w in ipairs(list) do
			local x, z, size = w[1], w[2], w[3]
			-- The grid's last cells, too few for a square of their own, go with the squares before them.
			local deep = if z + size == Z0 + NZ * G // TILE * TILE then Z0 + NZ * G - z else size
			local patch: Patch = { x = x, z = z, sx = size, sz = deep, n = w[4] * CELL, page = w[5], u = w[6], v = w[7], down = {}, along = {} }
			local function look(px: number, pz: number): number
				return math.max((Crags.seen(hub, px, pz)), (Crags.seen(ride, px, pz)))
			end
			local peak = 0
			for a = 32, size - 32, 64 do
				for b = 32, size - 32, 64 do
					peak = math.max(peak, look(x + a, z + b))
				end
			end
			Crags.spread(patch, function(px, pz)
				return if peak > 0 then math.min(look(px, pz) / peak * 1.5, 1) else 1
			end)
			for a = 0, size - 1, HALF do
				for b = 0, size - 1, HALF do
					patches[numbered(x + a, z + b)] = patch
				end
			end
			pages[patch.page] = pages[patch.page] or {}
			table.insert(pages[patch.page], patch)
			breathe()
		end
	end
end

-- The rivers of a patch. High up they are frozen, and only a dull band of ice shows where they fall.
local function stream(p: Patch, pixels: buffer)
	for _, run in Atlas.rivers do
		for k = 1, #run - 7, 4 do
			local x1, z1, y1, w1, x2, z2, y2 = run[k], run[k + 1], run[k + 2], run[k + 3], run[k + 4], run[k + 5], run[k + 6]
			if x1 > p.x and z1 > p.z and x1 < p.x + p.sx and z1 < p.z + p.sz then
				local long = math.max(math.sqrt((x2 - x1) ^ 2 + (z2 - z1) ^ 2), 0.1)
				local white = math.clamp((y1 - y2) / long * 1.5 - 0.15, 0, 1)
				local ice = math.clamp((y1 - 900) / 160, 0, 1)
				local u1, v1 = Crags.spot(p, x1, z1)
				local u2, v2 = Crags.spot(p, math.clamp(x2, p.x, p.x + p.sx), math.clamp(z2, p.z, p.z + p.sz))
				local uw = Crags.spot(p, math.min(x1 + 16, p.x + p.sx), z1)
				local out = math.clamp(w1 * (uw - u1) * PAGE / 16, 0.55, 6)
				local steps = math.max(math.ceil(math.max(math.abs(u2 - u1), math.abs(v2 - v1)) * PAGE * 2), 1)
				local r, g, b = 64 + white * (150 - ice * 40), 126 + white * (104 - ice * 24), 142 + white * (98 - ice * 14)
				local much = 1 - ice * (0.45 + white * 0.25)
				for t = 0, steps do
					local cx, cz = (u1 + (u2 - u1) * t / steps) * PAGE, (v1 + (v2 - v1) * t / steps) * PAGE
					for yy = math.max(math.floor(cz - out), p.v), math.min(math.floor(cz + out), p.v + p.n - 1) do
						for xx = math.max(math.floor(cx - out), p.u), math.min(math.floor(cx + out), p.u + p.n - 1) do
							if (xx + 0.5 - cx) ^ 2 + (yy + 0.5 - cz) ^ 2 <= out * out + 0.3 and (ice < 0.5 or (xx * 7 + yy * 13) % 5 > 1) then
								local at = (yy * PAGE + xx) * 4
								local a = if ice > 0 then math.min(much / steps * 2, 1) else 1
								local o = buffer.readu32(pixels, at)
								local r0, g0, b0 = o % 256, o // 256 % 256, o // 65536 % 256
								buffer.writeu32(pixels, at, 0xFF000000 + (r0 + (r - r0) * a) // 1 + (g0 + (g - g0) * a) // 1 * 256 + (b0 + (b - b0) * a) // 1 * 65536)
							end
						end
					end
				end
				breathe()
			end
		end
		breathe()
	end
end

local function paint(page: number): any?
	local pixels = buffer.create(PAGE * PAGE * 4)
	buffer.fill(pixels, 0, 220)
	for _, patch in pages[page] do
		Crags.paint(patch, pixels)
		stream(patch, pixels)
	end
	local image = AssetService:CreateEditableImage({ Size = V2(PAGE, PAGE) })
	if not image then
		return nil
	end
	image:WritePixelsBuffer(Vector2.zero, V2(PAGE, PAGE), pixels)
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

-- The patch a square wears.
local function skinned(x: number, z: number, size: number): Patch
	local cx, cz = inside(x + size / 2, z + size / 2)
	return patches[numbered(cx, cz)]
end

local PALE = 125 * 65536 -- a colour as light as this is snow

-- Adds one square of land to a shape, `n` cells wide at its finest. `inked` gives every triangle a colour instead of a
-- place on a skin: that of its corners where they agree, else that of the two that do, so that rock ends where snow begins.
local function tile(set: Set, s: any, ox: number, oz: number, size: number, n: number, even: boolean, inked: boolean)
	local step = size / n
	local patch = if inked then nil :: any else skinned(ox, oz, size)
	local tints: { number }? = if inked then table.create((n + 1) ^ 2, 0) else nil
	local sheet = Crags.sheet(ox, oz, n, size, set.rise(ox, oz, size, step), inside, tints)
	local w = n + 3
	local function h(i: number, j: number): number
		return buffer.readf32(sheet, ((j + 1) * w + i + 1) * 4)
	end
	if even and not inked then
		for a = ox, ox + size - 1, 512 do
			for b = oz, oz + size - 1, 512 do
				under[(a - X0) // 512 * 64 + (b - Z0) // 512] = { ox, oz, size, n, sheet }
			end
		end
	end
	local ids, hems = {}, {}
	local function corner(i: number, j: number, tint: number?): number
		local key = (j * (n + 1) + i) * 2 ^ 24 + (tint or 0)
		if ids[key] then
			return ids[key]
		end
		local x, z = ox + i * step, oz + j * step
		local cx, cz = inside(x, z)
		local k = #s.p + 1
		ids[key] = k
		s.p[k] = V(x, h(i, j), z)
		s.n[k] = V(h(i - 1, j) - h(i + 1, j), step * 2, h(i, j - 1) - h(i, j + 1)).Unit
		if tint then
			s.c[k] = tint
		else
			s.t[k] = V2(Crags.spot(patch, cx, cz))
		end
		return k
	end
	local f = s.f
	local function add(a: number, b: number, c: number)
		local m = #f
		f[m + 1], f[m + 2], f[m + 3] = a, b, c
	end
	local function under(k: number): number -- a hem below the edge closes the gap to a coarser neighbour
		local q = hems[k]
		if not q then
			q = #s.p + 1
			hems[k] = q
			s.p[q], s.n[q] = s.p[k] - V(0, HEM, 0), s.n[k]
			if inked then
				s.c[q] = s.c[k]
			else
				s.t[q] = s.t[k]
			end
		end
		return q
	end
	local function take(ax: number, ay: number, bx: number, by: number, cx: number, cy: number)
		local a, b, c
		if tints then
			local t1, t2, t3 = tints[ay * (n + 1) + ax + 1], tints[by * (n + 1) + bx + 1], tints[cy * (n + 1) + cx + 1]
			local w1, w2, w3 = t1 > PALE, t2 > PALE, t3 > PALE
			if w1 ~= w2 or w2 ~= w3 then
				t1, t2, t3 = if w1 ~= w2 and w1 ~= w3 then t2 else t1, if w2 ~= w1 and w2 ~= w3 then t3 else t2, if w3 ~= w1 and w3 ~= w2 then t1 else t3
			end
			a, b, c = corner(ax, ay, t1), corner(bx, by, t2), corner(cx, cy, t3)
		else
			a, b, c = corner(ax, ay), corner(bx, by), corner(cx, cy)
		end
		add(a, b, c)
		for q = 1, 3 do
			local x1, y1, x2, y2, k1, k2 = ax, ay, bx, by, a, b
			if q == 2 then
				x1, y1, x2, y2, k1, k2 = bx, by, cx, cy, b, c
			elseif q == 3 then
				x1, y1, x2, y2, k1, k2 = cx, cy, ax, ay, c, a
			end
			if x1 == x2 and (x1 == 0 or x1 == n) or y1 == y2 and (y1 == 0 or y1 == n) then
				local u1, u2 = under(k1), under(k2)
				add(k1, k2, u2)
				add(k1, u2, u1)
			end
		end
		if #f % 384 == 0 then
			breathe()
		end
	end
	if even then
		for j = 0, n - 1 do
			for i = 0, n - 1 do
				take(i, j, i, j + 1, i + 1, j + 1)
				take(i, j, i + 1, j + 1, i + 1, j)
			end
		end
	else
		Crags.cut(n, sheet, function(i, j)
			local cx, cz = inside(ox + i * step, oz + j * step)
			return set.weigh(cx, cz)
		end, step, take)
	end
end

-- Makes squares that wear the same page, in as few parts as is good, and hands each part to `take`. What there was no
-- room for is added to `missed`.
local function lay(set: Set, squares: { { any } }, inked: boolean, take: (BasePart, number) -> (), missed: { any })
	local shape: any, held
	local function begin()
		shape, held = { p = {}, n = {}, t = {}, f = {}, c = if inked then {} else nil }, {}
	end
	local function finish()
		local low, high = math.huge, -math.huge
		for _, p in shape.p do
			low, high = math.min(low, p.Y), math.max(high, p.Y)
		end
		breathe()
		if high - low > 2000 or #shape.f > 57000 then -- a mesh may be 2048 studs tall and have 20,000 triangles at most
			if #held > 1 then
				for _, q in held do
					lay(set, { q }, inked, take, missed)
				end
				return
			end
			local x, z, size, n, even = table.unpack(held[1])
			if size > 128 then
				for k = 0, 3 do
					lay(set, { { x + k % 2 * size / 2, z + k // 2 * size / 2, size / 2, n // 2, even } }, inked, take, missed)
				end
				return
			end
		end
		local part, offset = Shapes.bake(shape, nil, inked)
		if not part then
			table.move(held, 1, #held, #missed + 1, missed)
			return
		end
		part.Name = "Land"
		part.Material = M.Plaster -- dull; plastic shines on wet-looking walls
		part.Color = rgb(255, 255, 255)
		part.CastShadow, part.DoubleSided = false, false
		part.CFrame = set.at * CFrame.new(offset)
		take(part, if inked then 0 else skinned(held[1][1], held[1][2], held[1][3]).page)
	end
	begin()
	for k, q in squares do
		tile(set, shape, q[1], q[2], q[3], q[4], q[5], inked)
		table.insert(held, q)
		if k == #squares or #shape.f > 12000 then -- larger ones take too much of a frame
			finish()
			begin()
		end
	end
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
		block.kept = true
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
	if block.stand and not block.kept then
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
		if #set.blocks == 0 then -- the other view has time, the skins of this one have not
			while #painted < #pages do
				task.wait()
			end
			set = if set == pass then summit else pass
		end
		local block = table.remove(set.blocks, 1)
		if not block then
			break
		end
		table.insert(begun, block)
		local again, alike = {}, {}
		for _, q in block.squares do
			local page = skinned(q[1], q[2], q[3]).page
			alike[page] = alike[page] or {}
			table.insert(alike[page], q)
		end
		for _, squares in alike do
			lay(block.set, squares, false, function(part, which)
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

-- Cuts them into squares. `detail` says how many cells a square of 1024 studs at a place is to have at
-- its finest, and whether they are all to be of one size.
-- With no cells at all in the whole of a block, what stands in for it is good enough for good.
local function divide(set: Set, detail: (number, number) -> (number, boolean))
	for _, block in set.blocks do
		breathe()
		local most, single = 0, true
		for k = 0, 3 do
			local x, z = block.x + k % 2 * TILE, block.z + k // 2 * TILE
			local n, even = detail(x, z)
			most = math.max(most, n)
			single = single and not even and skinned(x, z, TILE) == skinned(block.x, block.z, TILE)
			local parts = if skinned(x, z, HALF) == skinned(x + HALF, z + HALF, HALF) then 1 else 2 -- a square wears one patch
			for q = 0, parts * parts - 1 do
				table.insert(block.squares, { x + q % parts * TILE / parts, z + q // parts * TILE / parts, TILE / parts, math.max(n, 16) // parts, even })
			end
		end
		if most == 0 and block.stand then
			block.squares = {}
			block.kept = true
		elseif single and most <= 32 then -- far off, four squares are one thing to draw
			block.squares = { { block.x, block.z, BLOCK, math.max(most * 2, 16), false } }
		end
		block.left = #block.squares
	end
end

---------------------------------------------------------------- the view from the summit

local EYE = Places.Land:PointToObjectSpace(Places.Hub) -- the village, on the country's own map
local GAZE = Places.Land:VectorToObjectSpace(-Places.Showroom.LookVector) -- where the menu looks

-- How many pixels a stud at one stud has that way: the menu looks through a longer lens.
local function lens(dx: number, dz: number): number
	return if dx * GAZE.X + dz * GAZE.Z > 0.85 * math.sqrt(dx * dx + dz * dz) then 1500 else 771
end

-- How far a square of land is from the village, and whether it lies behind it, where the village's own
-- crest hides all but the tops.
local function seen(x: number, z: number, size: number): (number, boolean)
	local dx, dz = math.max(x - EYE.X, EYE.X - x - size, 0), math.max(z - EYE.Z, EYE.Z - z - size, 0)
	local way = Places.Land:VectorToWorldSpace(V(x + size / 2 - EYE.X, 0, z + size / 2 - EYE.Z))
	return math.sqrt(dx * dx + dz * dz), way.Z > size * 0.7 and way.Z > math.abs(way.X) * 0.25
end

-- Whether anyone on the plaza can see a place.
local hidden = 130 -- how far off the last crest stood that hid one: it mostly hides the next one too
local function open(x: number, y: number, z: number): boolean
	local dx, dz = x - EYE.X, z - EYE.Z
	local d = math.sqrt(dx * dx + dz * dz)
	local function hides(t: number): boolean
		return Realm.height(EYE.X + dx * t / d, EYE.Z + dz * t / d) > EYE.Y + 8 + (y - EYE.Y - 8) * t / d
	end
	if hidden <= d - 40 and hides(hidden) then
		return false
	end
	for t = 130, d - 40, 48 do
		if hides(t) then
			hidden = t
			return false
		end
	end
	return true
end

-- Low land made of wedges, for where Roblox does not allow meshes made in the game.
local function facets(set: Set)
	local STEP = 512
	local function corner(i: number, j: number): Vector3
		local x, z = X0 + i * STEP, Z0 + j * STEP
		local cx, cz = inside(x, z)
		if set == pass then
			local low = math.max(Realm.height(cx, cz), Realm.lake(cx, cz) or 0)
			if apart(x, z) < 1000 + STEP * 1.5 then -- it runs on under the server's ground, so nothing round it may be lower
				for a = -STEP, STEP, 64 do
					for b = -STEP, STEP, 64 do
						low = math.min(low, laid.height(inside(x + a, z + b)))
					end
				end
			end
			return V(x, low - 11, z)
		end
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
		local r, g, bl = Crags.plain(cx, cz, h, slope)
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
				w.CFrame = set.at * CFrame.fromMatrix((tip + b) / 2 - up * 1.5, back:Cross(z), back, z)
				w.Color, w.Material = rgb(r // 1, g // 1, bl // 1), material
				w.Parent = set.folder
			end
		end
	end
	for i = 0, math.ceil(NX * G / STEP) - 1 do
		for j = if set == pass then 0 else -8, math.ceil(NZ * G / STEP) - 1 do
			local out, behind = seen(X0 + i * STEP, Z0 + j * STEP, STEP)
			local shown = not behind or out < 2500
			if set == pass then
				shown = apart(X0 + (i + 0.5) * STEP, Z0 + (j + 0.5) * STEP) > 1000 - STEP * 0.75
			end
			if shown then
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

-- The whole of a view at once, in the colours of its corners: enough to look at while the skins are
-- painted and the finer squares are made. False if there can be no meshes.
local function outline(set: Set): boolean
	local next, busy = 0, 3
	local function sketch()
		while next < #set.blocks and not Shapes.failed do
			next += 1
			local block = set.blocks[next]
			local out, behind = seen(block.x, block.z, BLOCK)
			-- Cells of some 14 pixels: smaller ones where the menu looks, for its lens is longer
			local n = 2 ^ math.round(math.log(BLOCK / 14 * lens(block.x + TILE - EYE.X, block.z + TILE - EYE.Z) / (out + 1), 2))
			n = if set == pass then 32 elseif block.z < Z0 then 8 elseif behind then 16 else math.clamp(n, 16, 128)
			-- Near the road it is as even as the finer land will be: that is how it stays under the server's ground
			lay(set, { { block.x, block.z, BLOCK, n, set == pass and block.first < 1010 } }, true, function(part)
				part.Parent = block.stand or set.folder -- one that is too tall comes in several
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
-- gullies of steep ground, where the avalanches run. Then how near the woods are, and how high the spot lies, if
-- there is any wood at all.
local function thickness(x: number, z: number): (number, number, number)
	local sum, near = 0, 0
	for k = 0, 3 do
		local a, b = Realm.wood(x + (k % 2 - 0.5) * 22, z + (k // 2 - 0.5) * 22)
		sum += a / 4
		near = math.max(near, b)
	end
	if sum == 0 then
		return 0, near, 0
	end
	local h = Realm.height(x, z)
	local e, w, n, so = Realm.height(x + 26, z), Realm.height(x - 26, z), Realm.height(x, z - 26), Realm.height(x, z + 26)
	local slope = math.sqrt((e - w) ^ 2 + (n - so) ^ 2) / 52
	local hollow = math.clamp(((e + w + n + so) / 4 - h) / 5, -0.4, 1) * math.clamp(slope * 1.6 - 0.5, 0, 1)
	return sum * 1.15 + math.noise(x / 41, z / 41, 9.1) * 0.3 - hollow * 0.8 - math.clamp(slope - 1.15, 0, 1), near, h
end

-- The trees of a square. `far` tells how far off a spot is seen from, `lie` how high the ground is drawn there. `eye`:
-- from where alone it is seen, if from one place, and `shown` whether a spot is, given the lie of the land. Further off
-- than `strips` the inside of a wood comes by the strip.
local PLOT = 128
local function grow(x0: number, z0: number, wide: number, wider: number, strips: number, far: (number, number) -> number, lie: (number, number) -> (number, number?), eye: Vector3?, shown: ((number, number, number) -> boolean)?): any
	local rng = Random.new(x0 * 7 + z0)
	local s: any = { p = {}, n = {}, t = {}, f = {} }
	local d = 0
	-- Something at a spot if the woods want it there. False when that is a strip and the wood too thin for one.
	local function sow(x: number, z: number, strip: boolean): boolean
		local roll, pick, turn, size = rng:NextNumber(), rng:NextNumber(), rng:NextNumber(0, 6.28), rng:NextNumber()
		local thick, near, h = thickness(x, z)
		-- Shoulder to shoulder within; at the edge fewer and smaller ones, and a few on their own beyond it
		local full = math.clamp((thick - 0.2) / 0.35, 0, 1)
		if near <= 0.12 or thick < 0.08 or #s.f > 57000 then
			return true
		elseif strip and full < 0.7 then
			return false
		elseif roll > math.max(full * full, 0.04) then
			return true
		end
		local lake = Realm.lake(x, z)
		if lake and h < lake + 5 or shown and not shown(x, z, h) then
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
			a, b = V(a.X, lie(a.X, a.Z) - 6, a.Z), V(b.X, lie(b.X, b.Z) - 6, b.Z)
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
		local y, drop = lie(x, z)
		if drop then -- set deeper into the wood where it would hang over a drop, and not there at all over a large one
			local down = math.min(drop, tall * 0.2)
			if drop - down > 22 then
				return true
			end
			y -= down
		end
		local yaw = if eye then math.atan2(eye.X - x, eye.Z - z) + (turn - 3.14) * 0.15 else turn
		-- Further off the land is drawn in larger pieces, so there its roots go deeper
		tree(s, V(x, y - (if d < 1000 then 2 else 5), z), kind, white, tall, yaw, if eye then 1 elseif d < 800 then 3 else 2, d < 650, eye == nil)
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
		if not plant(pass, grow(spot[1], spot[2], spot[4], if share < 1 then 1.2 else 1, 1300, apart, laid.drawn), d < 700) then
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
					return Realm.height(x, z) + Crags.up(x, z)
				end, EYE, function(x, z, h)
					return x > X0 + RIM and z > Z0 + RIM and x < X0 + NX * G - RIM and z < Z0 + NZ * G - RIM and (x - EYE.X) ^ 2 + (z - EYE.Z) ^ 2 > (Realm.CROWN + 30) ^ 2 and open(x, h + 45, z)
				end), false) then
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
		local frozen = f.foot > 900 -- up in the snow it hangs there as ice, grey-blue and without spray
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
				s.c[#s.c + 1] = ink(if frozen then Color3.new(bright * 0.66, bright * 0.76, bright * 0.82) else Color3.new(bright * 0.84, bright * 0.88, bright * 0.9))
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
			part.Material, part.CastShadow = M.Plaster, false -- anything smooth flashes when the sun stands low
			part.CFrame = CFrame.new(offset)
			part.Parent = folder
		end
		breathe()
		if frozen then
			continue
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
	Crags.load(breathe, { { EYE.X, EYE.Z, Realm.CROWN + 60 } })
	local sight = Crags.sight()
	for _, way in { V(0, 12, 0), V(-46, 8, -74), V(46, 8, -74) } do -- from the middle of the plaza and from the gates
		Crags.look(sight, EYE + Places.Land:VectorToObjectSpace(way), 380, 11000, 540, 1 / 3, lens)
	end
	Crags.widen(sight)
	summit.rise = function()
		return function(x: number, z: number, h: number, up: number): number
			local lake = Realm.lake(x, z)
			if lake and h < lake + 0.5 then
				return lake - 0.7
			end
			return h + up - (Realm.hem(math.sqrt((x - EYE.X) ^ 2 + (z - EYE.Z) ^ 2)))
		end
	end
	local function heed(off: number): (number, number) -> number -- `off` is how many pixels the land may be out
		return function(x, z)
			if (x - EYE.X) ^ 2 + (z - EYE.Z) ^ 2 < (Realm.CROWN + 60) ^ 2 then
				return 2 -- it has to meet the village's own ground there
			end
			return math.max((Crags.seen(sight, x, z)), 0.012) / off
		end
	end
	summit.weigh = heed(4.5)
	local function first(x: number, z: number): number -- what the menu looks at before all else
		local way = V(x - EYE.X, 0, z - EYE.Z)
		return way.Magnitude * (1.6 - (if way.Magnitude > 1 then way.Unit:Dot(GAZE) else 1))
	end
	plan(summit, Z0 - BLOCK * 4, first)
	if not outline(summit) then
		facets(summit)
		ground = Land.forCourse(Courses.get("Alpine"), Land.Styles.Alpine)
		facets(pass)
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
	summit.weigh = heed(if dense then 1.8 else 2.6)
	local course = Courses.get("Alpine")
	local ride = Crags.sight()
	for k = 0.5, 7.5 do
		local p = course.main.P[math.round(k / 8 * course.n)]
		Crags.look(ride, p + V(0, 8, 0), 900, 7000, 270, 1, function()
			return 540 -- in passing nobody looks as closely
		end)
	end
	share(sight, ride, if dense then 20 elseif Gfx.level > 1 then 14 else 8, first, lanes[1])
	divide(summit, function(x, z)
		if z < Z0 then -- its mirror image, behind the haze
			return 0, false
		end
		local best = 0
		for a = 32, TILE, 128 do
			for b = 32, TILE, 128 do
				local cx, cz = inside(x + a, z + b)
				best = math.max(best, (Crags.seen(sight, cx, cz)))
			end
		end
		return (if best > 0.7 then 128 elseif best > 0.28 then 64 elseif best > 0 or seen(x, z, TILE) < 1500 then 32 else 0), false
	end)
	ground = Land.forCourse(course, Land.Styles.Alpine)
	pass.rise = function(ox, oz, size, step)
		-- The road, as far as it matters here, and a few points of it, enough to tell how far off it is.
		local close, some, memo = {}, {}, {}
		for k, p in lanes do
			if math.abs(p.X - ox - size / 2) < size / 2 + 1200 and math.abs(p.Z - oz - size / 2) < size / 2 + 1200 then
				table.insert(close, p)
				if k % 8 == 0 then
					table.insert(some, p)
				end
			end
		end
		return function(x: number, z: number, h: number, up: number): number
			local d = remote(x, z)
			if d < 1350 then
				d = math.huge
				for _, p in some do
					local q = (p.X - x) ^ 2 + (p.Z - z) ^ 2
					d = if q < d then q else d
				end
				d = math.sqrt(d)
			end
			if d > 1000 then
				local lake = Realm.lake(x, z)
				return if lake and h < lake + 0.5 then lake - 0.7 else sunk(h, up, d)
			end
			return Realm.far(x, z, math.max(step, 32), if d > 400 then some else close, ground, memo)
		end
	end
	local function away(x: number, z: number, half: number): number
		return math.max(apart(x, z) - half * 1.2, 0)
	end
	local off = if dense then 3 else 5
	pass.weigh = function(x, z)
		return 771 / math.max(remote(x, z), 900) / off
	end
	plan(pass, Z0, function(x, z)
		return away(x, z, TILE)
	end)
	divide(pass, function(x, z)
		local d = away(x + TILE / 2, z + TILE / 2, TILE / 2)
		if d < 900 then
			return if dense then 32 else 16, true
		end
		return if d < 2400 and dense then 64 else 32, false
	end)
	outline(pass) -- who joins may be on the road long before its skins are painted
	stage("land")
	Paint.skin("woods")
	local began = os.clock()
	local busy = 3
	task.spawn(function()
		for k = 1, #pages do
			local ok, skin = pcall(paint, k)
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
	-- Trees need their painted sheet: without it none at all, rather than cards with nothing on them.
	local function wooded(): boolean
		for _ = 1, 300 do -- asked for with the land, it is there by now
			sheet = sheet or Paint.skin("woods")
			if sheet or Paint.failed or not Gfx.q.meshes then
				break
			end
			task.wait(0.2)
		end
		return sheet ~= nil
	end
	-- Whoever stands in the village sees no land round the pass road, so its houses and trees go before that.
	while busy > 0 and summit.left > 0 do
		task.wait(0.1)
	end
	places()
	if Gfx.q.meshes and wooded() then
		slopes(dense)
		summit.folder:SetAttribute("Stage", "done")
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
	-- Nothing is laid or painted from here on, and the plans of the skins are large.
	table.clear(patches)
	table.clear(pages)
	table.clear(begun)
	falls()
	stage("no woods")
	local late = not sheet
	repeat
		while not Gfx.q.meshes do -- until the player, or Auto, turns it up
			task.wait(1)
		end
	until wooded() or Gfx.q.meshes
	stage("woods")
	if late and sheet then
		slopes(dense)
	end
	summit.folder:SetAttribute("Stage", "done")
	if sheet then
		woods(if dense then 1 else 0.5)
	end
	table.clear(under)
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
		return { folder = home, growth = growth, at = at, blocks = {}, left = 0, rise = nil :: any, weigh = nil :: any }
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
