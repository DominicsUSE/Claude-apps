--!nonstrict
--!native
--!optimize 2
-- The Alpine country as riders see it from afar. The server lays real terrain near the road;
-- this draws everything past it: the ranges and the great lake as one worn landscape with a
-- painted skin, the woods, the towns and ruins, the falls, and what moves among them.
-- Heights and names come from Shared/Realm. Built once, while the player is in the menu.

local AssetService = game:GetService("AssetService")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Courses = require(Shared.Courses)
local Land = require(Shared.Land)
local Noise = require(Shared.Noise)
local Realm = require(Shared.Realm)
local Gfx = require(script.Parent.Gfx)
local Hamlets = require(script.Parent.Hamlets)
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

local folder: Folder = nil :: any
local growth: Folder = nil :: any -- the woods and what lives there: away while the preset has no meshes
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

local since = 0
local function breathe()
	if os.clock() - since > (if State.scene == "ride" then 0.002 else 0.006) then
		task.wait()
		since = os.clock()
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

-- One square of the painted map: rock in its layers, snow where it can lie, woods, meadows,
-- beaches and water, darker in every gully.
local function paint(z0: number): any?
	local grid, waters, woods = Realm.grids()
	local pixels = buffer.create(SKIN * SKIN * 4)
	local function h(i: number, j: number): number
		return buffer.readf32(grid, (math.clamp(j, 0, NZ - 1) * NX + math.clamp(i, 0, NX - 1)) * 4)
	end
	local steep, hollow = table.create(NX, 0), table.create(NX, 0)
	for y = 0, SKIN - 1 do
		local z = z0 + (y + 0.5) * PIXEL
		local w = (z - Z0) / G - 0.5
		local j = math.floor(w)
		local b = w - j
		for i = 0, NX - 1 do -- slope and hollows along this row
			local function mid(k: number, m: number): number -- between two rows of the grid
				return h(k, m) * (1 - b) + h(k, m + 1) * b
			end
			local n, south = mid(i, j - 1), mid(i, j + 1)
			local l, r = mid(i - 1, j), mid(i + 1, j)
			steep[i + 1] = math.sqrt((r - l) ^ 2 + (south - n) ^ 2) / (2 * G)
			hollow[i + 1] = math.clamp((mid(i, j) * 4 - n - south - mid(i - 2, j) - mid(i + 2, j)) / 90, -0.42, 0.24)
		end
		for x = 0, SKIN - 1 do
			local px = X0 + (x + 0.5) * PIXEL
			local u = (px - X0) / G - 0.5
			local i = math.floor(u)
			local a = u - i
			local i1, i2 = math.clamp(i, 0, NX - 1) + 1, math.clamp(i + 1, 0, NX - 1) + 1
			local high = (h(i, j) * (1 - a) + h(i + 1, j) * a) * (1 - b) + (h(i, j + 1) * (1 - a) + h(i + 1, j + 1) * a) * b
			local slope = steep[i1] * (1 - a) + steep[i2] * a
			local shade = 1 + hollow[i1] * (1 - a) + hollow[i2] * a
			local grain = math.noise(px / 23, z / 23, 4.7)
			local broad = math.noise(px / 210, z / 210, 1.9)
			local at = math.clamp(math.floor(w + 0.5), 0, NZ - 1) * NX + math.clamp(math.floor(u + 0.5), 0, NX - 1)
			local r, g, bl
			local lake = buffer.readu8(waters, at)
			local level = if lake > 0 then Atlas.levels[lake] else -1e9
			if high < level + 0.5 then
				local deep = math.clamp((level - high) / 26, 0, 1)
				r, g, bl = 74 - deep * 44, 136 - deep * 58, 142 - deep * 44
				shade = 1
			else
				-- meadow, drier and browner as it climbs
				local t = math.clamp((high - 420) / 700 + broad * 0.35, 0, 1)
				r, g, bl = 98 + t * 36 + grain * 14, 120 - t * 8 + grain * 12, 52 + t * 22 + grain * 6
				local wood = buffer.readu8(woods, at) % 16 / 15
				if wood > 0.12 then
					local k = math.clamp((wood + grain * 0.5) * 1.5, 0, 1)
					local young = math.clamp((broad + math.noise(px / 95, z / 95, 7.7)) * 1.6 - 0.25, 0, 1) * (if high < 960 then 1 else 0)
					r += (44 + young * 34 - r) * k
					g += (62 + young * 28 - g) * k
					bl += (48 + young * 8 - bl) * k
				end
				local snowy = math.clamp((high - Realm.snowline(px, z)) / 90 + 0.5, 0, 1) * math.clamp((1.28 + grain * 0.35 - slope) * 3, 0, 1)
				if wood > 0.3 then
					snowy *= 0.62
				end
				local rock = math.clamp((slope - 0.92 - grain * 0.25) * 3.4, 0, 1)
				local layer = math.sin((high + broad * 90) / 34) * 0.6 + math.noise(px / 90, high / 95, z / 90) * 1.4
				r += (112 + layer * 15 + grain * 14 - r) * rock
				g += (111 + layer * 13 + grain * 13 - g) * rock
				bl += (116 + layer * 10 + grain * 13 - bl) * rock
				r += (234 - r) * snowy
				g += (240 - g) * snowy
				bl += (248 - bl) * snowy
				if high < level + 7 then
					r, g, bl = 178, 164, 128
				end
			end
			r, g, bl = math.clamp(r * shade, 0, 255), math.clamp(g * shade, 0, 255), math.clamp(bl * shade, 0, 255)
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

local function tile(ox: number, oz: number, size: number, step: number, z0: number): any
	local s = { p = {}, n = {}, t = {}, f = {} }
	local n = size // step
	local ids = {}
	local close = {} -- the road, as far as it matters here
	for _, p in lanes do
		if math.abs(p.X - ox - size / 2) < size / 2 + 1000 and math.abs(p.Z - oz - size / 2) < size / 2 + 1000 then
			table.insert(close, p)
		end
	end
	local function put(x: number, z: number, sunk: number): number
		local cx, cz = math.clamp(x, X0 + RIM, X0 + NX * G - RIM), math.clamp(z, Z0 + RIM, Z0 + NZ * G - RIM)
		local e = math.max(step * 0.5, 16)
		local normal = V(Realm.height(cx - e, cz) - Realm.height(cx + e, cz), e * 2, Realm.height(cx, cz - e) - Realm.height(cx, cz + e)).Unit
		local lake = Realm.lake(cx, cz)
		if lake and Realm.height(cx, cz) < lake + 0.5 then
			normal = Vector3.yAxis
		end
		local k = #s.p + 1
		s.p[k], s.n[k] = V(cx, Realm.far(cx, cz, step, close, ground) - sunk, cz), normal
		s.t[k] = V2((cx - X0) / SPAN, math.clamp((cz - z0) / SPAN, 0.0005, 0.9995))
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

local function land(fine: boolean): boolean
	local skins = {}
	for k = 0, 1 do
		stage("skin " .. k + 1)
		skins[k + 1] = paint(TOP + k * SPAN)
	end
	local list = {}
	local function away(x: number, z: number): number
		return math.max(apart(x + TILE / 2, z + TILE / 2) - TILE * 0.6, 0)
	end
	for X = X0, X0 + NX * G - 1, TILE * 2 do
		for Z = Z0, Z0 + NZ * G - 1, TILE * 2 do
			local four, least = {}, math.huge
			for k = 0, 3 do
				local x, z = X + k % 2 * TILE, Z + k // 2 * TILE
				local d = away(x, z)
				least = math.min(least, d)
				four[k + 1] = { x, z, if d < 900 then (if fine then 32 else 64) elseif d < 2400 then 64 else 128, d, TILE }
			end
			if least < 2400 then
				table.move(four, 1, 4, #list + 1, list)
			else -- far off, four squares are one thing to draw
				table.insert(list, { X, Z, 128, least, TILE * 2 })
			end
		end
	end
	table.sort(list, function(a, b)
		return a[4] < b[4]
	end)
	local missing = {}
	-- A mesh may be 2048 studs tall at most, so the sheerest squares go in four.
	local function lay(x: number, z: number, size: number, step: number)
		local which = if z + size / 2 < TOP + SPAN then 1 else 2
		local shape = tile(x, z, size, step, TOP + (which - 1) * SPAN)
		local low, high = math.huge, -math.huge
		for _, p in shape.p do
			low, high = math.min(low, p.Y), math.max(high, p.Y)
		end
		if high - low > 2000 and size > 128 then
			local half = size / 2
			for k = 0, 3 do
				lay(x + k % 2 * half, z + k // 2 * half, half, step)
			end
			return
		end
		local part, offset = Shapes.bake(shape)
		if not part then
			table.insert(missing, { x, z, size, step })
			return
		end
		part.Name = "Land"
		part.Material = M.SmoothPlastic
		part.Color = rgb(255, 255, 255)
		if skins[which] then
			part.TextureContent = skins[which]
		else
			part.Color = rgb(120, 128, 128)
		end
		part.CastShadow = false
		part.CFrame = CFrame.new(offset)
		part.Parent = folder
	end
	for _, t in list do
		lay(t[1], t[2], t[5], t[3])
	end
	-- Whatever there was no room for is asked for again a little later. A square that never fits
	-- leaves a gap; it does not take the rest along.
	for _ = 1, 4 do
		if #missing == 0 or Shapes.failed then
			break
		end
		task.wait(10)
		local again = missing
		missing = {}
		for _, t in again do
			lay(t[1], t[2], t[3], t[4])
		end
	end
	return not Shapes.failed
end

---------------------------------------------------------------- the woods

local function ink(c: Color3): number
	return math.min(math.floor(c.R * 222), 200) * 65536 + math.min(math.floor(c.G * 222), 200) * 256 + math.min(math.floor(c.B * 222), 200)
end
local SPRUCE = { ink(rgb(46, 74, 58)), ink(rgb(54, 84, 62)), ink(rgb(40, 66, 56)) }
local DARK = { ink(rgb(30, 50, 42)), ink(rgb(36, 58, 46)), ink(rgb(28, 46, 40)) }
local FROST = { ink(rgb(206, 218, 226)), ink(rgb(186, 202, 212)), ink(rgb(222, 232, 240)) }
-- Late spring, as light as the painted larches and broadleaves of the roadside come out on average
local LARCH = { ink(rgb(74, 86, 54)), ink(rgb(64, 76, 48)), ink(rgb(84, 97, 60)) }
local LEAF = { ink(rgb(66, 82, 46)), ink(rgb(76, 88, 52)), ink(rgb(86, 98, 58)), ink(rgb(70, 78, 48)), ink(rgb(82, 96, 52)) }
local BLOOM = { ink(rgb(240, 196, 208)), ink(rgb(248, 222, 226)) }

local function dim(c: number): number -- the same colour in its own shade
	return math.floor(c // 65536 * 0.62) * 65536 + math.floor(c // 256 % 256 * 0.62) * 256 + math.floor(c % 256 * 0.66)
end

local SIDES = 5
local RING = {}
for k = 1, SIDES do
	RING[k] = V(math.cos(k / SIDES * math.pi * 2), 0, math.sin(k / SIDES * math.pi * 2))
end

local function conifer(s: any, at: Vector3, tall: number, wide: number, low: number, high: number, tip: number, tiers: number)
	for t = 0, tiers - 1 do
		local from, to = tall * (0.08 + t * 0.28), tall * (if t == tiers - 1 then 1 else 0.56 + t * 0.26)
		local r = wide * (1 - t / (tiers + 0.6))
		local base = #s.p
		s.p[base + 1], s.n[base + 1], s.c[base + 1] = at + V(0, to, 0), Vector3.yAxis, tip
		for k, d in RING do
			s.p[base + 1 + k] = at + d * r + V(0, from, 0)
			s.n[base + 1 + k] = (d + V(0, 0.55, 0)).Unit
			s.c[base + 1 + k] = if t == 0 then low else high
			local m = #s.f
			s.f[m + 1], s.f[m + 2], s.f[m + 3] = base + 1, base + 1 + k % SIDES + 1, base + 1 + k
		end
	end
end

local function round(s: any, at: Vector3, tall: number, wide: number, low: number, high: number)
	local base = #s.p
	local function put(p: Vector3, n: Vector3, c: number)
		local k = #s.p + 1
		s.p[k], s.n[k], s.c[k] = at + p, n, c
	end
	put(V(0, tall * 0.12, 0), -Vector3.yAxis, low)
	for _, d in RING do
		put(d * wide * 0.92 + V(0, tall * 0.4, 0), d, low)
	end
	for _, d in RING do
		put(d * wide * 0.66 + V(0, tall * 0.78, 0), (d + V(0, 0.8, 0)).Unit, high)
	end
	put(V(0, tall, 0), Vector3.yAxis, high)
	for k = 1, SIDES do
		local q = k % SIDES + 1
		local f = s.f
		for _, i in { 0, k, q, k, 5 + k, q, q, 5 + k, 5 + q, 5 + k, 11, 5 + q } do
			f[#f + 1] = base + 1 + i
		end
	end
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
	local town = nil
	for _, site in Atlas.sites do
		town = if site.kind == "town" then site else town
	end
	for _, spot in list do
		while not Gfx.q.meshes do -- turned down meanwhile
			task.wait(1)
		end
		local rng = Random.new(spot[1] * 7 + spot[2])
		local d = spot[3]
		local gap = (if d < 700 then 19 elseif d < 1400 then 25 else 34) / math.sqrt(share)
		local big = if d < 700 then 1 elseif d < 1400 then 1.15 else 1.4
		local s: any = { p = {}, n = {}, t = {}, f = {}, c = {} }
		local tiers = if d < 1400 then 3 else 2
		for a = 0, spot[4] - 1, gap do
			for b = 0, spot[4] - 1, gap do
				local x, z = spot[1] + a + rng:NextNumber(0, gap), spot[2] + b + rng:NextNumber(0, gap)
				local thick, seen = Realm.wood(x, z)
				local roll, pick = rng:NextNumber(), rng:NextInteger(1, 3)
				if seen > 0.12 and roll < thick * 1.25 and #s.f < 57000 then
					local h = if d < 800 then laid.height(x, z) else Realm.height(x, z)
					local lake = Realm.lake(x, z)
					if not (lake and h < lake + 5) then
						local size = rng:NextNumber(0.75, 1.3) * big
						local at = V(x, h - 3, z)
						local hue = Noise.fbm(x / 260, z / 260, 12.4, 2) + rng:NextNumber(-0.25, 0.25)
						local snow = h > Realm.snowline(x, z) - 20
						Country.trees += 1
						if h < 560 + hue * 160 and (roll * 7 % 1) < 0.72 then
							local near = town and (x - town.x) ^ 2 + (z - town.z) ^ 2 < 620 ^ 2
							local c = if near and hue > 0.05 then BLOOM[pick % 2 + 1] else LEAF[math.clamp(math.floor((hue + 0.6) / 1.2 * 5) + 1, 1, 5)]
							round(s, at, 24 * size, 9.5 * size, dim(c), c)
						elseif not snow and hue > 0.12 then
							conifer(s, at, 34 * size, 8 * size, LARCH[2], LARCH[pick], LARCH[3], tiers)
						else
							conifer(s, at, 40 * size, 8.6 * size, if snow then SPRUCE[pick] else DARK[pick], if snow then FROST[2] else SPRUCE[pick], if snow then FROST[pick] else SPRUCE[2], tiers)
						end
					end
				end
			end
			breathe()
		end
		if #s.f >= 30 then
			local part, offset = Shapes.bake(s)
			if Shapes.failed then
				return
			elseif not part then
				continue -- no room for these just now
			end
			part.Name = "Woods"
			part.Material = M.Plaster
			part.DoubleSided = false
			part.CastShadow = d < 700
			part.CFrame = CFrame.new(offset)
			part.Parent = growth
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
		show(made.solid, site.name, M.Plaster, true)
		show(made.glow, site.name .. " lights", M.Neon, false)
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
		local boat = show(Hamlets.boat(k), "Boat", M.SmoothPlastic, false, growth)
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
	local first = show(Hamlets.bird(), "Bird", M.SmoothPlastic, false, growth) -- one mesh for all, drawn in one go
	if not first then
		return
	end
	for k, spot in { { -6200, 1010, -2300 }, { -5600, 900, -700 }, { -6700, 1500, 1900 }, { -5500, 640, -4200 } } do
		local birds = {}
		for b = 1, 9 do
			local bird = if k + b == 2 then first else first:Clone()
			bird.Parent = growth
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
		show(Hamlets.herd(herd[1], herd[2], herd[3], herd[4], laid), "Herd", M.SmoothPlastic, false, growth)
	end
end

----------------------------------------------------------------

local function build()
	stage("unpacking")
	Realm.load()
	local course = Courses.get("Alpine")
	ground = Land.forCourse(course, Land.Styles.Alpine)
	-- Built once and for good. Auto may start on High and fall in the first ride, so only High picked by hand gets it dense.
	local dense = Gfx.q.far >= 400 and (State.setting("graphics") or 0) > 0
	stage("land")
	local began = os.clock()
	if not land(dense) then
		stage("not allowed")
		folder:ClearAllChildren()
		return
	end
	stage("places")
	places()
	falls()
	folder:SetAttribute("Took", os.clock() - began)
	stage("no woods")
	while not Gfx.q.meshes do -- until the player, or Auto, turns it up
		task.wait(1)
	end
	stage("woods")
	woods(if dense then 1 else 0.5)
	life()
	stage("done")
	folder:SetAttribute("Trees", Country.trees)
end

-- Only the pass road sees the country from inside. From the summit and the other courses one looks
-- at its cut edge, where the slopes that face there would hang in the sky by themselves.
function Country.show(place: string)
	folder.Parent = if place == "Alpine" then workspace else nil
end

function Country.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelineCountry"
	stage("waiting")
	local course = Courses.get("Alpine")
	for i = 1, course.n, 16 do
		table.insert(road, course.main.P[i])
	end
	lanes = Realm.lanes(course)
	growth = Instance.new("Folder")
	growth.Name = "Growth"
	local function adapt()
		growth.Parent = if Gfx.q.meshes then folder else nil
		for p, rate in vapours do
			p.Rate = rate * Gfx.q.particles
		end
	end
	State.on("Graphics", adapt)
	adapt()
	task.spawn(function()
		while true do
			task.wait(1)
			if Gfx.ready and State.scene ~= "loading" and not Shapes.failed then
				break
			end
		end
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
