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
local Dummy = require(script.Parent.Dummy)
local Gfx = require(script.Parent.Gfx)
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
	Train = {
		{ V(7, 6.4, 34), CFrame.new(0, 5, 0), nil, M.SmoothPlastic },
		{ V(7.2, 2.4, 31), CFrame.new(0, 6, 0), rgb(255, 226, 164), M.Neon },
		{ V(7.3, 0.5, 34.2), CFrame.new(0, 3.2, 0), rgb(236, 232, 222), M.SmoothPlastic },
		{ V(6.4, 1, 33), CFrame.new(0, 8.6, 0), rgb(150, 156, 162), M.Metal },
		{ V(5.6, 1.6, 30), CFrame.new(0, 1.2, 0), INK, M.Metal },
	},
}
local GAP = 36 -- between the middles of two carriages

type Line = { points: { Vector3 }, long: { number }, total: number, apart: number, sag: number, kind: string, cars: { any }, mid: Vector3, reach: number, awake: boolean }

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

local function arrived(model: Instance)
	local points = {}
	while model:GetAttribute("P" .. #points + 1) do
		table.insert(points, model:GetAttribute("P" .. #points + 1))
	end
	local kind = model:GetAttribute("Kind") :: any
	if #points < 2 or not BUILD[kind] then
		return
	end
	local long, total = { 0 }, 0
	for k = 2, #points do
		total += (points[k] - points[k - 1]).Magnitude
		long[k] = total
	end
	lines[model] = {
		points = points, long = long, total = total, apart = model:GetAttribute("Apart") :: number, sag = model:GetAttribute("Sag") :: number, kind = kind,
		cars = {}, mid = points[1]:Lerp(points[#points], 0.5), reach = total / 2, awake = false,
	}
end

local function gone(model: Instance)
	local line = lines[model]
	lines[model] = nil
	for _, c in line and line.cars or {} do
		for _, p in c.parts do
			p:Destroy()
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
local function set(c: any, cf: CFrame)
	for k, p in c.parts do
		table.insert(moved, p)
		table.insert(places, cf * c.places[k])
	end
end

local function run(line: Line, now: number, eye: Vector3)
	if line.kind == "Train" then
		if #line.cars == 0 then
			for k = 1, 4 do
				line.cars[k] = car("Train", rgb(172, 46, 42))
			end
		end
		-- Over one way, a wait out of sight, and back again.
		local long = line.total + GAP * 4
		local pass = long / 34
		local phase = now % ((pass + 9) * 2)
		local back = phase > pass + 9
		local at = (phase - (if back then pass + 9 else 0)) * 34
		for k, c in line.cars do
			local s = at - (k - 0.5) * GAP
			if s < 12 or s > line.total - 12 then
				set(c, HIDDEN)
			else
				local p, way = Life.along(line, if back then line.total - s else s)
				set(c, CFrame.lookAt(p, p + way))
				Life.moving += 1
			end
		end
		return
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
	for k = used + 1, #line.cars do
		set(line.cars[k], HIDDEN)
	end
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
			table.insert(crowd, { dummy = dummy, stance = if k % 4 == 3 then "show" else "cheer" })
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

local function step(dt: number)
	local now = workspace:GetServerTimeNow()
	local eye = workspace.CurrentCamera.CFrame.Position
	if os.clock() > nextLook then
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
	for _, f in crowd do
		f.dummy:pose(f.stance, 0, 0, dt)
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
		waters[place] = nil
	end)
	State.on("Graphics", dismiss)
	RunService.PreRender:Connect(step)
end

return Life
