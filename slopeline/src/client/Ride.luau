--!nonstrict
-- The rider under your control. Runs the shared ride model at a fixed rate,
-- places the character, and turns model events into feedback.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Board = require(Shared.Board)
local Config = require(Shared.Config)
local Courses = require(Shared.Courses)
local Net = require(Shared.Net)
local Physics = require(Shared.Physics)
local Track = require(Shared.Track)
local Tricks = require(Shared.Tricks)
local Input = require(script.Parent.Input)
local State = require(script.Parent.State)

local me = Players.LocalPlayer
local STEP = Config.Ride.Step

local Ride = {}
Ride.active = false
Ride.phase = "none" -- "grid" | "live" | "done"
Ride.st = nil :: any
Ride.board = CFrame.identity -- interpolated, for camera and effects
Ride.velocity = Vector3.zero
Ride.input = { steer = 0, push = false, brake = false, tuck = false, jump = false, trick = nil, grab = false, draft = false }
Ride.cooldown = 0 -- when the next manual reset is allowed
Ride.ghost = nil :: any
Ride.recording = nil :: any
Ride.won = 0 -- until when to celebrate, on the server's clock
Ride.celebrate = false -- the last run was won
Ride.top = 0 -- the fastest of this run, in studs a second
Ride.trace = {} :: { number } -- speed at equal steps down the course
Ride.Steps = 60

local before = CFrame.identity
local acc = 0
local recovering = false
local poseAt = 0
local lastPose = -1
local draftAt = 0
local recordAt = 0
local ghosts: { [string]: any } = {} -- best run of this visit, per course

local function parts(): (Model?, BasePart?, Humanoid?)
	local character = me.Character
	if not character then
		return nil, nil, nil
	end
	return character, character:FindFirstChild("HumanoidRootPart") :: BasePart?, character:FindFirstChildOfClass("Humanoid")
end

local function standing(root: BasePart, humanoid: Humanoid?): number
	return (if humanoid then humanoid.HipHeight else 2) + root.Size.Y / 2 + Board.DeckHeight
end

local function hold(on: boolean)
	local _, _, humanoid = parts()
	if humanoid then
		humanoid.PlatformStand = on
		humanoid.AutoRotate = not on
		if not on then
			humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
	end
end

function Ride.spin(): number
	local st = Ride.st
	local trick = st and st.trick
	if trick and trick.id == "Spin" then
		return math.pi * Track.smooth(trick.t / trick.dur)
	end
	return 0
end

local function snapshot(): CFrame
	-- A spin is drawn as extra yaw until it completes and becomes the real heading.
	return Physics.boardCFrame(Ride.st) * CFrame.Angles(0, -Ride.spin(), 0)
end

local function respawn(s: number, lat: number)
	local st = Ride.st
	Physics.place(st, s, lat)
	st.vel = st.path.T[st.i] * 34 -- a rolling start, so a fall costs seconds and not the race
	before = snapshot()
	Ride.board = before
	State.fire("Respawn")
end

local function recover(fell: boolean)
	if recovering or Ride.phase ~= "live" then
		return
	end
	recovering = true
	task.spawn(function()
		State.fire("Blink")
		for _ = 1, 6 do
			local ok, spot = State.ask("Recover", { fell = fell })
			if ok and Ride.st then
				respawn(spot.s, spot.lat)
				Ride.cooldown = workspace:GetServerTimeNow() + Config.Ride.ResetCooldown
				break
			end
			if not fell or Ride.phase ~= "live" then
				break
			end
			task.wait(0.35)
		end
		recovering = false
	end)
end

function Ride.reset()
	if Ride.phase == "live" and workspace:GetServerTimeNow() >= Ride.cooldown and Ride.st.mode ~= "bail" then
		recover(false)
	end
end

function Ride.start(run: any)
	local course = Courses.get(run.course)
	Ride.st = Physics.new(course, course.startS, run.lat)
	Ride.phase = "grid"
	Ride.active = true
	Ride.cooldown = 0
	acc, recovering = 0, false
	lastPose = -1
	Ride.top, Ride.trace, Ride.celebrate = 0, {}, false
	before = snapshot()
	Ride.board = before
	Ride.velocity = Vector3.zero
	Ride.ghost = if run.mode == "Time" and State.setting("ghost") then ghosts[run.course] else nil
	Ride.recording = if run.mode == "Time" then { course = run.course, times = {}, frames = {}, steers = {}, stances = {} } else nil
	recordAt = 0
	hold(true)
end

-- `ms` is the server's time for the run, when it finished. `won` puts their arms up.
function Ride.finish(ms: number?, won: boolean?)
	Ride.celebrate = won == true
	Ride.won = if won then workspace:GetServerTimeNow() + 7 else 0
	if Ride.phase == "live" then
		Ride.phase = "done"
	end
	local rec = Ride.recording
	Ride.recording = nil
	if rec and ms then
		local old = ghosts[rec.course]
		if not old or ms < old.ms then
			rec.ms = ms
			ghosts[rec.course] = rec
		end
	end
end

function Ride.stop()
	local _, root = parts()
	if root and Ride.active then
		root.AssemblyLinearVelocity = Vector3.zero -- or it carries on across the summit
	end
	Ride.active = false
	Ride.phase = "none"
	Ride.st = nil
	Ride.recording = nil
	Input.enabled = false
	hold(false)
end

function Ride.moveTo(spot: any)
	if Ride.st then
		respawn(spot.s, spot.lat)
	end
end

local function claim(ids: { string }, air: number, clean: boolean)
	task.spawn(function()
		local ok, result = State.ask("Trick", { ids = ids, clean = clean })
		if ok then
			State.fire("TrickScore", ids, result)
		end
	end)
end

local function drain(st: any)
	for _, e in st.events do
		if e.kind == "land" and (#e.tricks > 0 or e.air >= Tricks.OllieAir) and Ride.phase == "live" then
			claim(e.tricks, e.air, e.quality == "clean")
		elseif e.kind == "recover" then
			if Ride.phase == "done" then
				respawn(st.s, 0)
			else
				recover(true)
			end
		end
		State.fire("Ride", e.kind, e)
	end
	table.clear(st.events)
end

local function drafting(st: any): boolean
	if st.vel.Magnitude < 50 then
		return false
	end
	for _, player in Players:GetPlayers() do
		local root = player ~= me and player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root and (player.Character :: Model):GetAttribute("Riding") then
			local rel = Ride.board:PointToObjectSpace(root.Position)
			if rel.Z < -6 and rel.Z > -40 and math.abs(rel.X) < 4.5 then
				return true
			end
		end
	end
	return false
end

local STATES = { roll = 0, push = 1, tuck = 2, brake = 3, air = 4, bail = 5, idle = 6, cheer = 7 }
local TRICKS = { Kickflip = 1, Shove = 2, Grab = 3, Spin = 4 }

function Ride.stance(): string
	local st, input = Ride.st, Ride.input
	if st.mode == "bail" then
		return "bail"
	elseif st.mode == "air" then
		return "air"
	elseif Ride.phase == "grid" then
		return "idle"
	elseif Ride.phase == "done" then
		return if workspace:GetServerTimeNow() < Ride.won then "cheer" elseif st.vel.Magnitude < 3 then "idle" else "brake"
	elseif input.brake then
		return "brake"
	elseif input.tuck then
		return "tuck"
	elseif input.push and st.vel.Magnitude < Config.Ride.PushFadeSpeed - 4 then
		return "push"
	end
	return "roll"
end

local function sendPose(st: any, t: number)
	if t < poseAt then
		return
	end
	local steer = math.clamp(math.round((st.steer + 1) * 10), 0, 20)
	local trick = if st.trick then TRICKS[st.trick.id] else 0
	local pose = steer + 21 * STATES[Ride.stance()] + 168 * trick
	-- Repeated now and then even if unchanged: these packets can be lost.
	if pose ~= lastPose or t > poseAt + 0.4 then
		poseAt, lastPose = t + 0.1, pose
		Net.Pose:FireServer(pose)
	end
end

local function record(t: number)
	local rec = Ride.recording
	if rec and t >= recordAt then
		recordAt = t + 0.1
		table.insert(rec.times, t)
		table.insert(rec.frames, Ride.board)
		table.insert(rec.steers, math.floor(Ride.st.steer * 20 + 0.5) / 20)
		table.insert(rec.stances, Ride.stance())
	end
end

-- For the graph on the results.
local function measure(st: any)
	local v = st.vel.Magnitude
	Ride.top = math.max(Ride.top, v)
	local course = st.course
	local k = math.floor((st.s - course.startS) / (course.finishS - course.startS) * Ride.Steps) + 1
	if k >= 1 and k <= Ride.Steps then
		-- Steps passed over in one frame, or by a shortcut, take the speed on the far side.
		for n = #Ride.trace + 1, k do
			Ride.trace[n] = v
		end
		Ride.trace[k] = (Ride.trace[k] + v) / 2
	end
end

-- Where the ghost is `t` seconds into the run.
function Ride.ghostAt(t: number): CFrame?
	local g = Ride.ghost
	if not g or #g.times < 2 or t > g.times[#g.times] then
		return nil
	end
	local k = math.clamp(math.floor(t / 0.1) + 1, 1, #g.times - 1)
	while k > 1 and g.times[k] > t do
		k -= 1
	end
	while k < #g.times - 1 and g.times[k + 1] < t do
		k += 1
	end
	local x = math.clamp((t - g.times[k]) / (g.times[k + 1] - g.times[k]), 0, 1)
	Ride.ghostAtFrame = k
	return g.frames[k]:Lerp(g.frames[k + 1], x)
end

-- How the ghost stood at that moment.
function Ride.ghostPose(): (number, string)
	local g, k = Ride.ghost, Ride.ghostAtFrame or 1
	local stance = g.stances[k] or "roll"
	return g.steers[k] or 0, if stance == "bail" then "roll" else stance
end

local function frame(dt: number)
	local st = Ride.st
	if not Ride.active or not st then
		return
	end
	local clock = workspace:GetServerTimeNow()
	local input = Ride.input
	if Ride.phase == "grid" then
		Input.enabled = false
		if clock >= State.run.startAt then
			Ride.phase = "live"
			Input.enabled = true
			State.fire("Go")
		end
	end
	Input.read(input)
	if Ride.phase == "done" then
		input.steer, input.push, input.tuck, input.brake = 0, false, false, true
		-- Hold a sensible line through the run-out.
		input.steer = math.clamp(-st.lat * 0.05, -0.5, 0.5)
	end
	if clock > draftAt then
		draftAt = clock + 0.15
		input.draft = Ride.phase == "live" and drafting(st)
	end

	if Ride.phase ~= "grid" then
		acc = math.min(acc + dt, Config.Ride.MaxCatchUp)
		local first = true
		while acc >= STEP do
			before = snapshot()
			Physics.step(st, input, STEP, clock)
			if first then
				first = false
				input.jump, input.trick = false, nil
			end
			acc -= STEP
		end
		if #st.events > 0 then
			drain(st)
		end
		-- The finish area is short. Nobody rides off the end of the world.
		local last = st.course.length - 90
		if st.s > last then
			st.vel *= math.exp(-6 * dt)
		end
	end
	Ride.velocity = st.vel
	local shown = before:Lerp(snapshot(), math.clamp(acc / STEP, 0, 1))
	Ride.board = shown

	local character, root, humanoid = parts()
	if character and root and character:GetAttribute("Riding") then
		if humanoid and not humanoid.PlatformStand then
			hold(true)
		end
		root.CFrame = shown * CFrame.new(0, standing(root, humanoid), 0) * CFrame.Angles(0, -math.pi / 2, 0)
		root.AssemblyLinearVelocity = st.vel
		root.AssemblyAngularVelocity = Vector3.zero
	end
	if Ride.phase == "live" then
		record(clock - State.run.startAt)
		measure(st)
	end
	sendPose(st, clock)
end

function Ride.init()
	RunService:BindToRenderStep("SlopelineRide", Enum.RenderPriority.Input.Value + 10, frame)
	State.on("Reset", Ride.reset)
end

Ride.Tricks = Tricks

return Ride
