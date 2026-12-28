--!strict
-- Chase camera, summit flyover for the menu, and the finish orbit.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Track = require(Shared.Track)
local Ride = require(script.Parent.Ride)
local State = require(script.Parent.State)

local Rig = {}
Rig.watching = nil :: Player?

local HUB = Vector3.new(0, 1800, 9400) -- matches Hub.Centre on the server
local camera = workspace.CurrentCamera
local dir = Vector3.new(0, 0, -1)
local focus = Vector3.zero
local fov = 70
local shake = 0
local kick = 0
local snap = true
local gridAt = 0
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude

function Rig.punch(amount: number)
	if State.setting("shake") and not State.setting("reducedMotion") then
		shake = math.max(shake, amount)
	end
end

function Rig.kick(amount: number)
	kick = math.max(kick, amount)
end

function Rig.snap()
	snap = true
end

local function ignore()
	local list = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(list, player.Character)
		end
	end
	local own = workspace:FindFirstChild("SlopelineLocal")
	if own then
		table.insert(list, own)
	end
	params.FilterDescendantsInstances = list
end

-- Pull in front of anything solid between the rider and the lens.
local function clear(from: Vector3, to: Vector3): Vector3
	local hit = workspace:Raycast(from, to - from, params)
	if hit then
		return from + (hit.Position - from) * 0.88
	end
	return to
end

local function chase(at: CFrame, velocity: Vector3, ahead: Vector3, dt: number)
	local speed = velocity.Magnitude
	local calm = State.setting("reducedMotion")
	local want = if speed > 6 then velocity.Unit else at.LookVector
	want = (want * 0.6 + ahead * 0.4)
	want = Vector3.new(want.X, want.Y * 0.75, want.Z).Unit
	if snap then
		dir, focus, snap = want, at.Position, false
	end
	dir = dir:Lerp(want, 1 - math.exp(-5.5 * dt)).Unit
	-- Heights ease, so jumps read as height and rough road does not rattle the view.
	local p = at.Position
	focus = Vector3.new(p.X, focus.Y + (p.Y - focus.Y) * (1 - math.exp(-16 * dt)), p.Z)
	if math.abs(focus.Y - p.Y) > 14 then
		focus = p
	end
	local x = math.clamp(speed / Config.Ride.MaxSpeed, 0, 1)
	local eye = focus - dir * (12.5 + 3.5 * x) + Vector3.new(0, 6.4 - 0.8 * x, 0)
	eye = clear(focus + Vector3.new(0, 4.5, 0), eye)
	local look = focus + dir * 20 + Vector3.new(0, 2.2, 0)
	local cf = CFrame.lookAt(eye, look)
	if not calm then
		local st = Ride.st
		if st and Ride.active then
			cf *= CFrame.Angles(0, 0, -st.steer * 0.045 * x)
		end
		local rough = math.max(x - 0.78, 0) * 0.5 * (if State.setting("shake") then 1 else 0)
		shake = math.max(shake - dt * 2.6, 0)
		local a = shake * shake * 0.05 + rough * 0.012
		local t = os.clock() * 34
		cf *= CFrame.Angles(math.noise(t, 1.5) * a, math.noise(t, 7.5) * a, math.noise(t, 13.5) * a * 1.4)
	end
	kick = math.max(kick - dt * 9, 0)
	local target = 70
	if State.setting("speedFov") and not calm then
		target += 24 * x ^ 1.5 + kick
	end
	fov += (target - fov) * (1 - math.exp(-6 * dt))
	camera.CFrame = cf
	camera.FieldOfView = fov
end

local function menu(t: number)
	local calm = State.setting("reducedMotion")
	local a = if calm then 0 else math.sin(t * 0.09) * 0.045
	local from = HUB + CFrame.Angles(0, a, 0):VectorToWorldSpace(Vector3.new(17, 12.5 + math.sin(t * 0.11) * (if calm then 0 else 0.8), 56))
	camera.CFrame = CFrame.lookAt(from, HUB + Vector3.new(-30, 7, -70))
	camera.FieldOfView = 58
end

local function step(dt: number)
	camera = workspace.CurrentCamera
	local scene = State.scene
	local t = os.clock()
	if scene == "walk" or scene == "loading" then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	local watched = Rig.watching
	if watched and scene == "watch" then
		local character = watched.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			local v = root.AssemblyLinearVelocity
			local flat = if v.Magnitude > 4 then v.Unit else -root.CFrame.RightVector
			chase(CFrame.lookAlong(root.Position - Vector3.new(0, 3.5, 0), flat), v, flat, dt)
		end
	elseif Ride.active and Ride.st and (scene == "ride" or scene == "results" or scene == "watch") then
		local st = Ride.st
		if Ride.phase == "grid" then
			-- Drops in from beside the gate and settles behind the board.
			local left = State.run.startAt - workspace:GetServerTimeNow()
			local x = if State.setting("reducedMotion") then 1 else Track.smooth(1 - (left - 1.2) / 3.2)
			local close = Ride.board * CFrame.new(0, 6.4, 12.5)
			local wide = Ride.board * CFrame.new(17, 13, -15)
			local eye = wide.Position:Lerp(close.Position, x)
			local aim = (Ride.board * CFrame.new(0, 2.4, -20 * x)).Position
			camera.CFrame = CFrame.lookAt(eye, aim)
			camera.FieldOfView = 70
			fov, snap = 70, true
			gridAt = t
		elseif scene == "results" and Ride.phase == "done" then
			local a = if State.setting("reducedMotion") then 0.6 else 0.6 + (t - gridAt) * 0.09
			local p = Ride.board.Position + Vector3.new(0, 2.6, 0)
			local eye = p + Vector3.new(math.cos(a) * 15, 4.5, math.sin(a) * 15)
			camera.CFrame = CFrame.lookAt(clear(p, eye), p)
			camera.FieldOfView = 58
			snap = true
		else
			local s = math.min(st.s + 26 + st.vel.Magnitude * 0.22, st.path.i1 * Track.DS - 8)
			local ahead = Track.point(st.path, s).Position - Ride.board.Position
			chase(Ride.board, Ride.velocity, if ahead.Magnitude > 1 then ahead.Unit else st.path.T[st.i], dt)
		end
	else
		menu(t)
	end
end

function Rig.init()
	RunService:BindToRenderStep("SlopelineCamera", Enum.RenderPriority.Camera.Value + 1, step)
	State.on("Scene", function(scene)
		snap = true
		ignore()
		if scene == "walk" then
			camera.CameraType = Enum.CameraType.Custom
			camera.FieldOfView = 70
			local character = Players.LocalPlayer.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if humanoid then
				camera.CameraSubject = humanoid
			end
		end
	end)
	task.spawn(function()
		while true do
			ignore()
			task.wait(2)
		end
	end)
end

return Rig
