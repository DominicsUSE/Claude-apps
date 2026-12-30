--!nonstrict
-- The places a course is remembered for: cable cars, viewpoints, the valley under a bridge, power lines.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Land = require(Shared.Land)
local Road = require(Shared.Road)
local Kit = require(script.Parent.Parent.Kit)
local Arena = require(script.Parent.Arena)
local Common = require(script.Parent.Common)

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local onOtherPath = Road.covered
local truss = Arena.truss
local clearance, facing, home, inside, plumb, roofed = Common.clearance, Common.facing, Common.home, Common.inside, Common.plumb, Common.roofed

type Look = { [string]: any }

-- A line the client runs something along: gondolas on cables, or a train on rails.
local function cableway(parent: Instance, points: { Vector3 }, apart: number, sag: number, kind: string)
	local line = Instance.new("Model")
	line.Name = "Line"
	line.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	for k, p in points do
		line:SetAttribute("P" .. k, p)
	end
	line:SetAttribute("Apart", apart)
	line:SetAttribute("Sag", sag)
	line:SetAttribute("Kind", kind)
	if kind == "Cabin" then
		for k = 1, #points - 1 do
			local out = (points[k + 1] - points[k]):Cross(Vector3.yAxis).Unit
			for _, side in { -1, 1 } do
				Kit.wire(line, points[k] + out * (side * apart), points[k + 1] + out * (side * apart), sag, 5, 0.4, rgb(48, 50, 56))
			end
		end
	end
	line:AddTag("Line")
	line.Parent = parent
end

-- A platform out over the drop, with something to sit on and something to look through.
local function lookout(course: any, look: Look, parent: Instance, ground: any, s: number, side: number, rng: Random)
	local model = Kit.model(parent, "Lookout")
	local cf = facing(course, s, side * (Track.halfAt(course.main, s) + 11.5))
	if clearance(course, cf.Position) < 8 then
		return
	end
	local wood = rgb(142, 104, 70)
	part(model, V(34, 1.2, 18), cf * CFrame.new(0, -0.5, 0), wood, M.WoodPlanks)
	local floor = math.max(ground(cf.X, cf.Z), cf.Y - 60)
	for _, x in { -14, 14 } do
		part(model, V(1.6, cf.Y - floor + 10, 1.6), cf * CFrame.new(x, -(cf.Y - floor + 10) / 2, 6), wood:Lerp(Kit.Ink, 0.4), M.Wood)
		part(model, V(1, 1, 17), cf * CFrame.new(x, -6, 0) * CFrame.Angles(math.rad(-38), 0, 0), wood:Lerp(Kit.Ink, 0.4), M.Wood, { shadow = false })
	end
	for x = -17, 17, 5.6 do
		part(model, V(0.5, 4.4, 0.5), cf * CFrame.new(x, 2.2, 8.6), wood, M.Wood, { shadow = false })
	end
	for _, y in { 1.4, 2.8, 4.2 } do
		part(model, V(34, 0.4, 0.4), cf * CFrame.new(0, y, 8.6), wood, M.Wood, { shadow = y > 4 })
	end
	Kit.bench(model, cf * CFrame.new(-8, 0.1, 3) * CFrame.Angles(0, math.pi, 0), wood)
	part(model, V(0.6, 4, 0.6), cf * CFrame.new(4, 2, 6.6), Kit.Ink, M.Metal)
	part(model, V(3.4, 1.4, 1.4), cf * CFrame.new(4, 4.6, 6.6) * CFrame.Angles(0, math.pi / 2, 0) * CFrame.Angles(0, 0, 0.12), look.accent, M.Metal, { shape = "Cylinder" })
	for _, x in { 9, 12 } do
		Kit.fan(model, cf * CFrame.new(x, 0.1, 5) * CFrame.Angles(0, math.pi + rng:NextNumber(-0.4, 0.4), 0), rng)
	end
end

-- Down in the valley beside a bridge: a stone railway viaduct with a train on it, and a village
-- round its clock tower.
local function valley(course: any, look: Look, parent: Instance, ground: any, zone: any, rng: Random)
	local theme = course.def.theme
	local middle = (zone.s0 + zone.s1) / 2
	local function low(side: number): number
		local p = Track.point(course.main, middle, side * 200, 0).Position
		return (ground(p.X, p.Z))
	end
	local side = if low(1) < low(-1) then 1 else -1
	local a, b = Track.point(course.main, zone.s0 + 40, side * 118, 0).Position, Track.point(course.main, zone.s1 - 40, side * 150, 0).Position
	local deck = b.Y - 34
	a, b = V(a.X, deck, a.Z), V(b.X, deck, b.Z)
	local way = (b - a).Unit
	local bay = 46
	local n = math.floor((b - a).Magnitude / bay)
	-- Carry on either way until the hillside takes the line in, or the road is too near.
	local first, last = 0, n
	local function open(k: number): boolean
		local p = a + way * (k * bay)
		local h, edge = ground(p.X, p.Z)
		return h < deck - 5 and edge < 220 and clearance(course, p) > 34
	end
	while first > -7 and open(first - 1) do
		first -= 1
	end
	while last < n + 7 and open(last + 1) do
		last += 1
	end
	local model = Kit.model(parent, "Viaduct", true)
	local stone = rgb(150, 142, 130)
	for k = first, last do
		local p = a + way * (k * bay)
		local cf = CFrame.lookAt(p, p + way)
		local h = math.max(ground(p.X, p.Z), deck - 190)
		if open(k) then
			part(model, V(8, deck - h + 8, 9), cf * CFrame.new(0, -(deck - h + 8) / 2 - 2, 0), stone, M.Brick)
			part(model, V(10, 3, 11), cf * CFrame.new(0, -21, 0), stone:Lerp(Kit.Chalk, 0.15), M.Cobblestone, { shadow = false })
		end
		if k < last then
			part(model, V(10, 5, bay + 0.2), cf * CFrame.new(0, -2.5, -bay / 2), stone, M.Brick)
			for _, x in { -5, 5 } do
				part(model, V(0.8, 2, bay + 0.2), cf * CFrame.new(x, 0.8, -bay / 2), stone:Lerp(Kit.Chalk, 0.2), M.Cobblestone, { shadow = false })
			end
			if theme == "Alpine" then
				part(model, V(8.6, 0.5, bay), cf * CFrame.new(0, 0.1, -bay / 2), Kit.Snow, M.Snow, { shadow = false })
			end
			-- Each arch is stepped wedges: steep by the pier, flatter by the crown.
			for _, w in { { 4.5, 6, 14, 5 }, { 10.5, 7, 6.5, 5 }, { 16.5, 6, 2.4, 5 } } do
				for _, from in { 1, -1 } do
					local z = if from == 1 then -w[1] - w[2] / 2 + 3 else -bay + w[1] + w[2] / 2 - 3
					part(model, V(8, w[3], w[2] + 0.1), cf * CFrame.new(0, -w[4] - w[3] / 2, z) * CFrame.Angles(math.pi, if from == 1 then math.pi else 0, 0), stone:Lerp(Kit.Ink, 0.08), M.Brick, { shape = "Wedge", shadow = false })
				end
			end
		end
	end
	for _, k in { first, last } do -- where the line goes into the hill
		local p = a + way * (k * bay)
		part(model, V(24, 30, 6), CFrame.lookAt(p, p + way) * CFrame.new(0, 4, 0), stone, M.Cobblestone)
	end
	cableway(model, { a + way * (first * bay), a + way * (last * bay) }, 0, 0, "Train")

	local homes: { Vector3 } = {}
	local village = Kit.model(parent, "Village", true)
	local heart: Vector3? = nil
	for _ = 1, 260 do
		if #homes >= 24 then
			break
		end
		local s = middle + rng:NextNumber(-0.42, 0.42) * (zone.s1 - zone.s0)
		local which = if rng:NextNumber() < 0.75 then side else -side
		local p = Track.point(course.main, s, which * rng:NextNumber(75, 225), 0).Position
		local h, edge = ground(p.X, p.Z)
		local at = V(p.X, h, p.Z)
		local fits = h > -1e6 and edge > 52 and edge < 208 and math.abs(ground(p.X + 14, p.Z) - h) < 9 and math.abs(ground(p.X, p.Z + 14) - h) < 9
		local to = p - a
		fits = fits and (V(to.X, 0, to.Z) - way * to:Dot(way)).Magnitude > 28 -- not under the trains
		for _, q in homes do
			fits = fits and (q - at).Magnitude > 34
		end
		if fits then
			table.insert(homes, at)
			-- Everything looks down the slope.
			local fall = V(h - ground(p.X + 8, p.Z), 0, h - ground(p.X, p.Z + 8))
			local cf = CFrame.lookAt(at, at + (if fall.Magnitude > 0.5 then fall.Unit else way))
			if not heart and #homes > 5 then
				heart = at
				Kit.tower(village, cf, 46, home(theme, rng))
			else
				Kit.chalet(village, cf, rng:NextNumber(18, 26), rng:NextNumber(18, 26), rng:NextInteger(1, 2), home(theme, rng, false, true), rng)
			end
			local by = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6), 0) * CFrame.new(20, 0, 0)
			Kit.pine(village, V(by.X, (ground(by.X, by.Z)), by.Z), rng:NextNumber(0.8, 1.4), rng, 0.6)
		end
	end
end

-- Poles and wires down one side of the road, where nothing else is in the way.
local function utilities(course: any, look: Look, parent: Instance, ground: any)
	local model: Model = nil :: any
	local last: { Vector3 }? = nil
	local n = 0
	for s = 470, course.finishS - 220, 92 do
		local i = Track.split(course.main, s)
		local cf = plumb(course, s, Track.halfAt(course.main, s) + 13)
		local h = ground(cf.X, cf.Z)
		local taken = roofed(course, s, 60) or inside(course, s, "bridge", 20) or inside(course, s, "boardwalk", 20) or inside(course, s, "town", 20) or inside(course, s, "switchback", 20) or onOtherPath(course, course.main, i, cf.Position, 12)
		if taken or math.abs(h - cf.Y) > 26 or clearance(course, cf.Position) < 8 then
			last = nil
			continue
		end
		if n % 8 == 0 or not last then
			model = Kit.model(parent, "Poles")
		end
		n += 1
		local ends = Kit.pole(model, CFrame.new(cf.X, h, cf.Z) * cf.Rotation, 25, course.def.theme == "Alpine")
		if last then
			for k = 1, 2 do
				Kit.wire(model, last[k], ends[k], 2.6, 4, 0.16, Kit.Ink)
			end
		end
		last = ends
	end
end

local function landmarks(course: any, look: Look, parent: Instance, ground: any)
	local theme = course.def.theme
	if theme == "Alpine" then
		-- A cable car line that shadows the whole descent.
		local model = Kit.model(parent, "CableCar", true)
		local red = rgb(168, 48, 44)
		local tops: { Vector3 } = {}
		for s = 200, course.finishS + 200, 470 do
			local cf = plumb(course, s, -(Track.halfAt(course.main, s) + 78))
			local base = V(cf.X, math.max(ground(cf.X, cf.Z), cf.Y - 90), cf.Z)
			local top = base + V(0, 66, 0)
			truss(model, base - V(0, 14, 0), top, cf.LookVector, 5, red)
			local arm = cf.Rotation + top
			part(model, V(22, 1.6, 2.4), arm, red, M.Metal)
			for _, x in { -9.5, 9.5 } do -- wheels under each end of the arm
				part(model, V(1, 1.3, 6), arm * CFrame.new(x, 1.2, 0), rgb(70, 74, 80), M.Metal, { shadow = false })
			end
			table.insert(tops, top + V(0, 2.2, 0))
		end
		cableway(model, tops, 9.5, 11, "Cabin")
		elseif theme == "Coastal" then
		local model = Kit.model(parent, "Lighthouse", true)
		for _, spot in { { 2350, 1, 120 }, { 7000, -1, 130 } } do
			local p = Track.point(course.main, spot[1], spot[2] * spot[3], 0).Position
			local base = V(p.X, ground(p.X, p.Z) - 6, p.Z)
			for k = 0, 5 do
				local r = 26 - k * 2
				part(model, V(17, r, r), CFrame.new(base + V(0, 8 + k * 17, 0)) * CFrame.Angles(0, 0, math.pi / 2), if k % 2 == 0 then Kit.Chalk else rgb(224, 74, 58), M.Plaster, { shape = "Cylinder" })
			end
			part(model, V(3, 24, 24), CFrame.new(base + V(0, 103, 0)) * CFrame.Angles(0, 0, math.pi / 2), Kit.Ink, M.Metal, { shape = "Cylinder" })
			part(model, V(10, 10, 10), CFrame.new(base + V(0, 109, 0)), rgb(255, 232, 170), M.Neon, { shape = "Ball", shadow = false })
			Kit.pyramid(model, 18, 9, CFrame.new(base + V(0, 114, 0)), rgb(224, 74, 58), M.Metal)
		end
		-- Sails out on the water, wherever the land lets go of it.
		local fleet = Kit.model(parent, "Fleet", true)
		local tide, drift = Land.seaLevel(course), Random.new(9)
		local boats = 0
		for _ = 1, 260 do
			local ds = drift:NextNumber(200, course.length - 60)
			local p = Track.point(course.main, ds, (if drift:NextNumber() < 0.5 then 1 else -1) * drift:NextNumber(180, 700), 0).Position
			local h = ground(p.X, p.Z)
			if boats < 16 and (h < tide - 9) and clearance(course, p) > 120 then
				boats += 1
				local cf = CFrame.new(p.X, tide, p.Z) * CFrame.Angles(0, drift:NextNumber(0, 6.28), drift:NextNumber(-0.08, 0.08))
				part(fleet, V(6, 3, 14), cf * CFrame.new(0, 0.7, 0), Kit.Chalk, M.SmoothPlastic, { shadow = false })
				part(fleet, V(6, 3, 6), cf * CFrame.new(0, 0.7, -10) * CFrame.Angles(math.pi, 0, 0) * CFrame.Angles(0, math.pi, 0), Kit.Chalk, M.SmoothPlastic, { shape = "Wedge", shadow = false })
				part(fleet, V(6.2, 0.5, 14), cf * CFrame.new(0, 2.2, 0), rgb(160, 112, 72), M.WoodPlanks, { shadow = false })
				part(fleet, V(0.5, 26, 0.5), cf * CFrame.new(0, 14, -2), rgb(160, 112, 72), M.Wood)
				part(fleet, V(0.2, 21, 10), cf * CFrame.new(0, 15, 3.4) * CFrame.Angles(0, math.pi, 0), ({ Kit.Chalk, look.accent, rgb(92, 160, 200) })[boats % 3 + 1], M.Fabric, { shape = "Wedge" })
				part(fleet, V(0.2, 15, 7), cf * CFrame.new(0, 11, -5.8), Kit.Chalk, M.Fabric, { shape = "Wedge" })
			end
		end
		local beach = Kit.model(parent, "Beach")
		local rng = Random.new(4)
		for _ = 1, 26 do
			local ds = course.finishS + rng:NextNumber(20, 380)
			local p = Track.point(course.main, ds, (if rng:NextNumber() < 0.5 then 1 else -1) * (Track.halfAt(course.main, ds) + rng:NextNumber(30, 90)), 0).Position
			local at = V(p.X, ground(p.X, p.Z), p.Z)
			local color = ({ Kit.Hi, look.accent, Kit.Chalk, rgb(92, 200, 242) })[rng:NextInteger(1, 4)]
			part(beach, V(0.4, 10, 0.4), CFrame.new(at + V(0, 4, 0)), Kit.Chalk, M.Wood, { shadow = false })
			Kit.pyramid(beach, 10, 2.6, CFrame.new(at + V(0, 8, 0)), color, M.Fabric)
		end
	else
		-- Holo rings to ride through on the long straights.
		local model = Kit.model(parent, "Rings")
		for _, pad in course.pads do
			if pad.path == course.main then
				for k = 0, 11 do
					local a = k / 12 * math.pi * 2
					local r = Track.halfAt(course.main, pad.s0) + 3
					local cf = Track.point(course.main, pad.s0 + 60, 0, 6) * CFrame.Angles(0, 0, a) * CFrame.new(0, r, 0)
					if cf.Position.Y > Track.point(course.main, pad.s0 + 60).Position.Y + 1 then
						part(model, V(r * 0.53, 1, 1), cf, if k % 2 == 0 then look.accent else look.line, M.Neon, { shadow = false })
					end
				end
			end
		end
	end
end

return { cableway = cableway, landmarks = landmarks, lookout = lookout, utilities = utilities, valley = valley }
