--!nonstrict
-- What moves of its own accord: gondolas on their cables, the train on its viaduct, falling water, and the few
-- spectators near enough to the finish line to be real people rather than figures. Everything
-- is worked out from the server's clock, so all riders see the same cabin in the same place.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Catalog = require(Shared.Catalog)
local Courses = require(Shared.Courses)
local Track = require(Shared.Track)
local Alps = require(script.Parent.Alps)
local Dummy = require(script.Parent.Dummy)
local Foliage = require(script.Parent.Foliage)
local Gfx = require(script.Parent.Gfx)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)

local Life = {}

local rgb = Color3.fromRGB
local V = Vector3.new
local M = Enum.Material

local SIGHT = 1100 -- studs at which a cabin or a train is worth moving
local CLOSE = 170 -- and at which a spectator is worth dressing
local WET = 620 -- and at which water is worth seeing fall
local HIDDEN = CFrame.new(0, 21000, 0)
local INK, GLASS, SNOW = rgb(40, 44, 50), rgb(54, 76, 96), rgb(232, 238, 245)
local CREAM, OXIDE, PANE = rgb(200, 190, 166), rgb(107, 44, 39), rgb(92, 105, 112)
local PAINT = { rgb(206, 226, 60), rgb(196, 52, 46), rgb(236, 232, 222), rgb(52, 110, 160) }

-- { size, place, colour (nil takes the body's), material, shape }
local BUILD: { [string]: { any } } = {
	Cabin = {
		{ V(6.4, 3.2, 8.6), CFrame.new(0, -12.6, 0), nil, M.SmoothPlastic },
		{ V(6.1, 3.6, 8.3), CFrame.new(0, -9.4, 0), GLASS, M.Glass },
		{ V(6.8, 0.8, 9), CFrame.new(0, -7.3, 0), nil, M.SmoothPlastic },
		{ V(6.4, 0.5, 8.6), CFrame.new(0, -6.7, 0), SNOW, M.Snow },
		{ V(0.5, 7, 0.5), CFrame.new(0, -3.4, 0), INK, M.Metal },
		{ V(0.9, 0.9, 4), CFrame.new(0, 0, 0), INK, M.Metal },
		{ V(6.6, 0.5, 8.8), CFrame.new(0, -11.4, 0), INK, M.SmoothPlastic },
	},
	-- On the Kettle each has a model of the same name in `Alps`; these are what Low graphics show.
	KettleCabin = {
		{ V(6.2, 2.4, 8), CFrame.new(0, -12.3, 0), nil, M.SmoothPlastic },
		{ V(6.3, 0.8, 8.2), CFrame.new(0, -10.7, 0), CREAM, M.SmoothPlastic },
		{ V(6, 2.8, 7.8), CFrame.new(0, -8.9, 0), PANE, M.SmoothPlastic },
		{ V(6.1, 0.9, 7.7), CFrame.new(0, -7, 0), CREAM, M.SmoothPlastic },
		{ V(5.6, 0.5, 7), CFrame.new(0, -6.3, 0), SNOW, M.Snow },
		{ V(0.4, 1.4, 0.6), CFrame.new(0, -5.4, 0), INK, M.Metal },
		{ V(2, 0.4, 0.6), CFrame.new(0.8, -4.6, 0), INK, M.Metal },
		{ V(0.4, 5.2, 0.6), CFrame.new(1.6, -2, 0), INK, M.Metal },
		{ V(1.6, 0.9, 3.2), CFrame.new(1, 0.5, 0), INK, M.Metal },
	},
	KettleCar = {
		{ V(7.4, 2.3, 25.2), CFrame.new(0, 4.2, 0), OXIDE, M.SmoothPlastic },
		{ V(7.3, 3.3, 25), CFrame.new(0, 7, 0), CREAM, M.SmoothPlastic },
		{ V(7.5, 2, 23.6), CFrame.new(0, 6.7, 0), PANE, M.SmoothPlastic },
		{ V(7.9, 1.2, 31.8), CFrame.new(0, 9.1, 0), rgb(116, 118, 119), M.SmoothPlastic },
		{ V(6.4, 1.6, 31.2), CFrame.new(0, 2.2, 0), INK, M.Metal },
	},
	KettleLoco = {
		{ V(7.4, 3, 19.6), CFrame.new(0, 4.4, 0), OXIDE, M.SmoothPlastic },
		{ V(7.3, 2.8, 19.4), CFrame.new(0, 7.2, 0), OXIDE, M.SmoothPlastic },
		{ V(7.5, 0.3, 19.7), CFrame.new(0, 5.3, 0), CREAM, M.SmoothPlastic },
		{ V(5.6, 1.7, 19.8), CFrame.new(0, 6.9, 0), PANE, M.SmoothPlastic },
		{ V(7.8, 1.3, 20.6), CFrame.new(0, 9.2, 0), rgb(110, 113, 115), M.SmoothPlastic },
		{ V(6, 1.6, 20.4), CFrame.new(0, 2.2, 0), INK, M.Metal },
	},
}
-- The Kettle's cabins hang clear of the rope while they are in a hall, and go round its wheel at a walk.
local LIVERY = { rgb(120, 69, 60), rgb(77, 94, 83) }
local FAST, SLOW = 15, 4
local EASE = 24 -- studs before and after a mast in which a cabin turns to the new way
-- Its train, by how far the middle of each vehicle is behind that of the engine, and half its length.
local TRAIN = { { "KettleLoco", 0, 12 }, { "KettleCar", 28.4, 17 }, { "KettleCar", 62, 17 }, { "KettleCar", 95.6, 17 } }
local PACE, REST = 24, 9 -- studs a second, and seconds it stays out of sight
local BORE = 16 -- how far one can see into the tunnel at either end

type Line = { points: { Vector3 }, long: { number }, total: number, apart: number, sag: number, kind: string, cars: { any }, mid: Vector3, reach: number, awake: boolean, round: any?, used: number? }

local folder: Folder = nil :: any
local lines: { [Instance]: Line } = {}
local course: any = nil
local crowd: { any } = {}
local waters: { [Instance]: { ParticleEmitter } } = {}
local casting = false
local nextLook = 0

Life.moving = 0 -- cabins and carriages on the move
Life.fans = 0

local function car(kind: string, color: Color3): any
	local parts, places = {}, {}
	for k, b in BUILD[kind] do
		local p = Instance.new("Part")
		p.Name = kind
		p.Anchored = true
		p.CanCollide, p.CanQuery, p.CanTouch = false, false, false
		p.CastShadow = k == 1
		p.Size, p.Color, p.Material = b[1], b[3] or color, b[4]
		p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		p.CFrame = HIDDEN
		p.Parent = folder
		parts[k], places[k] = p, b[2]
	end
	return { parts = parts, places = places }
end

---------------------------------------------------------------- models of the Kettle's vehicles

local stock: { [string]: any } = {} -- by kind, variant and level: one mesh for each piece; false while they are made

-- The meshes for one level of a vehicle, shared by all of its kind. Nil until they are made.
local function mold(kind: string, item: any, variant: number, level: number): any
	local shelf = stock[kind]
	if not shelf then
		shelf = {}
		for v in item.variants do
			shelf[v] = {}
		end
		stock[kind] = shelf
	end
	local row = shelf[variant]
	if row[level] == nil and not Shapes.failed then
		row[level] = false
		task.spawn(function()
			local made = {}
			for k, piece in item.variants[variant][level + 1] do
				local part, offset = Shapes.bake(Alps.shape(item, piece, Shapes.breathe))
				if not part then
					row[level] = nil
					return
				end
				part.Name = kind
				part.DoubleSided = false
				part.CastShadow = k == 1
				part.Color, part.Material = Color3.fromHex(piece.color or "FFFFFF"), Enum.Material[piece.mat]
				part.Transparency = piece.alpha or 0
				made[k] = { part = part, place = CFrame.new(offset) }
			end
			row[level] = made
		end)
	end
	return row[level] or nil
end

local function form(kind: string, meshes: any): any
	local f = { parts = {}, places = {}, snow = nil :: BasePart? }
	for k, m in meshes do
		local p = m.part:Clone()
		p.CFrame = HIDDEN
		p.Parent = folder
		f.parts[k], f.places[k] = p, m.place
		if p.Material == M.Snow then
			f.snow = p
		end
	end
	return f
end

-- A vehicle that is plain boxes until its meshes are made. `forms` holds what it has been seen as, by level.
local function vehicle(kind: string, color: Color3, variant: number): any
	local boxes = car(kind, color)
	for _, p in boxes.parts do
		if p.Material == M.Snow then
			boxes.snow = p
		end
	end
	return { kind = kind, variant = variant, boxes = boxes, forms = {}, level = -1, form = boxes, parts = boxes.parts, places = boxes.places }
end

local set: (c: any, cf: CFrame) -> ()

-- Shows a vehicle in as much detail as its distance asks for.
local function fit(c: any, d: number)
	local item = if Gfx.q.meshes then Alps.item(c.kind) else nil
	local level, want = -1, c.boxes
	if item then
		for k = Foliage.step(d, c.level, item.reach, Gfx.q.near, Gfx.q.far), #item.reach - 1 do
			local f = c.forms[k]
			if not f then
				local meshes = mold(c.kind, item, c.variant, k)
				f = if meshes then form(c.kind, meshes) else nil
				c.forms[k] = f
			end
			if f then -- until the right level is made, a lighter one will do
				level, want = k, f
				break
			end
		end
	end
	if want ~= c.form then
		set(c, HIDDEN)
		c.form, c.level, c.parts, c.places = want, level, want.parts, want.places
	end
end

-- Snow on a roof melts on the way down.
local function whiten(c: any, y: number)
	local f = c.form
	local bare = 1 - math.round(math.clamp((y - 1060) / 120, 0, 1) * 8) / 8
	if f.snow and f.snow.Transparency ~= bare then
		f.snow.Transparency = bare
	end
end

local function scrap(c: any)
	for _, p in (c.boxes or c).parts do
		p:Destroy()
	end
	for _, f in c.forms or {} do
		for _, p in f.parts do
			p:Destroy()
		end
	end
end

---------------------------------------------------------------- lines

-- Where a line is `at` studs along, hanging as its cable does, and the way it runs there.
function Life.along(line: any, at: number): (Vector3, Vector3)
	at = math.clamp(at, 0, line.total)
	local k = 1
	while k < #line.points - 1 and at > line.long[k + 1] do
		k += 1
	end
	local a, b = line.points[k], line.points[k + 1]
	local t = (at - line.long[k]) / math.max(line.long[k + 1] - line.long[k], 1)
	return a:Lerp(b, t) - V(0, line.sag * 4 * t * (1 - t), 0), (b - a).Unit
end

local function listed(model: Instance, name: string): { any }
	local out = {}
	while model:GetAttribute(name .. #out + 1) do
		table.insert(out, model:GetAttribute(name .. #out + 1))
	end
	return out
end

local function measured(points: { Vector3 }): ({ number }, number)
	local long, total = { 0 }, 0
	for k = 2, #points do
		total += (points[k] - points[k - 1]).Magnitude
		long[k] = total
	end
	return long, total
end

local function level(v: Vector3): Vector3
	return V(v.X, 0, v.Z).Unit
end

-- One rope of a cable car, from the mouth of a station to that of the other.
local function rope(points: { Vector3 }, sags: { number }): any
	local long, total = measured(points)
	local ways = {}
	for k = 1, #points - 1 do
		ways[k] = level(points[k + 1] - points[k])
	end
	return { points = points, sags = sags, long = long, total = total, ways = ways, takes = total / FAST }
end

local function arrived(model: Instance)
	local points = listed(model, "P")
	local kind = model:GetAttribute("Kind") :: any
	if #points < 2 then
		return
	end
	local long, total = measured(points)
	local line: Line = {
		points = points, long = long, total = total, apart = model:GetAttribute("Apart") :: number, sag = (model:GetAttribute("Sag") or 0) :: number, kind = kind,
		cars = {}, mid = points[1]:Lerp(points[#points], 0.5), reach = total / 2, awake = false,
	}
	if kind == "KettleCabin" then
		local sags, back = listed(model, "Sag"), {}
		for k, s in sags do
			back[#sags + 1 - k] = s
		end
		local down, up = rope(points, sags), rope(listed(model, "Q"), back)
		local hall = model:GetAttribute("Hall") :: number
		local wheel = (up.points[#up.points] - points[1]).Magnitude / 2
		local slowing = hall / ((FAST + SLOW) / 2)
		local halt = slowing * 2 + math.pi * wheel / SLOW
		local count = math.clamp(math.floor(total * 2 / 230), 2, 40)
		line.round = { ropes = { down, up }, hall = hall, wheel = wheel, slowing = slowing, halt = halt, takes = down.takes + up.takes + halt * 2, count = count, idle = { {}, {} } }
	end
	lines[model] = line
end

local function gone(model: Instance)
	local line = lines[model]
	lines[model] = nil
	for _, c in line and line.cars or {} do
		scrap(c)
	end
	for _, list in line and line.round and line.round.idle or {} do
		for _, c in list do
			scrap(c)
		end
	end
end

-- Drops that run down a fall and the spray where it lands. The server's part is as wide and as tall as the fall.
local function wet(place: Instance)
	if not place:IsA("BasePart") then
		return
	end
	local wide, tall = place.Size.X, place.Size.Y
	local drops = Instance.new("ParticleEmitter")
	drops.Texture = "rbxasset://textures/particles/smoke_main.dds"
	drops.Size = NumberSequence.new(0.5 + wide * 0.03, 0.9 + wide * 0.08)
	drops.Squash = NumberSequence.new(2.4)
	drops.Orientation = Enum.ParticleOrientation.VelocityParallel
	drops.Color = ColorSequence.new(rgb(236, 243, 245))
	drops.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.2, 0.45), NumberSequenceKeypoint.new(1, 0.9) })
	drops.LightInfluence = 1
	drops.EmissionDirection = Enum.NormalId.Bottom
	drops.Speed = NumberRange.new(24, 34)
	drops.Acceleration = V(0, -18, 0)
	drops.Lifetime = NumberRange.new(0.5, 0.8)
	drops.Rate = math.clamp(tall * wide / 24, 10, 60)
	drops.Enabled = false
	drops.Parent = place

	local foot = Instance.new("Attachment")
	foot.Position = V(0, -tall / 2, 0)
	foot.Parent = place
	local mist = Instance.new("ParticleEmitter")
	mist.Texture = "rbxasset://textures/particles/smoke_main.dds"
	mist.Size = NumberSequence.new(wide * 0.3, wide * 1.1)
	mist.Color = ColorSequence.new(rgb(226, 234, 238))
	mist.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.25, 0.8), NumberSequenceKeypoint.new(1, 1) })
	mist.LightInfluence = 1
	mist.SpreadAngle = Vector2.new(70, 70)
	mist.Speed = NumberRange.new(2, 6)
	mist.Lifetime = NumberRange.new(1.8, 3.2)
	mist.Rotation = NumberRange.new(0, 360)
	mist.RotSpeed = NumberRange.new(-14, 14)
	mist.Rate = 7
	mist.Enabled = false
	mist.Parent = foot
	waters[place] = { drops, mist }
end

local moved: { BasePart }, places: { CFrame } = {}, {}
function set(c: any, cf: CFrame)
	for k, p in c.parts do
		table.insert(moved, p)
		table.insert(places, cf * c.places[k])
	end
end

-- Where a cabin is `t` seconds after it left the upper hall: the place on its rope, the way it
-- faces, and how free it is to swing.
local function aboard(round: any, t: number): (Vector3, Vector3, number)
	for _, r in round.ropes do
		if t < r.takes then
			local at, k = t * FAST, 1
			while at > r.long[k + 1] and k < #r.ways do
				k += 1
			end
			local a, b = r.points[k], r.points[k + 1]
			at -= r.long[k]
			local left = r.long[k + 1] - r.long[k] - at
			local f = at / (at + left)
			local way = r.ways[k]
			if at < EASE and k > 1 then
				way = r.ways[k - 1]:Lerp(way, 0.5 + at / EASE / 2).Unit
			elseif left < EASE and k < #r.ways then
				way = way:Lerp(r.ways[k + 1], 0.5 - left / EASE / 2).Unit
			end
			return a:Lerp(b, f) - V(0, r.sags[k] * 4 * f * (1 - f), 0), way, 1
		end
		t -= r.takes
		if t < round.halt then
			-- Into the hall slowing down, half round the wheel, and out again picking up speed.
			local mouth, way = r.points[#r.points], r.ways[#r.ways]
			local left = way:Cross(Vector3.yAxis) * -round.wheel
			local back = t > round.halt / 2
			local u = if back then round.halt - t else t
			if u < round.slowing then
				local d = FAST * u - (FAST - SLOW) / round.slowing * u * u / 2
				return mouth + way * d + (if back then left * 2 else Vector3.zero), if back then -way else way, 0
			end
			local turn = (t - round.slowing) * SLOW / round.wheel
			local c, s = math.cos(turn), math.sin(turn)
			return mouth + way * (round.hall + s * round.wheel) + left * (1 - c), (way * c + left.Unit * s).Unit, 0
		end
		t -= round.halt
	end
	return round.ropes[1].points[1], round.ropes[1].ways[1], 0
end

local glance = false -- whether this frame looks again at how much detail everything needs

local function show(c: any, cf: CFrame, eye: Vector3, fresh: boolean?)
	if glance or fresh then
		fit(c, (cf.Position - eye).Magnitude)
		whiten(c, cf.Y)
	end
	set(c, cf)
	Life.moving += 1
end

local function cablecar(line: Line, now: number, eye: Vector3)
	local round = line.round
	for k = 1, round.count do
		local p, way, free = aboard(round, (k / round.count * round.takes + now) % round.takes)
		local c = line.cars[k]
		if (p - eye).Magnitude < SIGHT then
			local fresh = not c
			if fresh then
				local variant = k % 2 + 1
				c = table.remove(round.idle[variant]) or vehicle("KettleCabin", LIVERY[variant], variant)
				line.cars[k] = c
			end
			show(c, CFrame.lookAt(p, p + way) * CFrame.Angles(math.sin(now * 0.9 + k * 2.1) * 0.02 * free, 0, math.sin(now * 1.1 + k) * 0.03 * free), eye, fresh)
		elseif c then
			set(c, HIDDEN)
			line.cars[k] = nil
			table.insert(round.idle[k % 2 + 1], c)
		end
	end
end

-- Down, a wait out of sight, and up again, the engine always on the downhill side.
local function train(line: Line, now: number, eye: Vector3)
	local fresh = #line.cars == 0
	if fresh then
		for k, v in TRAIN do
			line.cars[k] = vehicle(v[1], OXIDE, 1)
		end
	end
	local top = -BORE - TRAIN[1][3]
	local long = line.total + BORE * 2 + TRAIN[1][3] + TRAIN[#TRAIN][2] + TRAIN[#TRAIN][3]
	local pass = long / PACE
	local phase = now % ((pass + REST) * 2)
	local at = top + (if phase < pass + REST then math.min(phase, pass) else math.max(pass * 2 + REST - phase, 0)) * PACE
	local a = line.points[1]
	local way = (line.points[2] - a).Unit
	for k, c in line.cars do
		local s = at - TRAIN[k][2]
		if s < -BORE - TRAIN[k][3] or s > line.total + BORE + TRAIN[k][3] then
			set(c, HIDDEN)
		else
			local p = a + way * s
			show(c, CFrame.lookAt(p, p + way), eye, fresh)
		end
	end
end

local function run(line: Line, now: number, eye: Vector3)
	if line.kind == "KettleCabin" then
		return cablecar(line, now, eye)
	elseif line.kind == "KettleTrain" then
		return train(line, now, eye)
	end
	local count = math.clamp(math.floor(line.total * 2 / 230), 2, 40)
	local loop = line.total * 2
	local used = 0
	for k = 1, count do
		local s = (k / count * loop + now * 15) % loop
		local down = s > line.total
		local p, way = Life.along(line, if down then loop - s else s)
		p += way:Cross(Vector3.yAxis).Unit * (if down then -line.apart else line.apart)
		if (p - eye).Magnitude < SIGHT then
			used += 1
			if not line.cars[used] then
				line.cars[used] = car("Cabin", PAINT[used % #PAINT + 1])
			end
			local flat = V(way.X, 0, way.Z).Unit
			-- They swing a little, each in its own time.
			set(line.cars[used], CFrame.lookAt(p, p + flat) * CFrame.Angles(math.sin(now * 0.9 + k * 2.1) * 0.02, 0, math.sin(now * 1.1 + k) * 0.035))
			Life.moving += 1
		end
	end
	for k = used + 1, line.used or 0 do
		set(line.cars[k], HIDDEN)
	end
	line.used = used
end

---------------------------------------------------------------- people at the finish

local function dismiss()
	for _, f in crowd do
		f.dummy:destroy()
	end
	table.clear(crowd)
	Life.fans = 0
end

local function invite()
	local mine = course
	casting = true
	task.spawn(function()
		local rng = Random.new(course.finishS)
		for k = 1, if Gfx.level >= 3 then 10 else 6 do
			if course ~= mine or not mine then
				break
			end
			local side = if k % 2 == 0 then 1 else -1
			local s = mine.finishS - 34 + k * 6 + rng:NextNumber(-1.5, 1.5)
			local at = Track.point(mine.main, s, side * (Track.halfAt(mine.main, s) + 2.6), 0)
			-- They watch the road above them, where you come from.
			local to = Track.point(mine.main, s - 9, 0, 0).Position
			local ok, dummy = pcall(Dummy.new, Catalog.starter(900 + k * 37), {}, { fixed = 1, board = false, parent = folder })
			if not ok then
				warn("Slopeline crowd: " .. tostring(dummy))
				break
			end
			dummy:place(CFrame.lookAt(at.Position + V(0, 0.1, 0), V(to.X, at.Position.Y + 0.1, to.Z)))
			table.insert(crowd, { dummy = dummy, stance = if k % 4 == 3 then "show" else "cheer", owed = 0 })
			Life.fans = #crowd
			task.wait(0.05)
		end
		casting = false
		if course ~= mine then
			dismiss()
		end
	end)
end

function Life.load(id: string)
	dismiss()
	course = Courses.get(id)
end

function Life.unload()
	course = nil
	dismiss()
end

local half = 0
local function step(dt: number)
	local now = workspace:GetServerTimeNow()
	local eye = workspace.CurrentCamera.CFrame.Position
	glance = os.clock() > nextLook
	if glance then
		nextLook = os.clock() + 0.5
		for _, line in lines do
			local awake = (line.mid - eye).Magnitude < line.reach + SIGHT
			if line.awake and not awake then
				for _, c in line.cars do
					set(c, HIDDEN)
				end
			end
			line.awake = awake
		end
		for place, emitters in waters do
			local on = Gfx.level >= 2 and ((place :: BasePart).Position - eye).Magnitude < WET
			for _, e in emitters do
				e.Enabled = on
			end
		end
		if course then
			local d = (Track.point(course.main, course.finishS - 10).Position - eye).Magnitude
			if d < CLOSE and #crowd == 0 and not casting and Gfx.level >= 2 then
				invite()
			elseif #crowd > 0 and d > CLOSE * 1.6 and not casting then
				dismiss()
			end
		end
	end
	Life.moving = 0
	for _, line in lines do
		if line.awake then
			run(line, now, eye)
		end
	end
	if #moved > 0 then
		workspace:BulkMoveTo(moved, places, Enum.BulkMoveMode.FireCFrameChanged)
		table.clear(moved)
		table.clear(places)
	end
	-- Half of them a frame: at 30 times a second nobody sees the difference.
	half = 1 - half
	for k, f in crowd do
		f.owed += dt
		if k % 2 == half then
			f.dummy:pose(f.stance, 0, 0, f.owed)
			f.owed = 0
		end
	end
end

function Life.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelineLife"
	folder.Parent = workspace
	for _, model in CollectionService:GetTagged("Line") do
		arrived(model)
	end
	CollectionService:GetInstanceAddedSignal("Line"):Connect(arrived)
	CollectionService:GetInstanceRemovedSignal("Line"):Connect(gone)
	for _, place in CollectionService:GetTagged("Falls") do
		wet(place)
	end
	CollectionService:GetInstanceAddedSignal("Falls"):Connect(wet)
	CollectionService:GetInstanceRemovedSignal("Falls"):Connect(function(place)
		local made = waters[place]
		if made then
			made[1]:Destroy()
			made[2].Parent:Destroy() -- the attachment at the foot, and the mist in it
			waters[place] = nil
		end
	end)
	State.on("Graphics", dismiss)
	RunService.PreRender:Connect(step)
end

return Life
