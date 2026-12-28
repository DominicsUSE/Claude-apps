--!nonstrict
-- Poses every rider on this screen from a handful of numbers, by driving the joints directly.
-- No animation assets, so nothing to load or go missing.
--
-- A stance says where the hips, chest, eyes, hands and feet want to be. The limbs are then
-- solved to reach: feet stay planted on the deck however it leans, and a hand that grabs the
-- board has hold of it.
--
-- The rider stands side-on, so in root space: -X is the nose of the board, -Z is where the
-- chest points, and the left foot leads. The deck is at y = -Body.RootY.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Board = require(Shared.Board)
local Body = require(Shared.Body)
local Catalog = require(Shared.Catalog)
local Track = require(Shared.Track)
local Ride = require(script.Parent.Ride)
local State = require(script.Parent.State)
local Wardrobe = require(script.Parent.Wardrobe)

local Poser = {}
local me = Players.LocalPlayer

local STATE_NAMES = { [0] = "roll", "push", "tuck", "brake", "air", "bail", "idle", "cheer" }
local TRICK_NAMES = { "Kickflip", "Shove", "Grab", "Spin" }
local TRICK_TIME = { Kickflip = 0.46, Shove = 0.42, Grab = 0.34, Spin = 0.58 }

local V = Vector3.new
local rad, sin, cos, pi = math.rad, math.sin, math.cos, math.pi
local A = CFrame.Angles
local DECK = -Body.RootY
local GROUND = DECK - Board.DeckHeight
local At = Body.At

-- hip: where the pelvis is, measured from above the middle of the deck.
-- yaw, bow: pelvis turned toward the nose, tipped forward. twist, curl: the same for the chest.
-- nose: chest leaning toward the nose. look, dip: where the eyes point. All in degrees.
-- L, R: from shoulder to wrist, in the chest's own space. Arms are 1.86 long.
local STANCES: { [string]: { [string]: any } } = {
	idle = { hip = V(0, 2.9, 0.03), yaw = 14, bow = 4, twist = 26, curl = 7, nose = 0, look = 62, dip = 4, L = V(-0.25, -1.78, -0.14), R = V(0.25, -1.78, -0.1) },
	roll = { hip = V(-0.02, 2.5, 0.16), yaw = 28, bow = 16, twist = 42, curl = 26, nose = 3, look = 84, dip = 5, L = V(-0.86, -1.18, -0.5), R = V(0.86, -1.12, -0.34) },
	push = { hip = V(-0.42, 2.36, -0.16), yaw = 62, bow = 18, twist = 66, curl = 34, nose = 4, look = 88, dip = 4, L = V(-0.42, -1.4, -0.3), R = V(0.42, -1.4, 0) },
	tuck = { hip = V(0.12, 1.86, 0.34), yaw = 54, bow = 44, twist = 74, curl = 72, nose = 6, look = 90, dip = 0, L = V(0.36, -1.5, 0.46), R = V(-0.36, -1.44, 0.5) },
	brake = { hip = V(-0.3, 2.12, 0.02), yaw = 30, bow = 12, twist = 34, curl = 16, nose = -12, look = 86, dip = 6, L = V(-1.2, -0.7, -0.6), R = V(1.3, -0.62, 0.1) },
	air = { hip = V(0, 2.16, 0.14), yaw = 24, bow = 20, twist = 34, curl = 26, nose = 2, look = 78, dip = 14, L = V(-1.42, -0.42, -0.42), R = V(1.42, -0.22, -0.2) },
	bail = { hip = V(0.3, 0.5, -1.1), yaw = 30, bow = -16, twist = 34, curl = 4, nose = -48, look = 70, dip = 0, L = V(-1.1, -0.5, -1.1), R = V(1.1, -1.2, 0.5) },
	cheer = { hip = V(0, 2.74, 0.06), yaw = 40, bow = 2, twist = 62, curl = -4, nose = 0, look = 80, dip = -6, L = V(-0.62, 1.6, -0.2), R = V(0.62, 1.6, -0.2) },
	show = { hip = V(0.1, 3.02, 0.02), yaw = 6, bow = 1, twist = -4, curl = 3, nose = 3, look = -4, dip = 2, L = V(-0.42, -1.5, -0.42), R = V(0.3, -1.68, -0.2) },
	sit = { hip = V(0, 1.25, 0.2), yaw = 0, bow = 4, twist = 0, curl = 14, nose = 0, look = 0, dip = 8, L = V(0.16, -1.2, -0.8), R = V(-0.16, -1.2, -0.8) },
}
local NUMBERS = { "yaw", "bow", "twist", "curl", "nose", "look", "dip" }
local SPOTS = { "hip", "L", "R" }


-- How somebody rides: what their style adds to each stance above. `stand`: feet nearer together
-- or further apart. `toe`: front foot turned further toward the nose, in degrees. `sway`: weight
-- rolled from rail to rail on the straights.
local STYLES: { [string]: { [string]: any } } = {
	Easy = {
		stand = 0.96, toe = 0, sway = 0.03,
		roll = { hip = V(0, 0.1, -0.03), curl = -5, L = V(0.26, -0.26, 0.1), R = V(-0.22, -0.24, 0.12) },
		air = { L = V(0.2, -0.3, 0), R = V(-0.1, -0.36, 0) },
	},
	Low = {
		stand = 1.1, toe = 8, sway = 0,
		idle = { hip = V(0, -0.1, 0.04), curl = 6 },
		roll = { hip = V(-0.06, -0.36, 0.12), bow = 9, twist = 6, curl = 13, L = V(0.34, 0.22, -0.34), R = V(-0.3, 0.16, -0.42) },
		push = { hip = V(0, -0.1, 0), curl = 8 },
		tuck = { hip = V(0, -0.1, 0.04), curl = 4 },
		air = { hip = V(0, -0.14, 0.06), curl = 8, R = V(0, -0.3, -0.1) },
	},
	Surf = {
		stand = 1.05, toe = -6, sway = 0.1,
		idle = { hip = V(0.05, -0.03, 0), nose = -3 },
		roll = { hip = V(0.1, -0.12, 0.05), yaw = -10, twist = -8, nose = -7, curl = -6, L = V(-0.62, 0.62, 0.1), R = V(0.56, 0.5, 0.3) },
		brake = { L = V(-0.1, 0.4, 0), R = V(0.1, 0.4, 0) },
		air = { nose = -6, L = V(-0.1, 0.6, 0), R = V(0.1, 0.5, 0.1) },
		cheer = { nose = -5, L = V(-0.5, -0.3, 0) },
	},
	Square = {
		stand = 0.9, toe = 26, sway = 0.02,
		idle = { yaw = 16, twist = 16 },
		roll = { hip = V(-0.06, 0.02, -0.06), yaw = 24, twist = 26, curl = 3, L = V(0.12, 0.2, -0.16), R = V(-0.1, 0.2, -0.36) },
		tuck = { yaw = 8, twist = 6 },
		air = { yaw = 18, twist = 24, L = V(0.24, -0.1, -0.2), R = V(-0.2, -0.16, -0.3) },
	},
}
local NOTHING = {}

local rigs: { [Player]: any } = {}

---------------------------------------------------------------- a rig

-- Finds the joints of a model with our skeleton. `board` may be missing.
function Poser.rig(model: Model, board: Model?): any?
	local rig: any = { model = model, joints = {}, v = {}, steer = 0, tilt = 0, land = 0, airT = 1, bailT = 0, push = 0, spin = 0, wheels = {}, seed = math.random() * 100, trickAt = 0, feet = 0.95, wide = 1.3 }
	for _, j in Body.Joints do
		local part = model:FindFirstChild(j[3])
		local joint = part and part:FindFirstChild(j[1])
		if not joint then
			return nil
		end
		rig.joints[j[1]] = joint
	end
	for k, value in STANCES.idle do
		rig.v[k] = value
	end
	local function dressed()
		local worn = Catalog.unpack(model:GetAttribute("Wear") or "")
		rig.style = STYLES[(Catalog.worn(worn, "Stance") :: any).style] or STYLES.Easy
	end
	dressed()
	model:GetAttributeChangedSignal("Wear"):Connect(dressed) -- goes with the model
	rig.foot = { L = CFrame.new(-0.95, DECK, 0), R = CFrame.new(0.95, DECK, 0) }
	if board then
		local root = board:FindFirstChild("Root")
		rig.board = board
		rig.mount = root and root:FindFirstChild("Mount")
		rig.trail = root and root:FindFirstChildOfClass("Trail")
		if rig.mount then
			rig.mountC0 = rig.mount.C0
		end
		local shape = Catalog.worn((Catalog.unpack(board:GetAttribute("Look") or "")), "Board") :: any
		rig.radius = shape.wheel
		rig.feet = math.clamp(shape.length * 0.3 - 0.32, 0.72, 1.12) -- over the truck bolts
		rig.wide = shape.width
		for _, part in board:GetChildren() do
			if part.Name == "Wheel" or part.Name == "Hub" then
				local weld = part:FindFirstChildOfClass("Weld")
				if weld then
					table.insert(rig.wheels, { weld = weld, c0 = weld.C0 })
				end
			end
		end
	end
	return rig
end

local function build(player: Player, character: Model): any?
	local board = character:FindFirstChild("Board")
	local rig = board and Poser.rig(character, board :: Model)
	if not rig then
		return nil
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
	if rig and rig.model.Parent then
		for _, joint in rig.joints do
			joint.Transform = CFrame.identity
		end
		local animate = rig.model:FindFirstChild("Animate")
		if animate and animate:IsA("LocalScript") and player == me then
			animate.Enabled = true
		end
	end
end

---------------------------------------------------------------- limbs that reach

-- A bone from `a` to `b` whose front faces `front`.
local function bone(a: Vector3, b: Vector3, front: Vector3): CFrame
	local up = (a - b).Unit
	local back = -(front - up * front:Dot(up))
	back = if back.Magnitude > 1e-4 then back.Unit else Vector3.zAxis
	return CFrame.fromMatrix(Vector3.zero, up:Cross(back), up, back)
end

-- Two bones from `from` to `to`, bending toward `pole`. Returns both, turned so their front
-- faces the bend (`face` 1, knees) or away from it (-1, elbows).
local function reach(from: Vector3, to: Vector3, a: number, b: number, pole: Vector3, face: number): (CFrame, CFrame)
	local d = to - from
	local far = math.clamp(d.Magnitude, math.abs(a - b) + 0.05, a + b - 0.002)
	local way = if d.Magnitude > 1e-4 then d.Unit else -Vector3.yAxis
	local side = pole - way * pole:Dot(way)
	side = if side.Magnitude > 1e-4 then side.Unit else Vector3.zAxis
	local along = (a * a - b * b + far * far) / (2 * far)
	local mid = from + way * along + side * math.sqrt(math.max(a * a - along * along, 0))
	return bone(from, mid, side * face), bone(mid, from + way * far, side * face)
end

---------------------------------------------------------------- one frame of one rider

-- Everything a pose can react to: `speed` in studs a second, `rise` is upward speed.
function Poser.pose(rig: any, stance: string, steer: number, trick: string?, x: number, speed: number, dt: number, t: number, rise: number?)
	local v, want = rig.v, STANCES[stance] or STANCES.roll
	local j = rig.joints
	t += rig.seed

	-- What changed since last frame
	if stance ~= rig.stance then
		if rig.stance == "air" and stance ~= "bail" then
			rig.land = math.clamp(0.35 + (rig.airFor or 0) * 0.5, 0.35, 1) -- knees take it
		elseif stance == "air" then
			rig.airT, rig.pop = 0, (rise or 0) > -4
		elseif stance == "bail" then
			rig.bailT = 0
		end
		rig.stance = stance
	end
	rig.airT += dt
	if stance == "air" then
		rig.airFor = rig.airT
	elseif stance == "bail" then
		rig.bailT += dt
	end
	rig.land *= math.exp(-5.5 * dt)

	local style = rig.style
	local more = style[stance] or NOTHING
	local rate = 1 - math.exp(-(if stance == "bail" then 9 elseif stance == "air" then 14 else 9) * dt)
	for _, k in NUMBERS do
		v[k] += (want[k] + (more[k] or 0) - v[k]) * rate
	end
	for _, k in SPOTS do
		v[k] = v[k]:Lerp(want[k] + (more[k] or Vector3.zero), rate)
	end
	rig.steer += (steer - rig.steer) * (1 - math.exp(-8 * dt))
	local fast = math.clamp(speed / 90, 0, 1)
	local s = rig.steer
	local lean = -s * rad(5 + 13 * fast) -- into the turn, about the wheels
	local tilt = -s * rad(12)
	if stance == "air" or stance == "bail" then
		lean, tilt = lean * 0.4, tilt * 0.3
	end

	local hip, yaw, bow, twist, curl, nose = v.hip, v.yaw, v.bow, v.twist, v.curl, v.nose
	local look, dip = v.look, v.dip
	local L, R = v.L, v.R

	-- Never quite still: breath, weight from foot to foot, a glance around.
	if stance == "idle" or stance == "show" or stance == "sit" or stance == "cheer" then
		local shift = sin(t * 0.55) + 0.4 * sin(t * 0.93 + 1)
		if stance ~= "sit" then
			hip += V(shift * 0.055, -0.03 - 0.025 * cos(t * 1.1), 0.02 * sin(t * 0.7))
		end
		nose += shift * -1.6
		curl += sin(t * 1.65) * 1.1
		look += 16 * math.noise(t * 0.23, 3.1) + (if stance == "idle" then 10 * math.noise(t * 0.5, 8) else 0)
		dip += 7 * math.noise(t * 0.21, 9.7)
		L += V(0.02 * sin(t * 0.8), 0.015 * sin(t * 1.65), 0.05 * math.noise(t * 0.4, 1))
		R += V(0.02 * sin(t * 0.9), 0.015 * sin(t * 1.65), 0.05 * math.noise(t * 0.4, 5))
		if stance == "cheer" then
			local beat = math.abs(sin(t * 4.6))
			hip += V(0, -0.16 * beat, 0)
			L, R = L + V(-0.1 * beat, 0.1 * beat, 0), R + V(0.1 * beat, 0.1 * beat - 0.2, 0)
		end
	else
		-- Road coming up through the legs, arms trimming the balance
		hip += V(0, 0.045 * fast * math.noise(t * 9, 1), 0.02 * fast * math.noise(t * 6, 2))
		local hold = (if stance == "tuck" then 0.02 else 0.1) * fast
		L += V(0, hold * math.noise(t * 3.4, 4), hold * math.noise(t * 2.6, 6))
		R += V(0, hold * math.noise(t * 3.1, 7), hold * math.noise(t * 2.9, 8))
		-- Rolling the weight from rail to rail while nothing else is asked of it
		if stance == "roll" then
			local roll = sin(t * 1.5) * style.sway * (1 - math.min(math.abs(steer) * 2, 1))
			hip += V(roll * 0.4, -math.abs(roll) * 0.4, roll)
			nose += roll * 30
			curl -= roll * 40
		end
	end

	-- Turning: lower, shoulders first, the inside hand reaching for the road
	local hard = math.abs(s) * (if stance == "tuck" then 0.4 else 1)
	hip += V(0, -0.3 * hard, 0.12 * s)
	twist -= s * 13
	curl += s * 9
	if stance == "roll" or stance == "brake" then
		L += V(-0.14 * hard, 0.42 * s, -0.16 * hard)
		R += V(0.2 * hard, 0.36 * s, 0.1 * hard)
	end
	hip -= V(0, 0.78 * rig.land, 0)
	curl += 20 * rig.land

	-- The board under them, and what a trick does to it
	local off = CFrame.identity
	local lift, held = 0, true
	if stance == "air" and rig.pop and not trick then
		-- Ollie: spring off the tail, then drag it level with the front foot
		local p = math.clamp(rig.airT / 0.42, 0, 1)
		local up = sin(p * pi) * (1 - p * 0.45)
		off = CFrame.new(0, 0.32 * up, 0) * A(rad(27) * up, 0, 0)
		hip += V(0.1 * up, 0.42 * math.max(1 - rig.airT / 0.14, 0) + 0.2 * up, 0)
		L += V(0, 0.4 * up, 0)
		R += V(0, 0.4 * up, 0)
	end
	if trick == "Kickflip" then
		off = CFrame.new(0, 0.7 + 0.75 * sin(pi * x), 0) * A(0, 0, -2 * pi * Track.smooth(x)) * CFrame.new(0, -0.7, 0)
		lift, held = 1.05 * sin(pi * x) ^ 0.8, false
	elseif trick == "Shove" then
		off = CFrame.new(0, 0.35 * sin(pi * x), 0) * A(0, 2 * pi * Track.smooth(x), 0)
		lift, held = 0.85 * sin(pi * x) ^ 0.8, false
	elseif trick == "Grab" then
		local g = math.min(x * 3, 1)
		off = CFrame.new(0, 0.5 * g, 0) * A(rad(6) * g, 0, rad(-12) * g)
		hip += V(0.05, -0.22 * g, 0.24 * g)
		curl += 30 * g
		twist -= 8 * g
	elseif trick == "Spin" then
		local w = sin(pi * x)
		twist += 34 * w
		look += 30 * w
		L = L:Lerp(V(0.35, -1.0, -0.85), w)
		R = R:Lerp(V(-0.35, -0.85, -0.8), w)
	end
	if lift > 0 then
		hip += V(0, 0.34 * sin(pi * x), 0)
		L += V(0, 0.3 * sin(pi * x), 0)
		R += V(0, 0.3 * sin(pi * x), 0)
	end

	-- Feet
	local on = rig.feet * style.stand
	local lf = CFrame.new(-on, DECK + lift, 0.02) * A(0, rad(24 + style.toe), 0)
	local rf = CFrame.new(on, DECK + lift, 0.02) * A(0, rad(5), 0)
	if stance == "show" or stance == "sit" then
		lf = CFrame.new(-0.42, DECK, 0.02) * A(0, rad(20), 0)
		rf = CFrame.new(0.38, DECK, if stance == "sit" then -1 else -0.06) * A(0, rad(-16), 0)
		if stance == "sit" then
			lf = CFrame.new(-0.36, DECK, -0.8) * A(0, rad(8), 0)
		end
	elseif stance == "push" then
		-- Back foot reaches ahead, drives along the road and comes home
		rig.push = (rig.push + dt * 1.45) % 1
		local p = rig.push
		lf *= A(0, rad(34), 0)
		if p < 0.55 then
			local d = p / 0.55
			rf = CFrame.new(-0.75 + 2.1 * d, GROUND + 0.02 + 0.14 * math.max(d - 0.8, 0) * 5, -1.02) * A(0, rad(76), 0) * A(rad(-34) * math.max(d - 0.7, 0) / 0.3, 0, 0)
		else
			local d = (p - 0.55) / 0.45
			rf = CFrame.new(1.35 - 2.1 * Track.smooth(d), GROUND + 0.16 + 0.85 * sin(d * pi), -0.98 + 0.16 * sin(d * pi)) * A(0, rad(76), 0) * A(rad(-34) * (1 - d), 0, 0)
		end
		local swing = cos(p * 2 * pi)
		L += V(0, 0.3 * math.max(-swing, 0), 0.62 * swing)
		R += V(0, 0.3 * math.max(swing, 0), -0.62 * swing)
		hip += V(0, 0.07 * swing, 0)
	elseif stance == "brake" then
		-- Sole flat on the road beside the tail
		rf = CFrame.new(0.72, GROUND + 0.02 + 0.02 * math.noise(t * 30), -1.12) * A(0, rad(58), 0)
		lf *= A(0, rad(22), 0)
	elseif stance == "bail" then
		-- Stumble, then a slide on one hip with a hand down
		local f = Track.smooth(rig.bailT / 0.5)
		lf = lf:Lerp(CFrame.new(-1.75, GROUND + 0.26, -1.5) * A(rad(52), rad(74), 0), f)
		rf = rf:Lerp(CFrame.new(-1.1, GROUND + 0.05, -0.85) * A(0, rad(70), 0), f)
		hip = V(0.3, 0.5 - Board.DeckHeight, -1.15):Lerp(V(-0.5, 2.3, -0.3), 1 - f)
		nose += (1 - f) * 74
		curl += (1 - f) * 34
		local flail = (1 - f) * 0.8 + 0.06
		L += V(0, sin(t * 15) * flail, cos(t * 13) * flail)
		R += V(0, cos(t * 14) * (1 - f) * 0.8, sin(t * 16) * (1 - f) * 0.8)
		held = false
		-- The board runs on without them, skips once and rolls over
		local b = rig.bailT
		local hop = if b < 0.5 then sin(b / 0.5 * pi) * 1.7 elseif b < 0.85 then sin((b - 0.5) / 0.35 * pi) * 0.5 else 0
		local over = Track.smooth(b / 0.85)
		off = CFrame.new(1.4 * over, hop + 0.95 * over, -11 * (1 - math.exp(-1.5 * b))) * A(sin(math.min(b / 0.85, 1) * pi) * 0.5, over * 1.1, over * -pi)
	end
	local quick = 1 - math.exp(-(if stance == "air" or stance == "push" or stance == "bail" then 26 else 15) * dt)
	local foot = rig.foot
	foot.L, foot.R = foot.L:Lerp(lf, quick), foot.R:Lerp(rf, quick)

	-- The deck leans on its trucks and takes both planted feet with it.
	local pivot = CFrame.new(0, GROUND + Board.Pivot, 0)
	local deck = pivot * A(tilt, 0, 0) * pivot:Inverse()
	if held and rig.mount then
		deck = rig.mountC0 * off * rig.mountC0:Inverse() * deck
	end
	local plantL = if held then deck * foot.L else foot.L
	local plantR = if held and stance ~= "push" and stance ~= "brake" then deck * foot.R else foot.R

	---- hips and spine
	local wheels = CFrame.new(0, GROUND, 0)
	local whole = wheels * A(lean, 0, 0) * wheels:Inverse()
	local pelvisAt = whole * (hip + V(0, DECK, 0))
	local pelvis = A(lean * 0.8, 0, 0) * A(0, 0, rad(nose * 0.4)) * A(0, rad(yaw), 0) * A(rad(-bow), 0, 0)
	local ankle = At.LeftAnkle.Y
	local footL, footR = plantL * V(0, ankle, 0.02), plantR * V(0, ankle, 0.02)
	local function hipAt(side: number): Vector3
		return pelvisAt + pelvis * V(side * 0.3, At.LeftHip.Y - At.Root.Y, 0)
	end
	-- Come down rather than let a foot lift off.
	for _ = 1, 2 do
		for side, target in { [-1] = footL, [1] = footR } do
			local gap = hipAt(side) - target
			local max = Body.Leg * 2 - 0.03
			if gap.Magnitude > max then
				local flat = V(gap.X, 0, gap.Z)
				if flat.Magnitude > max * 0.9 then
					pelvisAt -= flat * (1 - max * 0.9 / flat.Magnitude)
					flat = flat.Unit * max * 0.9
				end
				local y = target.Y + math.sqrt(math.max(max * max - flat.Magnitude ^ 2, 0.01))
				pelvisAt -= V(0, math.max(hipAt(side).Y - y, 0), 0)
			end
		end
	end
	local chest = A(lean * 0.55, 0, 0) * A(0, 0, rad(nose)) * A(0, rad(twist), 0) * A(rad(-curl), 0, 0)
	local waist = pelvisAt + pelvis * (At.Waist - At.Root)
	j.Root.Transform = CFrame.new(pelvisAt - V(0, At.Root.Y - Body.RootY, 0)) * pelvis
	j.Waist.Transform = pelvis:Inverse() * chest

	---- eyes on the road, as far as a neck turns
	local head = A(0, rad(math.clamp(look, twist - 78, twist + 78)), 0) * A(rad(-dip), 0, 0)
	local neck = chest:Inverse() * head
	local pitch, turn, roll = neck:ToOrientation()
	j.Neck.Transform = CFrame.fromOrientation(math.clamp(pitch, rad(-38), rad(66)), math.clamp(turn, rad(-80), rad(80)), math.clamp(roll, rad(-26), rad(26)))

	---- legs
	for side, target in { [-1] = plantL, [1] = plantR } do
		local name = if side < 0 then "Left" else "Right"
		local toes = target.LookVector
		local pole = (toes + V(side * 0.22, 0.15, 0)).Unit
		if stance == "tuck" then
			pole = (toes + V(-0.35, 0.1, 0)).Unit -- knees together, toward the nose
		elseif stance == "bail" then
			pole = (toes + V(0, 1.2, -0.4)).Unit
		end
		local thigh, shin = reach(hipAt(side), if side < 0 then footL else footR, Body.Leg, Body.Leg, pole, 1)
		j[name .. "Hip"].Transform = pelvis:Inverse() * thigh
		j[name .. "Knee"].Transform = thigh:Inverse() * shin
		j[name .. "Ankle"].Transform = shin:Inverse() * target.Rotation
	end

	---- arms
	for side, hand in { [-1] = L, [1] = R } do
		local name = if side < 0 then "Left" else "Right"
		local shoulder = waist + chest * (At[name .. "Shoulder"] - At.Waist)
		local target = shoulder + chest * hand
		local pole = chest * (if stance == "idle" or stance == "show" then V(side * 0.3, -0.2, 1) else V(side * 0.7, -0.35, 0.75)) -- hanging arms bend back, not out
		if stance == "cheer" then
			pole = chest * V(side, -0.1, 0.15)
		elseif stance == "tuck" then
			pole = chest * V(side, -0.05, 0.1)
		end
		local grip = false
		if trick == "Grab" and side > 0 then
			-- Back hand to the toe edge, between the feet
			target = target:Lerp(deck * V(0.1, DECK + 0.14, -rig.wide / 2 - 0.02), math.min(x * 3, 1))
			pole, grip = V(0.6, 0.2, -0.8), true
		elseif stance == "bail" and side > 0 then
			target = target:Lerp(V(1.7, GROUND + 0.42, -1.5), Track.smooth(rig.bailT / 0.5))
			pole = V(0.8, 0.6, 0.4)
		elseif rig.hold and side < 0 then
			target, pole = rig.hold, V(-0.5, -0.6, 0.6) -- a hand resting on something
		end
		local upper, fore = reach(shoulder, target, Body.Arm, Body.Fore, pole, -1)
		j[name .. "Shoulder"].Transform = chest:Inverse() * upper
		j[name .. "Elbow"].Transform = upper:Inverse() * fore
		j[name .. "Wrist"].Transform = if grip then A(rad(24), 0, 0) elseif rig.hold and side < 0 then fore:Inverse() * A(rad(74), rad(14), 0) else A(rad(8), 0, rad(-side * 6))
	end

	---- the board
	if rig.mount then
		rig.mount.C0 = rig.mountC0 * off
	end
	rig.spin = (rig.spin + speed * dt / (rig.radius or 0.45)) % (2 * pi)
	local cover = Wardrobe.of(rig.board)
	if cover and cover.shown then
		Wardrobe.roll(cover, rig.spin, if held then tilt else 0)
	elseif speed > 0.5 then
		for _, w in rig.wheels do
			w.weld.C0 = w.c0 * A(-rig.spin, 0, 0)
		end
	end
	if rig.trail then
		rig.trail.Enabled = speed > 42 and stance ~= "bail"
	end

	---- the face
	local dress = Wardrobe.of(rig.model)
	if dress then
		Wardrobe.bend(dress)
		local mood = rig.mood or (if stance == "bail" then "strain" elseif stance == "cheer" then "joy" elseif stance == "idle" or stance == "show" or stance == "sit" then "easy" elseif rig.land > 0.55 then "strain" else "set")
		Wardrobe.face(dress, mood, speed, dt, t)
	end
end

---------------------------------------------------------------- everybody

local tick = 0
local function step(dt: number)
	local t = os.clock()
	tick += 1
	local eye = workspace.CurrentCamera.CFrame.Position
	for k, player in Players:GetPlayers() do
		local character = player.Character
		local riding = character ~= nil and character:GetAttribute("Riding") == true
		local rig = rigs[player]
		if rig and (not riding or rig.model ~= character or not rig.mount or not rig.mount.Parent) then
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
				Poser.pose(rig, Ride.stance(), st.steer, if trick then trick.id else nil, if trick then math.min(trick.t / trick.dur, 1) else 0, st.vel.Magnitude, dt, t, st.vel.Y)
			else
				local far = (root.Position - eye).Magnitude
				rig.owed = (rig.owed or 0) + dt
				-- Far riders move their limbs less often. Nobody can tell from there.
				if far < 420 and (far < 130 or (tick + k) % 3 == 0) then
					local packed = character:GetAttribute("Pose") or 0
					local steer = (packed % 21) / 10 - 1
					local stance = STATE_NAMES[packed // 21 % 8] or "roll"
					local trick = TRICK_NAMES[packed // 168]
					if trick ~= rig.trick then
						rig.trick, rig.trickAt = trick, t
					end
					local x = if trick then math.min((t - rig.trickAt) / TRICK_TIME[trick], 1) else 0
					Poser.pose(rig, stance, steer, trick, x, root.AssemblyLinearVelocity.Magnitude, rig.owed, t, root.AssemblyLinearVelocity.Y)
					rig.owed = 0
				end
			end
		elseif character and State.scene ~= "ride" then
			-- On foot Roblox's own walk cycle has the joints; the face is still ours.
			local dress = Wardrobe.of(character)
			if dress then
				Wardrobe.bend(dress)
			end
			if dress and dress.level == 0 and root then
				Wardrobe.face(dress, "easy", root.AssemblyLinearVelocity.Magnitude, dt, t)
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

return Poser
