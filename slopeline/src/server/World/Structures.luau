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
local between, inside, plumb = Common.between, Common.inside, Common.plumb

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

-- Kettle Tunnel. The bore and its two mouths are models from art/alps/sights.py; the parts stand
-- just behind them, for the rays that ask what is overhead and for screens without meshes.
local BORE = { 1, 2, 5, 3, 1, 4, 5, 2, 3, 1 } -- which kind of 48 studs comes when
local function kettle(course: any, look: Look, parent: Instance, zone: any)
	local main = course.main
	local cast, pale, old = rgb(134, 131, 125), rgb(196, 191, 177), rgb(132, 128, 121)
	local count = math.round((zone.s1 - zone.s0) / 48)
	local model: Model = nil :: any
	for k = 0, count - 1 do
		if k % 4 == 0 then
			model = Kit.model(parent, "Gallery")
		end
		local cf = Track.point(main, zone.s0 + (k + 0.5) * 48)
		local bore = Kit.model_of(model, "KettleBore", cf, 1, 0, BORE[k % #BORE + 1])
		part(bore, V(58, 2, 48.2), cf * CFrame.new(0, 30.4, 0), cast:Lerp(Kit.Ink, 0.3), M.Concrete, { query = true, tag = "Wall" })
		for _, side in { -1, 1 } do
			part(bore, V(2, 31, 48.2), cf * CFrame.new(side * 28.1, 14.6, 0), cast, M.Concrete, { query = true, tag = "Wall" })
			part(bore, V(0.4, 7.4, 48.2), cf * CFrame.new(side * 27.2, 4, 0), pale, M.Concrete, { shadow = false })
			part(bore, V(1, 15, 48.2), cf * CFrame.new(side * 21.6, 24.6, 0) * CFrame.Angles(0, 0, side * math.rad(52)), cast:Lerp(Kit.Ink, 0.16), M.Concrete, { shadow = false })
			part(bore, V(5.4, 1, 48.2), cf * CFrame.new(side * 24.5, 0.1, 0), cast, M.Concrete, { shadow = false })
		end
		for _, z in { 12, -12 } do -- one row of lamps, off the middle
			part(model, V(1.2, 0.3, 5.4), cf * CFrame.new(-8.5, 25.1, z), rgb(255, 214, 156), M.Neon, { shadow = false, tag = "Lamp" })
		end
	end
	-- Coming in: the old stone mouth, with a wall stepping down either side to hold the cutting.
	local function mouth(kind: string, s: number, stone: Color3, wings: { { number } }): (Model, CFrame)
		local cf = plumb(course, s)
		local m = Kit.model_of(Kit.model(parent, "Gallery"), kind, cf, 1, 0.9)
		part(m, V(76, 18, 7), cf * CFrame.new(0, 38, -3.6), stone, M.Rock, { query = true })
		part(m, V(77, 2, 6), cf * CFrame.new(0, 48, -2), Kit.Snow, M.Snow, { shadow = false })
		for _, w in wings do
			local side, x, wide, tall = if w[1] < 0 then -1 else 1, math.abs(w[1]), w[2], w[3]
			part(m, V(wide, tall + 14, 6), cf * CFrame.new(side * (x + wide / 2), (tall - 14) / 2, -3), stone:Lerp(Kit.Ink, 0.08), M.Rock, { query = true })
		end
		for k = -4, 4 do
			local a = k * 0.33
			part(m, V(9.4, 4.4, 7), cf * CFrame.Angles(0, 0, -a) * CFrame.new(0, 30.6 - 3 * math.abs(a), -2.4), stone:Lerp(Kit.Chalk, if k % 2 == 0 then 0.18 else 0.06), M.Rock, { shadow = false })
		end
		return m, cf
	end
	local _, upper = mouth("KettlePortalUpper", zone.s0, old, { { -27, 11, 44 }, { 27, 11, 44 }, { -38, 24, 32 }, { 38, 24, 34 }, { 62, 24, 20 } })
	local glass = Kit.model(parent, "Gallery")
	for _, side in { -1, 1 } do
		part(glass, V(1.1, 2, 1.1), upper * CFrame.new(side * 34.6, 21.9, 5.2), rgb(255, 206, 140), M.Neon, { shadow = false, tag = "Lamp" })
	end
	-- Going out: concrete, and a roof on columns that throws slides over the road.
	local m, lower = mouth("KettlePortalLower", zone.s1, cast, { { -27, 11, 46 }, { 27, 11, 46 }, { -38, 24, 34 }, { 38, 24, 34 } })
	local along = Track.point(main, zone.s1 + 20)
	part(m, V(62, 2.4, 40), along * CFrame.new(1, 30.6, 0), cast, M.Concrete, { query = true, tag = "Wall" })
	part(m, V(60, 4, 39), along * CFrame.new(0, 33.4, 0), Kit.Snow, M.Snow, { shadow = false })
	part(m, V(2.4, 38, 40), along * CFrame.new(-28.8, 10.6, 0), cast, M.Concrete, { query = true })
	for _, z in { -13, -26.5, -38.6 } do
		part(m, V(3.4, 42, 3), lower * CFrame.new(29, 8 + 0.13 * z, z), cast, M.Concrete)
	end
end

-- The avalanche gallery stands where the side road keeps clear of its wall. The road bends and
-- falls evenly there, so one model of two bays, 49 studs, fits all along.
local BAYS = { 4, 5, 6, 1, 2, 3, 1, 2, 3, 7, 4 }
local function shelter(course: any, parent: Instance)
	local main = course.main
	local cast = rgb(146, 143, 137)
	local from, long = 4468, 49
	local model = Kit.model(parent, "Gallery")
	for k, kind in BAYS do
		if k == 6 then
			model = Kit.model(parent, "Gallery")
		end
		local cf = Track.point(main, from + (k - 0.5) * long)
		local m = Kit.model_of(model, "KettleGallery", cf, 1, 0.7, kind)
		part(m, V(62, 2.4, long + 1.4), cf * CFrame.new(-0.4, 28.3, 0) * CFrame.Angles(0, 0, math.rad(2.6)), cast:Lerp(Kit.Ink, 0.12), M.Concrete, { query = true, tag = "Wall" })
		part(m, V(2, 40, long + 1.4), cf * CFrame.new(29, 8, 0), cast, M.Concrete, { query = true, tag = "Wall" })
		part(m, V(2.8, 22, long + 0.6), cf * CFrame.new(-28.9, -8.4, 0), cast, M.Concrete)
		for _, z in { -long / 4, long / 4 } do
			part(m, V(2.7, 23, 3.1), cf * CFrame.new(-29, 13.6, z), cast, M.Concrete)
			part(m, V(58, 2, 2), cf * CFrame.new(-1, 25.4, z) * CFrame.Angles(0, 0, math.rad(2.6)), cast, M.Concrete, { shadow = false })
		end
		part(m, V(61, 3, long + 1), cf * CFrame.new(-0.4, 31, 0) * CFrame.Angles(0, 0, math.rad(2.6)), Kit.Snow, M.Snow, { shadow = false })
		part(model, V(1.1, 0.3, 4.6), cf * CFrame.new(-6, 25.9, 0), rgb(236, 240, 238), M.Neon, { shadow = false, tag = "Lamp" })
		if kind < 4 then -- the slope filled up against it
			part(m, V(20, 3, long + 1), cf * CFrame.new(38, 28, 0) * CFrame.Angles(0, 0, math.rad(-24)), Kit.Snow, M.Snow, { shadow = false })
		end
	end
	for k = 1, 2 do
		local cf = Track.point(main, from + (k - 1) * #BAYS * long)
		local m = Kit.model_of(model, "KettleGalleryHead", cf, 1, 0.7, k)
		part(m, V(64.6, 11, 4), cf * CFrame.new(-0.7, 30.6, 0) * CFrame.Angles(0, 0, math.rad(2.6)), cast, M.Concrete)
		part(m, V(6.2, 40, 4), cf * CFrame.new(-29.9, 6, 0), cast, M.Concrete)
		part(m, V(4.6, 40, 4), cf * CFrame.new(29.3, 6, 0), cast, M.Concrete)
	end
end

-- Kettle Gorge Bridge: four concrete arches of 192 studs under the deck, granite pylons at its
-- ends. The road keeps its own slab; all this hangs below and beside it.
local ARCHES = { 5608, 5800, 5992, 6184, 6376 }
local function gorge(course: any, parent: Instance)
	local main = course.main
	local cast, granite = rgb(146, 143, 137), rgb(128, 124, 116)
	local function side(m: Instance, s: number, long: number)
		local cf = Track.point(main, s)
		for _, x in { -1, 1 } do
			part(m, V(6.2, 3.6, long), cf * CFrame.new(x * 30.7, -0.9, 0), cast, M.Concrete)
			part(m, V(0.3, 3.8, long), cf * CFrame.new(x * 33.35, 3.4, 0), rgb(150, 156, 160), M.Metal, { shadow = false })
		end
		part(m, V(52, 2.6, long), cf * CFrame.new(0, -5.8, 0), cast:Lerp(Kit.Ink, 0.15), M.Concrete, { shadow = false })
	end
	for k = 1, #ARCHES do
		local s = ARCHES[k]
		local model = Kit.model(parent, "Bridge")
		local snowy = k < 3
		local cf = plumb(course, s)
		local pier = Kit.model_of(model, "KettleBridgePier", cf, 1, 0, if snowy then 1 else 2)
		part(pier, V(40, 38, 8), cf * CFrame.new(0, -28, 0), cast, M.Concrete)
		part(pier, V(46, 36, 19), cf * CFrame.new(0, -64, 0), granite, M.Rock)
		part(pier, V(78, 7, 8), cf * CFrame.new(0, -7, 0), cast, M.Concrete)
		for _, x in { -1, 1 } do
			part(pier, V(7.2, 7, 13), cf * CFrame.new(x * 36.8, 1, 0), cast, M.Concrete)
		end
		if k < #ARCHES then
			for _, way in { 1, -1 } do -- from this pier up to the crown, and down to the next
				local from = if way == 1 then s else ARCHES[k + 1]
				local at = from + way * 48
				local half = Kit.model_of(model, "KettleBridge", plumb(course, at), 1, 0, (if k == 1 then 0 else 2) + (if way == 1 then 1 else 2))
				side(half, at, 96.8)
				local last: Vector3? = nil
				for _, x in { 96, 64, 32, 0 } do -- studs from the crown
					local p = Track.point(main, from + way * (96 - x)).Position - V(0, 13 + 40 * (x / 96) ^ 2, 0)
					if last then
						part(half, V(36, 4.6, (p - last).Magnitude + 1), between(last, p, Vector3.yAxis), cast, M.Concrete)
					end
					last = p
				end
				for _, x in { 40, 72 } do
					local tall = 40 * (x / 96) ^ 2 + 4
					part(half, V(33, tall, 2.4), plumb(course, from + way * (96 - x)) * CFrame.new(0, -7.4 - tall / 2, 0), cast:Lerp(Kit.Ink, 0.08), M.Concrete, { shadow = false })
				end
			end
		end
	end
	for _, e in { { "KettleBridgeHead", 5538, 5608, 1 }, { "KettleBridgeFoot", 6438, 6376, -1 } } do
		local way = e[4]
		local m = Kit.model_of(Kit.model(parent, "Bridge"), e[1], plumb(course, (e[2] + e[3]) / 2), 1, 0)
		side(m, (e[2] + e[3]) / 2 - way * 14, 98)
		part(m, V(68, 48, 12), plumb(course, e[2]) * CFrame.new(0, -29, 0), granite, M.Rock)
		for _, x in { -1, 1 } do
			local by = plumb(course, e[2] - way * 14, x * (Track.halfAt(main, e[2] - way * 14) + 13))
			part(m, V(7.8, 26, 7.8), by * CFrame.new(0, 13, 0), granite, M.Granite)
			part(m, V(9.4, 26, 9.4), by * CFrame.new(0, -11.4, 0), granite, M.Granite)
		end
	end
end

local function tunnel(course: any, look: Look, parent: Instance, zone: any)
	if course.def.theme == "Alpine" then
		kettle(course, look, parent, zone)
		return
	end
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
		elseif kind == "gallery" and course.def.theme == "Alpine" then
			shelter(course, parent)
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
				end
				s += step
			end
		elseif kind == "bridge" and course.def.theme == "Alpine" then
			gorge(course, parent)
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
			local own = course.def.theme == "Alpine" and path == course.main and inside(course, (i - 1) * DS, "bridge") -- has its arches
			if clear > 9 and not own and not Track.isGap(path, (i - 1) * DS) then
				local u = path.U[i]
				local cf = CFrame.lookAt(p, p + V(path.T[i].X, 0, path.T[i].Z))
				part(model, V(path.half[i] * 1.5, 2.6, 4), between(p - u * 5, p - u * 5 + path.T[i], u), look.stone, M.Concrete)
				part(model, V(math.min(path.half[i] * 0.5, 9), clear + 8, 4.4), cf * CFrame.new(0, -6 - (clear + 8) / 2 + 2, 0), look.stone, M.Concrete)
			end
		end
	end
end

return { buildSupports = buildSupports, buildZones = buildZones }
