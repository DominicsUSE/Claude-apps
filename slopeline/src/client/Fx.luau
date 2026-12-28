--!strict
-- Dust, sparks and spray under the wheels.

local RunService = game:GetService("RunService")

local Ride = require(script.Parent.Ride)
local State = require(script.Parent.State)
local CameraRig = require(script.Parent.CameraRig)
local Mood = require(script.Parent.Mood)
local Config = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config)

local Fx = {}
local rgb = Color3.fromRGB
local host: Part
local dust: ParticleEmitter, sparks: ParticleEmitter, jet: ParticleEmitter

local DUST = {
	Alpine = rgb(244, 248, 252),
	Coastal = rgb(226, 204, 164),
	Neon = rgb(150, 130, 200),
}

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

local function step()
	local st = Ride.st
	if not Ride.active or not st then
		dust.Rate, jet.Rate = 0, 0
		Mood.rush(0)
		return
	end
	host.CFrame = Ride.board * CFrame.new(0, 0.3, 1.4)
	local speed = st.vel.Magnitude
	local ground = st.mode == "ride"
	local slide = Ride.input.brake or math.abs(st.steer) > 0.8
	dust.Rate = if ground and speed > 34 then (if slide then 70 else speed * 0.12) else 0
	dust.Color = ColorSequence.new(DUST[st.course.id] or DUST.Alpine)
	jet.Rate = if st.boost > 0 then 90 else 0
	Mood.rush(speed / Config.Ride.MaxSpeed)
end

function Fx.init()
	host = Instance.new("Part")
	host.Name = "WheelFx"
	host.Size = Vector3.new(1.4, 0.2, 0.6)
	host.Transparency = 1
	host.Anchored = true
	host.CanCollide, host.CanQuery, host.CanTouch = false, false, false
	host.Parent = workspace
	dust = emitter("smoke_main.dds", {
		Size = NumberSequence.new(0.7, 3.4),
		Transparency = NumberSequence.new(0.55, 1),
		Lifetime = NumberRange.new(0.35, 0.7),
		Speed = NumberRange.new(4, 9),
		SpreadAngle = Vector2.new(35, 20),
		EmissionDirection = Enum.NormalId.Back,
		Rotation = NumberRange.new(0, 360),
	})
	sparks = emitter("sparkles_main.dds", {
		Size = NumberSequence.new(0.5, 0),
		Color = ColorSequence.new(rgb(255, 214, 120), rgb(255, 107, 74)),
		LightEmission = 1,
		Lifetime = NumberRange.new(0.2, 0.45),
		Speed = NumberRange.new(16, 34),
		SpreadAngle = Vector2.new(60, 60),
		Acceleration = Vector3.new(0, -60, 0),
	})
	jet = emitter("sparkles_main.dds", {
		Size = NumberSequence.new(1.3, 0),
		Color = ColorSequence.new(rgb(92, 200, 242)),
		LightEmission = 1,
		Lifetime = NumberRange.new(0.25, 0.4),
		Speed = NumberRange.new(2, 6),
		EmissionDirection = Enum.NormalId.Back,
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
