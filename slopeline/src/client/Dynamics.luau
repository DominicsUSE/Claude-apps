--!nonstrict
-- The parts of a course that move or vanish: bolts, obstacles, boost pads and
-- the time-trial ghost. Built on each client, because each rider has their own
-- bolts and the swaying obstacles are pure functions of server time.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Board = require(Shared.Board)
local Courses = require(Shared.Courses)
local Track = require(Shared.Track)
local Ride = require(script.Parent.Ride)
local State = require(script.Parent.State)

local Dynamics = {}

local V = Vector3.new
local rgb = Color3.fromRGB
local M = Enum.Material
local HI, INK, CHALK, CORAL = rgb(214, 242, 30), rgb(23, 25, 28), rgb(243, 241, 234), rgb(255, 107, 74)

local folder: Folder = nil :: any
local course: any = nil
local movers: { any } = {}
local solids: { [number]: any } = {}
local pool: { any } = {}
local bolts: { any } = {} -- sorted by s, each { def, taken }
local head = 1
local ghost: any = nil

local function part(parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): BasePart
	local p = Instance.new("Part")
	p.Size, p.CFrame, p.Color = size, cf, color
	p.Material = material or M.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.Anchored = true
	p.CanCollide, p.CanTouch, p.CanQuery = false, false, false
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2)
local CYL, BALL = Enum.PartType.Cylinder, Enum.PartType.Ball

-- Every obstacle is hazard-striped or brightly painted: readable at 150 km/h.
local BUILD: { [string]: (Model, CFrame) -> () } = {
	Cone = function(m, cf)
		part(m, V(2.6, 0.3, 2.6), cf * CFrame.new(0, 0.15, 0), INK)
		for k, w in { 1.9, 1.45, 1, 0.6 } do
			part(m, V(0.75, w, w), cf * CFrame.new(0, 0.6 + (k - 1) * 0.72, 0) * UPRIGHT, if k % 2 == 1 then CORAL else CHALK, nil, CYL)
		end
	end,
	Tyres = function(m, cf)
		for _, at in { V(-2, 0.7, 0), V(0, 0.7, 0), V(2, 0.7, 0), V(-1, 2, 0), V(1, 2, 0) } do
			part(m, V(1.2, 2.2, 2.2), cf * CFrame.new(at) * UPRIGHT, INK, M.Rubber, CYL)
			part(m, V(1.24, 1, 1), cf * CFrame.new(at) * UPRIGHT, if at.Y > 1 then CORAL else CHALK, nil, CYL)
		end
	end,
	Barrier = function(m, cf)
		for k = 0, 4 do
			part(m, V(2, 1.6, 0.4), cf * CFrame.new(-4 + k * 2, 2.7, 0), if k % 2 == 0 then CORAL else CHALK)
		end
		for _, x in { -4, 4 } do
			part(m, V(0.5, 3.6, 0.5), cf * CFrame.new(x, 1.8, 0.3), INK, M.Metal)
			part(m, V(0.5, 0.4, 3), cf * CFrame.new(x, 0.2, 0.3), INK, M.Metal)
			part(m, V(0.9, 0.9, 0.9), cf * CFrame.new(x, 4, 0.2), rgb(255, 190, 60), M.Neon, BALL)
		end
	end,
	Crates = function(m, cf)
		local wood, dark = rgb(196, 148, 92), rgb(140, 98, 58)
		for _, b in { { V(-1.5, 1.4, 0), 2.8, 6 }, { V(1.5, 1.4, 0.3), 2.8, -8 }, { V(0, 4.1, 0), 2.6, 14 } } do
			local at = cf * CFrame.new(b[1]) * CFrame.Angles(0, math.rad(b[3]), 0)
			part(m, V(b[2], b[2], b[2]), at, wood, M.WoodPlanks)
			part(m, V(b[2] + 0.1, 0.4, b[2] + 0.1), at * CFrame.new(0, b[2] / 2 - 0.2, 0), dark, M.Wood)
			part(m, V(b[2] + 0.1, 0.4, b[2] + 0.1), at * CFrame.new(0, -b[2] / 2 + 0.2, 0), dark, M.Wood)
		end
		part(m, V(1.6, 1.6, 0.1), cf * CFrame.new(0, 4.1, 1.4) * CFrame.Angles(0, math.rad(14), math.pi / 4), HI)
	end,
	Snowball = function(m, cf)
		part(m, V(8, 8, 8), cf * CFrame.new(0, 4, 0), rgb(236, 243, 250), M.Snow, BALL)
		part(m, V(2.2, 2.2, 2.2), cf * CFrame.new(1.8, 6.6, 2), rgb(120, 130, 142), M.Rock, BALL)
		part(m, V(1.6, 1.6, 1.6), cf * CFrame.new(-2.6, 3, 2.2), rgb(150, 110, 70), M.Wood, BALL)
	end,
	Buoy = function(m, cf)
		part(m, V(2.4, 6, 6), cf * CFrame.new(0, 1.2, 0) * UPRIGHT, CORAL, nil, CYL)
		part(m, V(1, 6.1, 6.1), cf * CFrame.new(0, 1.4, 0) * UPRIGHT, CHALK, nil, CYL)
		part(m, V(3.4, 2.4, 2.4), cf * CFrame.new(0, 4, 0) * UPRIGHT, CORAL, nil, CYL)
		part(m, V(1.3, 1.3, 1.3), cf * CFrame.new(0, 6.3, 0), rgb(255, 220, 90), M.Neon, BALL)
	end,
	Gate = function(m, cf)
		for k = 0, 7 do
			part(m, V(1.88, 1.4, 0.5), cf * CFrame.new(-6.6 + k * 1.88, 3.2, 0), if k % 2 == 0 then rgb(255, 80, 150) else rgb(30, 26, 50), M.Neon)
		end
		for _, x in { -7, 7 } do
			part(m, V(0.9, 5.6, 0.9), cf * CFrame.new(x, 2.8, 0), INK, M.Metal)
			part(m, V(1.1, 0.5, 1.1), cf * CFrame.new(x, 5.7, 0), rgb(90, 230, 255), M.Neon)
		end
	end,
	Van = function(m, cf)
		part(m, V(7.6, 6.2, 12), cf * CFrame.new(0, 4.6, 2.4), CHALK)
		part(m, V(7.6, 3.4, 5), cf * CFrame.new(0, 3.2, -6), CHALK)
		part(m, V(7, 2.2, 0.4), cf * CFrame.new(0, 6, -3.7) * CFrame.Angles(math.rad(24), 0, 0), rgb(60, 80, 96), M.Glass)
		part(m, V(7.7, 1, 12.1), cf * CFrame.new(0, 4, 2.4), CORAL)
		for _, x in { -3.2, 3.2 } do
			for _, z in { -5.4, 5.6 } do
				part(m, V(1.2, 2.4, 2.4), cf * CFrame.new(x, 1.2, z), INK, M.Rubber, CYL)
			end
			part(m, V(1, 0.7, 0.2), cf * CFrame.new(x * 0.8, 3, 8.5), rgb(255, 60, 60), M.Neon)
		end
	end,
}

local function pad(p: any)
	local mid = Track.point(p.path, (p.s0 + p.s1) / 2, p.lat, 0.12)
	part(folder, V(p.half * 2, 0.12, p.s1 - p.s0), mid, rgb(24, 42, 52), M.SmoothPlastic)
	for k = 0, 2 do
		for _, side in { -1, 1 } do
			local at = Track.point(p.path, p.s0 + 5 + k * 6, p.lat + side * 1.9, 0.2)
			part(folder, V(5, 0.1, 1.2), at * CFrame.Angles(0, side * -0.6, 0), rgb(92, 200, 242), M.Neon)
		end
	end
	for _, side in { -1, 1 } do
		part(folder, V(0.35, 0.4, p.s1 - p.s0), mid * CFrame.new(side * p.half, 0.15, 0), rgb(92, 200, 242), M.Neon)
	end
end

local function boltModel(): any
	-- A chunky hex nut, three crossed slabs and a dark bore.
	local m = Instance.new("Model")
	local slabs = {}
	for k = 0, 2 do
		slabs[k + 1] = part(m, V(1.3, 2.24, 0.8), CFrame.identity, HI, M.Neon)
	end
	slabs[4] = part(m, V(0.86, 0.95, 0.95), CFrame.identity, INK, nil, CYL)
	m.Parent = folder
	return { model = m, slabs = slabs, bolt = nil }
end

local HIDDEN = CFrame.new(0, 20000, 0) -- up, because Roblox destroys what falls too low
local TURNS = { CFrame.identity, CFrame.Angles(0, 0, math.rad(60)), CFrame.Angles(0, 0, math.rad(120)), CFrame.Angles(0, math.pi / 2, 0) }

local function placeBolt(item: any, cf: CFrame)
	for k, slab in item.slabs do
		slab.CFrame = cf * TURNS[k]
	end
end

local function clear()
	if folder then
		folder:ClearAllChildren()
	end
	table.clear(movers)
	table.clear(solids)
	table.clear(pool)
	table.clear(bolts)
	ghost = nil
	head = 1
end

function Dynamics.load(id: string)
	clear()
	course = Courses.get(id)
	for _, o in course.obstacles do
		local m = Instance.new("Model")
		m.Name = o.kind
		local home = Track.point(o.path, o.s, 0)
		local start = Track.point(o.path, o.s, Track.obstacleLat(o, 0))
		BUILD[o.kind](m, start)
		m.PrimaryPart = m:FindFirstChildWhichIsA("BasePart") :: BasePart?
		m.Parent = folder
		solids[o.id] = m
		if o.sway ~= 0 then
			local offsets = {}
			for _, p in m:GetChildren() do
				table.insert(offsets, { part = p, rel = start:ToObjectSpace((p :: BasePart).CFrame) })
			end
			table.insert(movers, { o = o, home = home, offsets = offsets, roll = o.kind == "Snowball" })
		end
	end
	for _, p in course.pads do
		pad(p)
	end
	for _, b in course.bolts do
		table.insert(bolts, { def = b, taken = false, cf = Track.point(b.path, b.s, b.lat, b.h) })
	end
	table.sort(bolts, function(a, b)
		return a.def.s < b.def.s
	end)
	for k = 1, 28 do
		pool[k] = boltModel()
		placeBolt(pool[k], HIDDEN)
	end
end

function Dynamics.unload()
	clear()
	course = nil
end

local function burst(at: CFrame)
	local ring = part(folder, V(0.3, 2, 2), at, HI, M.Neon, CYL)
	TweenService:Create(ring, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = V(0.1, 7, 7), Transparency = 1 }):Play()
	task.delay(0.3, function()
		ring:Destroy()
	end)
end

local function knock(o: any)
	local m = solids[o.id]
	if not m or not o.soft then
		return
	end
	solids[o.id] = nil
	local fling = Ride.velocity * 0.5 + V(0, 16, 0)
	for _, p in m:GetChildren() do
		local b = p :: BasePart
		local spin = CFrame.Angles(math.random() * 5, math.random() * 5, math.random() * 5)
		TweenService:Create(b, TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = (b.CFrame + fling * 0.7) * spin, Transparency = 1 }):Play()
	end
	task.delay(0.8, function()
		m:Destroy()
	end)
end

local function makeGhost()
	local m = Board.build({ Board = "Street", Deck = "Glacier" })
	m.Name = "Ghost"
	-- A simple rider in frosted glass: clearly not a person you can hit.
	local base = m.PrimaryPart :: BasePart
	for _, b in {
		{ V(0.9, 2.2, 0.9), CFrame.new(0, 2.2, -1.1) * CFrame.Angles(math.rad(-20), 0, 0) },
		{ V(0.9, 2.2, 0.9), CFrame.new(0, 2.2, 1.1) * CFrame.Angles(math.rad(20), 0, 0) },
		{ V(1.1, 2.2, 1.9), CFrame.new(0.1, 4.2, -0.2) * CFrame.Angles(0, 0, math.rad(-12)) },
		{ V(1.2, 1.2, 1.2), CFrame.new(0.3, 5.9, -0.4) },
		{ V(0.7, 0.7, 2.4), CFrame.new(0.2, 4.7, -1.9) },
		{ V(0.7, 0.7, 2.4), CFrame.new(0.2, 4.5, 1.6) },
	} do
		local p = part(m, b[1], CFrame.identity, rgb(92, 200, 242))
		local w = Instance.new("Weld")
		w.Part0, w.Part1, w.C0 = base, p, b[2]
		w.Parent = p
		p.Anchored = false
	end
	for _, p in m:GetChildren() do
		if p:IsA("BasePart") and p ~= base then
			p.Color, p.Material, p.Transparency = rgb(92, 200, 242), M.ForceField, 0.35
			p.CastShadow = false
		end
	end
	base.Anchored = true
	m.Parent = folder
	return m
end

local function step()
	if not course then
		return
	end
	local clock = workspace:GetServerTimeNow()
	local st = if Ride.active then Ride.st else nil
	local at = if st then st.s else 0
	for _, m in movers do
		if math.abs(m.o.s - at) < 1400 then
			local lat = Track.obstacleLat(m.o, clock)
			local cf = m.home * CFrame.new(lat, 0, 0)
			if m.roll then
				cf = cf * CFrame.new(0, 4, 0) * CFrame.Angles(0, 0, -lat / 4) * CFrame.new(0, -4, 0)
			end
			for _, piece in m.offsets do
				piece.part.CFrame = cf * piece.rel
			end
		end
	end

	-- A fixed pool walks down the course ahead of the rider.
	while head <= #bolts and bolts[head].def.s < at - 24 do
		head += 1
	end
	if head > 1 and bolts[head - 1].def.s >= at - 24 then
		head = 1 -- put back up the hill after a fall
	end
	local turn = CFrame.Angles(0, clock * 2.6, 0)
	local slot = 1
	for k = head, #bolts do
		local b = bolts[k]
		if slot > #pool or b.def.s > at + 620 then
			break
		end
		if not b.taken then
			if st and st.path == b.def.path and math.abs(b.def.s - at) < 5 and math.abs(b.def.lat - st.lat) < 4.4 and math.abs(b.def.h - 2.6 - st.height) < 6.5 and Ride.phase == "live" then
				b.taken = true
				burst(b.cf)
				State.fire("Pickup")
			else
				placeBolt(pool[slot], b.cf * turn)
				slot += 1
			end
		end
	end
	for k = slot, #pool do
		placeBolt(pool[k], HIDDEN)
	end

	if Ride.ghost and Ride.phase == "live" then
		local cf = Ride.ghostAt(clock - State.run.startAt)
		if cf then
			ghost = ghost or makeGhost()
			ghost.PrimaryPart.CFrame = cf
		elseif ghost then
			ghost:Destroy()
			ghost = nil
			Ride.ghost = nil
		end
	end
end

function Dynamics.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelineLocal"
	folder.Parent = workspace
	RunService.PreRender:Connect(step)
	State.on("Ride", function(kind, e)
		if kind == "knock" then
			knock(e.obstacle)
		end
	end)
end

return Dynamics
