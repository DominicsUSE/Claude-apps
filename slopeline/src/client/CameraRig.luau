--!strict
-- The chase camera in three lengths, the walk along the grid before a race, the turn round a
-- winner, and the hand-over to the menu's own camera.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Track = require(Shared.Track)
local Ride = require(script.Parent.Ride)
local Showroom = require(script.Parent.Showroom)
local State = require(script.Parent.State)

local Rig = {}
Rig.watching = nil :: Player?

-- How far back and up from the rider, how much further at full speed, and the angle.
local MODES: { [number]: any } = {
	[0] = { name = "Chase", back = 12.5, more = 3.5, up = 6.4, fov = 70 },
	[1] = { name = "Close", back = 8.8, more = 2.6, up = 4.1, fov = 74 },
	[2] = { name = "Wide", back = 17.5, more = 4.5, up = 8.8, fov = 68 },
}
local camera = workspace.CurrentCamera
local dir = Vector3.new(0, 0, -1)
local focus = Vector3.zero
local fov = 70
local shake = 0
local kick = 0
local snap = true
local air, dip, sink = 0, 0, 0
local length = table.clone(MODES[0])
local doneAt = 0
Rig.near = nil :: number? -- the rider the walk along the grid is passing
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

function Rig.mode(): string
	return MODES[State.setting("camera") or 0].name
end

function Rig.cycle(): string
	State.set("camera", ((State.setting("camera") or 0) + 1) % 3)
	return Rig.mode()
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
	local pick = MODES[State.setting("camera") or 0]
	for _, key in { "back", "more", "up", "fov" } do
		length[key] += (pick[key] - length[key]) * (1 - math.exp(-5 * dt))
	end
	-- Off the ground the view opens and tips down to the landing, and landing presses it into
	-- its springs.
	local st = Ride.st
	local mine = st ~= nil and Ride.active and Rig.watching == nil
	local up = if mine and st.mode == "air" and st.airTime > 0.12 and not calm then 1 else 0
	air += (up - air) * (1 - math.exp(-(if up > air then 3 else 6) * dt))
	sink += (-dip * 120 - sink * 15) * math.min(dt, 0.05)
	dip = math.clamp(dip + sink * math.min(dt, 0.05), -1.6, 1)
	local eye = focus - dir * (length.back + length.more * x + 2.6 * air) + Vector3.new(0, length.up - 0.8 * x + 0.9 * air + dip, 0)
	eye = clear(focus + Vector3.new(0, 4.5, 0), eye)
	local look = focus + dir * 20 + Vector3.new(0, 2.2 - 2.4 * air + dip * 0.6, 0)
	local cf = CFrame.lookAt(eye, look)
	if not calm then
		if mine then
			cf *= CFrame.Angles(0, 0, -st.steer * 0.045 * x)
		end
		local rough = math.max(x - 0.78, 0) * 0.5 * (if State.setting("shake") then 1 else 0)
		shake = math.max(shake - dt * 2.6, 0)
		local a = shake * shake * 0.05 + rough * 0.012
		local t = os.clock() * 34
		cf *= CFrame.Angles(math.noise(t, 1.5) * a, math.noise(t, 7.5) * a, math.noise(t, 13.5) * a * 1.4)
	end
	kick = math.max(kick - dt * 9, 0)
	local target = length.fov
	if State.setting("speedFov") and not calm then
		target += 24 * x ^ 1.5 + kick
	end
	fov += (target - fov) * (1 - math.exp(-6 * dt))
	camera.CFrame = cf
	camera.FieldOfView = fov
end

-- Walks along the front of the grid, looking back up it at every rider in turn, then comes
-- round to settle behind your own board as the beats begin.
local function grid(left: number)
	local calm = State.setting("reducedMotion")
	local board = Ride.board
	local close = board * CFrame.new(0, 6.4, 12.5)
	local x = if calm then 1 else Track.smooth(1 - (left - 1.2) / 3.2)
	local riders = State.run.riders
	local wideEye, wideAim = (board * CFrame.new(17, 13, -15)).Position, (board * CFrame.new(0, 2.4, 0)).Position
	Rig.near = nil
	if #riders > 1 and not calm then
		local low, high = math.huge, -math.huge
		for _, r in riders do
			low, high = math.min(low, r.lat or 0), math.max(high, r.lat or 0)
		end
		local u = Track.smooth(1 - (left - 4.2) / Config.Race.IntroSeconds)
		local lat = low - 3 + (high - low + 6) * u - Ride.st.lat
		wideEye = (board * CFrame.new(lat + 4, 3.6, -9.5)).Position
		wideAim = (board * CFrame.new(lat - 0.6, 3.4, 0)).Position
		local best = math.huge
		for _, r in riders do
			local d = math.abs((r.lat or 0) - Ride.st.lat - lat)
			if d < best and left > 4.2 then
				best, Rig.near = d, r.id
			end
		end
	end
	local eye = wideEye:Lerp(close.Position, x)
	if #riders > 1 then
		-- Round the end of the row and over the top, never through a rider.
		eye += board.RightVector * (math.sin(x * math.pi) * 9) + Vector3.new(0, math.sin(x * math.pi) * 3.5, 0)
	end
	local aim = wideAim:Lerp((board * CFrame.new(0, 2.4, -20)).Position, x * x)
	camera.CFrame = CFrame.lookAt(eye, aim)
	camera.FieldOfView = 52 + 18 * x
	fov, snap = 70, true
	length = table.clone(MODES[State.setting("camera") or 0])
	doneAt = 0
end

-- After the line. A winner gets the camera low and close in front of them; everybody else a
-- slow turn round. Only this player's own camera moves, so nobody else's race is touched.
local function finished(t: number)
	if doneAt == 0 then
		doneAt = t
	end
	local calm = State.setting("reducedMotion")
	local since = t - doneAt
	local won = Ride.celebrate
	local round = if calm then 1 else Track.smooth(since / 2.2)
	local ahead = Ride.board.LookVector
	local heading = math.atan2(ahead.X, ahead.Z)
	-- Behind them is pi, straight ahead is 0.
	local side = if won then 0.35 else 0.9
	local a = heading + math.pi + (side - math.pi) * round + (if calm then 0 else math.max(since - 2.2, 0) * (if won then 0.07 else 0.1))
	local far, high = 15 + (if won then 11.5 - 15 else 0) * round, 5.6 + (if won then 1.9 - 5.6 else -1) * round
	local p = Ride.board.Position + Vector3.new(0, if won then 3.6 else 2.8, 0)
	local eye = p + Vector3.new(math.sin(a) * far, high - (if won then 1.4 else 0), math.cos(a) * far)
	local fov = 70 + ((if won then 50 else 58) - 70) * round
	-- The winner's plate stands on the left, so the winner stands on the right.
	local view = camera.ViewportSize
	local aside = if won then math.atan(0.5 * view.X / math.max(view.Y, 1) * math.tan(math.rad(fov / 2))) * round else 0
	camera.CFrame = CFrame.lookAt(clear(p, eye), p) * CFrame.Angles(0, aside, 0)
	camera.FieldOfView = fov
	snap = true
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
			grid(State.run.startAt - workspace:GetServerTimeNow())
		elseif Ride.phase == "done" and scene ~= "watch" then
			finished(t)
		else
			local s = math.min(st.s + 26 + st.vel.Magnitude * 0.22, st.path.i1 * Track.DS - 8)
			local ahead = Track.point(st.path, s).Position - Ride.board.Position
			chase(Ride.board, Ride.velocity, if ahead.Magnitude > 1 then ahead.Unit else st.path.T[st.i], dt)
		end
	else
		camera.CFrame, camera.FieldOfView = Showroom.camera(dt)
	end
end

function Rig.init()
	RunService:BindToRenderStep("SlopelineCamera", Enum.RenderPriority.Camera.Value + 1, step)
	State.on("Ride", function(kind, e)
		if kind == "land" and not State.setting("reducedMotion") then
			sink -= math.clamp((e.air or 0) * 9, 2, 13)
		end
	end)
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
