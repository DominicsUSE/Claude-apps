--!nonstrict
-- What carries or covers the road: tunnels, galleries, bridges, boardwalks and their piers.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Road = require(Shared.Road)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local DS = Track.DS
local onOtherPath = Road.covered
local between, plumb = Common.between, Common.plumb

type Look = { [string]: any }

-- Cut stone round the mouth of a tunnel, and the wall that holds the hill back.
local function portal(model: Instance, course: any, look: Look, s: number, way: number, zone: any)
	local neon = course.def.theme == "Neon"
	local cf = plumb(course, s) * CFrame.Angles(0, if way > 0 then 0 else math.pi, 0) -- -Z goes in
	local half = Track.halfAt(course.main, s) + 2.6
	local stone = if neon then rgb(44, 46, 62) else rgb(168, 164, 158)
	local material = if neon then M.Metal else M.Concrete
	local wide = if neon then 14 else 40
	for _, side in { -1, 1 } do
		-- Wings step down away from the mouth.
		for k = 0, if neon then 0 else 2 do
			local w = wide / (if neon then 1 else 3)
			local tall = 50 - k * 9
			part(model, V(w + 0.2, tall + 14, 5 - k * 0.6), cf * CFrame.new(side * (half + 2.6 + w * (k + 0.5)), tall / 2 - 7, 1.4), stone:Lerp(Kit.Ink, k * 0.05), material, { query = true, tag = "Wall" })
			if not neon then
				part(model, V(w + 1, 1.2, 6), cf * CFrame.new(side * (half + 2.6 + w * (k + 0.5)), tall + 0.6, 1.4), if course.def.theme == "Alpine" then Kit.Snow else stone, if course.def.theme == "Alpine" then M.Snow else M.Concrete, { shadow = false })
			end
		end
		part(model, V(3, 28, 7), cf * CFrame.new(side * (half + 1.6), 12, 1.8), stone:Lerp(Kit.Chalk, 0.2), material)
		-- Striped posts either side of the opening.
		for k = 0, 5 do
			part(model, V(0.6, 2, 0.3), cf * CFrame.new(side * (half + 0.9), 1.6 + k * 2, 5.4), if k % 2 == 0 then rgb(248, 196, 36) else Kit.Ink, M.SmoothPlastic, { shadow = false })
		end
		part(model, V(1.2, 0.5, 2.4), cf * CFrame.new(side * (half - 2), 26.6, 5.6), look.light, M.Neon, { shadow = false, tag = "Lamp" })
	end
	part(model, V(half * 2 + 5.4, 25, 5), cf * CFrame.new(0, 38, 1.4), stone, material, { query = true, tag = "Wall" })
	-- Ring of cut stones across the top.
	for k = -4, 4 do
		part(model, V((half * 2 + 6) / 9 - 0.3, 4.4 + (4 - math.abs(k)) * 0.45, 7), cf * CFrame.new(k * (half * 2 + 6) / 9, 28.2 + (4 - math.abs(k)) * 0.22, 1.9), stone:Lerp(Kit.Chalk, if k % 2 == 0 then 0.28 else 0.12), material, { shadow = false })
	end
	if not neon then
		part(model, V(half * 2 + 6, 1.4, 6.4), cf * CFrame.new(0, 51, 1.4), if course.def.theme == "Alpine" then Kit.Snow else stone, if course.def.theme == "Alpine" then M.Snow else M.Concrete, { shadow = false })
	end
	local plate = part(model, V(26, 4.4, 0.4), cf * CFrame.new(0, 36, 4.4), if neon then Kit.Ink else rgb(34, 82, 148), M.SmoothPlastic, { shadow = false })
	Kit.text(plate, Enum.NormalId.Back, zone.name or (if course.def.theme == "Alpine" then "Kettle Tunnel" elseif neon then "Undercity" else "Lantern Rock"), Kit.Chalk, 0.8)
end

local function tunnel(course: any, look: Look, parent: Instance, zone: any)
	local neon = course.def.theme == "Neon"
	local model: Model = nil :: any
	local count = math.max(math.round((zone.s1 - zone.s0) / 24), 1)
	local step = (zone.s1 - zone.s0) / count
	local lining = if neon then look.stone else rgb(142, 140, 136)
	for k = 0, count - 1 do
		if k % 8 == 0 then
			model = Kit.model(parent, "Gallery")
		end
		local s = zone.s0 + (k + 0.5) * step
		local half = Track.halfAt(course.main, s) + 2.6
		local cf = Track.point(course.main, s)
		local i = Track.split(course.main, s)
		if onOtherPath(course, course.main, i, (cf * CFrame.new(half, 0, 0)).Position, 4) or onOtherPath(course, course.main, i, (cf * CFrame.new(-half, 0, 0)).Position, 4) then
			continue
		end
		local long = step + math.abs(course.curvature[i]) * step * half + 0.4
		part(model, V(half * 2 + 6, 2.4, long), cf * CFrame.new(0, 27, 0), lining:Lerp(Kit.Ink, 0.25), M.Concrete, { query = true, tag = "Wall" })
		for _, side in { -1, 1 } do
			part(model, V(2.4, 32, long), cf * CFrame.new(side * (half + 1.4), 11, 0), lining, M.Concrete, { query = true, tag = "Wall" })
			-- The corner between wall and roof is cut off, as bored tunnels have it.
			part(model, V(1.2, 8.6, long), cf * CFrame.new(side * (half - 2.4), 23.2, 0) * CFrame.Angles(0, 0, side * math.rad(48)), lining:Lerp(Kit.Ink, 0.12), M.Concrete, { shadow = false })
			-- Pale tiles to the height of a door, so the lights have something to shine on.
			part(model, V(0.3, 7, long), cf * CFrame.new(side * (half + 0.1), 4.6, 0), if neon then rgb(60, 66, 92) else rgb(206, 204, 194), if neon then M.Metal else M.CeramicTiles, { shadow = false })
			part(model, V(0.35, 0.7, long), cf * CFrame.new(side * (half + 0.05), 8.4, 0), if neon then (if side < 0 then look.line else look.accent) else rgb(214, 126, 40), if neon then M.Neon else M.SmoothPlastic, { shadow = false })
			part(model, V(1.4, 0.5, step * 0.6), cf * CFrame.new(side * (half - 5.6), 25.5, 0), if neon then (if side < 0 then look.line else look.accent) else rgb(255, 224, 170), M.Neon, { shadow = false, tag = "Lamp" })
			-- Cable tray
			part(model, V(1.2, 0.5, long), cf * CFrame.new(side * (half - 0.7), 17.5, 0), rgb(86, 90, 96), M.Metal, { shadow = false })
		end
		part(model, V(0.8, 32, 0.6), cf * CFrame.new(-half + 0.1, 11, -step / 2), lining:Lerp(Kit.Ink, 0.4), M.Concrete, { shadow = false })
		part(model, V(0.8, 32, 0.6), cf * CFrame.new(half - 0.1, 11, -step / 2), lining:Lerp(Kit.Ink, 0.4), M.Concrete, { shadow = false })
		if k % 5 == 2 then
			-- A pair of fans under the roof.
			for _, x in { -4, 4 } do
				part(model, V(9, 4, 4), cf * CFrame.new(x, 22.6, 0) * CFrame.Angles(0, math.pi / 2, 0), rgb(150, 156, 162), M.Metal, { shape = "Cylinder" })
				part(model, V(9.2, 3.2, 3.2), cf * CFrame.new(x, 22.6, 0) * CFrame.Angles(0, math.pi / 2, 0), Kit.Ink, M.Metal, { shape = "Cylinder", shadow = false })
			end
		elseif k % 5 == 4 then
			local side = if k % 2 == 0 then 1 else -1
			local at = cf * CFrame.new(side * (half - 0.2), 0, 0) * CFrame.Angles(0, side * math.pi / 2, 0)
			part(model, V(6, 9, 0.6), at * CFrame.new(0, 4.4, 0), rgb(36, 120, 78), M.Metal, { shadow = false })
			local plate = part(model, V(5, 2, 0.4), at * CFrame.new(0, 10.8, 0.3), rgb(40, 168, 96), M.Neon, { shadow = false })
			Kit.text(plate, Enum.NormalId.Back, "EXIT", Kit.Chalk, 0.8)
		end
	end
	model = Kit.model(parent, "Gallery")
	portal(model, course, look, zone.s0, 1, zone)
	portal(model, course, look, zone.s1, -1, zone)
end

local function buildZones(course: any, look: Look, parent: Instance)
	for _, zone in course.zones do
		local kind = zone.kind
		if kind == "tunnel" then
			tunnel(course, look, parent, zone)
		elseif kind == "gallery" then
			local model = Kit.model(parent, "Gallery")
			local s = zone.s0 + 40
			local step = 24
			while s < zone.s1 - 40 do
				local half = Track.halfAt(course.main, s) + 2.6
				local cf = Track.point(course.main, s)
				local i = Track.split(course.main, s)
				if not (onOtherPath(course, course.main, i, (cf * CFrame.new(half, 0, 0)).Position, 4) or onOtherPath(course, course.main, i, (cf * CFrame.new(-half, 0, 0)).Position, 4)) then
					local bend = math.abs(course.curvature[i]) * step * half + 0.4
					local wall = -zone.side
					part(model, V(half * 2 + 6, 2.4, step + bend), cf * CFrame.new(0, 27, 0), look.stone, M.Concrete, { query = true, tag = "Wall" })
					part(model, V(2.4, 32, step + bend), cf * CFrame.new(wall * (half + 1.4), 11, 0), look.stone, M.Concrete, { query = true, tag = "Wall" })
					part(model, V(3, 44, 3), cf * CFrame.new(-wall * (half + 1.4), 5, 0), look.stone, M.Concrete)
					part(model, V(1.4, 0.4, 8), cf * CFrame.new(0, 25.6, 0), look.light, M.Neon, { shadow = false, tag = "Lamp" })
					if course.def.theme == "Alpine" then -- what slid off the mountain lies on the roof
						part(model, V(half * 2 + 5, 2.2, step + bend), cf * CFrame.new(wall * 0.6, 29, 0) * CFrame.Angles(0, 0, wall * 0.05), Kit.Snow, M.Snow, { shadow = false })
					end
				end
				s += step
			end
		elseif kind == "bridge" then
			local model = Kit.model(parent, "Bridge")
			local count = math.max(math.floor((zone.s1 - zone.s0) / 240), 2)
			local tops: { { Vector3 } } = {}
			for k = 0, count - 1 do
				local s = zone.s0 + (zone.s1 - zone.s0) * (k + 0.5) / count
				local half = Track.halfAt(course.main, s) + 4
				local base = Track.point(course.main, s)
				local flat = V(base.LookVector.X, 0, base.LookVector.Z).Unit
				local cf = CFrame.lookAt(base.Position, base.Position + flat)
				local pair = {}
				for _, side in { -1, 1 } do
					part(model, V(5, 250, 5), cf * CFrame.new(side * half, -65, 0), look.stone, M.Concrete)
					part(model, V(5.6, 1.4, 5.6), cf * CFrame.new(side * half, 60, 0), look.accent, M.Neon, { shadow = false })
					table.insert(pair, (cf * CFrame.new(side * half, 56, 0)).Position)
				end
				part(model, V(half * 2, 4, 4), cf * CFrame.new(0, 42, 0), look.stone, M.Concrete)
				part(model, V(half * 2 + 4, 4, 6), cf * CFrame.new(0, -6.4, 0), look.stone, M.Concrete)
				tops[k] = pair
				-- Fan of stays from each tower to the deck.
				for _, side in { -1, 1 } do
					for c = 1, 3 do
						for _, way in { -1, 1 } do
							local ds = s + way * c * 36
							local deck = Track.point(course.main, ds, side * (Track.halfAt(course.main, ds) + 1.4), 1).Position
							local top = pair[if side == -1 then 1 else 2] - V(0, c * 5, 0)
							part(model, V(0.35, 0.35, (deck - top).Magnitude), between(top, deck, Vector3.yAxis), look.rail, M.Metal, { shadow = false })
						end
					end
				end
			end
		elseif kind == "boardwalk" then
			local model = Kit.model(parent, "Boardwalk")
			local s = zone.s0 + 20
			local n = 0
			while s < zone.s1 - 20 do
				n += 1
				local half = Track.halfAt(course.main, s)
				for _, side in { -1, 1 } do
					local post = Track.point(course.main, s, side * (half + 1.6), 0)
					part(model, V(1.4, 46, 1.4), post * CFrame.new(0, -14, 0), rgb(140, 104, 72), M.Wood)
					part(model, V(1.2, 1.2, 1.2), post * CFrame.new(0, 9.4, 0), look.light, M.Neon, { shape = "Ball", shadow = false })
				end
				if n % 3 == 0 then
					-- Bunting across the road.
					local a, b = Track.point(course.main, s, -(half + 1.6), 17).Position, Track.point(course.main, s, half + 1.6, 17).Position
					for _, side in { -1, 1 } do
						part(model, V(0.7, 12, 0.7), Track.point(course.main, s, side * (half + 1.6), 12), rgb(140, 104, 72), M.Wood)
					end
					for f = 1, 9 do
						local p = a:Lerp(b, f / 10) - V(0, 2.4 * math.sin(math.pi * f / 10), 0)
						part(model, V(2.4, 2.2, 0.1), between(p, p + (b - a), Vector3.yAxis) * CFrame.Angles(0, math.pi / 2, 0), ({ Kit.Hi, look.accent, Kit.Chalk })[f % 3 + 1], M.Fabric, { shadow = false })
					end
				end
				s += 40
			end
		end
	end
end

local function buildSupports(course: any, look: Look, parent: Instance, ground: any)
	-- Anything that hangs in the air gets a leg, so nothing floats.
	local model = Kit.model(parent, "Supports")
	for _, path in course.paths do
		for i = path.i0 + 6, path.i1 - 6, 12 do
			local p = path.P[i]
			local floor = if ground then ground(p.X, p.Z) else p.Y - 220
			local clear = p.Y - 4 - floor
			if clear > 9 and not Track.isGap(path, (i - 1) * DS) then
				local u = path.U[i]
				local cf = CFrame.lookAt(p, p + V(path.T[i].X, 0, path.T[i].Z))
				part(model, V(path.half[i] * 1.5, 2.6, 4), between(p - u * 5, p - u * 5 + path.T[i], u), look.stone, M.Concrete)
				part(model, V(math.min(path.half[i] * 0.5, 9), clear + 8, 4.4), cf * CFrame.new(0, -6 - (clear + 8) / 2 + 2, 0), look.stone, M.Concrete)
			end
		end
	end
end

return { buildSupports = buildSupports, buildZones = buildZones }
