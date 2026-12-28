--!strict
-- Light, air and weather for each place. Local, so riders on different
-- courses each get their own sky.

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local State = require(script.Parent.State)

local Mood = {}
local rgb = Color3.fromRGB

local LOOKS: { [string]: any } = {
	Hub = {
		clock = 9.4, latitude = 24, brightness = 2.7, ambient = rgb(108, 118, 138), outdoor = rgb(138, 150, 172), exposure = 0.05,
		air = { Density = 0.27, Offset = 0.1, Color = rgb(206, 222, 240), Decay = rgb(140, 168, 206), Glare = 0.2, Haze = 1.2 },
		grade = { Contrast = 0.09, Saturation = 0.1, TintColor = rgb(255, 250, 244) },
		bloom = 0.35, snow = 18, water = rgb(70, 140, 170),
	},
	Alpine = {
		clock = 10.2, latitude = 30, brightness = 2.8, ambient = rgb(104, 116, 138), outdoor = rgb(140, 154, 178), exposure = 0.05,
		air = { Density = 0.25, Offset = 0.1, Color = rgb(208, 224, 242), Decay = rgb(138, 170, 210), Glare = 0.25, Haze = 1.1 },
		grade = { Contrast = 0.1, Saturation = 0.12, TintColor = rgb(250, 252, 255) },
		bloom = 0.35, snow = 42, water = rgb(70, 140, 170),
	},
	Coastal = {
		clock = 16.6, latitude = 18, brightness = 2.7, ambient = rgb(126, 114, 104), outdoor = rgb(164, 146, 126), exposure = 0.08,
		air = { Density = 0.24, Offset = 0.05, Color = rgb(255, 226, 190), Decay = rgb(226, 156, 116), Glare = 0.4, Haze = 1.5 },
		grade = { Contrast = 0.08, Saturation = 0.18, TintColor = rgb(255, 246, 234) },
		bloom = 0.45, snow = 0, water = rgb(38, 150, 170),
	},
	Neon = {
		clock = 0.4, latitude = 20, brightness = 1.6, ambient = rgb(108, 98, 146), outdoor = rgb(120, 108, 164), exposure = 0.45,
		air = { Density = 0.3, Offset = 0, Color = rgb(108, 78, 170), Decay = rgb(38, 24, 78), Glare = 0, Haze = 1.8 },
		grade = { Contrast = 0.12, Saturation = 0.2, TintColor = rgb(246, 240, 255) },
		bloom = 0.95, snow = 0, water = rgb(40, 40, 90),
	},
}

local air: Atmosphere, grade: ColorCorrectionEffect, bloom: BloomEffect, blur: BlurEffect
local weather: Part
local flakes: ParticleEmitter
local streaks: ParticleEmitter

local function ensure(class: string, name: string): any
	local found = Lighting:FindFirstChild(name)
	if not found then
		found = Instance.new(class :: any) :: Instance
		found.Name = name
		found.Parent = Lighting
	end
	return found
end

function Mood.set(place: string)
	local look = LOOKS[place] or LOOKS.Hub
	Lighting.ClockTime = look.clock
	Lighting.GeographicLatitude = look.latitude
	Lighting.Brightness = look.brightness
	Lighting.Ambient = look.ambient
	Lighting.OutdoorAmbient = look.outdoor
	Lighting.ExposureCompensation = look.exposure
	for k, v in look.air do
		(air :: any)[k] = v
	end
	for k, v in look.grade do
		(grade :: any)[k] = v
	end
	bloom.Intensity, bloom.Size, bloom.Threshold = look.bloom, 20, 1.6
	flakes.Rate = if State.setting("reducedMotion") then look.snow * 0.3 else look.snow
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain then
		terrain.WaterColor = look.water
	end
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
	flakes.LightEmission = 0.4
	flakes.EmissionDirection = Enum.NormalId.Bottom
	flakes.Speed = NumberRange.new(9, 16)
	flakes.Lifetime = NumberRange.new(4, 6)
	flakes.SpreadAngle = Vector2.new(24, 24)
	flakes.Rate = 0
	flakes.Parent = weather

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

	RunService.PreRender:Connect(function()
		local cf = workspace.CurrentCamera.CFrame
		weather.CFrame = CFrame.new(cf.Position + cf.LookVector * 34 + Vector3.new(0, 34, 0))
		front.CFrame = cf * CFrame.new(0, 0, -62)
	end)
	Mood.set("Hub")
end

return Mood
