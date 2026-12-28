--!nonstrict
--!optimize 2
-- The ride model. Pure maths: no Instances, no services, so it can be driven
-- by a player, a test bot or a replay and gives the same answer every time.

local Config = require(script.Parent.Config)
local Track = require(script.Parent.Track)
local Tricks = require(script.Parent.Tricks)

local R = Config.Ride
local DS = Track.DS
local UP = Vector3.yAxis

export type Input = {
	steer: number, -- -1 left .. 1 right
	push: boolean,
	brake: boolean,
	tuck: boolean,
	jump: boolean, -- edge: true for one frame
	trick: string?, -- edge
	grab: boolean, -- held
	draft: boolean,
}

export type Event = { kind: string, [string]: any }

export type State = {
	course: Track.Course,
	path: Track.Path,
	i: number,
	s: number,
	lat: number,
	height: number,
	pos: Vector3,
	vel: Vector3,
	yaw: number, -- heading, world space
	steer: number,
	normal: Vector3,
	mode: string, -- "ride" | "air" | "bail"
	lean: number,
	airTime: number,
	coyote: number,
	jumpBuffer: number,
	wobble: number,
	boost: number,
	bail: number,
	bailReason: string,
	surface: string,
	trick: { id: string, t: number, dur: number }?,
	tricksDone: { string },
	padHit: number,
	hitCooldown: number,
	hits: { [number]: number },
	events: { Event },
}

local Physics = {}

local function heading(yaw: number): Vector3
	return Vector3.new(math.sin(yaw), 0, -math.cos(yaw))
end

local function onPlane(v: Vector3, n: Vector3): Vector3
	return v - n * v:Dot(n)
end

function Physics.place(st: State, s: number, lat: number)
	local main = st.course.main
	local i, t = Track.split(main, s)
	local P, T, Rt, U = Track.frameAt(main, i, t)
	st.path, st.i, st.s, st.lat, st.height = main, i, s, lat, 0
	st.pos = P + Rt * lat
	st.vel = Vector3.zero
	st.yaw = math.atan2(T.X, -T.Z)
	st.normal = U
	st.steer, st.lean, st.airTime, st.coyote, st.jumpBuffer = 0, 0, 0, 0, 0
	st.wobble, st.boost, st.bail, st.hitCooldown = 0, 0, 0, 0.5
	st.mode = "ride"
	st.bailReason = ""
	st.trick = nil
	st.padHit = 0
	table.clear(st.tricksDone)
	table.clear(st.hits)
end

function Physics.new(course: Track.Course, s: number, lat: number): State
	local st = { course = course, surface = "Asphalt", tricksDone = {}, hits = {}, events = {} } :: any
	Physics.place(st, s, lat)
	return st
end

local function emit(st: State, event: Event)
	table.insert(st.events, event)
end

local function bail(st: State, reason: string)
	if st.mode == "bail" then
		return
	end
	st.mode = "bail"
	st.bail = R.BailTime
	st.bailReason = reason
	st.trick = nil
	table.clear(st.tricksDone)
	emit(st, { kind = "bail", reason = reason })
end
Physics.bail = bail

-- Road height above the bare ribbon at this spot, plus the true surface normal.
local function surfaceAt(st: State, T: Vector3, Rt: Vector3, U: Vector3, s: number, lat: number): (number, Vector3)
	local h = Track.lift(st.course, st.path, s, lat)
	if h == 0 then
		return 0, U
	end
	local ahead = Track.lift(st.course, st.path, s - 0.5, lat)
	return h, (U - T * ((h - ahead) / 0.5)).Unit
end

local function land(st: State, n: Vector3)
	local impact = -st.vel:Dot(n)
	local air = st.airTime
	local trick = st.trick
	local quality = "clean"
	if trick then
		local done = trick.t / trick.dur
		if done >= 1 or trick.id == "Grab" or done >= R.TrickSaveFraction then
			if done < 1 and trick.id ~= "Grab" then
				quality = "sketchy"
			end
			if trick.id == "Spin" then
				st.yaw += math.pi
			end
			table.insert(st.tricksDone, trick.id)
		else
			st.trick = nil
			bail(st, "Landed mid-trick")
			return
		end
	end
	if impact > R.BailImpact then
		bail(st, "Landed too hard")
		return
	elseif impact > R.SketchyImpact then
		quality = "sketchy"
	end
	local flat = onPlane(st.vel, n)
	-- Boards ride both ways, so only a truly sideways landing hurts.
	local along = math.abs(flat.Unit:Dot(heading(st.yaw)))
	if flat.Magnitude > 20 and along < 0.55 then
		quality = "sketchy"
	end
	-- Landing assist: a slightly crooked touchdown straightens out instead of scrubbing.
	if flat.Magnitude > 10 then
		local travel = math.atan2(flat.X, -flat.Z)
		if flat:Dot(heading(st.yaw)) < 0 then
			travel += math.pi
		end
		local off = (travel - st.yaw + math.pi) % (2 * math.pi) - math.pi
		if math.abs(off) < math.rad(40) then
			st.yaw += off * 0.85
		end
	end
	if quality == "sketchy" then
		flat *= R.SketchyKeep
		st.wobble = 0.7
	end
	st.vel = flat
	st.mode = "ride"
	st.trick = nil
	if air > 0.28 or #st.tricksDone > 0 then
		emit(st, { kind = "land", quality = quality, air = air, tricks = table.clone(st.tricksDone) })
	end
	table.clear(st.tricksDone)
	st.airTime = 0
end

local function takeOff(st: State, jumped: boolean)
	st.mode = "air"
	st.airTime = 0
	st.coyote = if jumped then 0 else R.CoyoteTime
	if jumped then
		emit(st, { kind = "jump" })
	end
end

local function walls(st: State, T: Vector3, Rt: Vector3, dt: number)
	local limit = st.path.half[st.i] - R.RiderHalfWidth
	if math.abs(st.lat) <= limit then
		return
	end
	-- Crossing onto a shortcut, or back off it, is not a wall.
	for _, path in st.course.paths do
		if path ~= st.path and st.i >= path.i0 and st.i < path.i1 then
			local i, _, lat, h, ok = Track.locate(path, st.pos, st.i)
			if ok and math.abs(lat) <= path.half[i] - R.RiderHalfWidth and math.abs(h - st.height) < 3.5 then
				st.path, st.i, st.lat, st.height = path, i, lat, h
				return
			end
		end
	end
	local side = if st.lat > 0 then 1 else -1
	local into = st.vel:Dot(Rt) * side
	st.pos -= Rt * (side * (math.abs(st.lat) - limit))
	st.lat = side * limit
	-- Leaning on a barrier gently turns the board downhill, so nobody gets pinned.
	local along = math.atan2(T.X, -T.Z)
	local off = (along - st.yaw + math.pi) % (2 * math.pi) - math.pi
	if off * side < 0 then
		st.yaw += off * math.min(2.4 * dt, 1)
	end
	if into <= 0 then
		return
	end
	st.vel -= Rt * (side * into * 1.12)
	if st.mode == "ride" and into > R.WallBailSpeed then
		bail(st, "Hit the barrier")
	elseif into > 6 then
		st.vel *= math.clamp(1 - into / R.WallBailSpeed * (1 - R.WallScrape), 0.5, 1)
		-- Nose follows the barrier, so holding the wrong key never traps you.
		local flat = Vector3.new(st.vel.X, 0, st.vel.Z)
		if flat.Magnitude > 4 then
			st.yaw = math.atan2(flat.X, -flat.Z)
		end
		st.wobble = math.max(st.wobble, 0.35)
		emit(st, { kind = "scrape", side = side, force = into })
	end
end

local function obstacles(st: State, now: number, Rt: Vector3)
	for _, o in st.course.obstacles do
		if o.path == st.path and math.abs(o.s - st.s) < o.hs + 2 then
			local dl = st.lat - Track.obstacleLat(o, now)
			local overlap = o.hl + R.RiderHalfWidth * 0.7 - math.abs(dl)
			if overlap > 0 and st.height < o.height - 0.6 and (st.hits[o.id] or -9) < now - 2 then
				st.hits[o.id] = now
				local speed = st.vel.Magnitude
				if o.soft then
					st.vel *= 0.8
					st.wobble = 0.6
					emit(st, { kind = "knock", obstacle = o })
				elseif overlap < 1.3 or speed < 26 then
					-- A clip, not a crash: shove the rider clear.
					local side = if dl >= 0 then 1 else -1
					st.pos += Rt * (side * overlap)
					st.vel = st.vel * 0.78 + Rt * (side * 12)
					st.wobble = 0.7
					emit(st, { kind = "knock", obstacle = o })
				else
					bail(st, "Hit an obstacle")
				end
			end
		end
	end
end

function Physics.step(st: State, input: Input, dt: number, now: number)
	st.wobble = math.max(st.wobble - dt, 0)
	st.boost = math.max(st.boost - dt, 0)
	st.jumpBuffer = if input.jump then R.JumpBuffer else math.max(st.jumpBuffer - dt, 0)
	st.steer += (math.clamp(input.steer, -1, 1) - st.steer) * math.min(R.SteerSmoothing * dt, 1)

	local speed = st.vel.Magnitude

	if st.mode == "bail" then
		st.bail -= dt
		-- Slide to a stop along the road; the controller handles the respawn.
		st.vel *= math.exp(-2.6 * dt)
		if st.bail <= 0 then
			emit(st, { kind = "recover" })
			st.bail = math.huge
		end
	elseif st.mode == "ride" then
		local n = st.normal
		local surf = Config.Surfaces[st.surface] or Config.Surfaces.Asphalt
		local steerFactor = if input.tuck then R.TuckSteerMultiplier else 1
		if input.brake and speed > 20 then
			steerFactor = R.BrakeSteerMultiplier
		end
		local x = math.clamp(speed / R.HighSpeed, 0, 1)
		local yawRate = R.YawRateLow + (R.YawRateHigh - R.YawRateLow) * math.sqrt(x)
		-- A parked board pivots slowly instead of spinning on the spot.
		yawRate *= math.clamp(speed / 10, 0.25, 1)
		st.yaw += st.steer * yawRate * steerFactor * dt

		local fwd = onPlane(heading(st.yaw), n).Unit
		if st.vel:Dot(fwd) < -4 then
			fwd = -fwd -- rolling fakie after a 180
		end
		local along = st.vel:Dot(fwd)
		local side = onPlane(st.vel, n) - fwd * along
		side *= math.exp(-surf.grip * (if input.brake then 0.6 else 1) * dt)

		local accel = -R.Gravity * UP:Dot(fwd)
		local drag = R.AirDrag * speed * speed
		if input.tuck then
			drag *= R.TuckDragMultiplier
		end
		if input.draft then
			drag *= R.DraftDragMultiplier
		end
		accel -= drag
		if input.push and speed < R.PushFadeSpeed and not input.brake then
			accel += R.PushAccel * (1 - speed / R.PushFadeSpeed) + 3
		end
		if st.boost > 0 then
			accel += R.BoostAccel * (1 - speed / R.MaxSpeed)
		end
		along += accel * dt
		local resist = R.RollingResistance * surf.roll + (if input.brake then R.BrakeDecel else 0)
		if along > 0 then
			along = math.max(along - resist * dt, 0)
		else
			along = math.min(along + resist * dt, 0)
		end
		along = math.clamp(along, -20, R.MaxSpeed)
		st.vel = fwd * along + side

		if st.jumpBuffer > 0 then
			st.jumpBuffer = 0
			st.vel += n * R.JumpImpulse
			takeOff(st, true)
		end
	else
		st.airTime += dt
		st.vel -= UP * (R.AirGravity * dt)
		st.yaw += st.steer * R.AirYawRate * dt
		local _, _, Rt = Track.frameAt(st.path, st.i, 0)
		st.vel += Rt * (st.steer * R.AirStrafe * dt)
		if st.coyote > 0 then
			st.coyote -= dt
			if st.jumpBuffer > 0 then
				st.jumpBuffer, st.coyote = 0, 0
				st.vel += UP * R.JumpImpulse
				emit(st, { kind = "jump" })
			end
		end
		local trick = st.trick
		if trick then
			trick.t += dt
			local over = if trick.id == "Grab" then (not input.grab and trick.t >= trick.dur) else trick.t >= trick.dur
			if over then
				table.insert(st.tricksDone, trick.id)
				if trick.id == "Spin" then
					st.yaw += math.pi -- the board really is backwards now
				end
				st.trick = nil
				emit(st, { kind = "trickDone", id = trick.id })
			end
		elseif input.trick and st.airTime > 0.06 then
			local spec = Tricks.List[input.trick]
			if spec then
				st.trick = { id = input.trick, t = 0, dur = spec.time }
				emit(st, { kind = "trick", id = input.trick })
			end
		end
	end

	-- Move, then ask the road where we ended up.
	st.pos += st.vel * dt
	local i, t, lat, h, inside = Track.locate(st.path, st.pos, st.i)
	if not inside then
		-- Ran off the end of a shortcut: pick up the main road again.
		local path, pi, pt, plat, ph = Track.resolve(st.course, st.path, st.pos, i, 4)
		if path then
			st.path, i, t, lat, h = path, pi, pt, plat, ph
		end
	end
	st.i, st.lat, st.height = i, lat, h
	local _, T0, Rt0 = Track.frameAt(st.path, i, t)
	walls(st, T0, Rt0, dt)
	i = st.i
	i, t, lat, h = Track.locate(st.path, st.pos, i)
	st.i, st.lat = i, lat
	st.s = (i - 1 + t) * DS
	local _, T, Rt, U = Track.frameAt(st.path, i, t)
	st.surface = st.course.surface[i]

	local lift, n = surfaceAt(st, T, Rt, U, st.s, lat)
	local above = h - lift
	st.height = above
	local hole = Track.isGap(st.path, st.s)

	if st.mode == "air" then
		if hole then
			if h < -14 then
				bail(st, "Missed the gap")
			end
		elseif above <= 0 then
			if above < -4 then
				bail(st, "Came up short")
			else
				land(st, n)
			end
			st.pos -= U * above
			st.height = 0
			st.normal = n
		end
	elseif st.mode == "ride" then
		if hole or above > 0.5 * R.StickAccel * dt * dt + 0.004 then
			takeOff(st, false)
		else
			st.pos -= U * above
			st.height = 0
			local before = st.vel.Magnitude
			local v = onPlane(st.vel, n)
			if v.Magnitude > 0.01 and before > 0.01 then
				v = v.Unit * before -- transitions redirect speed, they do not eat it
			end
			st.vel = v
			st.normal = n
		end
	elseif not hole and above < 0 then
		st.pos -= U * above
		st.vel = onPlane(st.vel, n)
		st.normal = n
	elseif above > 0.2 then
		st.vel -= UP * (R.Gravity * dt)
	end

	if st.mode ~= "bail" then
		obstacles(st, now, Rt)
		if st.mode == "ride" then
			for _, pad in st.course.pads do
				if pad.path == st.path and st.padHit ~= pad.id and st.s >= pad.s0 and st.s <= pad.s1 and math.abs(lat - pad.lat) < pad.half then
					st.padHit = pad.id
					st.boost = R.BoostTime
					emit(st, { kind = "boost" })
				end
			end
		end
	end

	local target = -st.steer * R.MaxLean * math.clamp(st.vel.Magnitude / 60, 0.15, 1)
	if st.mode ~= "ride" then
		target *= 0.35
	end
	st.lean += (target - st.lean) * math.min(9 * dt, 1)
	local v = st.vel.Magnitude
	if v > R.MaxSpeed then
		st.vel *= R.MaxSpeed / v
	end
end

-- Contact-point CFrame for the board: -Z along the deck, +Y out of the road.
function Physics.boardCFrame(st: State): CFrame
	local n = st.normal
	if st.mode == "air" then
		-- Ease back toward level with the road below for a natural landing.
		n = st.normal:Lerp(st.path.U[st.i], math.clamp(st.airTime * 1.6, 0, 1)).Unit
	end
	local fwd = onPlane(heading(st.yaw), n)
	fwd = if fwd.Magnitude > 0.01 then fwd.Unit else st.path.T[st.i]
	local right = fwd:Cross(n).Unit
	return CFrame.fromMatrix(st.pos, right, n, -fwd) * CFrame.Angles(0, 0, st.lean)
end

return Physics
