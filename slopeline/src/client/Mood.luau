--!strict
-- Light, air and weather for each place. Local, so riders on different
-- courses each get their own sky.

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Weather = require(Shared:WaitForChild("Weather"))
local Gfx = require(script.Parent.Gfx)
local State = require(script.Parent.State)
local Wind = require(script.Parent.Wind)

local Mood = {}
local rgb = Color3.fromRGB

-- Each place in clear weather. `Weather` moves it through the day and through storms.
local LOOKS: { [string]: any } = {
	Hub = {
		latitude = 24, brightness = 2.9, ambient = rgb(70, 80, 98), outdoor = rgb(120, 134, 160), exposure = 0.05,
		air = { density = 0.15, offset = 0.05, color = rgb(196, 214, 236), decay = rgb(124, 156, 200), glare = 0.2, haze = 0.7 },
		contrast = 0.08, saturation = 0.04, bloom = 0.35, rays = 0.06, water = rgb(70, 140, 170), cloud = rgb(255, 255, 255),
	},
	Alpine = {
		latitude = 30, brightness = 3, ambient = rgb(68, 78, 98), outdoor = rgb(120, 136, 166), exposure = 0.05,
		air = { density = 0.17, offset = 0.05, color = rgb(208, 224, 242), decay = rgb(138, 170, 210), glare = 0.25, haze = 0.8 },
		contrast = 0.08, saturation = 0.04, bloom = 0.35, rays = 0.07, water = rgb(70, 140, 170), cloud = rgb(255, 255, 255),
	},
	Coastal = {
		latitude = 18, brightness = 3, ambient = rgb(78, 74, 76), outdoor = rgb(132, 126, 126), exposure = 0.1,
		air = { density = 0.26, offset = 0.05, color = rgb(238, 222, 202), decay = rgb(222, 158, 120), glare = 0.45, haze = 1.7 },
		contrast = 0.08, saturation = 0.05, bloom = 0.42, rays = 0.13, water = rgb(22, 96, 116), cloud = rgb(255, 238, 220),
	},
	Neon = {
		latitude = 20, brightness = 1.4, ambient = rgb(84, 78, 116), outdoor = rgb(96, 90, 134), exposure = 0.4,
		air = { density = 0.31, offset = 0, color = rgb(108, 78, 170), decay = rgb(38, 24, 78), glare = 0, haze = 1.9 },
		contrast = 0.1, saturation = 0.08, bloom = 0.85, rays = 0, water = rgb(40, 40, 90), cloud = rgb(120, 96, 168),
	},
}
local STORM, GREY = rgb(150, 158, 168), rgb(120, 126, 136)
local WARM = rgb(255, 150, 72)
local DUSK = rgb(236, 142, 118)
local ROSE = rgb(244, 196, 172)

local air: Atmosphere, grade: ColorCorrectionEffect, bloom: BloomEffect, blur: BlurEffect
local rays: SunRaysEffect, focus: DepthOfFieldEffect
local clouds: Clouds? = nil
local weather: Part
local flakes: ParticleEmitter, drops: ParticleEmitter, mist: ParticleEmitter
local streaks: ParticleEmitter

local place = "Hub"
Mood.sky = Weather.at("Hub", 0)

-- The weather the player picked for this run, or for the village. Nil is the live one.
local function picked(): string?
	if place == "Hub" then
		return State.setting("weather")
	end
	return if State.run then State.run.weather else nil
end

Mood.covered = false -- the camera is under a roof: no rain, and eyes open wider
Mood.eye = 0 -- 0 in the open, 1 once used to the dark

local function ensure(class: string, name: string, parent: Instance?): any
	local home: Instance = parent or Lighting
	local found = home:FindFirstChild(name)
	if not found then
		found = Instance.new(class :: any) :: Instance
		found.Name = name
		found.Parent = home
	end
	return found
end

-- Everything that depends on the hour and the weather.
local function paint()
	local look, q, sky = LOOKS[place] or LOOKS.Hub, Gfx.q, Mood.sky
	local storm = math.max(sky.rain, sky.snow - 0.25)
	local fog = sky.fog or 0
	-- A full lid of cloud takes the sun with it. Fog lets a little more through.
	local lid = math.clamp((sky.cloud - 0.55) / 0.45, 0, 1)
	local calm = State.setting("reducedMotion")
	Lighting.ClockTime = sky.clock
	Lighting.GeographicLatitude = look.latitude

	-- The lower the sun, the more air its light crosses: it turns warm and weak, while the
	-- shade stays lit by the blue of the sky. This colours the sunlight, not the picture.
	local height = Lighting:GetSunDirection().Y
	local low = math.clamp(1 - height / 0.5, 0, 1) * math.clamp(height * 12, 0, 1) * (1 - sky.cloud * 0.6)
	Lighting.ColorShift_Top = Color3.new():Lerp(WARM, low * 0.7)
	Lighting.ColorShift_Bottom = Color3.new()
	Lighting.Brightness = look.brightness * (1 - math.max(storm * 0.55, lid * 0.5, fog * 0.42))
	Lighting.ShadowSoftness = math.min(0.12 + sky.cloud * 0.5 + fog * 0.3, 1)
	-- Without Realistic lighting there is less bounced light to go round, so more is given.
	local fill = if q.realistic then 1 else 1.4
	local function lit(c: Color3): Color3
		local grey = c:Lerp(GREY, math.max(storm * 0.4, lid * 0.45, fog * 0.45))
		return Color3.new(math.min(grey.R * fill, 1), math.min(grey.G * fill, 1), math.min(grey.B * fill, 1))
	end
	Lighting.Ambient, Lighting.OutdoorAmbient = lit(look.ambient), lit(look.outdoor)
	Lighting.EnvironmentDiffuseScale = if q.realistic then 1 else 0.4
	Lighting.EnvironmentSpecularScale = if q.realistic then 1 else 0.3
	Lighting.ExposureCompensation = look.exposure + Mood.eye * 0.45

	local a = look.air
	local grey = math.max(storm, lid * 0.8, fog)
	air.Density = math.min(a.density + storm * 0.34 + fog * 0.31 - (1 - sky.cloud) * 0.03, 0.56)
	air.Offset = a.offset * (1 - fog)
	air.Color = a.color:Lerp(STORM, grey * 0.6):Lerp(ROSE, low * 0.55)
	-- Toward a low sun the far air glows rose and gold; the near air and the snow stay clean.
	air.Decay = a.decay:Lerp(GREY, grey * 0.7):Lerp(DUSK, low * 0.8)
	air.Glare = a.glare * (1 - grey) + low * 0.35
	air.Haze = a.haze + storm * 1.6 + fog * 2.2 + low * 0.5

	grade.Contrast, grade.Saturation = look.contrast, look.saturation - grey * 0.1 + low * 0.03
	bloom.Intensity, bloom.Size, bloom.Threshold = look.bloom * q.bloom, 22, 1.7
	rays.Enabled = q.rays > 0 and look.rays > 0
	rays.Intensity, rays.Spread = look.rays * q.rays * (1 - grey) * (1 + low * 0.8), 0.7
	focus.Enabled = q.focus > 0
	focus.FarIntensity, focus.NearIntensity = q.focus, 0
	focus.FocusDistance, focus.InFocusRadius = 30, 160

	if clouds then
		clouds.Enabled = q.clouds
		clouds.Cover = 0.45 + sky.cloud * 0.4
		clouds.Density = 0.25 + sky.cloud * 0.55
		clouds.Color = look.cloud:Lerp(GREY, math.max(storm * 0.7, lid * 0.45)):Lerp(DUSK, low * 0.35)
	end
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain then
		local blow = math.min(sky.wind.Magnitude / 22, 1)
		terrain.WaterColor = look.water:Lerp(GREY, storm * 0.35)
		terrain.WaterTransparency = 0.55 - storm * 0.25
		terrain.WaterReflectance = if q.realistic then 0.85 else 0.4
		terrain.WaterWaveSize = 0.12 + blow * 0.45
		terrain.WaterWaveSpeed = 8 + blow * 16
	end
	workspace.GlobalWind = sky.wind
	Wind.vector = if calm then sky.wind * 0.35 else sky.wind

	local share = q.particles * (if calm then 0.3 else 1) * (if Mood.covered then 0 else 1)
	flakes.Rate = sky.snow * (130 + sky.snow * 620) * share
	flakes.Size = NumberSequence.new(0.2 + sky.snow * 0.12)
	flakes.Acceleration = sky.wind * 0.8
	drops.Rate = sky.rain * 620 * share
	drops.Acceleration = sky.wind * 2
	-- Mist that takes the colour of the light around it, so lamps glow into it.
	-- In hard snow it is the powder the wind lifts off the road.
	mist.Rate = math.max(sky.rain * 7, (sky.snow - 0.5) * 16, fog * 6, if place == "Neon" then 3 else 0) * share
	mist.Acceleration = sky.wind * 0.5
end

-- Sets a place at once, for behind a curtain. After that the weather carries it along.
function Mood.set(name: string)
	place = name
	Mood.sky = Weather.at(place, workspace:GetServerTimeNow(), picked())
	Mood.eye = 0
	paint()
end

-- Under a gallery or in a tunnel?
local function roofed(): boolean
	local from = workspace.CurrentCamera.CFrame.Position
	local hit = workspace:Raycast(from, Vector3.yAxis * 40)
	return hit ~= nil and hit.Instance:HasTag("Wall")
end

-- Softens the world behind full-screen panels.
function Mood.blur(on: boolean)
	TweenService:Create(blur, TweenInfo.new(0.25), { Size = if on then 14 else 0 }):Play()
end

-- 0..1: how hard the air is rushing past.
function Mood.rush(x: number)
	streaks.Rate = if x > 0.6 and not State.setting("reducedMotion") then (x - 0.6) * 95 else 0
end

function Mood.init()
	air = ensure("Atmosphere", "SlopelineAir")
	grade = ensure("ColorCorrectionEffect", "SlopelineGrade")
	bloom = ensure("BloomEffect", "SlopelineBloom")
	blur = ensure("BlurEffect", "SlopelineBlur")
	blur.Size = 0
	rays = ensure("SunRaysEffect", "SlopelineRays")
	focus = ensure("DepthOfFieldEffect", "SlopelineFocus")
	ensure("ColorGradingEffect", "SlopelineTones").TonemapperPreset = Enum.TonemapperPreset.Default
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain then
		clouds = ensure("Clouds", "SlopelineClouds", terrain)
	end

	weather = Instance.new("Part")
	weather.Name = "Weather"
	weather.Size = Vector3.new(110, 1, 110)
	weather.Transparency = 1
	weather.Anchored = true
	weather.CanCollide, weather.CanQuery, weather.CanTouch = false, false, false
	weather.Parent = workspace

	flakes = Instance.new("ParticleEmitter")
	flakes.Texture = "rbxasset://textures/particles/smoke_main.dds"
	flakes.Size = NumberSequence.new(0.22)
	flakes.Color = ColorSequence.new(rgb(255, 255, 255))
	flakes.Transparency = NumberSequence.new(0.15)
	flakes.LightInfluence = 1
	flakes.EmissionDirection = Enum.NormalId.Bottom
	flakes.Speed = NumberRange.new(9, 16)
	flakes.Lifetime = NumberRange.new(4, 6)
	flakes.SpreadAngle = Vector2.new(24, 24)
	flakes.Rate = 0
	flakes.Parent = weather

	drops = Instance.new("ParticleEmitter")
	drops.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	drops.Size = NumberSequence.new(0.55)
	drops.Squash = NumberSequence.new(2.8)
	drops.Orientation = Enum.ParticleOrientation.VelocityParallel
	drops.Color = ColorSequence.new(rgb(206, 218, 232))
	drops.Transparency = NumberSequence.new(0.6)
	drops.LightInfluence = 1
	drops.EmissionDirection = Enum.NormalId.Bottom
	drops.Speed = NumberRange.new(95, 125)
	drops.Lifetime = NumberRange.new(0.5, 0.7)
	drops.SpreadAngle = Vector2.new(3, 3)
	drops.Rate = 0
	drops.Parent = weather

	local low = Instance.new("Part")
	low.Name = "Mist"
	low.Size = Vector3.new(130, 1, 130)
	low.Transparency = 1
	low.Anchored = true
	low.CanCollide, low.CanQuery, low.CanTouch = false, false, false
	low.Parent = workspace
	mist = Instance.new("ParticleEmitter")
	mist.Texture = "rbxasset://textures/particles/smoke_main.dds"
	mist.Size = NumberSequence.new(26, 40)
	mist.Color = ColorSequence.new(rgb(214, 220, 230))
	mist.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.4, 0.93), NumberSequenceKeypoint.new(1, 1) })
	mist.LightInfluence = 1
	mist.Speed = NumberRange.new(1, 3)
	mist.Lifetime = NumberRange.new(5, 8)
	mist.Rotation = NumberRange.new(0, 360)
	mist.RotSpeed = NumberRange.new(-8, 8)
	mist.Rate = 0
	mist.Parent = low

	local front = Instance.new("Part")
	front.Name = "Rush"
	front.Size = Vector3.new(46, 26, 1)
	front.Transparency = 1
	front.Anchored = true
	front.CanCollide, front.CanQuery, front.CanTouch = false, false, false
	front.Parent = workspace
	streaks = Instance.new("ParticleEmitter")
	streaks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	streaks.Size = NumberSequence.new(0.5)
	streaks.Squash = NumberSequence.new(2.6)
	streaks.Orientation = Enum.ParticleOrientation.VelocityParallel
	streaks.Color = ColorSequence.new(rgb(236, 244, 250))
	streaks.Transparency = NumberSequence.new(0.55)
	streaks.LightEmission = 0.6
	streaks.EmissionDirection = Enum.NormalId.Back
	streaks.Speed = NumberRange.new(150, 210)
	streaks.Lifetime = NumberRange.new(0.3, 0.45)
	streaks.Rate = 0
	streaks.Parent = front

	local next = 0
	RunService.PreRender:Connect(function(dt)
		local cf = workspace.CurrentCamera.CFrame
		low.CFrame = CFrame.new(cf.Position + cf.LookVector * 60 - Vector3.new(0, 6, 0))
		-- Eyes take a second or so to open under a roof, and less to close again.
		Mood.eye += ((if Mood.covered then 1 else 0) - Mood.eye) * math.min(dt * (if Mood.covered then 1.4 else 2.4), 1)
		if os.clock() > next then
			next = os.clock() + 0.1
			Mood.covered = roofed()
			Mood.sky = Weather.at(place, workspace:GetServerTimeNow(), picked())
			paint()
		end
		weather.CFrame = CFrame.new(cf.Position + cf.LookVector * 34 + Vector3.new(0, 34, 0))
		front.CFrame = cf * CFrame.new(0, 0, -62)
	end)
	State.on("Graphics", paint)
	Mood.set("Hub")
end

return Mood
