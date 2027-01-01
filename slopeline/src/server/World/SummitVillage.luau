--!nonstrict
-- The village on the pass, round the back of the summit plaza: its houses, the street up to the
-- church, the cable car, and the woods and rocks over the roofs. Every building is placed by hand
-- and is one the Alpine course uses too, so nothing here has to be fetched twice.

local Shared = game:GetService("ReplicatedStorage").Shared
local Noise = require(Shared.Noise)
local Places = require(Shared.Places)
local Kit = require(script.Parent.Parent.Kit)
local Arena = require(script.Parent.Arena)
local StandIns = require(script.Parent.StandIns)

local V = Vector3.new
local M = Enum.Material
local part = Kit.part
local hex = Color3.fromHex

local WINTER = 0.95
local LIGHT = Color3.fromRGB(255, 214, 140)
local IRON, SETTS, STEEL, ROCK = hex("4A4D4C"), hex("73716D"), hex("878F90"), hex("A9ABAE")
local RADIUS = 92

export type Site = {
	folder: Instance,
	origin: CFrame, -- the middle of the plaza; its front, -Z, is the view
	ground: (number, number) -> (number, number),
	street: (number) -> (number, number), -- how far it has wandered and climbed, so many studs up
	long: number, -- of the street
}

return function(site: Site)
	local O, ground = site.origin, site.ground
	local rng = Random.new(12)
	local taken: { { number } } = {}

	local function claim(p: Vector3, r: number)
		table.insert(taken, { p.X, p.Z, r })
	end
	local function free(p: Vector3, r: number): boolean
		for _, c in taken do
			if (c[1] - p.X) ^ 2 + (c[2] - p.Z) ^ 2 < (c[3] + r) ^ 2 then
				return false
			end
		end
		return true
	end
	-- The menu looks past its rider at the mountains to the west: no tree may stand in that picture.
	local stage = Places.Showroom.Position
	local gaze = O:VectorToWorldSpace(V(-0.9, 0, -0.435))
	local function inPicture(p: Vector3): boolean
		local away = V(p.X - stage.X, 0, p.Z - stage.Z)
		return away.Magnitude < 260 and away.Unit:Dot(gaze) > 0.76
	end

	-- A place round the plaza that looks at its middle: `deg` from the foot of the street, `r` out.
	local function round(deg: number, r: number, turn: number?): CFrame
		return O * CFrame.Angles(0, math.rad(180 + deg), 0) * CFrame.new(0, 0, -r) * CFrame.Angles(0, math.pi + math.rad(turn or 0), 0)
	end
	-- A place in the street that looks up it, `lat` to its left.
	local function on(along: number, lat: number): CFrame
		local x0, y0 = site.street(along)
		local x1 = site.street(along + 4)
		local at = O * CFrame.new(x0, y0 - 1.2, RADIUS + along)
		return CFrame.lookAt(at.Position, at.Position + V(x1 - x0, 0, 4)) * CFrame.new(-lat, 0, 0)
	end

	-- A building whose front wall stands on `front`, its door at that height. Returns its own frame.
	local function house(parent: Instance, front: CFrame, kind: string, variant: number, timber: string, paint: string?): CFrame
		local plan = StandIns.HOUSES[kind][variant]
		local cf = front * CFrame.new(0, 0, if plan.along then plan.w else -plan.from)
		StandIns.house(Kit.model_of(parent, kind, cf, 1, WINTER, variant), cf, plan, StandIns.TIMBER[timber], StandIns.PAINT[paint or "green"], WINTER)
		local at = if plan.along then cf * CFrame.Angles(0, math.pi / 2, 0) else cf
		for z = plan.from + 8, plan.to - 8, 8 do
			claim((at * CFrame.new(0, 0, z)).Position, plan.w + 3)
		end
		return cf
	end
	local function thing(parent: Instance, cf: CFrame, kind: string, variant: number?, like: string?)
		StandIns.put(parent, kind, cf, WINTER, variant, nil, like)
	end
	-- Lights stand apart from the models, which hide their stand-ins.
	local lights = Kit.model(site.folder, "Lights")
	local function glow(cf: CFrame, size: Vector3)
		part(lights, size, cf, LIGHT, M.Neon, { shadow = false, tag = "Lamp" })
	end
	local function lamp(parent: Instance, cf: CFrame)
		thing(parent, cf, "Streetlamp")
		glow(cf * CFrame.new(0, 10.7, -2.7), V(0.8, 1.2, 0.8))
	end
	local function porch(home: CFrame, x: number, y: number, z: number)
		part(lights, V(0.16, 0.16, 1), home * CFrame.new(x, y + 0.6, z - 0.4), IRON, M.Metal, { shadow = false })
		glow(home * CFrame.new(x, y, z - 0.8), V(0.5, 0.8, 0.5))
	end
	local signs = Kit.model(site.folder, "Shopsigns")
	local function sign(home: CFrame, y: number, z: number, wide: number, high: number, text: string)
		local plate = part(signs, V(wide, high, 0.24), home * CFrame.new(0, y, z), hex("4E3D30"), M.Wood, { shadow = false })
		Kit.text(plate, Enum.NormalId.Front, text, hex("D9CDB2"), 0.7, Enum.Font.Antique)
	end
	local drifts = Kit.model(site.folder, "Drifts")
	local function drift(cf: CFrame, scale: number)
		Kit.model_of(drifts, "Drift", cf, scale, 1, rng:NextInteger(1, 3))
	end

	---------------------------------------------------------------- round the plaza
	local ring = Kit.model(site.folder, "Village")
	for deg = -100, 100, 10 do -- a swept way along the fronts
		part(ring, V(20, 3, 13), round(deg, 98) * CFrame.new(0, -1.65, 0), SETTS, M.Cobblestone, { collide = true, shadow = false })
	end
	local home = house(ring, round(-19.5, 103, 5), "Shop", 1, "brown", "green")
	sign(home, 8.86, -12.55, 9, 1.1, "Post")
	porch(home, 9.6, 7.8, -12.3)
	thing(ring, home * CFrame.new(-7.4, 0, -14.6), "Logbench")
	-- The inn stands back behind its terrace.
	home = house(ring, round(-45, 114.5, 2), "Inn", 1, "dark", "red")
	thing(ring, home * CFrame.new(0, -1.4, -24.6), "Innterrace", 2)
	sign(home, 12.7, -21.7, 17, 2.2, "Hotel Adler")
	porch(home, 4.4, 9.2, -17.2)
	thing(ring, home * CFrame.new(-25, 0, -21) * CFrame.Angles(0, 0.17, 0), "Skirack", 1)
	home = house(ring, round(-71, 104, -7), "Walser", 1, "burnt")
	porch(home, 3.4, 7.2, -16.2)
	thing(ring, home * CFrame.new(-9, 0, -18.8), "Logbench")
	thing(ring, home * CFrame.new(16.4, 0, -4) * CFrame.Angles(0, -math.pi / 2, 0), "Woodpile", 1)
	house(ring, round(-90, 106, 10), "Stadel", 1, "grey")

	home = house(ring, round(20.5, 103, -4), "Engadine", 1, "grey", "brown")
	porch(home, -2.6, 8.2, -17.2)
	thing(ring, home * CFrame.new(12.6, 0, -19.4) * CFrame.Angles(0, 0.35, 0), "Sled", 2)
	home = house(ring, round(42, 104.5, 6), "Shop", 3, "warm", "moss")
	sign(home, 8.86, -11.55, 11, 1.1, "Cheese Cellar")
	porch(home, -9.6, 7.8, -11.3)
	thing(ring, round(54.5, 98), "Noticeboard", 1)
	thing(ring, round(57, 107, -20), "Woodpile", 2, "Trunks")
	-- The road-keepers: their engine house, and the plough that has cleared the square this morning.
	for deg = 80, 98, 6 do
		part(ring, V(13, 3, 28), round(deg, 117) * CFrame.new(0, -1.65, 0), hex("4F5052"), M.Asphalt, { shadow = false })
	end
	home = house(ring, round(100, 104, 4), "Firehouse", 1, "brown", "red")
	porch(home, 0, 9.6, -12.2)
	local truck = round(87.5, 112, 5) * CFrame.new(0, -0.15, 0)
	local plough = Kit.model_of(ring, "KettlePlough", truck, 1, 0)
	part(plough, V(8, 7.6, 7), truck * CFrame.new(0, 7.2, -3.4), hex("A65B2E"), M.Metal)
	part(plough, V(7.4, 4, 4), truck * CFrame.new(0, 4.6, -8.6), hex("A65B2E"), M.Metal)
	part(plough, V(8, 6, 10.4), truck * CFrame.new(0, 7, 6.6), hex("96522A"), M.Metal)
	part(plough, V(7.6, 3.4, 22), truck * CFrame.new(0, 2, 0.6), hex("2C2E30"), M.Rubber)
	part(plough, V(14, 5.6, 1), truck * CFrame.new(0, 2.9, -14.4) * CFrame.Angles(0, 0.24, 0), hex("98542C"), M.Metal)
	claim(truck.Position, 15)

	for _, deg in { -82, -58, -32, -9.5, 9.5, 31, 62, 88 } do -- between the fronts, so none stands before a sign
		lamp(ring, round(deg, 86))
	end

	---------------------------------------------------------------- the street
	local up = Kit.model(site.folder, "Street")
	for along = 6, site.long - 2, 14 do
		local slope = on(along, 0) * CFrame.Angles(math.atan(0.13), 0, 0)
		part(up, V(17, 2, 15), slope * CFrame.new(0, -0.6, 0), SETTS, M.Cobblestone, { shadow = false })
		claim(slope.Position, 14)
	end
	-- Each house: how far up, on which side, and what it is. Their doors are level with the middle of their fronts.
	local function beside(along: number, side: number, back: number?): CFrame
		return on(along, side * (13 + (back or 0))) * CFrame.new(0, 0.75, 0) * CFrame.Angles(0, -side * math.pi / 2, 0)
	end
	home = house(up, beside(60, 1), "Walser", 2, "dark")
	porch(home, 3.4, 7.2, -14.2)
	home = house(up, beside(60, -1), "Shop", 2, "brown", "blue")
	sign(home, 8.86, -11.55, 12, 1.1, "Outfitter")
	porch(home, 9.2, 7.6, -11.3)
	home = house(up, beside(97, 1, 1), "Shop", 1, "warm", "red")
	sign(home, 8.86, -12.55, 9, 1.1, "Bakery")
	porch(home, 9.6, 7.8, -12.3)
	home = house(up, beside(100, -1, 2), "Walser", 1, "brown")
	porch(home, 3.4, 7.2, -16.2)
	home = house(up, beside(134, 1), "Engadine", 2, "grey", "blue")
	porch(home, -2.6, 8.2, -15.2)
	house(up, beside(139, -1, 3), "Stable", 1, "grey")
	home = house(up, beside(172, 1, 1), "Dwelling", 1, "dark", "red")
	porch(home, 4, 7.6, -15.4)
	home = house(up, beside(178, -1), "Engadine", 1, "grey", "green")
	porch(home, -2.6, 8.2, -17.2)
	-- The church closes the street: its tower stands in line with it, and tells the time.
	local head = on(site.long + 6, 0)
	part(up, V(46, 3, 40), head * CFrame.new(0, -1.3, -16), SETTS, M.Cobblestone, { shadow = false })
	local yard = CFrame.new(head.Position) * O.Rotation * CFrame.new(15.4, 0.75, 14)
	part(up, V(48, 26, 50), yard * CFrame.new(-1, -14, 7), hex("8E8A82"), M.Cobblestone) -- its yard is walled up where the hill falls away
	part(up, V(47, 0.8, 49), yard * CFrame.new(-1, -1, 7), Kit.Snow, M.Snow, { shadow = false })
	house(up, yard, "Church", 1, "grey")
	for _, l in { { 80, -1 }, { 114, 1 }, { 146, -1 }, { 191, 1 } } do -- in the gaps between the fronts, clear of the balconies
		lamp(up, on(l[1], l[2] * 10.8) * CFrame.new(0, 0.3, 0) * CFrame.Angles(0, -l[2] * math.pi / 2, 0))
	end
	for k = 0, 3 do -- a string of bulbs from house to house
		local a, b = on(58 + k * 38, 11.6).Position + V(0, 15, 0), on(62 + k * 38, -11.6).Position + V(0, 15, 0)
		Kit.wire(up, a, b, 1.6, 5, 0.12, Kit.Ink)
		for j = 1, 4 do
			local t = j / 5
			part(up, V(0.55, 0.7, 0.55), CFrame.new(a:Lerp(b, t) - V(0, 6.4 * t * (1 - t) + 0.3, 0)), LIGHT, M.Neon, { shape = "Ball", shadow = false })
		end
	end
	thing(up, on(38, 13.4) * CFrame.new(0, 0.4, 0) * CFrame.Angles(0, -math.pi / 2, 0), "Sled", 1)
	thing(up, on(38, -14) * CFrame.new(0, 0.4, 0) * CFrame.Angles(0, math.pi / 2, 0), "Skirack", 1)
	thing(up, on(120, 15) * CFrame.new(0, 0.4, 0) * CFrame.Angles(0, -math.pi / 2, 0), "Logbench")

	-- Nobody walks further than this (the unseen wall in Hub.luau stands right behind): a farm gate,
	-- shut across the foot of the street, says so and why. A rail goes on from it to the corner of the
	-- house on either side, with snow heaped up along it.
	do
		local gate = Kit.model(site.folder, "Streetgate", true)
		local foot = O * CFrame.new(site.street(3.7), -0.15, RADIUS + 3.7)
		local frame, rails = hex("463A31"), hex("7D6E5E")
		local corners = { [-1] = round(-19.5, 103, 5) * CFrame.new(11.5, 0, 0), [1] = round(20.5, 103, -4) * CFrame.new(-16.5, 0, 0) }
		for _, x in { -1, 1 } do
			part(gate, V(1, 5.4, 1), foot * CFrame.new(x * 9.2, 2.2, 0), frame, M.Wood, { collide = true })
			part(gate, V(1.4, 0.4, 1.4), foot * CFrame.new(x * 9.2, 5.05, 0), Kit.Snow, M.Snow, { shadow = false })
			for _, y in { 0.8, 2.1, 3.4 } do
				part(gate, V(8.5, 0.5, 0.35), foot * CFrame.new(x * 4.45, y, 0), rails, M.Wood, { collide = y > 3 })
			end
			part(gate, V(8.5, 0.28, 0.6), foot * CFrame.new(x * 4.45, 3.78, 0), Kit.Snow, M.Snow, { shadow = false })
			for _, at in { 0.45, 8.4 } do
				part(gate, V(0.5, 3.6, 0.5), foot * CFrame.new(x * at, 2.05, -0.02), frame, M.Wood)
			end
			part(gate, V(8.1, 0.45, 0.3), foot * CFrame.new(x * 4.45, 2.1, 0.3) * CFrame.Angles(0, 0, x * 0.31), rails, M.Wood, { shadow = false })
			local from = (foot * CFrame.new(x * 9.2, 0, 0)).Position
			local to = V(corners[x].X, from.Y, corners[x].Z)
			local long = (to - from).Magnitude
			local bays = math.ceil(long / 6)
			for k = 1, bays do
				local cf = CFrame.lookAt(from:Lerp(to, (k - 0.5) / bays), to)
				part(gate, V(0.7, 4.3, 0.7), cf * CFrame.new(0, 1.7, -long / bays / 2 + 0.35), frame, M.Wood, { collide = true })
				for j, y in { 1.5, 3.2 } do -- rough poles, no two of them level
					part(gate, V(0.35, 0.5, long / bays + 0.5), cf * CFrame.new(0.3, y, 0) * CFrame.Angles((k + j) % 3 * 0.02 - 0.02, 0, 0), rails, M.Wood, { collide = j == 2 })
				end
				part(gate, V(0.55, 0.25, long / bays - 0.7), cf * CFrame.new(0.3, 3.55, 0), Kit.Snow, M.Snow, { shadow = false })
			end
			Kit.model_of(drifts, "Drift", round(x * 8.2, 97.5), 0.9, 1, 2 + x)
			Kit.model_of(drifts, "Drift", CFrame.new(from:Lerp(to, 0.8)) * CFrame.Angles(0, x, 0), 0.6, 1, 2)
		end
		part(gate, V(6.9, 2.5, 0.2), foot * CFrame.new(0, 2.5, -0.36), hex("9A4238"), M.Wood, { shadow = false })
		for _, line in { { 1.3, 2.95, "Street closed" }, { 0.8, 1.9, "Snow is sliding off the roofs" } } do
			local board = part(gate, V(6.5, line[1], 0.2), foot * CFrame.new(0, line[2], -0.42), hex("E4DFD3"), M.Wood, { shadow = false })
			Kit.text(board, Enum.NormalId.Front, line[3], hex("3A302A"), 0.86)
		end
	end

	---------------------------------------------------------------- the cable car up from the valley
	do
		local lift = Kit.model(site.folder, "Gondola", true)
		local cf = round(74, 128) * CFrame.new(0, -0.2, 0)
		cf = CFrame.new(cf.Position) * O.Rotation * CFrame.Angles(0, math.rad(180 + 130), 0) -- its mouth looks out over the drop
		local station = Kit.model_of(lift, "KettleStation", cf, 1, WINTER, 1)
		local lime = hex("CFC8B8")
		part(station, V(34, 22, 40), cf * CFrame.new(0, -3, 0), hex("928A7B"), M.Cobblestone, { collide = true })
		for _, x in { -1, 1 } do
			part(station, V(1, 23, 40), cf * CFrame.new(x * 16.5, 19.5, 0), lime, M.Plaster)
			part(station, V(0.4, 9, 27), cf * CFrame.new(x * 17, 17.5, 0.5), hex("4A565F"), M.Glass, { shadow = false })
			part(station, V(21.8, 1, 46), cf * CFrame.new(x * 9.8, 34.4, 0) * CFrame.Angles(0, 0, -x * math.rad(22)), Kit.Snow, M.Snow)
		end
		part(station, V(32, 23, 1), cf * CFrame.new(0, 19.5, 19.5), lime, M.Plaster)
		part(station, V(32, 7, 1), cf * CFrame.new(0, 33.5, 19.4), hex("5A4030"), M.WoodPlanks)
		part(station, V(8.4, 6.4, 0.5), cf * CFrame.new(0, 3.2, 20.2), hex("4C4236"), M.WoodPlanks, { shadow = false })
		part(station, V(32, 3.2, 2), cf * CFrame.new(0, 29.4, -19), hex("86837D"), M.Concrete)
		-- The way in, on the side toward the square
		local door = cf * CFrame.new(-17.3, 0, 4) * CFrame.Angles(0, math.pi / 2, 0)
		part(lift, V(10, 7.8, 0.8), door * CFrame.new(0, 3.7, 0), hex("463A31"), M.Wood, { shadow = false })
		for _, x in { -1, 1 } do
			part(lift, V(4.2, 6.8, 0.4), door * CFrame.new(x * 2.2, 3.2, -0.3), hex("6A4E3C"), M.WoodPlanks, { shadow = false })
			part(lift, V(2.6, 2.6, 0.2), door * CFrame.new(x * 2.2, 4.8, -0.5), LIGHT, M.Neon, { shadow = false, alpha = 0.15 })
			glow(door * CFrame.new(x * 6, 6.2, -0.9), V(0.6, 0.9, 0.6))
		end
		part(lift, V(12.6, 0.4, 4.4), door * CFrame.new(0, 7.7, -1.8) * CFrame.Angles(math.rad(-14), 0, 0), hex("463A31"), M.WoodPlanks)
		part(lift, V(12.8, 0.9, 4.3), door * CFrame.new(0, 8.3, -1.8) * CFrame.Angles(math.rad(-14), 0, 0), Kit.Snow, M.Snow, { shadow = false })
		local board = part(lift, V(20, 2.8, 0.3), door * CFrame.new(0, 10.6, -0.2), hex("4E3D30"), M.Wood, { shadow = false })
		Kit.text(board, Enum.NormalId.Front, "Summit Station", hex("D9CDB2"), 0.72, Enum.Font.Antique)
		for z = -16, 16, 16 do
			claim((cf * CFrame.new(0, 0, z)).Position, 20)
		end
		-- One mast on the shoulder; from there it is a single span, to a place too far down the valley to be seen.
		local spots = { (cf * CFrame.new(0, 23, -21)).Position }
		local tall = 42
		local foot = (cf * CFrame.new(0, 0, -84)).Position
		local top = CFrame.new(foot.X, ground(foot.X, foot.Z) + tall, foot.Z) * cf.Rotation
		local mast = Kit.model_of(lift, "KettlePylon", top, 1, 0, 1)
		part(mast, V(3, tall + 9, 3), top * CFrame.new(0, -3 - (tall + 9) / 2, 0), STEEL, M.Metal)
		part(mast, V(19.6, 0.8, 3.4), top * CFrame.new(0, -1.9, 0), STEEL, M.Metal)
		for _, x in { -1, 1 } do
			for _, z in { -1, 1 } do
				local at = top * CFrame.new(x * (2.3 + tall * 0.052), 0, z * (2.3 + tall * 0.052))
				part(lift, V(4, 12, 4), CFrame.new(at.X, (ground(at.X, at.Z)) - 4, at.Z) * cf.Rotation, hex("8E8B84"), M.Concrete)
			end
		end
		claim(foot, 12)
		table.insert(spots, top.Position)
		table.insert(spots, (cf * CFrame.new(0, -620, -1500)).Position)
		local line = Instance.new("Model")
		line.Name = "Line"
		line.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
		line:SetAttribute("Kind", "KettleCabin")
		line:SetAttribute("Hall", 25)
		for k, p in spots do
			local out = cf.RightVector * 9.5
			line:SetAttribute("P" .. k, p + out)
			line:SetAttribute("Q" .. #spots + 1 - k, p - out)
			if k < #spots then
				local q = spots[k + 1]
				local sag = 11 * math.min(((q - p).Magnitude / 440) ^ 2, 3)
				line:SetAttribute("Sag" .. k, sag)
				for _, side in { -1, 1 } do
					Kit.wire(line, p + out * side, q + out * side, sag, if k == #spots - 1 then 14 else 3, 0.4, IRON)
				end
				for t = 0, 1, 0.1 do -- no tree as high as a cabin
					local under = p:Lerp(q, t)
					claim(under, 13)
				end
			end
		end
		for _, side in { -1, 1 } do -- level into the hall, as far as the wheel
			local a = spots[1] + cf.RightVector * (9.5 * side)
			Kit.wire(line, a, a - cf.LookVector * 25, 0, 1, 0.4, IRON)
		end
		line:AddTag("Line") -- last, because clients read the rest when they see it
		line.Parent = lift
	end

	---------------------------------------------------------------- snow, rock and wood above the roofs
	local function normal(p: Vector3): Vector3
		return V(ground(p.X - 3, p.Z) - ground(p.X + 3, p.Z), 6, ground(p.X, p.Z - 3) - ground(p.X, p.Z + 3)).Unit
	end
	local function laid(deg: number, r: number): Vector3
		local p = round(deg, r).Position
		return V(p.X, (ground(p.X, p.Z)), p.Z)
	end
	for along = 20, site.long + 40, 20 do -- the street keeps its light
		claim(on(along, 0).Position, 24)
	end

	-- Drifts lie against the house corners and wherever the plough has left them.
	for _, d in { { -8.6, 99, 0.7 }, { -30, 101, 0.9 }, { -61, 101, 0.75 }, { -81, 100, 0.9 }, { 10.4, 99, 0.6 }, { 31.5, 101, 0.8 }, { 51, 104, 1 }, { 62, 101, 0.8 }, { 91.5, 100, 0.6 }, { -97, 99, 0.8 }, { -103, 95, 0.9 }, { 110, 97, 0.9 } } do
		drift(round(d[1], d[2], 90 + rng:NextNumber(-20, 20)) * CFrame.new(0, -0.1, 0), d[3])
	end

	local rocks = Kit.model(site.folder, "Rocks")
	-- Blocks that stand in for a rock, each with snow on it: size, middle, turn.
	local BOULDER = { { V(6, 4, 5.4), V(0, 1.4, 0), 0 } }
	local CRAG = { { V(40, 56, 20), V(-8, -8, 4), 0.12 }, { V(34, 40, 22), V(19, -12, 1), -0.22 }, { V(24, 26, 20), V(-27, -16, -1), 0.3 } }
	local function rock(kind: string, cf: CFrame, size: number, variant: number, blocks: { any })
		local m = Kit.model_of(rocks, kind, cf, size, WINTER, variant)
		for _, b in blocks do
			local at = cf * CFrame.new(b[2] * size) * CFrame.Angles(0, b[3], 0)
			part(m, b[1] * size, at, ROCK, M.Rock, { name = "Face" })
			part(m, V(b[1].X * 0.86, b[1].Y * 0.05 + 0.6, b[1].Z * 0.86) * size, at * CFrame.new(0, b[1].Y / 2 * size, 0), Kit.Snow, M.Snow, { name = "Ledge", shadow = false })
		end
	end
	-- Crags break up the steep land behind: found on each bearing where it climbs hardest.
	for k, deg in { -79, -64, -50, -37, 33, 46, 58, 71, -88, -57, -30, 40, 64 } do
		local r, best = 150, 0
		for d = 146, if k > 8 then 236 else 186, 6 do
			if k > 8 and d < 194 then
				continue
			end
			local rise = laid(deg, d + 8).Y - laid(deg, d - 8).Y
			if rise > best then
				r, best = d, rise
			end
		end
		local at = laid(deg, r)
		local size = if k > 8 then 0.8 else 0.72 + (k * 7 % 5) * 0.07
		if best > 7 and free(at, 20 * size) then
			rock("Crag" .. string.sub("ABCDEF", k % 6 + 1, k % 6 + 1), round(deg, r, rng:NextNumber(-12, 12)).Rotation * CFrame.Angles(math.rad(rng:NextNumber(4, 9)), 0, 0) + at, size, 1, CRAG)
			for _, x in { -20, 20 } do
				claim(at + round(deg, r).RightVector * x * size, 17 * size)
			end
		end
	end
	local function boulder(at: Vector3, size: number)
		local cf = CFrame.new(at - V(0, 0.3 * size, 0)) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
		rock("BoulderSnow", cf, size, rng:NextInteger(1, 8), BOULDER)
		claim(at, 3 * size)
	end
	for _ = 1, 60 do -- what has come down from them lies at their feet
		local at = laid(rng:NextNumber(-100, 100), rng:NextNumber(132, 158))
		if #rocks:GetChildren() < 30 and normal(at).Y > 0.72 and free(at, 5) then
			boulder(at, rng:NextNumber(0.5, 1.5))
		end
	end

	local woods = Kit.model(site.folder, "Trees")
	local function tree(kind: string, variant: number, at: Vector3, scale: number, solid: boolean?)
		local cf = CFrame.new(at) * CFrame.Angles(rng:NextNumber(-0.03, 0.03), rng:NextNumber(0, 6.28), rng:NextNumber(-0.03, 0.03))
		local m = Kit.model_of(woods, kind, cf, scale, WINTER, variant)
		StandIns.tree(m, cf, kind, variant, scale, WINTER, false, true)
		if solid then
			(m:FindFirstChildWhichIsA("BasePart") :: BasePart).CanCollide = true
		end
		claim(at, StandIns.TREES[kind][variant][3] * scale * 0.8)
	end
	-- A few old ones among the houses.
	tree("SpruceLoaded", 4, laid(-7.5, 126), 1)
	tree("SpruceLoaded", 2, laid(52.5, 120), 0.6)
	tree("SpruceLoaded", 2, laid(-82, 113), 0.55)
	tree("SpruceLoaded", 2, laid(-60, 128), 0.72)
	tree("SpruceLoaded", 2, laid(31.5, 130), 0.66)
	tree("LarchDusted", 2, laid(-31, 134), 0.7)
	-- The wood that keeps the snow off the village: whole stands high up, single trees below them.
	for d = 186, 322, 17 do
		for deg = -104, 104, math.deg(34 / d) do
			local at = laid(deg + rng:NextNumber(-3, 3), d + rng:NextNumber(-7, 7))
			local fall = V(ground(at.X + 12, at.Z) - ground(at.X - 12, at.Z), 0, ground(at.X, at.Z + 12) - ground(at.X, at.Z - 12)) / 24
			local steep = fall.Magnitude
			-- Nobody sees what grows down the far side of the ridge.
			if steep > 1.75 or at.Y < O.Y - 12 or inPicture(at) or not free(at, 17) or Noise.fbm(at.X / 90, at.Z / 90, 44.4, 2) < -0.12 then
				continue
			end
			local band = 1
			for k, slope in StandIns.SLOPES do
				if math.abs(slope - steep) < math.abs(StandIns.SLOPES[band] - steep) then
					band = k
				end
			end
			local way = rng:NextInteger(1, 2)
			local cf = CFrame.new(at) * CFrame.Angles(0, math.atan2(fall.X, fall.Z), 0)
			local low, high = math.huge, -math.huge
			for _, spot in StandIns.LAYOUTS[way] do
				local p = cf * V(spot[1], StandIns.SLOPES[band] * spot[2], spot[2])
				local miss = ground(p.X, p.Z) - p.Y
				low, high = math.min(low, miss), math.max(high, miss)
			end
			if high - low > 12 then
				continue
			end
			cf += V(0, low * 0.75 + high * 0.25, 0)
			claim(at, 17)
			local m = Kit.model_of(woods, "SpruceStandLoaded", cf, 1, WINTER, (band - 1) * 2 + way)
			for k, spot in StandIns.LAYOUTS[way] do
				if k == 1 or k == 4 or k == 6 then
					StandIns.tree(m, cf * CFrame.new(spot[1], StandIns.SLOPES[band] * spot[2], spot[2]) * CFrame.Angles(0, k, 0), "Spruce", 1, spot[3], WINTER, true)
				end
			end
			for _, p in m:GetChildren() do -- too far for a shadow anybody would miss
				(p :: BasePart).CastShadow = false
			end
		end
	end
	for _ = 1, 420 do
		local d = rng:NextNumber(122, 250)
		local at = laid(rng:NextNumber(-106, 106), d)
		if normal(at).Y < 0.5 or at.Y < O.Y - 25 or inPicture(at) or not free(at, 6) then
			continue
		end
		local r = rng:NextNumber()
		if r < 0.3 then
			tree("MountainPineLoaded", rng:NextInteger(1, 3), at - V(0, 0.4, 0), rng:NextNumber(0.9, 1.3))
		elseif r < 0.86 or d < 160 then
			tree("SpruceLoaded", ({ 2, 3, 3, 4, 5 })[rng:NextInteger(1, 5)], at, rng:NextNumber(0.6, 0.9))
		else
			tree("StonePineLoaded", rng:NextInteger(1, 2), at, rng:NextNumber(0.65, 1))
		end
	end
	Arena.dress(site.folder) -- quieter clothes on everybody
end
