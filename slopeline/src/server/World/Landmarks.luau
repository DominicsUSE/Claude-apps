--!nonstrict
-- The places a course is remembered for: cable cars, viewpoints, power lines, sails.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Land = require(Shared.Land)
local Road = require(Shared.Road)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local onOtherPath = Road.covered
local clearance, facing, inside, plumb, roofed = Common.clearance, Common.facing, Common.inside, Common.plumb, Common.roofed

type Look = { [string]: any }

-- A line the client runs something along: gondolas on cables, or a train on rails.
local function cableway(parent: Instance, points: { Vector3 }, apart: number, sag: number, kind: string, pieces: number?)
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
				Kit.wire(line, points[k] + out * (side * apart), points[k + 1] + out * (side * apart), sag, pieces or 5, 0.4, rgb(48, 50, 56))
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
	if theme == "Alpine" then -- AlpineSights has them
		return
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

return { cableway = cableway, landmarks = landmarks, lookout = lookout, utilities = utilities }
