--!strict
-- Dust, sparks and spray under the wheels, and what the air carries along the alpine course.

local RunService = game:GetService("RunService")

local Ride = require(script.Parent.Ride)
local State = require(script.Parent.State)
local CameraRig = require(script.Parent.CameraRig)
local Mood = require(script.Parent.Mood)
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Track = require(Shared.Track)

local Fx = {}
local rgb = Color3.fromRGB
local host: Part
local dust: ParticleEmitter, sparks: ParticleEmitter, jet: ParticleEmitter

local DUST = {
	Alpine = rgb(244, 248, 252),
	Coastal = rgb(226, 204, 164),
	Neon = rgb(150, 130, 200),
}

-- What drifts through the air, and between which distances down the course (it thins out over
-- the last 100 studs either way). `sun` needs sunshine, `wind` grows with the wind. Each fills a
-- box over the road: `high` studs tall, `per` specks alive for every 1000 square studs of it.
type Drift = { stretches: { { number } }, sun: boolean?, wind: boolean?, high: number, per: number, life: number, box: Part, emitter: ParticleEmitter }
local drifts: { Drift } = {}
local nextLook = 0
local SPRING = rgb(188, 178, 162)

-- From one value to another over a speck's life. (The tests' copy of Roblox reads the short form
-- with two numbers as one value, so the pictures would show it wrong.)
local function line(from: number, to: number): NumberSequence
	return NumberSequence.new({ NumberSequenceKeypoint.new(0, from), NumberSequenceKeypoint.new(1, to) })
end

-- How the wheel dust fades: over the pale alpine road it must stay a haze, not white balls.
local THICK, THIN = line(0.55, 1), NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.8), NumberSequenceKeypoint.new(0.4, 0.9), NumberSequenceKeypoint.new(1, 1) })
local soft = false
local dusted = 0 -- how far down the course the dust was last coloured

local function emitter(texture: string, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = "rbxasset://textures/particles/" .. texture
	e.Enabled = true
	e.Rate = 0
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = host
	return e
end

local function share(drift: Drift, s: number): number
	local most = 0
	for _, x in drift.stretches do
		most = math.max(most, math.clamp(math.min(s - x[1], x[2] - s) / 100, 0, 1) * x[3])
	end
	return most
end

-- Lays the box over the road the rider reaches while a speck lives, and fills it.
local function air(st: any)
	local s, speed = st.s, st.vel.Magnitude
	local course = st.course
	local alpine = course.id == "Alpine"
	local long = 50 + speed * 1.6
	local at = math.min(s + 12 + long / 2, course.length - 1)
	for _, drift in drifts do
		local much = if alpine then share(drift, s) * Mood.share else 0
		if much > 0 then
			if drift.sun then
				much *= Mood.shine
			end
			if drift.wind then
				much *= math.clamp(Mood.sky.wind.Magnitude / 12, 0.4, 2) * (1 + Mood.sky.snow * 2)
			end
			if math.abs(drift.box.Size.Z - long) > 8 then
				drift.box.Size = Vector3.new(80, drift.high, long)
			end
			drift.box.CFrame = Track.point(course.main, at, 0, drift.high / 2)
		end
		drift.emitter.Rate = much * drift.per * long * 0.08 / drift.life
	end
end

local function step()
	local st = Ride.st
	if not Ride.active or not st then
		dust.Rate, jet.Rate = 0, 0
		for _, drift in drifts do
			drift.emitter.Rate = 0
		end
		Mood.speed = 0
		Mood.rush(0)
		return
	end
	host.CFrame = Ride.board * CFrame.new(0, 0.3, 1.4)
	local speed = st.vel.Magnitude
	local ground = st.mode == "ride"
	local slide = Ride.input.brake or math.abs(st.steer) > 0.8
	local alpine = st.course.id == "Alpine"
	-- A clean pass road gives off nothing while the board rolls: only wheels that slide throw something up.
	dust.Rate = if not ground or speed < 34 then 0 elseif slide then (if alpine then 40 else 70) elseif alpine then 0 else speed * 0.12
	local powder: Color3 = DUST[st.course.id] or DUST.Alpine
	-- Snow at the top, plain road dust once the road is dry.
	if alpine ~= soft or math.abs(st.s - dusted) > 50 then
		dusted = st.s
		dust.Color = ColorSequence.new(if alpine then powder:Lerp(SPRING, math.clamp((st.s - 4500) / 2500, 0, 1)) else powder)
	end
	if alpine ~= soft then
		soft = alpine
		dust.Transparency = if alpine then THIN else THICK
		-- By daylight the boost's glow is a row of blue balls at full size.
		jet.Size = line(if alpine then 0.6 else 1.3, 0)
		jet.Transparency = if alpine then line(0.4, 1) else NumberSequence.new(0)
	end
	jet.Rate = if st.boost > 0 then 90 else 0
	Mood.rush(speed / Config.Ride.MaxSpeed)
	Mood.s, Mood.speed = st.s, speed
	if os.clock() > nextLook then
		nextLook = os.clock() + 0.1
		air(st)
	end
end

local function unseen(name: string, size: Vector3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Transparency = 1
	p.Anchored = true
	p.CanCollide, p.CanQuery, p.CanTouch = false, false, false
	p.Parent = workspace
	return p
end

local function drift(kind: Drift, props: { [string]: any })
	kind.box = unseen("Drift", Vector3.new(80, kind.high, 60))
	kind.emitter = emitter("smoke_main.dds", props)
	kind.emitter.Lifetime = NumberRange.new(kind.life * 0.7, kind.life * 1.3)
	kind.emitter.LightInfluence, kind.emitter.WindAffectsDrag = 1, true
	kind.emitter.Parent = kind.box
	table.insert(drifts, kind)
end

-- Fades in and out, so that nothing pops up in front of the rider.
local function faint(least: number): NumberSequence
	return NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, least), NumberSequenceKeypoint.new(0.7, least), NumberSequenceKeypoint.new(1, 1) })
end

function Fx.init()
	host = unseen("WheelFx", Vector3.new(1.4, 0.2, 0.6))
	dust = emitter("smoke_main.dds", {
		Size = line(0.7, 3.4),
		Transparency = THICK,
		Lifetime = NumberRange.new(0.35, 0.7),
		Speed = NumberRange.new(4, 9),
		SpreadAngle = Vector2.new(35, 20),
		EmissionDirection = Enum.NormalId.Back,
		Rotation = NumberRange.new(0, 360),
	})
	sparks = emitter("sparkles_main.dds", {
		Size = line(0.5, 0),
		Color = ColorSequence.new(rgb(255, 214, 120), rgb(255, 107, 74)),
		LightEmission = 1,
		Lifetime = NumberRange.new(0.2, 0.45),
		Speed = NumberRange.new(16, 34),
		SpreadAngle = Vector2.new(60, 60),
		Acceleration = Vector3.new(0, -60, 0),
	})
	jet = emitter("sparkles_main.dds", {
		Size = line(1.3, 0),
		Color = ColorSequence.new(rgb(92, 200, 242)),
		LightEmission = 1,
		Lifetime = NumberRange.new(0.25, 0.4),
		Speed = NumberRange.new(2, 6),
		EmissionDirection = Enum.NormalId.Back,
	})
	-- Loose snow the wind drags low over the road: long thin veils, not flakes.
	drift({ stretches = { { -200, 520, 1 }, { 640, 1560, 0.45 }, { 2240, 3150, 0.3 }, { 3200, 4180, 0.9 } }, wind = true, high = 1.6, per = 7, life = 1.3 } :: any, {
		Size = line(2.2, 5),
		Squash = NumberSequence.new(1.5),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Color = ColorSequence.new(rgb(240, 244, 248)),
		Transparency = faint(0.91),
		Speed = NumberRange.new(1, 4),
		Drag = 3,
	})
	-- Dust and small insects in the sun over the meadows, thinner down in the village.
	drift({ stretches = { { 6620, 7580, 1 }, { 7700, 8400, 0.4 }, { 8450, 9800, 0.5 } }, sun = true, high = 13, per = 9, life = 2.4 } :: any, {
		Size = NumberSequence.new(0.07),
		Color = ColorSequence.new(rgb(250, 238, 206)),
		Transparency = faint(0.45),
		Speed = NumberRange.new(0.5, 2.5),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 0.6,
	})
	-- Larch needles, and lower down the scales of the opening beech buds.
	drift({ stretches = { { 2300, 3150, 1 }, { 7600, 8400, 0.7 } }, wind = true, high = 18, per = 3, life = 2.6 } :: any, {
		Size = NumberSequence.new(0.2),
		Squash = NumberSequence.new(1.1),
		Color = ColorSequence.new(rgb(150, 122, 74)),
		Transparency = faint(0.05),
		Speed = NumberRange.new(1, 3),
		SpreadAngle = Vector2.new(180, 180),
		Acceleration = Vector3.new(0, -3, 0),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-120, 120),
		Drag = 1,
	})
	RunService.PreRender:Connect(step)
	State.on("Ride", function(kind, e)
		if kind == "land" then
			dust:Emit(math.floor(math.clamp(e.air * 14, 4, 22)))
			CameraRig.punch(math.clamp(e.air * 0.5, 0.15, 0.8))
		elseif kind == "scrape" then
			sparks:Emit(math.floor(math.clamp(e.force * 0.6, 4, 24)))
			CameraRig.punch(math.clamp(e.force / 60, 0.15, 0.7))
		elseif kind == "knock" then
			sparks:Emit(10)
			CameraRig.punch(0.6)
		elseif kind == "bail" then
			dust:Emit(28)
			CameraRig.punch(1)
		elseif kind == "boost" then
			CameraRig.kick(9)
		end
	end)
end

return Fx
