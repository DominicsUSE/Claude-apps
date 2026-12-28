--!nonstrict
-- Poses every rider on this screen from a handful of numbers, by driving the
-- R15 joints directly. No animation assets, so nothing to load or go missing.
--
-- The rider stands side-on, so in root space: -X is the nose of the board,
-- -Z is where the chest points, and the left foot leads.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Track = require(Shared.Track)
local Ride = require(script.Parent.Ride)

local Poser = {}
local me = Players.LocalPlayer

local STATE_NAMES = { [0] = "roll", "push", "tuck", "brake", "air", "bail", "idle" }
local TRICK_NAMES = { "Kickflip", "Shove", "Grab", "Spin" }
local TRICK_TIME = { Kickflip = 0.46, Shove = 0.42, Grab = 0.34, Spin = 0.58 }

-- crouch: knee bend. yaw/head: turn toward the nose. pitch: chest over the board.
-- arms: how far out, sweep: how far back, elbow: bend.
local STANCES: { [string]: { [string]: number } } = {
	idle = { crouch = 10, yaw = 34, head = 46, pitch = -4, nose = 0, arms = 16, sweep = 0, elbow = 12, feet = 1.45 },
	roll = { crouch = 28, yaw = 36, head = 44, pitch = -12, nose = 3, arms = 34, sweep = -6, elbow = 24, feet = 1.5 },
	push = { crouch = 44, yaw = 62, head = 24, pitch = -20, nose = 8, arms = 30, sweep = 10, elbow = 34, feet = 1.4 },
	tuck = { crouch = 64, yaw = 52, head = 36, pitch = -52, nose = 10, arms = 8, sweep = -62, elbow = 14, feet = 1.35 },
	brake = { crouch = 42, yaw = 14, head = 56, pitch = -6, nose = -12, arms = 62, sweep = 0, elbow = 16, feet = 1.6 },
	air = { crouch = 50, yaw = 30, head = 46, pitch = -16, nose = 0, arms = 74, sweep = 4, elbow = 26, feet = 1.45 },
	bail = { crouch = 34, yaw = 0, head = 0, pitch = 14, nose = 0, arms = 104, sweep = 30, elbow = 48, feet = 0.7 },
}
local FIELDS = { "crouch", "yaw", "head", "pitch", "nose", "arms", "sweep", "elbow", "feet" }

local NAMES = { "Root", "Waist", "Neck", "LeftShoulder", "RightShoulder", "LeftElbow", "RightElbow", "LeftHip", "RightHip", "LeftKnee", "RightKnee", "LeftAnkle", "RightAnkle" }

local rigs: { [Player]: any } = {}

local function build(player: Player, character: Model): any?
	local rig: any = { character = character, joints = {}, v = {}, steer = 0, fall = 0, push = 0, trick = nil, trickAt = 0, spin = 0, wheels = {} }
	for _, d in character:GetDescendants() do
		if (d:IsA("Motor6D") or d:IsA("AnimationConstraint")) and table.find(NAMES, d.Name) then
			rig.joints[d.Name] = d
		end
	end
	for _, name in NAMES do
		if not rig.joints[name] then
			return nil
		end
	end
	local j = rig.joints
	-- Leg length from the joints themselves, so every body scale plants its feet.
	local function offsets(joint: any): (number, number)
		if joint:IsA("Motor6D") then
			return joint.C0.Position.Y, joint.C1.Position.Y
		end
		local a, b = joint.Attachment0, joint.Attachment1
		return if a then a.Position.Y else -0.4, if b then b.Position.Y else 0.4
	end
	local _, hip = offsets(j.LeftHip)
	local kneeA, kneeB = offsets(j.LeftKnee)
	local ankle = offsets(j.LeftAnkle)
	rig.leg = math.max(hip - kneeA + kneeB - ankle, 0.8)
	for k, value in STANCES.idle do
		rig.v[k] = value
	end
	local board = character:FindFirstChild("Board")
	if not board then
		return nil
	end
	local root = board:FindFirstChild("Root")
	rig.mount = root and root:FindFirstChild("Mount")
	rig.trail = root and root:FindFirstChildOfClass("Trail")
	if rig.mount then
		rig.mountC0 = rig.mount.C0
	end
	for _, part in board:GetChildren() do
		if part.Name == "Wheel" or part.Name == "Hub" then
			local weld = part:FindFirstChildOfClass("Weld")
			if weld then
				table.insert(rig.wheels, { weld = weld, c0 = weld.C0 })
			end
			rig.radius = part:GetAttribute("Radius") or rig.radius or 0.45
		end
	end
	local animate = character:FindFirstChild("Animate")
	if animate and animate:IsA("LocalScript") and player == me then
		animate.Enabled = false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	if animator then
		for _, playing in animator:GetPlayingAnimationTracks() do
			playing:Stop(0)
		end
	end
	return rig
end

local function release(player: Player)
	local rig = rigs[player]
	rigs[player] = nil
	if rig and rig.character.Parent then
		for _, joint in rig.joints do
			joint.Transform = CFrame.identity
		end
		local animate = rig.character:FindFirstChild("Animate")
		if animate and animate:IsA("LocalScript") and player == me then
			animate.Enabled = true
		end
	end
end

local rad, sin, cos = math.rad, math.sin, math.cos
local A = CFrame.Angles

local function pose(rig: any, stance: string, steer: number, trick: string?, trickX: number, speed: number, dt: number, t: number)
	local v, target = rig.v, STANCES[stance] or STANCES.roll
	local rate = 1 - math.exp(-(if stance == "bail" then 16 else 11) * dt)
	for _, k in FIELDS do
		v[k] += (target[k] - v[k]) * rate
	end
	rig.steer += (steer - rig.steer) * (1 - math.exp(-9 * dt))
	local s = rig.steer
	rig.fall += ((if stance == "bail" then 1 else 0) - rig.fall) * (1 - math.exp(-7 * dt))
	local pushing = stance == "push"
	rig.push = if pushing then rig.push + dt * 1.5 else 0

	local j = rig.joints
	local crouch = v.crouch + math.abs(s) * 8
	if trick == "Grab" then
		crouch = 74
	elseif trick then
		-- Knees up at the top of the flip, down again to catch it.
		crouch = 34 + 40 * sin(math.pi * trickX)
	end
	local breathe = if stance == "idle" then sin(t * 2.1) * 1.6 else sin(t * 9) * math.clamp(speed / 150, 0, 1) * 0.8
	local th = rad(crouch + breathe)

	local reach = rig.leg * cos(th)
	local spread = math.clamp((v.feet - 0.5) / math.max(reach, 0.2), 0, 0.82)
	local ph = math.asin(spread)
	local drop = rig.leg - reach * cos(ph)
	if trick and trick ~= "Grab" then
		drop -= 0.7 * sin(math.pi * trickX)
	end

	local lean = -s * rad(7) -- weight over the inside edge
	local fall = rig.fall
	j.Root.Transform = CFrame.new(0, -drop - fall * 0.9, 0) * A(fall * rad(-74) + lean, 0, fall * rad(24))
	j.LeftHip.Transform = A(-lean, 0, 0) * A(0, 0, -ph) * A(th, 0, 0)
	j.LeftKnee.Transform = A(-2 * th, 0, 0)
	j.LeftAnkle.Transform = A(th, 0, 0) * A(0, 0, ph)
	if pushing then
		-- Back foot leaves the deck, reaches forward, drags through and returns.
		local p = rig.push % 1
		local swing = if p < 0.4 then Track.smooth(p / 0.4) else 1 - Track.smooth((p - 0.4) / 0.6)
		local lift = if p < 0.4 then sin(p / 0.4 * math.pi) else 0
		j.RightHip.Transform = A(-lean, 0, 0) * A(rad(26 + lift * 24), 0, 0) * A(0, 0, rad(46 - swing * 58))
		j.RightKnee.Transform = A(rad(-8 - lift * 50), 0, 0)
		j.RightAnkle.Transform = A(rad(-10), 0, rad(-46 + swing * 58))
	else
		j.RightHip.Transform = A(-lean, 0, 0) * A(0, 0, ph) * A(th, 0, 0)
		j.RightKnee.Transform = A(-2 * th, 0, 0)
		j.RightAnkle.Transform = A(th, 0, 0) * A(0, 0, -ph)
	end

	j.Waist.Transform = A(0, rad(v.yaw), 0) * A(rad(v.pitch) + s * rad(9), 0, rad(v.nose))
	-- Keep the eyes on the road whatever the chest is doing.
	j.Neck.Transform = A(rad(-v.pitch * 0.62), 0, 0) * A(0, rad(v.head), 0)

	local arms, sweep, elbow = rad(v.arms), rad(v.sweep), rad(v.elbow)
	local sway = s * rad(20)
	local flail = fall * sin(t * 16) * 0.5
	j.LeftShoulder.Transform = A(sweep + flail, 0, 0) * A(0, 0, -arms + sway)
	j.RightShoulder.Transform = A(sweep - flail, 0, 0) * A(0, 0, arms + sway)
	j.LeftElbow.Transform = A(elbow, 0, 0)
	j.RightElbow.Transform = A(elbow, 0, 0)
	if trick == "Grab" then
		local g = math.min(trickX * 2, 1)
		j.RightShoulder.Transform = A(rad(34 * g), 0, rad(12))
		j.RightElbow.Transform = A(rad(8), 0, 0)
		j.Waist.Transform *= A(rad(-34 * g), 0, 0)
	end

	-- The board
	if rig.mount then
		local off = CFrame.identity
		if trick == "Kickflip" then
			off = CFrame.new(0, 0.7 + 0.9 * sin(math.pi * trickX), 0) * A(0, 0, -2 * math.pi * Track.smooth(trickX)) * CFrame.new(0, -0.7, 0)
		elseif trick == "Shove" then
			off = CFrame.new(0, 0.6 * sin(math.pi * trickX), 0) * A(0, 2 * math.pi * Track.smooth(trickX), 0)
		elseif trick == "Grab" then
			off = CFrame.new(0, 0.5, 0) * A(rad(10), 0, rad(-14))
		elseif stance == "bail" then
			off = CFrame.new(fall * 3.2, 0.3 + fall * 0.9, -fall * 6) * A(fall * 5, 0, fall * 7.5)
		end
		rig.mount.C0 = rig.mountC0 * off
	end
	rig.spin = (rig.spin + speed * dt / (rig.radius or 0.45)) % (2 * math.pi)
	if speed > 0.5 then
		for _, w in rig.wheels do
			w.weld.C0 = w.c0 * A(-rig.spin, 0, 0)
		end
	end
	if rig.trail then
		rig.trail.Enabled = speed > 42 and stance ~= "bail"
	end
end

local function step(dt: number)
	local t = os.clock()
	local eye = workspace.CurrentCamera.CFrame.Position
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local riding = character ~= nil and character:GetAttribute("Riding") == true
		local rig = rigs[player]
		if rig and (not riding or rig.character ~= character or not rig.mount or not rig.mount.Parent) then
			release(player)
			rig = nil
		end
		if riding and character and not rig then
			rig = build(player, character)
			rigs[player] = rig
		end
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if rig and root then
			if player == me and Ride.active and Ride.st then
				local st = Ride.st
				local trick = st.trick
				pose(rig, Ride.stance(), st.steer, if trick then trick.id else nil, if trick then math.min(trick.t / trick.dur, 1) else 0, st.vel.Magnitude, dt, t)
			elseif (root.Position - eye).Magnitude < 420 then
				local packed = character:GetAttribute("Pose") or 0
				local steer = (packed % 21) / 10 - 1
				local stance = STATE_NAMES[packed // 21 % 8] or "roll"
				local trick = TRICK_NAMES[packed // 168]
				if trick ~= rig.trick then
					rig.trick, rig.trickAt = trick, t
				end
				local x = if trick then math.min((t - rig.trickAt) / TRICK_TIME[trick], 1) else 0
				pose(rig, stance, steer, trick, x, root.AssemblyLinearVelocity.Magnitude, dt, t)
			end
		end
	end
end

function Poser.init()
	-- After the Animator has had its say, before the frame is drawn.
	RunService.PreSimulation:Connect(step)
	Players.PlayerRemoving:Connect(function(player)
		rigs[player] = nil
	end)
end

Poser.build, Poser.pose = build, pose -- used by the ghost

return Poser
