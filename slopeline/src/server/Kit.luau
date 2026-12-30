--!strict
-- Small vocabulary of parts the course and hub builders share.

local Kit = {}

local rgb = Color3.fromRGB
local M = Enum.Material
Kit.Hi = rgb(214, 242, 30) -- the hi-vis yellow-green of the whole game
Kit.Ink = rgb(23, 25, 28)
Kit.Chalk = rgb(243, 241, 234)
local SNOW = rgb(232, 238, 245)
local STEEL = rgb(120, 126, 134)
Kit.Snow = SNOW

-- Everybody who pays for a banner here. None of them exist.
Kit.Brands = { "Frostline", "Halden Boards", "Kettle Pass", "Northfall Wax", "Pinegap Radio", "Oxbow Bearings", "Third Gear Tea", "Slopeline" }

export type Options = {
	shape: string?, -- "Wedge" | "Corner" | "Cylinder" | "Ball"
	collide: boolean?,
	query: boolean?,
	shadow: boolean?,
	alpha: number?,
	reflect: number?,
	name: string?,
	tag: string?, -- how the client finds it: "Wall" gets weathered, "Lamp" gives light
}

function Kit.part(parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, o: Options?): BasePart
	local options = o or {} :: Options
	local p: any
	if options.shape == "Wedge" then
		p = Instance.new("WedgePart")
	elseif options.shape == "Corner" then
		p = Instance.new("CornerWedgePart")
	else
		p = Instance.new("Part")
		if options.shape == "Cylinder" then
			p.Shape = Enum.PartType.Cylinder
		elseif options.shape == "Ball" then
			p.Shape = Enum.PartType.Ball
		end
	end
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or M.SmoothPlastic
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	p.CanCollide = options.collide == true
	p.CanTouch = false
	p.CanQuery = options.query == true or options.collide == true
	p.CastShadow = options.shadow ~= false
	if options.alpha then
		p.Transparency = options.alpha
	end
	if options.reflect then
		p.Reflectance = options.reflect
	end
	if options.name then
		p.Name = options.name
	end
	if options.tag then
		p:AddTag(options.tag)
	end
	p.Parent = parent
	return p
end
local part = Kit.part

-- A square pyramid from four corner wedges, base centred on `cf`.
function Kit.pyramid(parent: Instance, width: number, height: number, cf: CFrame, color: Color3, material: Enum.Material?, o: Options?)
	local options: Options = o and table.clone(o) or {}
	options.shape = "Corner"
	local h = width / 2
	for k = 0, 3 do
		-- The wedge's peak is its (+X, +Y, -Z) corner: put that corner on the axis.
		part(parent, Vector3.new(h, height, h), cf * CFrame.Angles(0, k * math.pi / 2, 0) * CFrame.new(-h / 2, height / 2, h / 2), color, material, options)
	end
end

-- Something the client may replace with a detailed mesh when it is close enough to matter.
-- `cf` is where it stands. What the server builds stays as its far-off version.
local function grown(parent: Instance, kind: string, cf: CFrame, scale: number, snow: number?): Model
	local m = Instance.new("Model")
	m.Name = kind
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	m:SetAttribute("At", cf)
	m:SetAttribute("Scale", scale)
	m:SetAttribute("Snow", snow or 0)
	m:AddTag("Grown")
	m.Parent = parent
	return m
end

-- A place for one of the models in client/Alps, or for anything else the client grows. Put a few
-- plain parts in what this returns: they carry the collisions, and are what shows where meshes
-- are not allowed. `variant` picks one of the model's looks; left out, its position does.
function Kit.model_of(parent: Instance, kind: string, cf: CFrame, scale: number?, snow: number?, variant: number?): Model
	local m = grown(parent, kind, cf, scale or 1, snow)
	if variant then
		m:SetAttribute("Variant", variant)
	end
	return m
end

function Kit.pine(parent: Instance, at: Vector3, scale: number, rng: Random, snow: number)
	local cf = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
	local green = rgb(34, 74, 58):Lerp(rgb(58, 104, 66), rng:NextNumber())
	local tip = green:Lerp(rgb(236, 242, 247), snow)
	parent = grown(parent, "Pine", cf, scale, snow)
	part(parent, Vector3.new(1.5, 6, 1.5) * scale, cf * CFrame.new(0, 2 * scale, 0), rgb(84, 62, 46), M.Wood)
	Kit.pyramid(parent, 9.6 * scale, 13 * scale, cf * CFrame.new(0, 3.4 * scale, 0), green, M.Grass)
	Kit.pyramid(parent, 6.6 * scale, 13 * scale, cf * CFrame.new(0, 9.4 * scale, 0) * CFrame.Angles(0, 0.7, 0), tip, if snow > 0.4 then M.Snow else M.Grass)
end

function Kit.palm(parent: Instance, at: Vector3, scale: number, rng: Random)
	local cf = CFrame.new(at - Vector3.yAxis * 2) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
	parent = grown(parent, "Palm", cf * CFrame.new(0, 2, 0), scale)
	for _ = 0, 2 do
		cf *= CFrame.Angles(math.rad(-5), 0, 0)
		part(parent, Vector3.new(8.8 * scale, 1.6 * scale, 1.6 * scale), cf * CFrame.new(0, 4 * scale, 0) * CFrame.Angles(0, 0, math.pi / 2), rgb(150, 116, 82), M.Wood, { shape = "Cylinder" })
		cf *= CFrame.new(0, 8.1 * scale, 0)
	end
	for k = 0, 4 do
		local leaf = cf * CFrame.Angles(0, k * math.pi * 2 / 5, 0) * CFrame.Angles(math.rad(12), 0, 0)
		local green = rgb(66, 134, 74):Lerp(rgb(126, 168, 72), rng:NextNumber())
		part(parent, Vector3.new(2.8, 0.3, 6) * scale, leaf * CFrame.new(0, 0.4 * scale, -3 * scale), green, M.Grass)
		part(parent, Vector3.new(2, 0.3, 6) * scale, leaf * CFrame.new(0, 0.2 * scale, -5.8 * scale) * CFrame.Angles(math.rad(-42), 0, 0) * CFrame.new(0, 0, -2.6 * scale), green, M.Grass)
	end
end

function Kit.rock(parent: Instance, at: Vector3, scale: number, rng: Random, color: Color3, material: Enum.Material, snow: number?)
	local cf = CFrame.new(at) * CFrame.Angles(rng:NextNumber(-0.4, 0.4), rng:NextNumber(0, 6.28), rng:NextNumber(-0.4, 0.4))
	parent = grown(parent, "Rock", cf, scale, snow)
	part(parent, Vector3.new(6, 5, 7) * scale, cf, color, material)
	part(parent, Vector3.new(5, 4, 5) * scale, cf * CFrame.new(2 * scale, -scale, 2 * scale) * CFrame.Angles(0.5, 0.7, 0.3), color:Lerp(Color3.new(), 0.12), material)
	if snow and snow > 0 then
		part(parent, Vector3.new(5.2, 0.8, 5.8) * scale, cf * CFrame.new(0, 2.6 * scale, 0), SNOW, M.Snow, { shadow = false, name = "Cap" })
	end
end

-- A mountain for the horizon. The wedges hold its place; the client grows a real massif from
-- the seed. `cf` is the middle of its foot.
-- `cf` may tilt with the valley.
function Kit.massif(parent: Instance, cf: CFrame, size: Vector3, kind: string, seed: number, rock: Color3, cap: Color3?)
	local m = Instance.new("Model")
	m.Name = "Massif"
	m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	m:SetAttribute("At", cf)
	m:SetAttribute("Size", size)
	m:SetAttribute("Seed", seed)
	m:SetAttribute("Kind", kind)
	local w = math.min(size.X, size.Z)
	Kit.pyramid(m, w * 0.92, size.Y * 0.92, cf, rock, if cap then M.Rock else M.Grass, { shadow = false })
	if cap then -- the same pyramid, smaller, lifted to share the peak
		Kit.pyramid(m, w * 0.46, size.Y * 0.46, cf * CFrame.new(0, size.Y * 0.466, 0), cap, M.Snow, { shadow = false })
	end
	m:AddTag("Massif")
	m.Parent = parent
end

export type House = {
	base: Color3, baseMaterial: Enum.Material,
	wall: Color3, wallMaterial: Enum.Material,
	trim: Color3, shutter: Color3,
	roof: Color3, roofMaterial: Enum.Material,
	light: Color3,
	pitch: number, -- height of the gable for each stud of half its width
	snow: boolean,
	shop: string?, -- a name over the door, and shop windows under it
	plain: boolean?, -- a few parts only, for houses nobody gets near
	collide: boolean?,
}

-- A house with its gable to the front, on the -Z side: stone below, boards above, a balcony
-- under a deep roof. `cf` is the middle of it on the ground.
function Kit.chalet(parent: Instance, cf: CFrame, w: number, d: number, floors: number, o: House, rng: Random)
	local h = floors * 9 + 1
	local low = if o.shop or floors > 1 then 9.6 else 4
	local over = 3.4
	local pitch = w / 2 * o.pitch
	local tilt = math.atan(o.pitch)
	local dark = rgb(38, 50, 66)
	-- Walls, sunk deep so a slope never shows daylight under them.
	part(parent, Vector3.new(w, low + 16, d), cf * CFrame.new(0, low / 2 - 8, 0), o.base, o.baseMaterial, { query = true, collide = o.collide, tag = "Wall" })
	if h > low then
		part(parent, Vector3.new(w + 0.9, h - low, d + 0.9), cf * CFrame.new(0, low + (h - low) / 2, 0), o.wall, o.wallMaterial, { query = true, collide = o.collide })
	end
	for _, side in { -1, 1 } do
		part(parent, Vector3.new(d + 0.9, pitch, w / 2 + 0.45), cf * CFrame.new(side * (w / 4 + 0.22), h + pitch / 2, 0) * CFrame.Angles(0, -side * math.pi / 2, 0), o.wall, o.wallMaterial, { shape = "Wedge" })
		-- Roof, and the snow that has settled on it.
		local reach = w / 2 + over
		local long = reach / math.cos(tilt)
		local slope = cf * CFrame.new(side * reach / 2, h + pitch - reach / 2 * o.pitch, 0) * CFrame.Angles(0, 0, -side * tilt)
		part(parent, Vector3.new(long + 0.5, 0.8, d + over * 2), slope * CFrame.new(0, 0.4, 0), o.roof, o.roofMaterial)
		if o.snow then
			local deep = rng:NextNumber(1.1, 1.9)
			part(parent, Vector3.new(long - 0.4, deep, d + over * 2 - 0.8), slope * CFrame.new(-side * 0.25, 0.8 + deep / 2, 0), SNOW, M.Snow, { shadow = false })
			if not o.plain then
				part(parent, Vector3.new(d + over * 2 - 1.2, deep + 0.5, deep + 0.5), slope * CFrame.new(side * (long / 2 - 0.5), 0.6 + deep / 2, 0) * CFrame.Angles(0, math.pi / 2, 0), SNOW, M.Snow, { shape = "Cylinder", shadow = false })
			end
		end
	end
	local function window(at: CFrame, wide: number, tall: number, shutters: boolean, lit: boolean)
		part(parent, Vector3.new(wide + 0.7, tall + 0.7, 0.3), at, o.trim, M.Wood, { shadow = false })
		part(parent, Vector3.new(wide, tall, 0.3), at * CFrame.new(0, 0, -0.1), if lit then o.light else dark, if lit then M.Neon else M.Glass, { shadow = false })
		part(parent, Vector3.new(0.18, tall, 0.4), at * CFrame.new(0, 0, -0.14), o.trim, M.Wood, { shadow = false })
		if shutters then
			for _, x in { -1, 1 } do
				part(parent, Vector3.new(wide * 0.46, tall + 0.4, 0.25), at * CFrame.new(x * (wide * 0.73 + 0.4), 0, -0.12), o.shutter, M.WoodPlanks, { shadow = false })
			end
		end
	end
	local front = cf * CFrame.new(0, 0, -d / 2)
	if o.plain then
		for floor = 1, floors do
			part(parent, Vector3.new(w * 0.7, 2.2, 0.4), front * CFrame.new(0, floor * 9 - 3.6, -0.5), if rng:NextNumber() < 0.7 then o.light else dark, M.Neon, { shadow = false })
		end
		return
	end
	-- Ground floor: a door between windows, or a shopfront.
	local columns = math.max(math.floor(w / 9), 2)
	local step = w / columns
	local door = rng:NextInteger(1, columns)
	for c = 1, columns do
		local x = (c - (columns + 1) / 2) * step
		if c == door then
			part(parent, Vector3.new(4.6, 7.6, 0.3), front * CFrame.new(x, 3.8, -0.05), o.trim, M.Wood, { shadow = false })
			part(parent, Vector3.new(3.8, 6.9, 0.3), front * CFrame.new(x, 3.5, -0.2), o.shutter:Lerp(Color3.new(), 0.25), M.WoodPlanks, { shadow = false })
			part(parent, Vector3.new(2, 1.6, 0.3), front * CFrame.new(x, 5.4, -0.26), o.light, M.Neon, { shadow = false })
			part(parent, Vector3.new(5.4, 0.9, 3), front * CFrame.new(x, 0.1, -1.4), o.base, M.Cobblestone, { shadow = false })
		elseif o.shop then
			part(parent, Vector3.new(step - 1.2, 6, 0.3), front * CFrame.new(x, 4, -0.05), o.trim, M.Wood, { shadow = false })
			part(parent, Vector3.new(step - 2, 5.2, 0.3), front * CFrame.new(x, 4, -0.18), o.light, M.Neon, { shadow = false, alpha = 0.08 })
			part(parent, Vector3.new(step - 2, 0.2, 0.4), front * CFrame.new(x, 5.4, -0.24), o.trim, M.Wood, { shadow = false })
			-- Something on the shelf, dark against the light.
			for k = -1, 1 do
				part(parent, Vector3.new(0.7, 1.1 + rng:NextNumber() * 1.6, 0.3), front * CFrame.new(x + k * step * 0.22, 2.3, -0.28), o.shutter:Lerp(Kit.Ink, 0.4), M.SmoothPlastic, { shadow = false })
			end
		else
			window(front * CFrame.new(x, 5, -0.1), 3, 3.4, floors == 1, rng:NextNumber() < 0.7)
		end
	end
	if o.shop then
		local plate = part(parent, Vector3.new(w * 0.62, 2, 0.4), front * CFrame.new(0, 8.4, -0.7), o.trim:Lerp(Color3.new(), 0.45), M.Wood, { shadow = false })
		Kit.text(plate, Enum.NormalId.Front, o.shop, rgb(250, 232, 196), 0.8, Enum.Font.Merriweather)
		part(parent, Vector3.new(w * 0.94, 0.35, 4.4), front * CFrame.new(0, 7.2, -2.2) * CFrame.Angles(math.rad(-14), 0, 0), o.shutter, M.Fabric)
	end
	-- Upper floors: a balcony right across, then shuttered windows.
	for floor = 1, floors - 1 do
		local y = floor * 9 + 0.6
		if floor == 1 then
			part(parent, Vector3.new(w + 0.6, 0.6, 4.4), front * CFrame.new(0, y, -2.5), o.trim, M.WoodPlanks)
			part(parent, Vector3.new(w + 0.6, 0.45, 0.45), front * CFrame.new(0, y + 3.5, -4.5), o.trim, M.Wood, { shadow = false })
			part(parent, Vector3.new(w + 0.2, 1.9, 0.2), front * CFrame.new(0, y + 1.6, -4.5), o.trim:Lerp(o.wall, 0.4), M.WoodPlanks, { shadow = false })
			for _, x in { -1, 0, 1 } do
				part(parent, Vector3.new(0.5, 3.6, 0.5), front * CFrame.new(x * w / 2, y + 1.8, -4.5), o.trim, M.Wood, { shadow = false })
				part(parent, Vector3.new(0.5, 0.5, 4.6), front * CFrame.new(x * (w / 2 - 1), y - 1.7, -2) * CFrame.Angles(math.rad(-40), 0, 0), o.trim, M.Wood, { shadow = false })
			end
			if o.snow then
				part(parent, Vector3.new(w + 0.8, 0.4, 0.7), front * CFrame.new(0, y + 3.9, -4.5), SNOW, M.Snow, { shadow = false })
			else -- flowers on the rail
				part(parent, Vector3.new(w * 0.8, 0.8, 0.8), front * CFrame.new(0, y + 3.5, -4.9), rgb(206, 78, 92), M.Grass, { shadow = false })
			end
		end
		for c = 1, columns do
			window(front * CFrame.new((c - (columns + 1) / 2) * step, y + 4, -0.55), 2.8, 3.6, true, rng:NextNumber() < 0.6)
		end
	end
	window(front * CFrame.new(0, h + pitch * 0.34, -0.5), 2.4, 2.4, false, true)
	for _, side in { -1, 1 } do
		for floor = 0, floors - 1 do
			window(cf * CFrame.new(side * (w / 2 + (if floor * 9 + 5 > low then 0.5 else 0.05)), floor * 9 + 5, rng:NextNumber(-0.2, 0.2) * d) * CFrame.Angles(0, -side * math.pi / 2, 0), 3, 3, false, rng:NextNumber() < 0.5)
		end
	end
	local stack = cf * CFrame.new(w * rng:NextNumber(0.16, 0.26), h + pitch * 0.9, d * rng:NextNumber(-0.2, 0.25))
	part(parent, Vector3.new(3, pitch + 5, 3), stack, o.base, M.Cobblestone, { shadow = false })
	part(parent, Vector3.new(3.8, 0.7, 3.8), stack * CFrame.new(0, pitch / 2 + 2.8, 0), if o.snow then SNOW else o.base, if o.snow then M.Snow else M.Slate, { shadow = false })
end

-- A clock tower with a spire. `cf` is its foot, clock to -Z.
function Kit.tower(parent: Instance, cf: CFrame, tall: number, o: House)
	part(parent, Vector3.new(15, tall + 14, 15), cf * CFrame.new(0, tall / 2 - 7, 0), o.base:Lerp(Kit.Chalk, 0.45), M.Plaster, { query = true, tag = "Wall" })
	for _, x in { -1, 1 } do
		for _, z in { -1, 1 } do
			part(parent, Vector3.new(2, tall, 2), cf * CFrame.new(x * 7, tall / 2, z * 7), o.base, M.Cobblestone, { shadow = false })
		end
	end
	part(parent, Vector3.new(17.4, 1.4, 17.4), cf * CFrame.new(0, tall, 0), o.trim, M.Wood)
	for _, x in { -1, 1 } do
		for _, z in { -1, 1 } do
			part(parent, Vector3.new(1.4, 8, 1.4), cf * CFrame.new(x * 6.4, tall + 4.6, z * 6.4), o.trim, M.Wood)
		end
	end
	part(parent, Vector3.new(4.4, 4.6, 4.4), cf * CFrame.new(0, tall + 5.4, 0), rgb(176, 136, 62), M.Metal)
	Kit.pyramid(parent, 19, 26, cf * CFrame.new(0, tall + 8.4, 0), o.roof, o.roofMaterial)
	if o.snow then
		Kit.pyramid(parent, 13, 18, cf * CFrame.new(0, tall + 17, 0), SNOW, M.Snow, { shadow = false })
	end
	part(parent, Vector3.new(0.4, 5, 0.4), cf * CFrame.new(0, tall + 36, 0), rgb(176, 136, 62), M.Metal, { shadow = false })
	for k = 0, 3 do
		local face = cf * CFrame.Angles(0, k * math.pi / 2, 0) * CFrame.new(0, tall - 7, -7.7)
		part(parent, Vector3.new(0.3, 8.6, 8.6), face * CFrame.Angles(0, math.pi / 2, 0), o.trim, M.Wood, { shape = "Cylinder", shadow = false })
		part(parent, Vector3.new(0.3, 7.6, 7.6), face * CFrame.new(0, 0, -0.1) * CFrame.Angles(0, math.pi / 2, 0), rgb(250, 238, 206), M.Neon, { shape = "Cylinder", shadow = false, alpha = 0.1 })
		part(parent, Vector3.new(0.4, 3.4, 0.2), face * CFrame.new(0, 0, -0.3) * CFrame.Angles(0, 0, 0.5) * CFrame.new(0, 1.4, 0), Kit.Ink, M.Metal, { shadow = false })
		part(parent, Vector3.new(0.5, 2.4, 0.2), face * CFrame.new(0, 0, -0.3) * CFrame.Angles(0, 0, -1.4) * CFrame.new(0, 1, 0), Kit.Ink, M.Metal, { shadow = false })
	end
end

---------------------------------------------------------------- street furniture

-- `cf` stands on the ground; the lamp hangs toward -Z.
function Kit.lantern(parent: Instance, cf: CFrame, light: Color3, snow: boolean?)
	part(parent, Vector3.new(1.3, 1.6, 1.3), cf * CFrame.new(0, 0.6, 0), Kit.Ink, M.Metal, { shadow = false })
	part(parent, Vector3.new(0.45, 14, 0.45), cf * CFrame.new(0, 7, 0), Kit.Ink, M.Metal)
	part(parent, Vector3.new(0.3, 0.3, 3.4), cf * CFrame.new(0, 13.6, -1.5), Kit.Ink, M.Metal, { shadow = false })
	part(parent, Vector3.new(1.2, 1.7, 1.2), cf * CFrame.new(0, 12.4, -2.9), light, M.Neon, { shadow = false, tag = "Lamp" })
	Kit.pyramid(parent, 2, 0.9, cf * CFrame.new(0, 13.2, -2.9), if snow then SNOW else Kit.Ink, if snow then M.Snow else M.Metal, { shadow = false })
end

function Kit.bench(parent: Instance, cf: CFrame, wood: Color3, collide: boolean?)
	part(parent, Vector3.new(9, 0.6, 2.6), cf * CFrame.new(0, 2, 0), wood, M.WoodPlanks, { collide = collide })
	part(parent, Vector3.new(9, 1.6, 0.4), cf * CFrame.new(0, 3.6, 1.2), wood, M.WoodPlanks)
	for _, x in { -3.6, 3.6 } do
		part(parent, Vector3.new(0.6, 2, 2.2), cf * CFrame.new(x, 1, 0), Kit.Ink, M.Metal, { shadow = false })
	end
end

-- A stack of cut logs, lying along X.
function Kit.logs(parent: Instance, cf: CFrame, rng: Random, snow: boolean?)
	for row = 0, 2 do
		for k = 1, 4 - row do
			local thick = rng:NextNumber(1.7, 2.1)
			part(parent, Vector3.new(11 + rng:NextNumber(-0.6, 0.6), thick, thick), cf * CFrame.new(0, 1 + row * 1.7, (k - (5 - row) / 2) * 2), rgb(126, 90, 60):Lerp(rgb(150, 112, 76), rng:NextNumber()), M.Wood, { shape = "Cylinder", shadow = row == 2 })
		end
	end
	if snow then
		part(parent, Vector3.new(10.6, 0.5, 4), cf * CFrame.new(0, 5.4, 0), SNOW, M.Snow, { shadow = false })
	end
end

-- One tree the wind brought down, along X, with what is left of its branches.
function Kit.fallen(parent: Instance, cf: CFrame, scale: number, rng: Random, snow: boolean?)
	local long = 26 * scale
	part(parent, Vector3.new(long, 2.2 * scale, 2.2 * scale), cf * CFrame.new(0, 0.8 * scale, 0), rgb(92, 70, 52), M.Wood, { shape = "Cylinder" })
	part(parent, Vector3.new(1.4, 5, 5) * scale, cf * CFrame.new(-long / 2, 1.2 * scale, 0), rgb(76, 58, 44), M.Ground, { shape = "Cylinder" })
	for k = 1, 5 do
		local a = rng:NextNumber(-1.1, 1.1)
		part(parent, Vector3.new(0.35, rng:NextNumber(2, 5), 0.35) * scale, cf * CFrame.new(long * (k / 6 - 0.35), 1.4 * scale, 0) * CFrame.Angles(a, 0, -0.5) * CFrame.new(0, 1.6 * scale, 0), rgb(84, 64, 48), M.Wood, { shadow = false })
	end
	if snow then
		part(parent, Vector3.new(long * 0.9, 0.5 * scale, 1.4 * scale), cf * CFrame.new(0, 1.9 * scale, 0), SNOW, M.Snow, { shadow = false })
	end
end

-- A line that hangs: cable, wire or bunting string.
function Kit.wire(parent: Instance, a: Vector3, b: Vector3, sag: number, pieces: number, thick: number, color: Color3)
	local last = a
	for k = 1, pieces do
		local f = k / pieces
		local p = a:Lerp(b, f) - Vector3.yAxis * (sag * 4 * f * (1 - f))
		part(parent, Vector3.new(thick, thick, (p - last).Magnitude + thick), CFrame.lookAt((last + p) / 2, p), color, M.Metal, { shadow = false })
		last = p
	end
end

-- A utility pole. Returns where its wires hang.
function Kit.pole(parent: Instance, cf: CFrame, tall: number, snow: boolean?): { Vector3 }
	part(parent, Vector3.new(tall + 8, 1, 1), cf * CFrame.new(0, tall / 2 - 4, 0) * CFrame.Angles(0, 0, math.pi / 2), rgb(104, 82, 62), M.Wood, { shape = "Cylinder" })
	part(parent, Vector3.new(8, 0.6, 0.6), cf * CFrame.new(0, tall - 2, 0), rgb(92, 72, 54), M.Wood, { shadow = false })
	if snow then
		part(parent, Vector3.new(7.6, 0.3, 0.7), cf * CFrame.new(0, tall - 1.5, 0), SNOW, M.Snow, { shadow = false })
	end
	local ends = {}
	for _, x in { -3.5, 3.5 } do
		part(parent, Vector3.new(0.5, 1, 0.5), cf * CFrame.new(x, tall - 1.2, 0), rgb(196, 214, 210), M.Glass, { shadow = false })
		table.insert(ends, (cf * CFrame.new(x, tall - 0.7, 0)).Position)
	end
	return ends
end

-- Slats on posts, to stop the snow drifting: along X, 15 studs.
function Kit.fence(parent: Instance, cf: CFrame, wood: Color3, rng: Random)
	for _, x in { -6.5, 0, 6.5 } do
		part(parent, Vector3.new(0.6, 8.6, 0.6), cf * CFrame.new(x, 1.8, 0.4) * CFrame.Angles(rng:NextNumber(-0.05, 0.05), 0, rng:NextNumber(-0.04, 0.04)), wood, M.Wood, { shadow = false })
	end
	for k = 0, 3 do
		part(parent, Vector3.new(15, 0.8, 0.25), cf * CFrame.new(0, 1.4 + k * 1.3, 0) * CFrame.Angles(0, 0, rng:NextNumber(-0.02, 0.02)), wood:Lerp(Kit.Chalk, rng:NextNumber(0, 0.25)), M.WoodPlanks, { shadow = k == 3 })
	end
end

-- A lattice mast with a bank of lights, which look toward -Z.
function Kit.floodlight(parent: Instance, cf: CFrame, tall: number, light: Color3)
	for _, x in { -0.9, 0.9 } do
		part(parent, Vector3.new(0.5, tall + 10, 0.5), cf * CFrame.new(x, tall / 2 - 5, 0), STEEL, M.Metal)
	end
	for k = 1, 5 do
		part(parent, Vector3.new(0.25, 0.25 + tall / 5, 0.25), cf * CFrame.new(0, tall * (k - 0.5) / 5, 0) * CFrame.Angles(0, 0, if k % 2 == 0 then 0.28 else -0.28), STEEL, M.Metal, { shadow = false })
	end
	local head = cf * CFrame.new(0, tall + 1.6, 0) * CFrame.Angles(math.rad(-24), 0, 0)
	part(parent, Vector3.new(9, 5, 0.6), head, Kit.Ink, M.Metal)
	for _, y in { -1.2, 1.2 } do
		part(parent, Vector3.new(8, 1.6, 0.3), head * CFrame.new(0, y, -0.4), light, M.Neon, { shadow = false, tag = if y > 0 then "Lamp" else nil })
	end
end

-- Seats under a roof, looking toward -Z. `cf` is the middle of the front edge, on the ground.
function Kit.stand(parent: Instance, cf: CFrame, w: number, rows: number, cloth: Color3, rng: Random, snow: boolean?)
	for row = 1, rows do
		local y, z = row * 2.1, row * 3.4
		part(parent, Vector3.new(w, 2.1, 3.4), cf * CFrame.new(0, y - 1.05, z), rgb(150, 154, 160), M.Concrete, { shadow = false })
		part(parent, Vector3.new(w - 1, 0.35, 1.3), cf * CFrame.new(0, y + 1.5, z + 0.7), if row % 2 == 0 then cloth else cloth:Lerp(Kit.Chalk, 0.75), M.SmoothPlastic, { shadow = false })
		for x = -w / 2 + 2, w / 2 - 2, 2.7 do
			if rng:NextNumber() < 0.72 then
				local up = rng:NextNumber() < 0.22
				Kit.fan(parent, cf * CFrame.new(x + rng:NextNumber(-0.3, 0.3), y - (if up then 0 else 0.15), z + (if up then -0.6 else 0.5)), rng, not up)
			end
		end
	end
	local back, high = rows * 3.4 + 2.2, rows * 2.1
	part(parent, Vector3.new(w + 1, high + 22, 1), cf * CFrame.new(0, (high + 22) / 2 - 12, back), Kit.Ink, M.Metal)
	part(parent, Vector3.new(w, high + 10, back), cf * CFrame.new(0, -(high + 10) / 2, back / 2), rgb(120, 124, 130), M.Concrete, { shadow = false })
	for _, x in { -1, 1 } do
		part(parent, Vector3.new(0.8, high + 14, 0.8), cf * CFrame.new(x * w / 2, (high + 14) / 2, 1.6), Kit.Ink, M.Metal)
		part(parent, Vector3.new(0.3, 8, 3.2), cf * CFrame.new(x * (w / 2 + 0.5), high + 3, back - 3), cloth, M.Fabric, { shadow = false })
	end
	part(parent, Vector3.new(w + 4, 0.7, back + 4), cf * CFrame.new(0, high + 12, back / 2) * CFrame.Angles(math.rad(8), 0, 0), Kit.Ink, M.Metal)
	if snow then
		part(parent, Vector3.new(w + 3.4, 1.1, back + 3.2), cf * CFrame.new(0, high + 12.9, back / 2) * CFrame.Angles(math.rad(8), 0, 0), SNOW, M.Snow, { shadow = false })
	end
	part(parent, Vector3.new(w + 4, 1.8, 0.3), cf * CFrame.new(0, high + 13.2, -2.2), cloth, M.SmoothPlastic, { shadow = false })
end

-- Text on the face of a thin plate. Returns the label so it can be updated.
function Kit.text(target: BasePart, face: Enum.NormalId, text: string, color: Color3, ratio: number?, font: Enum.Font?): TextLabel
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0.6
	gui.MaxDistance = 700
	gui.Parent = target
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Size = UDim2.fromScale(0.92, ratio or 0.72)
	label.Font = font or Enum.Font.Highway
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	label.Parent = gui
	return label
end

-- A road sign: plate, inset keyline, posts. `cf` is the plate centre, facing -Z.
function Kit.sign(parent: Instance, cf: CFrame, w: number, h: number, text: string, plate: Color3, ink: Color3, legs: number?): TextLabel
	part(parent, Vector3.new(w, h, 0.4), cf, ink, M.SmoothPlastic)
	local face = part(parent, Vector3.new(w - 0.5, h - 0.5, 0.1), cf * CFrame.new(0, 0, -0.22), plate, M.SmoothPlastic, { shadow = false })
	if legs then
		for _, x in if w > 8 then { -w * 0.36, w * 0.36 } else { 0 } do
			part(parent, Vector3.new(0.6, legs, 0.6), cf * CFrame.new(x, -h / 2 - legs / 2, 0.3), rgb(120, 126, 134), M.Metal)
		end
	end
	return Kit.text(face, Enum.NormalId.Front, text, ink)
end

-- Somebody watching, feet on `cf`, facing -Z; seated ones have the seat 2 studs up. The four
-- parts give the client's figure its colours.
local SHIRTS = { rgb(206, 226, 60), rgb(232, 104, 78), rgb(92, 178, 220), rgb(236, 232, 222), rgb(238, 178, 66), rgb(116, 98, 190), rgb(48, 116, 104), rgb(172, 52, 66), rgb(58, 72, 110) }
local HATS = { rgb(40, 32, 28), rgb(96, 62, 40), rgb(196, 52, 52), rgb(236, 232, 222), rgb(52, 90, 150), rgb(206, 226, 60), rgb(26, 26, 30), rgb(176, 130, 76) }
local TROUSERS = { rgb(44, 50, 70), rgb(62, 58, 54), rgb(98, 84, 66), rgb(34, 36, 40), rgb(74, 88, 110) }
function Kit.fan(parent: Instance, cf: CFrame, rng: Random, seated: boolean?)
	local scale = rng:NextNumber(0.86, 1.04)
	local down = if seated then -0.55 else 0
	local m = grown(parent, if seated then "Sitter" else "Fan", cf * CFrame.Angles(0, rng:NextNumber(-0.35, 0.35), 0), scale)
	local function piece(name: string, size: Vector3, at: Vector3, color: Color3, material: Enum.Material, shape: string?)
		part(m, size * scale, cf * CFrame.new(at * scale), color, material, { shadow = false, name = name, shape = shape })
	end
	if seated then
		piece("Legs", Vector3.new(1.4, 0.8, 2), Vector3.new(0, 2, -0.7), TROUSERS[rng:NextInteger(1, #TROUSERS)], M.Fabric)
	else
		piece("Legs", Vector3.new(1.3, 2.4, 0.8), Vector3.new(0, 1.2, 0), TROUSERS[rng:NextInteger(1, #TROUSERS)], M.Fabric)
	end
	piece("Top", Vector3.new(2, 2.4, 1.1), Vector3.new(0, 3.5 + down, 0), SHIRTS[rng:NextInteger(1, #SHIRTS)], M.Fabric)
	piece("Head", Vector3.new(1.15, 1.15, 1.15), Vector3.new(0, 5.4 + down, 0), rgb(104, 70, 50):Lerp(rgb(240, 200, 168), rng:NextNumber()), M.SmoothPlastic, "Ball")
	piece("Hat", Vector3.new(1.2, 0.6, 1.2), Vector3.new(0, 5.95 + down, 0.05), HATS[rng:NextInteger(1, #HATS)], M.Fabric)
end

function Kit.model(parent: Instance, name: string, persistent: boolean?): Model
	local m = Instance.new("Model")
	m.Name = name
	if persistent then
		m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end
	m.Parent = parent
	return m
end

return Kit
