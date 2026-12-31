--!nonstrict
-- The start and the finish: stands, crowds, flags and gantries.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Road = require(Shared.Road)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local between, facing, finishing, plumb = Common.between, Common.facing, Common.finishing, Common.plumb

type Look = { [string]: any }

local function terrace(course: any, model: Instance, s0: number, s1: number, side: number, wide: number)
	for s = s0, s1, 20 do
		part(model, V(wide, 3, 21), plumb(course, s, side * (Track.halfAt(course.main, s) + 1.4 + wide / 2)) * CFrame.new(0, -1.4, 0), rgb(150, 150, 150), M.Pavement, { shadow = false })
	end
end

-- People of the mountains wear wool and loden: every coat and cap in a model loses half its colour.
local function dress(model: Instance)
	for _, p in model:GetDescendants() do
		if p:IsA("BasePart") and (p.Name == "Top" or p.Name == "Hat") then
			local h, s, v = p.Color:ToHSV()
			p.Color = Color3.fromHSV(h, s * 0.55, v * 0.86)
		end
	end
end

-- People on their feet behind the boards, a row or two deep.
local function spectators(course: any, parent: Instance, s0: number, s1: number, count: number, rng: Random)
	local model = Kit.model(parent, "Crowd")
	for k = 1, count do
		local side = if k % 2 == 0 then -1 else 1
		local s = s0 + (s1 - s0) * (k + rng:NextNumber(-0.4, 0.4)) / count
		local back = if rng:NextNumber() < 0.65 then rng:NextNumber(3.4, 4.6) else rng:NextNumber(6, 7.6)
		local lat = side * (Track.halfAt(course.main, s) + back)
		Kit.fan(model, facing(course, s, lat) * CFrame.new(0, 0.1, 0), rng)
	end
	for _, side in { -1, 1 } do
		terrace(course, model, s0 - 10, s1 + 10, side, 16)
	end
	if course.def.theme == "Alpine" then
		dress(model)
	end
end

-- Little flags on a string from a to b.
local function bunting(model: Instance, a: Vector3, b: Vector3, colors: { Color3 })
	local n = math.floor((b - a).Magnitude / 4)
	Kit.wire(model, a, b, 2.6, 6, 0.16, Kit.Ink)
	local way = V(b.X - a.X, 0, b.Z - a.Z).Unit
	for f = 1, n - 1 do
		local t = f / n
		local p = a:Lerp(b, t) - V(0, 2.6 * 4 * t * (1 - t) + 1.1, 0)
		part(model, V(1.9, 2, 0.1), CFrame.lookAt(p, p + way:Cross(Vector3.yAxis)) * CFrame.Angles(0, 0, math.pi / 4), colors[f % #colors + 1], M.Fabric, { shadow = false })
	end
end

local function feather(model: Instance, cf: CFrame, color: Color3)
	part(model, V(0.25, 15, 0.25), cf * CFrame.new(0, 7, 0), Kit.Chalk, M.Metal, { shadow = false })
	part(model, V(0.12, 10.5, 3.2), cf * CFrame.new(0, 9, 1.7) * CFrame.Angles(math.rad(-6), 0, 0), color, M.Fabric)
	part(model, V(0.14, 1.6, 3.2), cf * CFrame.new(0, 6, 1.4) * CFrame.Angles(math.rad(-6), 0, 0), Kit.Chalk, M.Fabric, { shadow = false })
end

-- A lattice beam or leg from a to b.
local function truss(model: Instance, a: Vector3, b: Vector3, up: Vector3, wide: number, color: Color3)
	local cf = between(a, b, up)
	local long = (b - a).Magnitude
	for _, x in { -1, 1 } do
		for _, y in { -1, 1 } do
			part(model, V(0.45, 0.45, long), cf * CFrame.new(x * wide / 2, y * wide / 2, 0), color, M.Metal, { shadow = x == y })
		end
	end
	local n = math.max(math.floor(long / (wide * 1.6)), 1)
	local bay = long / n
	for k = 0, n - 1 do
		local tilt = math.atan2(wide, bay) * (if k % 2 == 0 then 1 else -1)
		for _, x in { -1, 1 } do
			part(model, V(0.2, 0.2, bay / math.cos(tilt)), cf * CFrame.new(x * wide / 2, 0, -long / 2 + (k + 0.5) * bay) * CFrame.Angles(tilt, 0, 0), color, M.Metal, { shadow = false })
		end
	end
end

-- The alpine course ends on the meadow of a village: timber, cloth in the village's colours, and
-- nothing that shines. The models are from art/alps/sights.py.
local CLOTH = { rgb(76, 96, 114), rgb(140, 63, 55), rgb(201, 191, 168) }
local LARCH = rgb(90, 64, 48)

local function pennant(course: any, model: Instance, s: number, lat: number, variant: number)
	local cf = plumb(course, s, lat) * CFrame.new(0, -0.4, 0) * CFrame.Angles(0, 0.4, 0)
	local m = Kit.model_of(model, "KettleFlag", cf, 1, 0, variant)
	part(m, V(0.4, 21, 0.4), cf * CFrame.new(0, 10.5, 0), Kit.Chalk, M.Metal, { shadow = false })
	part(m, V(7.8, 5.4, 0.2), cf * CFrame.new(4.1, 17, 0), CLOTH[variant], M.Fabric)
end

-- Printed boards along both edges of the finish, all of one length, no name beside itself.
local BOARDS = { rgb(60, 75, 88), rgb(211, 202, 182), rgb(63, 81, 70), rgb(52, 56, 60), rgb(120, 66, 58), rgb(159, 173, 180), rgb(198, 188, 164), rgb(46, 67, 80) }
local RUN = { 1, 2, 5, 6, 3, 7, 4, 8 }

local function boards(course: any, parent: Instance)
	local main = course.main
	local from, to = math.huge, 0
	for _, span in Road.spans(course, main) do
		local a, b = (span[1] - 1) * Track.DS, (span[2] - 1) * Track.DS
		if finishing(course, (a + b) / 2) then
			from, to = math.min(from, a), math.max(to, b)
		end
	end
	local count = math.round((to - from) / 16)
	local long = (to - from) / count
	for _, side in { -1, 1 } do
		local model
		-- A hand's breadth in front of the plain boards the road itself puts there.
		local function edge(s: number): Vector3
			return Track.point(main, s, side * (Track.halfAt(main, s) - 0.35), 0).Position
		end
		for k = 1, count do
			if k % 10 == 1 then
				model = Kit.model(parent, "Boards")
			end
			local a, b = edge(from + (k - 1) * long), edge(from + k * long)
			local x = (b - a).Unit * side
			local back = x:Cross(Vector3.yAxis).Unit
			local cf = CFrame.fromMatrix((a + b) / 2, x, back:Cross(x), back)
			local variant = RUN[(k + (if side > 0 then 3 else 0)) % #RUN + 1]
			local m = Kit.model_of(model, "KettleBoards", cf, 1, 0, variant)
			part(m, V(long, 3.6, 0.3), cf * CFrame.new(0, 1.95, 0.1), BOARDS[variant], M.SmoothPlastic, { shadow = false })
		end
	end
end

local function meadow(course: any, parent: Instance, rng: Random)
	boards(course, parent)
	local f = course.finishS
	local half = function(s: number): number
		return Track.halfAt(course.main, s)
	end
	local model = Kit.model(parent, "Finish")
	local cf = plumb(course, f + 5)
	local arch = Kit.model_of(model, "KettleFinishArch", cf, 1, 0)
	local last
	for k = 0, 8 do
		local t = k / 4 - 1
		local p = (cf * CFrame.new(42.5 * t * (1 - 0.06 * (1 - t * t)), 47 * (1 - math.abs(t) ^ 3.3), 0)).Position
		if last then
			local size = V(7, 2.2, (p - last).Magnitude + 1)
			part(arch, size, between(last, p, cf.LookVector) * CFrame.Angles(0, 0, math.pi / 2), rgb(138, 106, 76), M.Wood)
		end
		last = p
	end
	for _, side in { -1, 1 } do
		part(arch, V(6.4, 11, 11.5), cf * CFrame.new(side * 42.5, -2.2, 0), rgb(146, 138, 123), M.Cobblestone)
	end
	-- The word stays when the plain parts are hidden, so its face lies just behind the model's board.
	local board = part(arch, V(50, 9.8, 0.2), cf * CFrame.new(0, 30.1, 3.4), rgb(51, 66, 74), M.WoodPlanks)
	Kit.text(board, Enum.NormalId.Back, "FINISH", rgb(233, 226, 208), 0.6)
	for _, side in { -1, 1 } do
		terrace(course, model, f - 150, f + 110, side, 13)
		for k, at in { -46, 20 } do
			local s = f + at
			local front = facing(course, s, side * (half(s) + 12.5))
			Kit.stand(Kit.model_of(model, "KettleStand", front, 1, 0), front, 60, 5, if (k + side) % 2 == 0 then CLOTH[1] else CLOTH[2], rng)
		end
		for k, at in { -150, -118, 62, 94 } do
			if side > 0 or at > 0 then -- the first two on the left would hide the cabins going into their station
				pennant(course, model, f + at, side * (half(f + at) + 9.4), if k % 2 == 0 then 1 else if side < 0 then 2 else 3)
			end
		end
		Kit.floodlight(model, facing(course, f - 84, side * (half(f - 84) + 16)), 40, rgb(255, 246, 226))
	end
	for _, at in { -132, 78 } do
		local wide = half(f + at) + 2
		for _, side in { -1, 1 } do
			part(model, V(0.6, 32, 0.6), plumb(course, f + at, side * wide) * CFrame.new(0, 10, 0), LARCH, M.Wood, { shadow = false })
		end
		bunting(model, (plumb(course, f + at, -wide) * CFrame.new(0, 25.4, 0)).Position, (plumb(course, f + at, wide) * CFrame.new(0, 25.4, 0)).Position, CLOTH)
	end
	local p = facing(course, f + 98, half(f + 98) + 8)
	local podium = Kit.model_of(model, "KettlePodium", p, 1, 0)
	for _, b in { { 0, 3.4 }, { -5.1, 2.4 }, { 5.1, 1.7 } } do
		part(podium, V(4.8, b[2], 4.4), p * CFrame.new(b[1], b[2] / 2, 0), rgb(138, 106, 76), M.Wood)
	end
	part(podium, V(25, 11, 0.5), p * CFrame.new(0, 8, 4.8), rgb(95, 107, 112), M.WoodPlanks)
	dress(model)
end

-- Two shelters at the top, a flag at each corner of the start, a string of cloth over the line.
local function summit(course: any, parent: Instance, rng: Random)
	local model = Kit.model(parent, "Start")
	local s = course.startS
	local wide = Track.halfAt(course.main, s + 40) + 2
	bunting(model, (plumb(course, s + 40, -wide) * CFrame.new(0, 21, 0)).Position, (plumb(course, s + 40, wide) * CFrame.new(0, 21, 0)).Position, CLOTH)
	for _, side in { -1, 1 } do
		part(model, V(0.7, 30, 0.7), plumb(course, s + 40, side * wide) * CFrame.new(0, 7, 0), LARCH, M.Wood, { shadow = false })
		local hut = facing(course, s - 2, side * (Track.halfAt(course.main, s) + 8))
		local m = Kit.model_of(model, "KettleShelter", hut, 1, 0)
		part(m, V(17.6, 1.6, 9), hut * CFrame.new(0, -0.2, 0.9), rgb(119, 115, 106), M.Cobblestone, { shadow = false })
		part(m, V(17, 9.6, 0.5), hut * CFrame.new(0, 5.4, 5.2), rgb(107, 76, 57), M.WoodPlanks)
		for _, x in { -8.5, 8.5 } do
			part(m, V(0.5, 5, 8.6), hut * CFrame.new(x, 2.9, 0.9), rgb(107, 76, 57), M.WoodPlanks)
			part(m, V(0.8, 11.6, 0.8), hut * CFrame.new(x, 6.3, -3.4), LARCH, M.Wood)
		end
		part(m, V(20, 1.7, 13), hut * CFrame.new(0, 12.7, 0.4) * CFrame.Angles(math.rad(13.7), 0, 0), Kit.Snow, M.Snow)
		pennant(course, model, s - 20, side * (Track.halfAt(course.main, s - 20) + 9), if side < 0 then 1 else 2)
		pennant(course, model, s + 66, side * (Track.halfAt(course.main, s + 66) + 9), if side < 0 then 3 else 1)
		terrace(course, model, s - 40, s + 80, side, 13)
	end
	spectators(course, parent, s + 24, s + 100, 16, rng)
end

local function arena(course: any, look: Look, parent: Instance, rng: Random)
	if course.def.theme == "Alpine" then
		return meadow(course, parent, rng)
	end
	local theme = course.def.theme
	local f = course.finishS
	local model = Kit.model(parent, "Finish")
	local colors = { Kit.Hi, look.accent, Kit.Chalk }
	-- The big arch, over the plain gate.
	local cf = plumb(course, f + 5)
	local reach = Track.halfAt(course.main, f) + 6.5
	local steel = rgb(206, 210, 216)
	local corners = {}
	for _, side in { -1, 1 } do
		local foot, knee = (cf * CFrame.new(side * reach, -8, 0)).Position, (cf * CFrame.new(side * reach, 30, 0)).Position
		truss(model, foot, knee, cf.LookVector, 3.4, steel)
		local shoulder = (cf * CFrame.new(side * (reach - 9), 40, 0)).Position
		truss(model, knee, shoulder, cf.LookVector, 3.4, steel)
		table.insert(corners, shoulder)
		part(model, V(6.4, 2.4, 6.4), cf * CFrame.new(side * reach, 0.6, 0), Kit.Ink, M.Concrete)
		part(model, V(0.3, 26, 3), cf * CFrame.new(side * (reach + 2), 16, 0), if side < 0 then look.accent else Kit.Hi, M.Fabric, { shadow = false })
		for k = 0, 3 do
			part(model, V(1.4, 1, 1.4), cf * CFrame.new(side * (reach - 2.4 * k - 0.6), 32.4 + k * 2.6, 2.6), look.light, M.Neon, { shadow = false, tag = if k % 2 == 0 then "Lamp" else nil })
		end
	end
	truss(model, corners[1], corners[2], Vector3.yAxis, 3.4, steel)
	part(model, V(reach * 1.36, 8.4, 1.2), cf * CFrame.new(0, 36, 2.6), Kit.Ink, M.Metal)
	local board = part(model, V(reach * 1.32, 7.6, 0.2), cf * CFrame.new(0, 36, 3.3), Kit.Ink, M.SmoothPlastic, { shadow = false })
	Kit.text(board, Enum.NormalId.Back, "FINISH", Kit.Hi, 0.86)
	for _, y in { 31.4, 40.6 } do
		part(model, V(reach * 1.4, 0.5, 0.5), cf * CFrame.new(0, y, 3.4), if y > 36 then look.accent else Kit.Hi, M.Neon, { shadow = false })
	end
	for k = -3, 3 do
		feather(model, cf * CFrame.new(k * reach / 5, 42, 0) * CFrame.Angles(0, math.pi / 2, 0), colors[(k + 3) % 3 + 1])
	end
	-- Stands down both sides, standing room in front of them.
	for _, side in { -1, 1 } do
		terrace(course, model, f - 150, f + 110, side, 13)
		for k, at in { -46, 20 } do
			local stand = Kit.model(parent, "Stand")
			local s = f + at
			local front = facing(course, s, side * (Track.halfAt(course.main, s) + 12.5))
			Kit.stand(stand, front, 60, 5, if (k + side) % 2 == 0 then look.accent else rgb(48, 74, 122), rng)
			if theme == "Neon" then -- nothing under it but air
				for _, x in { -22, 22 } do
					part(stand, V(5, 200, 5), front * CFrame.new(x, -112, 10), look.stone, M.Concrete, { shadow = false })
				end
			end
		end
		for k = 0, 11 do
			local s = f - 156 + k * 22
			feather(model, plumb(course, s, side * (Track.halfAt(course.main, s) + 9.4)), colors[k % 3 + 1])
		end
		for _, at in { -84, 60 } do
			Kit.floodlight(model, facing(course, f + at, side * (Track.halfAt(course.main, f + at) + 16)), 40, rgb(255, 246, 226))
		end
	end
	for k, at in { -132, -104, 78 } do
		local s = f + at
		local half = Track.halfAt(course.main, s) + 2
		for _, side in { -1, 1 } do
			part(model, V(0.6, 32, 0.6), plumb(course, s, side * half) * CFrame.new(0, 10, 0), Kit.Chalk, M.Metal, { shadow = false })
		end
		bunting(model, (plumb(course, s, -half) * CFrame.new(0, 25.4, 0)).Position, (plumb(course, s, half) * CFrame.new(0, 25.4, 0)).Position, if k == 2 then { rgb(196, 52, 46), Kit.Chalk } else colors)
	end
	-- Past the line: the podium in front of its wall of names, and a big screen across from it.
	local s = f + 98
	local p = facing(course, s, Track.halfAt(course.main, s) + 8)
	for k, b in { { 0, 3.4 }, { -5, 2.4 }, { 5, 1.7 } } do
		part(model, V(4.8, b[2], 4.4), p * CFrame.new(b[1], b[2] / 2, 0), Kit.Chalk, M.SmoothPlastic)
		local face = part(model, V(3.6, math.min(b[2], 2) * 0.8, 0.1), p * CFrame.new(b[1], b[2] * 0.5, -2.24), Kit.Chalk, M.SmoothPlastic, { shadow = false })
		Kit.text(face, Enum.NormalId.Front, tostring(k), Kit.Ink, 0.95)
	end
	part(model, V(24, 13, 0.8), p * CFrame.new(0, 6.5, 4.6), Kit.Ink, M.SmoothPlastic)
	for row = 0, 2 do
		for c = -1, 1 do
			local plate = part(model, V(6.8, 2.6, 0.1), p * CFrame.new(c * 7.4, 4.6 + row * 3, 4.14), if (row + c) % 2 == 0 then rgb(36, 40, 46) else Kit.Hi, M.SmoothPlastic, { shadow = false })
			Kit.text(plate, Enum.NormalId.Front, Kit.Brands[(row * 3 + c + 1) % #Kit.Brands + 1], if (row + c) % 2 == 0 then Kit.Chalk else Kit.Ink, 0.62)
		end
	end
	local v = facing(course, s, -(Track.halfAt(course.main, s) + 10))
	for _, x in { -11, 11 } do
		part(model, V(1.2, 30, 1.2), v * CFrame.new(x, 6, 0.8), steel, M.Metal)
	end
	part(model, V(27, 15, 1), v * CFrame.new(0, 14, 0), Kit.Ink, M.Metal)
	local screen = part(model, V(25.6, 13.6, 0.2), v * CFrame.new(0, 14, -0.6), rgb(18, 30, 44), M.SmoothPlastic, { shadow = false })
	Kit.text(screen, Enum.NormalId.Front, course.def.name, Kit.Hi, 0.5)
	for k = 0, 4 do
		part(model, V(4.4, 0.5, 0.2), v * CFrame.new((k - 2) * 5, 8.6, -0.7), colors[k % 3 + 1], M.Neon, { shadow = false })
	end
end

-- Where everybody waits: a timber shelter each side, flags, and a clock over the ramp.
local function startArea(course: any, look: Look, parent: Instance, rng: Random)
	if course.def.theme == "Alpine" then
		return summit(course, parent, rng)
	end
	local model = Kit.model(parent, "Start")
	local s = course.startS
	for k = 0, 6 do
		for _, side in { -1, 1 } do
			local at = s - 24 + k * 16
			feather(model, plumb(course, at, side * (Track.halfAt(course.main, at) + 8.6)), ({ Kit.Hi, look.accent, Kit.Chalk })[k % 3 + 1])
		end
	end
	local half = Track.halfAt(course.main, s + 40) + 2
	bunting(model, (plumb(course, s + 40, -half) * CFrame.new(0, 21, 0)).Position, (plumb(course, s + 40, half) * CFrame.new(0, 21, 0)).Position, { Kit.Hi, look.accent, Kit.Chalk })
	for _, side in { -1, 1 } do
		part(model, V(0.6, 30, 0.6), plumb(course, s + 40, side * half) * CFrame.new(0, 7, 0), Kit.Chalk, M.Metal, { shadow = false })
		local hut = facing(course, s - 2, side * (Track.halfAt(course.main, s) + 7))
		local wood = if course.def.theme == "Neon" then rgb(58, 62, 80) else rgb(236, 226, 206)
		part(model, V(16, 0.6, 9), hut * CFrame.new(0, 0.2, 1), wood, M.WoodPlanks, { shadow = false })
		part(model, V(16, 9, 0.6), hut * CFrame.new(0, 4.6, 5), wood, M.WoodPlanks)
		for _, x in { -7.4, 7.4 } do
			part(model, V(0.8, 9.6, 0.8), hut * CFrame.new(x, 4.8, -2.8), wood:Lerp(Kit.Ink, 0.3), M.Wood)
		end
		part(model, V(18, 0.8, 11), hut * CFrame.new(0, 9.8, 0.8) * CFrame.Angles(math.rad(-8), 0, 0), wood:Lerp(Kit.Ink, 0.45), M.WoodPlanks)
		part(model, V(12, 0.5, 1.2), hut * CFrame.new(0, 8.6, 1), look.light, M.Neon, { shadow = false, tag = "Lamp" })
		Kit.bench(model, hut * CFrame.new(0, 0.5, 3), wood:Lerp(Kit.Ink, 0.2))
		terrace(course, model, s - 40, s + 80, side, 13)
	end
	spectators(course, parent, s + 24, s + 100, 16, rng)
end

return { arena = arena, dress = dress, spectators = spectators, startArea = startArea, truss = truss }
