--!nonstrict
-- Where people live: the two villages, the farms on the alm between them, a few lonely houses,
-- and what stands about them. Every building is placed by hand. The detailed ones are meshes
-- (art/alps/houses.py and street.py); the parts put up here are what Low graphics shows.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local V = Vector3.new
local M = Enum.Material
local part = Kit.part
local hex = Color3.fromHex

local LIME, RUBBLE, SLATE, SHINGLE, SNOW = hex("D3CDBF"), hex("9A958B"), hex("5B5F63"), hex("6F675E"), hex("EEF2F6")
local WOOD, STONE, IRON, GLASS = hex("7D6E5C"), hex("8E8A82"), hex("4A4D4C"), hex("4A565F")

-- Timber and shutters. A house keeps its shape and takes its colours from here.
local TIMBER = { burnt = hex("624838"), dark = hex("735443"), brown = hex("7C5840"), warm = hex("8A6446"), grey = hex("7D6E5E"), pale = hex("8A7762") }
local PAINT = { green = hex("55684F"), moss = hex("5B6B58"), red = hex("7E3F38"), blue = hex("5F7480"), ochre = hex("8F7440"), brown = hex("6B5A48"), grey = hex("7A8184") }

-- The shape of each building, as houses.py draws it: half its width across the ridge, where its
-- walls start and end along the ridge, the heights of ground floor and eaves, and how the roof
-- lies. `along`: its ridge runs beside the road, not toward it. `plain`: rendered all the way up.
local PLANS: { [string]: { any } } = {
	Walser = {
		{ w = 14, from = -16, to = 16, base = 8.6, eave = 24.4, pitch = 0.52, over = 4.2, below = RUBBLE },
		{ w = 12, from = -14, to = 13, base = 8.6, eave = 16.4, pitch = 0.52, over = 4.2, below = RUBBLE },
	},
	Tyrol = { { w = 20, from = -20, to = 28, base = 9.6, eave = 18.4, pitch = 0.37, over = 5.4, balcony = 9.8 } },
	Dwelling = { { w = 16.5, from = -15, to = 17, base = 9.6, eave = 18.4, pitch = 0.37, over = 5.4, balcony = 9.8, below = hex("D2C6AE") } },
	Engadine = {
		{ w = 16.5, from = -17, to = 19, base = 10.6, eave = 20.5, pitch = 0.44, over = 2, plain = hex("D6C7AA") },
		{ w = 14.5, from = -15, to = 17, base = 10.6, eave = 20.5, pitch = 0.44, over = 2, plain = hex("C6B297") },
	},
	Inn = { { w = 22, from = -17, to = 19, base = 19.6, eave = 28.4, pitch = 0.42, over = 5.6, balcony = 10.8 } },
	Shop = {
		{ w = 11.5, from = -12, to = 13, base = 9.8, eave = 18.2, pitch = 0.62, over = 3.4, awning = hex("A3A694") },
		{ w = 11, from = -14, to = 14, base = 9.8, eave = 18.2, pitch = 0.55, over = 3.4, along = true, plain = hex("CDBE9E"), awning = hex("A88B7E") },
		{ w = 13, from = -11, to = 15, base = 9.8, eave = 18.2, pitch = 0.46, over = 3.4, below = hex("D0C5AF"), awning = hex("8F845F") },
	},
	Stable = { { w = 13, from = -14, to = 14, base = 8.2, eave = 18.2, pitch = 0.5, over = 3.8, below = RUBBLE, bare = true } },
	Stadel = { { w = 8, from = -8.5, to = 8.5, base = 4.4, eave = 16.6, pitch = 0.5, over = 3, below = hex("5A4538"), bare = true } },
	Church = { { w = 12, from = -15, to = 28, base = 8, eave = 17.5, pitch = 1.02, over = 1.3, plain = hex("DAD4C5"), bare = true, tower = { x = -15.4, z = -10.8, w = 11.2, eave = 47, spire = 48 } } },
	Chapel = { { w = 6.2, from = -7.5, to = 8, base = 5, eave = 10.4, pitch = 0.95, over = 1.7, plain = LIME, bare = true } },
	Depot = { { w = 15, from = -20, to = 20, base = 11.4, eave = 15.6, pitch = 0.3, over = 3.6, along = true, gates = { -13, -1.6, 9.8 } } },
	Firehouse = { { w = 13, from = -12, to = 14, base = 11.8, eave = 15.4, pitch = 0.5, over = 3, plain = LIME, gates = { -6.1, 6.1 } } },
	Liftstation = { { w = 12, from = -15, to = 15, base = 5, eave = 17, pitch = 0.42, over = 3, below = hex("A5A6A2"), gates = { 0 } } },
	Clubhut = { { w = 12.5, from = -11, to = 12, base = 8.8, eave = 16.4, pitch = 0.78, over = 2.4, below = RUBBLE } },
	Keeper = { { w = 12, from = -14, to = 14, base = 10, eave = 19, pitch = 0.55, over = 2.2, along = true, plain = hex("965A4C") } },
	Forester = { { w = 9, from = -9, to = 9, base = 1.4, eave = 10.2, pitch = 0.62, over = 2.8, below = RUBBLE } },
}
-- Window boxes: geraniums below, fir twigs up where it is winter.
local GERANIUM, TWIGS = hex("9E3B3E"), hex("4B5746")
local DEEP = 15 -- how far walls reach below the door

-- What stands in for everything smaller: boxes of size, centre, colour and material.
local THINGS: { [string]: { { any } } } = {
	Drystone = { { V(16.2, 7, 1.8), V(0, -0.5, 0), STONE, M.Cobblestone } },
	Terracewall = { { V(16.2, 12, 1.8), V(0, 0, 0.9), STONE, M.Cobblestone } },
	Stairs = { { V(6.4, 6, 5), V(0, 0, -8), STONE, M.Slate }, { V(8.4, 9, 5.4), V(0, 1.5, -2.7), STONE, M.Cobblestone } },
	Farmfence = { { V(16, 0.4, 0.3), V(0, 3.2, 0), WOOD, M.Wood }, { V(16, 0.4, 0.3), V(0, 1.6, 0), WOOD, M.Wood } },
	Villagewell = { { V(9.6, 4, 9.6), V(0, 1.4, 0), STONE, M.Slate }, { V(1.8, 9, 1.8), V(0, 6, 0), STONE, M.Slate }, { V(1.9, 0.6, 1.9), V(0, 9, 0), GERANIUM, M.Wood, "Petal" } },
	Trough = { { V(9, 1.6, 2.4), V(0, 1.6, 0), WOOD, M.Wood } },
	Streetlamp = { { V(0.4, 13, 0.4), V(0, 6, 0), IRON, M.Metal }, { V(0.3, 0.3, 3), V(0, 12.4, -1.5), IRON, M.Metal } },
	Logbench = { { V(6.4, 0.4, 1.6), V(0, 1.6, 0), WOOD, M.Wood }, { V(6.4, 1.2, 0.2), V(0, 2.9, 1), WOOD, M.Wood } },
	Busstop = { { V(15.4, 8, 0.6), V(0, 4, 3.2), WOOD, M.Wood, "Timber" }, { V(17, 0.6, 8), V(0, 9, 0), SHINGLE, M.Wood }, { V(0.6, 8, 0.6), V(-7.2, 4, -3.2), WOOD, M.Wood }, { V(0.6, 8, 0.6), V(7.2, 4, -3.2), WOOD, M.Wood } },
	Noticeboard = { { V(6, 4, 0.4), V(0, 4.6, 0), WOOD, M.Wood, "Timber" }, { V(0.5, 6, 0.5), V(0, 2, 0.2), WOOD, M.Wood } },
	Garden = { { V(15, 1, 10), V(0, 0, 0), hex("5C4C3B"), M.Ground }, { V(16, 2.4, 0.2), V(0, 1.6, -5.4), WOOD, M.Wood } },
	Woodpile = { { V(11, 5, 2.8), V(0, 2.4, -0.3), WOOD, M.Wood } },
	Trunks = { { V(6.4, 4.6, 18), V(0, 2, 0), WOOD, M.Wood } },
	Haycart = { { V(5, 3.4, 11), V(0, 4.6, 0), hex("9A8A55"), M.Grass }, { V(4.6, 1, 11), V(0, 2, 0), WOOD, M.Wood } },
	Churns = { { V(6.4, 0.5, 2.8), V(0, 3, 0), WOOD, M.Wood }, { V(5, 2, 1), V(0, 4.2, 0), hex("969CA0"), M.Metal } },
	Sled = { { V(4, 2, 8), V(0, 1.6, 0), WOOD, M.Wood } },
	Skirack = { { V(8.6, 5, 0.6), V(0, 2.8, 0), hex("6F6458"), M.Wood } },
	Laundry = { { V(13, 0.2, 0.2), V(0, 7.2, 0), WOOD, M.Wood }, { V(8, 3.6, 0.2), V(-1, 5.2, -1), hex("CFCCC2"), M.Fabric } },
	Appletree = { { V(1.2, 6, 1.2), V(0, 2, 0), hex("655A4E"), M.Wood }, { V(9.6, 6.6, 9.6), V(0, 7.6, 0), hex("6B7850"), M.Grass } },
	Haystack = { { V(3.8, 6, 3.6), V(-4, 2.6, 0.6), hex("9A8A55"), M.Grass }, { V(3.8, 6, 3.6), V(4.2, 2.6, 1), hex("9A8A55"), M.Grass } },
	Beehouse = { { V(16.4, 6, 4.6), V(0, 3.6, 0.5), WOOD, M.Wood, "Timber" }, { V(18.4, 0.6, 7), V(0, 6.8, 0.2), SHINGLE, M.Wood } },
	Wayside = { { V(0.7, 10, 0.6), V(0, 5, 0), hex("6B5745"), M.Wood, "Timber" }, { V(4.4, 0.6, 0.5), V(0, 6.9, 0), hex("6B5745"), M.Wood } },
	Innterrace = { { V(34, 7, 15), V(0, -1.9, 0), STONE, M.Cobblestone }, { V(33, 3, 0.4), V(0, 3.1, -7), hex("7D6853"), M.Wood, "Timber" }, { V(33, 0.6, 0.6), V(0, 4.4, -7), GERANIUM, M.Wood, "Petal" } },
	Tractor = { { V(2, 2.4, 6), V(0, 3.2, -2.4), PAINT.red, M.SmoothPlastic, "Accent" }, { V(6, 4, 4.4), V(0, 2.2, 2.4), hex("3A3C3F"), M.SmoothPlastic } },
	Liftmast = { { V(1.4, 32, 1.4), V(0, 10, 0), hex("7F8587"), M.Metal }, { V(11, 0.8, 0.8), V(0, 26, 0), hex("7F8587"), M.Metal } },
	Liftchair = { { V(5, 2.6, 0.4), V(0, -8, 0.6), WOOD, M.Wood } },
}

return function(ctx: any)
	local course, ground = ctx.course, ctx.ground
	local main = course.main
	-- Everything wanted, with whether its place was free before any of it was built.
	local wanted: { any } = {}

	local function want(spots: { Vector3 }, r: number, build: () -> ())
		for _, p in spots do
			if not ctx.free(p, r) then
				return
			end
		end
		table.insert(wanted, { spots = spots, r = r, build = build })
	end

	-- The land at a place, or the paved strip beside the road where it is in a village.
	local function floor(p: Vector3, s: number, out: number): Vector3
		if out < 12 and ctx.inside(s, "town") then
			local edge = Track.point(main, s, 0, 0).Position.Y
			return V(p.X, edge + 0.1, p.Z)
		end
		return V(p.X, (ground(p.X, p.Z)), p.Z)
	end

	-- A frame beside the road looking at it, `out` past its edge. A positive turn faces those who come down.
	local function beside(s: number, side: number, out: number, turn: number?): CFrame
		local cf = Common.facing(course, math.clamp(s, 1, course.length - 1), side * (Track.halfAt(main, s) + out))
		return cf * CFrame.Angles(0, math.rad(turn or 0) * side, 0)
	end

	-- The same direction, but standing square on sloping land.
	local function laid(cf: CFrame): CFrame
		local up = ctx.normal(cf.Position)
		return CFrame.lookAt(cf.Position, cf.Position + cf.LookVector - up * cf.LookVector:Dot(up), up)
	end

	local function winter(y: number): number
		local snow = ctx.snowAt(y)
		return if snow > 0.42 then snow else 0
	end

	-- The parts of a building: ground floor, upper floor, gables, roof, and enough of a face.
	local function standIn(m: Model, cf: CFrame, plan: any, timber: Color3, accent: Color3, snow: number)
		local at = if plan.along then cf * CFrame.Angles(0, math.pi / 2, 0) else cf
		local w, long, mid = plan.w, plan.to - plan.from, (plan.from + plan.to) / 2
		local rise = w * plan.pitch
		local below = plan.plain or plan.below or LIME
		part(m, V(2 * w - 0.6, plan.base + DEEP, long - 0.6), at * CFrame.new(0, (plan.base - DEEP) / 2, mid), below, if below == RUBBLE then M.Cobblestone else M.Plaster, { collide = true, name = "Base" })
		local color, material, name = timber, M.Wood, "Timber"
		if plan.plain then
			color, material, name = plan.plain, M.Plaster, "Upper"
			-- Shows nothing: the model takes the colour of its beams and doors from it.
			part(m, V(0.2, 0.2, 0.2), at * CFrame.new(0, plan.eave, mid), timber, M.Wood, { name = "Timber", shadow = false })
		end
		part(m, V(2 * w - 0.5, plan.eave - plan.base, long - 0.5), at * CFrame.new(0, (plan.eave + plan.base) / 2, mid), color, material, { name = name, collide = true })
		local span = (w + plan.over) / math.cos(math.atan(plan.pitch))
		for _, side in { -1, 1 } do
			part(m, V(long - 0.5, rise, w), at * CFrame.new(side * w / 2, plan.eave + rise / 2, mid) * CFrame.Angles(0, -side * math.pi / 2, 0), color, material, { shape = "Wedge" })
			local slab = at * CFrame.new(side * (w + plan.over) / 2, plan.eave + rise - plan.pitch * (w + plan.over) / 2 + 0.6, mid) * CFrame.Angles(0, 0, -side * math.atan(plan.pitch))
			part(m, V(span, 0.8, long + 8), slab, SLATE, M.Slate)
			if snow > 0 then
				part(m, V(span + 0.4, 1.4, long + 8.4), slab * CFrame.new(0, 1, 0), SNOW, M.Snow, { shadow = false })
			end
		end
		local front = if plan.along then -w else plan.from
		local half = if plan.along then long / 2 else w
		if plan.gates then
			for _, x in plan.gates do
				part(m, V(9, 9.4, 0.4), cf * CFrame.new(x, 4.8, front - 0.1), accent, M.Wood, { name = "Accent", shadow = false })
			end
			return
		end
		part(m, V(4, 6.8, 0.4), cf * CFrame.new(0, 3.4, front - 0.1), timber:Lerp(Kit.Ink, 0.3), M.Wood, { shadow = false })
		if plan.balcony then
			part(m, V(2 * half - 3, 3.4, 4), cf * CFrame.new(0, plan.balcony + 1.6, front - 2), timber:Lerp(Kit.Ink, 0.12), M.Wood)
		end
		if plan.awning then
			part(m, V(2 * half - 3, 0.4, 4.6), cf * CFrame.new(0, 7.6, front - 2.2) * CFrame.Angles(math.rad(-20), 0, 0), plan.awning, M.Fabric)
		end
		if plan.tower then
			local tower = plan.tower
			local foot = cf * CFrame.new(tower.x, 0, tower.z)
			part(m, V(tower.w, tower.eave + DEEP, tower.w), foot * CFrame.new(0, (tower.eave - DEEP) / 2, 0), plan.plain, M.Plaster, { collide = true })
			Kit.pyramid(m, tower.w + 2, tower.spire, foot * CFrame.new(0, tower.eave, 0), SHINGLE, M.Wood)
		end
		if plan.bare then
			return
		end
		part(m, V(0.2, 0.2, 0.2), at * CFrame.new(0, plan.eave, mid), if snow > 0 then TWIGS else GERANIUM, M.Wood, { name = "Petal", shadow = false })
		local function pane(at: CFrame)
			part(m, V(5.4, 4, 0.3), at, accent, M.Wood, { name = "Accent", shadow = false })
			part(m, V(2.8, 4.1, 0.4), at, GLASS, M.Glass, { shadow = false })
		end
		for _, x in { -0.55, 0.55 } do
			pane(cf * CFrame.new(x * half, plan.eave - 4, front - 0.1))
		end
		for _, side in { -1, 1 } do
			if not (plan.along and side == 1) then -- there the long side is the front
				pane(at * CFrame.new(side * (w - 0.1), plan.eave - 4, mid + long * 0.16) * CFrame.Angles(0, math.pi / 2, 0))
			end
		end
		part(m, V(2.6, 6, 2.6), at * CFrame.new(-w * 0.35, plan.eave + rise * 0.65 + 2, mid + long * 0.14), below, M.Plaster)
	end

	-- A building at a frame whose height is still open: its door is a step above the ground before
	-- it, or `lift` higher on a walled terrace. Where the land falls away under it the wall goes down.
	local function raise(s: number, cf: CFrame, kind: string, variant: number, timber: string?, paint: string?, lift: number?, y: number?): CFrame
		local plan = PLANS[kind][variant]
		local at = if plan.along then cf.Rotation * CFrame.Angles(0, math.pi / 2, 0) else cf.Rotation
		local mid, half = (plan.from + plan.to) / 2, (plan.to - plan.from) / 2
		local front = cf * CFrame.new(0, 0, (if plan.along then -plan.w else plan.from) - 2.5)
		local floorY = y or (ground(front.X, front.Z)) + 0.35 + (lift or 0)
		cf = CFrame.new(cf.X, floorY, cf.Z) * cf.Rotation
		local centre = cf.Position + at.LookVector * -mid
		local low = floorY
		for _, x in { -1, 1 } do
			for _, z in { -1, 1 } do
				local corner = centre + at.RightVector * (x * plan.w) + at.LookVector * (z * half)
				low = math.min(low, (ground(corner.X, corner.Z)))
			end
		end
		local wood, accent = TIMBER[timber or "brown"], PAINT[paint or "green"]
		local wide, long = plan.w + plan.over, half + 4
		local r = math.min(wide, long)
		local axis, spare = if long > wide then at.LookVector else at.RightVector, math.abs(long - wide)
		local spots = if spare > 2 then { centre + axis * spare, centre - axis * spare } else { centre }
		want(spots, r, function()
			local snow = winter(floorY)
			if low < floorY - DEEP + 2 or lift then
				local yard = if lift then 6 else 2
				local size = V(2 * plan.w + 5, floorY - low + 3, 2 * half + 3 + yard)
				local wall = CFrame.new(centre) * at * CFrame.new(0, -0.7 - size.Y / 2, 1.5 - yard / 2)
				part(ctx.bucket("Village", s), size, wall, STONE, M.Cobblestone, { collide = true })
				part(ctx.bucket("Village", s), V(size.X + 0.6, 0.5, size.Z + 0.6), wall * CFrame.new(0, size.Y / 2, 0), if snow > 0 then SNOW else hex("8F8B82"), if snow > 0 then M.Snow else M.Slate, { shadow = false })
			end
			standIn(Kit.model_of(ctx.bucket("Village", s), kind, cf, 1, snow, variant), cf, plan, wood, accent, snow)
		end)
		return cf
	end

	-- The same beside the road, its nearest wall or corner `out` past the edge.
	local function house(s: number, side: number, out: number, kind: string, variant: number, turn: number, timber: string?, paint: string?, lift: number?): CFrame
		local plan = PLANS[kind][variant]
		local a = math.rad(turn + (if plan.along then 90 else 0))
		local depth = math.abs(math.sin(a)) * plan.w + math.max(-math.cos(a) * plan.from, -math.cos(a) * plan.to)
		return raise(s, beside(s, side, out + depth, turn), kind, variant, timber, paint, lift)
	end

	-- Anything smaller, at a frame whose height is still open. `lie`: it follows the slope.
	local function thing(s: number, cf: CFrame, kind: string, variant: number?, o: any?)
		local options = o or {}
		local at = CFrame.new(V(cf.X, options.y or (ground(cf.X, cf.Z)), cf.Z)) * cf.Rotation
		if options.lie then
			at = laid(at)
		end
		local boxes = THINGS[options.like or kind]
		local big = 0
		for _, b in boxes do
			big = math.max(big, b[1].X / 2, b[1].Z / 2)
		end
		want({ at.Position }, options.r or math.min(big, 8), function()
			local m = Kit.model_of(ctx.bucket("Village", s), kind, at, 1, winter(at.Y), variant)
			for _, b in boxes do
				local color = b[3]
				if b[5] == "Accent" and options.paint then
					color = PAINT[options.paint]
				elseif b[5] == "Petal" and winter(at.Y) > 0 then
					color = TWIGS
				end
				part(m, b[1], at * CFrame.new(b[2]), color, b[4], { name = b[5], collide = b[1].Magnitude > 9 })
			end
		end)
		return at
	end

	-- A thing beside the road, and one placed from a house: x to its left as one looks at its front, z behind its middle.
	local function put(s: number, side: number, out: number, kind: string, variant: number?, turn: number?, o: any?): CFrame
		local cf = beside(s, side, out, turn)
		local options = o or {}
		options.y = options.y or floor(cf.Position, s, out).Y
		return thing(s, cf, kind, variant, options)
	end
	local function by(s: number, home: CFrame, x: number, z: number, kind: string, variant: number?, turn: number?, o: any?): CFrame
		return thing(s, home * CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(turn or 0), 0), kind, variant, o)
	end

	-- Lengths of fence or wall laid end to end beside the road from one distance to another.
	local function run(kind: string, variant: number, from: number, to: number, side: number, out: number, bend: number?)
		local s = from
		local function spot(at: number): Vector3
			local p = beside(at, side, out + (bend or 0) * math.sin((at - from) / 31)).Position
			return V(p.X, (ground(p.X, p.Z)), p.Z)
		end
		while s < to do
			local a = spot(s)
			local ahead = s + 16 * 16 / math.max((spot(s + 16) - a).Magnitude, 8)
			local b = spot(ahead)
			local x = (b - a).Unit
			local back = x:Cross(Vector3.yAxis).Unit
			local cf = CFrame.fromMatrix((a + b) / 2, x, back:Cross(x), back)
			want({ cf.Position }, 5, function()
				local m = Kit.model_of(ctx.bucket("Village", s), kind, cf, 1, winter(a.Y), variant)
				for _, box in THINGS[kind] do
					part(m, box[1], cf * CFrame.new(box[2]), box[3], box[4])
				end
			end)
			s = ahead
		end
	end

	-- A trodden or gravelled way over the land, through points given as distance, side and out.
	local function lane(points: { { number } }, wide: number)
		local last: Vector3? = nil
		for k = 2, #points do
			local a, b = points[k - 1], points[k]
			local pa, pb = beside(a[1], a[2], a[3]).Position, beside(b[1], b[2], b[3]).Position
			local n = math.max(math.ceil((pb - pa).Magnitude / 9), 1)
			for i = if k == 2 then 0 else 1, n do
				local p = pa:Lerp(pb, i / n)
				p = V(p.X, (ground(p.X, p.Z)) + 0.12, p.Z)
				if last then
					local from: Vector3 = last
					local snow = ctx.snowAt(p.Y) > 0.42
					part(ctx.bucket("Lane", a[1]), V(wide, 1, (p - from).Magnitude + 1.4), CFrame.lookAt((p + from) / 2, p) * CFrame.new(0, -0.5, 0), if snow then hex("C9D0D6") else hex("85796A"), if snow then M.Snow else M.Ground, { shadow = false })
				end
				last = p
			end
		end
	end

	-- Level ground held by a wall: `count` lengths of it, six studs high, and earth behind.
	-- Returns the middle of the wall's top.
	local function terrace(s: number, side: number, out: number, count: number, deep: number): CFrame
		local cf = beside(s, side, out)
		local foot = (ground(cf.X, cf.Z))
		cf = CFrame.new(cf.X, foot, cf.Z) * cf.Rotation
		local top = cf * CFrame.new(0, 6, 0)
		want({ cf.Position }, 4, function()
			local bucket = ctx.bucket("Village", s)
			local snow = winter(foot)
			local long = count * 16
			local function length(at: CFrame)
				local m = Kit.model_of(bucket, "Terracewall", at, 1, snow, 1)
				for _, b in THINGS.Terracewall do
					part(m, b[1], at * CFrame.new(b[2]), b[3], b[4], { collide = true })
				end
			end
			for k = 1, count do
				length(cf * CFrame.new((k - (count + 1) / 2) * 16, 0, 0))
			end
			for _, x in { -1, 1 } do
				for k = 1, math.floor(deep / 16) do
					length(cf * CFrame.new(x * long / 2, 0, k * 16 - 8) * CFrame.Angles(0, -x * math.pi / 2, 0))
				end
			end
			part(bucket, V(long - 1, 12, deep), top * CFrame.new(0, -6, deep / 2 + 0.6), if snow > 0 then SNOW else hex("6E7F4B"), if snow > 0 then M.Snow else M.Grass, { collide = true, shadow = false })
			local flight = cf
			local m = Kit.model_of(bucket, "Stairs", flight, 1, snow, 1)
			for _, b in THINGS.Stairs do
				part(m, b[1], flight * CFrame.new(b[2]), b[3], b[4], { collide = true })
			end
		end)
		return top
	end

	local glow = ctx.look.light

	-- A street lamp. The part that shines is not part of what the mesh replaces.
	local function lamp(s: number, side: number, out: number?)
		local at = put(s, side, out or 13, "Streetlamp")
		want({ at.Position }, 1, function()
			part(ctx.bucket("Lights", s), V(0.8, 1.2, 0.8), at * CFrame.new(0, 10.7, -2.7), glow, M.Neon, { shadow = false, tag = "Lamp" })
		end)
	end

	-- The small light over a door, x from the middle of the front.
	local function porch(s: number, home: CFrame, x: number, y: number, z: number)
		want({ home.Position }, 1, function()
			local bucket = ctx.bucket("Lights", s)
			local cf = home * CFrame.new(x, y, z)
			part(bucket, V(0.16, 0.16, 1), cf * CFrame.new(0, 0.6, -0.4), IRON, M.Metal, { shadow = false })
			part(bucket, V(0.5, 0.8, 0.5), cf * CFrame.new(0, 0, -0.8), glow, M.Neon, { shadow = false, tag = "Lamp" })
		end)
	end

	-- Painted letters on a board: pale on dark wood, dark where the board is a pale one.
	local function sign(s: number, home: CFrame, x: number, y: number, z: number, wide: number, high: number, text: string, board: Color3?)
		want({ home.Position }, 1, function()
			local plate = part(ctx.bucket("Shopsigns", s), V(wide, high, 0.24), home * CFrame.new(x, y, z), board or hex("4E3D30"), M.Wood, { shadow = false })
			Kit.text(plate, Enum.NormalId.Front, text, if board then hex("3B3530") else hex("D9CDB2"), 0.7, Enum.Font.Antique)
		end)
	end

	local L, R = -1, 1
	local cf: CFrame

	-- HOCHKETTEL, right: the side of the hill. The inn stands back from the road, and the square
	-- between them has the well, the shop and the way up to the lift.
	house(14, R, 24, "Engadine", 2, 8, "grey", "brown")
	cf = house(66, R, 27, "Walser", 1, 10, "burnt")
	by(66, cf, 9, -19, "Logbench")
	cf = house(124, R, 41, "Inn", 1, 4, "dark", "red")
	thing(124, cf * CFrame.new(0, 0, -24.6), "Innterrace", 2, { y = cf.Y - 1.4, r = 12 })
	sign(124, cf, 0, 12.7, -21.7, 17, 2.2, "Hotel Kettelhorn")
	porch(124, cf, 4.4, 9.2, -17.2)
	by(124, cf, -25, -20, "Skirack", 1, 10)
	put(168, R, 25, "Villagewell", 1, 0, { r = 6 })
	put(152, R, 16, "Noticeboard", 1, 14)
	put(181, R, 19, "Logbench", 1, 40)
	cf = house(207, R, 18, "Shop", 2, 14, "brown", "blue")
	sign(207, cf, 0, 8.86, -11.55, 12, 1.1, "Ski & Schuh")
	by(207, cf, -17, -9, "Skirack", 1, -8)
	porch(207, cf, 9.2, 7.6, -11.3)
	cf = house(252, R, 17, "Engadine", 1, -4, "grey", "brown")
	porch(252, cf, -2.6, 8.2, -17.2)
	by(252, cf, 12.6, -19.6, "Sled", 2, 20)
	put(283, R, 15.5, "Busstop", 1, 0)
	house(303, R, 24, "Stadel", 1, 16, "burnt")
	cf = house(334, R, 17, "Walser", 2, 6, "dark")
	by(334, cf, 15, -13, "Sled", 1, 64)
	porch(334, cf, 3.4, 7.2, -14.2)
	house(376, R, 19, "Stable", 1, 12, "grey")

	-- Behind them, up the slope: barns, a chapel over the roofs, and the way to them.
	house(22, R, 64, "Walser", 1, 14, "brown", nil, 3)
	house(82, R, 68, "Stadel", 1, 14, "burnt")
	house(226, R, 64, "Stadel", 1, 14, "grey")
	cf = terrace(272, R, 64, 3, 28)
	raise(272, cf * CFrame.new(3, 0, 15), "Chapel", 1, "brown", nil, nil, cf.Y)
	house(310, R, 60, "Dwelling", 1, 14, "dark", "green", 4)
	house(350, R, 60, "Forester", 1, -12, "brown", "red", 2)
	lane({ { 146, R, 13 }, { 150, R, 40 }, { 156, R, 50 } }, 7)
	lane({ { 276, R, 13 }, { 278, R, 44 }, { 272, R, 53 } }, 6)
	lane({ { 278, R, 44 }, { 292, R, 54 }, { 322, R, 52 }, { 334, R, 54 } }, 6)

	-- HOCHKETTEL, left: the edge of the drop.
	house(18, L, 24, "Stable", 1, 0, "grey")
	house(68, L, 27, "Walser", 2, 10, "dark")
	cf = house(110, L, 24, "Shop", 1, 8, "brown", "green")
	sign(110, cf, 0, 8.86, -12.55, 9, 1.1, "Bäckerei")
	porch(110, cf, 9.6, 7.8, -12.3)
	cf = house(150, L, 25, "Walser", 1, -5, "burnt")
	by(150, cf, -9, -18.8, "Logbench")
	porch(150, cf, 3.4, 7.2, -16.2)
	cf = house(196, L, 17, "Engadine", 2, 9, "grey", "blue")
	by(196, cf, 17, -12, "Woodpile", 1, 90)
	house(238, L, 27, "Dwelling", 1, 3, "dark", "red")
	house(272, L, 24, "Stadel", 1, -14, "burnt")
	put(272, L, 16, "Sled", 1, 80)
	cf = house(322, L, 21, "Depot", 1, 2, "grey", "moss")
	porch(322, cf, 15, 10.4, -15.3)
	house(24, L, 60, "Walser", 2, 0, "brown")
	house(66, L, 64, "Dwelling", 1, -6, "warm", "ochre")
	house(104, L, 60, "Stadel", 1, 14, "burnt")
	house(140, L, 64, "Stable", 1, -14, "grey")
	house(174, L, 64, "Walser", 1, 8, "brown")
	house(218, L, 66, "Stadel", 1, -10, "grey")
	house(288, L, 56, "Stable", 1, 14, "pale")
	lane({ { 130, L, 13 }, { 128, L, 54 }, { 140, L, 60 }, { 174, L, 58 } }, 6)
	for k, s in { 40, 92, 138, 176, 224, 268, 308, 350 } do
		lamp(s, if k % 2 == 0 then L else R)
	end

	-- The chairlift climbs from behind the square, slanting up over the roofs.
	do
		local s = 174
		local low = house(s, R, 46, "Liftstation", 1, 236, "pale", "grey")
		sign(s, low * CFrame.Angles(0, math.pi, 0), 0, 6.6, -15.5, 14, 1.7, "Sesselbahn Kettelhorn", hex("D3CDBF"))
		local ahead = low.LookVector
		local high = raise(s, CFrame.new(low.Position + ahead * 316) * low.Rotation * CFrame.Angles(0, math.pi, 0), "Liftstation", 1, "pale", "grey", 8)
		local stops = { low * CFrame.new(0, 11.8, -13.8) }
		for _, d in { 58, 112, 176, 240 } do
			local p = low.Position + ahead * d
			local at = CFrame.new(p.X, (ground(p.X, p.Z)), p.Z) * low.Rotation
			table.insert(stops, at * CFrame.new(0, 27.4, 0))
			want({ at.Position }, 9, function()
				local m = Kit.model_of(ctx.bucket("Lift", s), "Liftmast", at, 1, winter(at.Y), 1)
				for _, b in THINGS.Liftmast do
					part(m, b[1], at * CFrame.new(b[2]), b[3], b[4])
				end
			end)
		end
		table.insert(stops, high * CFrame.new(0, 11.8, -13.8) * CFrame.Angles(0, math.pi, 0))
		local along = 26 -- how far up the line the next chair hangs
		for k = 2, #stops do
			local from, to = stops[k - 1], stops[k]
			local under = from:Lerp(to, 0.5).Position
			want({ V(under.X, (ground(under.X, under.Z)), under.Z) }, 12, function()
				local long = (to.Position - from.Position).Magnitude
				for _, x in { -5, 5 } do
					local a, b = (from * CFrame.new(x, 0, 0)).Position, (to * CFrame.new(x, 0, 0)).Position
					part(ctx.bucket("Lift", s), V(0.14, 0.14, (b - a).Magnitude), CFrame.lookAt((a + b) / 2, b), IRON, M.Metal, { shadow = false })
				end
				while along < long do
					for _, x in { -5, 5 } do
						local p = (from * CFrame.new(x, 0, 0)).Position:Lerp((to * CFrame.new(x, 0, 0)).Position, along / long)
						local seat = CFrame.new(p) * low.Rotation * CFrame.Angles(0, if x > 0 then math.pi else 0, 0)
						local m = Kit.model_of(ctx.bucket("Lift", s), "Liftchair", seat, 1, 0, 1)
						for _, box in THINGS.Liftchair do
							part(m, box[1], seat * CFrame.new(box[2]), box[3], box[4], { shadow = false })
						end
					end
					along += 58
				end
				along -= long
			end)
		end
	end

	-- The road-keeper by the tunnel, the forester in the larches, the club's hut and a chapel on
	-- the spur where the road turns.
	cf = house(2216, R, 26, "Keeper", 1, 4, "grey", "moss")
	porch(2216, cf, -0.4, 7.8, -12.2)
	sign(2216, cf, 4.6, 14.2, -12.2, 5.2, 1.6, "1270 m", hex("D3CDBF"))
	by(2216, cf, -18, -6, "Woodpile", 1, 90)
	by(2216, cf, 6, -20, "Sled", 2, 30)
	cf = house(2706, L, 46, "Forester", 1, 14, "brown", "moss")
	by(2706, cf, 15, -8, "Woodpile", 3)
	put(2676, L, 22, "Woodpile", 2, 84, { like = "Trunks", lie = true, r = 9 })
	lane({ { 2690, L, 12 }, { 2694, L, 28 }, { 2703, L, 44 } }, 5)
	cf = house(3624, R, 20, "Clubhut", 1, 42, "grey", "red")
	porch(3624, cf, 3.4, 7.4, -11.4)
	by(3624, cf, -9, -13.4, "Logbench")
	by(3624, cf, 15.5, 2, "Skirack", 1, 90)
	put(3596, R, 14, "Noticeboard", 2, 30)
	house(3578, L, 18, "Chapel", 1, 40, "brown")
	house(7936, L, 20, "Walser", 2, 42, "burnt", "blue")
	house(7992, R, 20, "Stadel", 1, 28, "burnt")

	-- THE ALM. A big farm on the shoulder, two small ones below it, and barns in the hay.
	cf = house(6966, R, 44, "Tyrol", 1, 26, "dark", "green")
	porch(6966, cf, 4, 7.6, -20.4)
	by(6966, cf, 30, -16, "Garden", 1, 0, { lie = true })
	by(6966, cf, -26, 6, "Haycart", 1, 24, { lie = true })
	by(6966, cf, -25, -14, "Tractor", 1, 50, { lie = true, paint = "red" })
	by(6966, cf, 12, -26, "Villagewell", 2, 8, { like = "Trough" })
	house(6908, R, 58, "Stable", 1, -20, "grey")
	house(6934, R, 104, "Stadel", 1, 30, "burnt")
	put(6930, R, 15, "Churns", 1, 6)
	lane({ { 6936, R, 12 }, { 6946, R, 34 }, { 6930, R, 60 }, { 6926, R, 90 } }, 6)
	cf = house(7236, L, 34, "Dwelling", 1, 10, "warm", "red")
	porch(7236, cf, 4, 7.6, -15.4)
	by(7236, cf, 26, -4, "Laundry", 1, 18)
	by(7236, cf, -24, -8, "Woodpile", 1, 90)
	house(7284, L, 38, "Stable", 1, -12, "pale")
	by(7236, cf, -8, -24, "Villagewell", 2, 0, { like = "Trough" })
	lane({ { 7258, L, 12 }, { 7256, L, 30 }, { 7268, L, 34 } }, 6)
	cf = house(7420, R, 38, "Walser", 2, 14, "brown")
	house(7462, R, 40, "Stable", 1, -14, "grey")
	by(7420, cf, 20, -4, "Beehouse", 1, 0, { lie = true })
	by(7420, cf, -4, -22, "Haycart", 2, 80, { lie = true })
	lane({ { 7442, R, 12 }, { 7440, R, 34 }, { 7444, R, 60 } }, 6)
	house(6868, L, 58, "Stadel", 1, 20, "grey")
	house(7082, L, 40, "Stadel", 1, -24, "burnt")
	house(7124, R, 62, "Stadel", 1, 16, "grey")
	house(7318, R, 88, "Stable", 1, 20, "grey")
	house(7362, L, 62, "Stadel", 1, 8, "burnt")
	house(7512, L, 44, "Stadel", 1, 18, "grey")
	put(7050, R, 38, "Haystack", 1, 0, { lie = true })
	put(7084, R, 26, "Haystack", 2, 70, { lie = true })
	put(7180, L, 40, "Haystack", 1, 40, { lie = true })
	put(7330, R, 34, "Haystack", 2, 60, { lie = true })
	put(7490, R, 24, "Haystack", 1, 0, { lie = true })
	put(7196, R, 15, "Wayside", 1, 10)
	put(7192, R, 21, "Logbench", 1, 0)
	run("Farmfence", 1, 6972, 7110, R, 15, 1.2)
	run("Farmfence", 1, 7120, 7230, L, 15, 1)
	run("Farmfence", 3, 7282, 7410, R, 16, 1.4)
	run("Farmfence", 1, 7276, 7400, L, 15, 1)
	run("Drystone", 1, 6850, 6920, R, 16, 1.6)
	run("Drystone", 2, 7456, 7540, R, 15, 1.2)
	run("Drystone", 1, 7420, 7510, L, 17, 1.4)
	run("Drystone", 2, 7020, 7076, L, 18, 1.6)

	-- UNTERKETTEL, left: along the foot of the slope, with the church on its terrace at the end.
	put(8484, L, 15, "Wayside", 1, 12)
	house(8530, L, 24, "Stable", 1, 10, "grey")
	cf = house(8578, L, 27, "Tyrol", 1, 8, "warm", "green")
	porch(8578, cf, 4, 7.6, -20.4)
	by(8578, cf, -15, -23.5, "Logbench")
	put(8615, L, 23, "Garden", 1, 6, { lie = true })
	put(8612, L, 42, "Appletree", 1)
	put(8622, L, 52, "Appletree", 3)
	cf = house(8646, L, 18, "Dwelling", 1, -3, "brown", "blue")
	porch(8646, cf, 4, 7.6, -15.4)
	cf = house(8686, L, 17, "Shop", 3, 8, "warm", "moss")
	sign(8686, cf, 0, 8.86, -11.55, 9, 1.1, "Käserei")
	porch(8686, cf, -9.6, 7.8, -11.3)
	cf = house(8732, L, 44, "Inn", 1, 3, "brown", "green")
	thing(8732, cf * CFrame.new(0, 0, -24.6), "Innterrace", 1, { y = cf.Y - 1.4, r = 12 })
	sign(8732, cf, 0, 12.7, -21.7, 15, 2.2, "Gasthof Post")
	porch(8732, cf, 4.4, 9.2, -17.2)
	put(8778, L, 25, "Villagewell", 1, 0, { r = 6 })
	put(8764, L, 17, "Noticeboard", 1, 12)
	put(8790, L, 19, "Logbench", 1, 36)
	cf = house(8815, L, 18, "Engadine", 1, 12, "grey", "brown")
	porch(8815, cf, -2.6, 8.2, -17.2)
	cf = house(8858, L, 16, "Shop", 2, 7, "warm", "red")
	sign(8858, cf, 0, 8.86, -11.55, 12, 1.1, "Sport Alpin")
	cf = house(8896, L, 24, "Firehouse", 1, 0, "warm", "red")
	sign(8896, cf, 0, 12.6, -12.3, 9, 1.4, "Feuerwehr")
	cf = house(8936, L, 27, "Dwelling", 1, 12, "warm", "ochre")
	by(8936, cf, -14, -20, "Logbench")
	cf = terrace(8998, L, 36, 4, 38)
	raise(8998, cf * CFrame.new(-3, 0, 23) * CFrame.Angles(0, math.rad(-88), 0), "Church", 1, nil, nil, nil, cf.Y)
	put(8974, L, 24, "Garden", 1, 0, { lie = true })
	put(9022, L, 24, "Garden", 2, 0, { lie = true })
	lane({ { 8996, L, 12 }, { 8998, L, 26 } }, 6)
	-- Behind them, on walled ground.
	house(8616, L, 66, "Walser", 2, 84, "brown", nil, 7)
	house(8641, L, 66, "Stadel", 1, -10, "grey", nil, 6)
	house(8690, L, 60, "Forester", 1, 10, "brown", "green", 7)
	house(8782, L, 58, "Walser", 2, 96, "dark", nil, 7)
	house(8834, L, 66, "Stable", 1, 88, "grey", nil, 8)
	house(8878, L, 58, "Stadel", 1, 12, "burnt", nil, 5)
	house(8920, L, 66, "Walser", 2, 84, "brown", nil, 7)
	lane({ { 8630, L, 12 }, { 8632, L, 48 }, { 8664, L, 54 }, { 8700, L, 54 } }, 5)

	-- UNTERKETTEL, right: orchards and yards above the stream.
	house(8492, R, 22, "Stadel", 1, 12, "burnt")
	put(8548, R, 40, "Beehouse", 1, 10, { lie = true })
	for k, o in { { 8516, 40 }, { 8526, 22 }, { 8540, 58 }, { 8560, 22 }, { 8566, 56 }, { 8522, 62 } } do
		put(o[1], R, o[2], "Appletree", k % 3 + 1, k * 50)
	end
	run("Farmfence", 2, 8512, 8572, R, 14.5)
	cf = house(8602, R, 19, "Dwelling", 1, -6, "brown", "red")
	porch(8602, cf, 4, 7.6, -15.4)
	cf = house(8648, R, 25, "Walser", 2, 12, "brown")
	by(8648, cf, 16, -4, "Woodpile", 1, 90)
	cf = house(8692, R, 17, "Engadine", 2, 5, "grey", "green")
	porch(8692, cf, -2.6, 8.2, -15.2)
	put(8734, R, 15.5, "Busstop", 1, 0)
	put(8733, R, 34, "Garden", 2, 0, { lie = true })
	cf = house(8778, R, 27, "Tyrol", 1, 7, "dark", "red")
	porch(8778, cf, 4, 7.6, -20.4)
	by(8778, cf, 27, -4, "Laundry", 1, 80)
	cf = house(8826, R, 16, "Shop", 1, 10, "brown", "blue")
	sign(8826, cf, 0, 8.86, -12.55, 9, 1.1, "Metzgerei")
	cf = house(8864, R, 21, "Dwelling", 1, -3, "warm", "green")
	porch(8864, cf, 4, 7.6, -15.4)
	house(8922, R, 24, "Depot", 1, 0, "pale", "moss")
	put(8952, R, 22, "Tractor", 1, 60, { paint = "green" })
	cf = house(8978, R, 18, "Walser", 1, 8, "dark")
	by(8978, cf, 9, -19, "Logbench")
	house(9018, R, 24, "Stable", 1, -6, "grey")
	house(8582, R, 66, "Stable", 1, 84, "grey")
	house(8630, R, 68, "Dwelling", 1, 92, "dark", "blue")
	house(8686, R, 64, "Stadel", 1, 14, "burnt")
	house(8722, R, 64, "Walser", 2, 98, "brown")
	house(8828, R, 66, "Walser", 1, 88, "brown")
	house(8884, R, 66, "Stadel", 1, 14, "grey")
	house(8924, R, 62, "Stable", 1, 84, "pale")
	house(8976, R, 67, "Dwelling", 1, 96, "brown", "moss")
	lane({ { 8668, R, 13 }, { 8668, R, 58 }, { 8700, R, 62 } }, 6)
	lane({ { 8804, R, 13 }, { 8804, R, 60 }, { 8850, R, 64 } }, 6)
	for k, s in { 8508, 8556, 8602, 8664, 8710, 8756, 8800, 8842, 8880, 8916, 8958, 9010 } do
		lamp(s, if k % 2 == 0 then L else R)
	end

	-- Past the finish the village goes on round the run-out.
	house(9372, L, 25, "Dwelling", 1, 6, "brown", "green")
	house(9416, L, 23, "Engadine", 1, 4, "grey", "brown")
	house(9464, L, 27, "Tyrol", 1, 10, "warm", "blue")
	house(9556, L, 23, "Shop", 2, 8, "warm", "moss")
	house(9602, L, 25, "Dwelling", 1, 12, "dark", "red")
	house(9650, L, 24, "Stable", 1, 14, "grey")
	house(9374, R, 24, "Stable", 1, 8, "pale")
	house(9418, R, 25, "Walser", 1, 6, "brown")
	house(9462, R, 23, "Engadine", 2, 10, "grey", "green")
	house(9510, R, 27, "Dwelling", 1, 8, "warm", "ochre")
	house(9560, R, 24, "Stadel", 1, 14, "burnt")
	house(9604, R, 27, "Tyrol", 1, 14, "dark", "green")
	house(9660, R, 25, "Walser", 2, 18, "brown")
	for k, o in { { 9502, 22 }, { 9516, 34 }, { 9526, 20 }, { 9500, 44 } } do
		put(o[1], L, o[2], "Appletree", k % 3 + 1, k * 70)
	end
	for k, s in { 9356, 9396, 9440, 9486, 9534, 9580, 9628 } do
		lamp(s, if k % 2 == 0 then L else R)
	end

	for _, w in wanted do
		w.build()
	end
	for _, w in wanted do
		for _, p in w.spots do
			ctx.claim(p, w.r)
		end
	end
	for _, p in ctx.lane do -- the roofs are low enough to stand under the cable car, trees are not
		ctx.claim(p, 12)
	end
end
