--!nonstrict
--!optimize 2
-- Long hair that hangs from a point of the head: tails and braids. A short chain is worked out for
-- each, in a frame that moves with the head but does not turn, so speed itself cannot upset it. What
-- pulls on the chain is its own shape, gravity once the head tips, the air rushing past, and every
-- jolt of the head: a push, a landing, a turn. It never goes into the skull, the neck, the back or
-- a bag, and under a hat it never rises through the brim.

local Strand = {}

local V = Vector3.new
local GRAVITY = 62
local STEP = 1 / 120
local AIR = 1.05 -- how hard air drags hair along, per second
local FIRM = { 420, 150, 80, 52, 40, 34 } -- how much each link wants its own shape: stiff at the tie
local CALM = { 17, 9, 6.5, 5.5, 5, 5 } -- and how soon it stops swinging
local JOLT = 520 -- the hardest shove of the head that is passed on

local ROOM = 0.07 -- between the middle of a tail and what it slides over
local BRIM = 0.75 -- how far out brims and peaks go: past them hair may rise again

-- What hair slides over, each an ellipsoid in the space of a limb. Measured off the clothes: hair that
-- is held further off than that stands behind the back like a board, and closer it sinks into the shirt
-- way: "flat" for a trunk, which is broader and flatter than an ellipsoid; "across" for what hair slides off
-- to the front or the back, not along it
local BODY: { { any } } = {
	{ "Head", V(0, 0.2, -0.17), V(0.56, 0.62, 0.62) },
	{ "Head", V(0, -0.42, 0.02), V(0.33, 0.5, 0.36) },
	{ "UpperTorso", V(0, -0.26, -0.03), V(0.81, 1, 0.5), "flat" },
	{ "UpperTorso", V(0, 0.42, 0.01), V(1.05, 0.36, 0.4), "across" }, -- the shoulders
	{ "UpperTorso", V(0, 0.62, -0.02), V(0.62, 0.34, 0.37) }, -- and where they meet the neck
}
local TRUNK = 3
-- How far back the trunk of a build lies, and how deep it is, against the average
local BUILDS: { [string]: { number } } = { Slight = { -0.07, 0.9 }, Lean = { -0.04, 0.95 }, Curvy = { -0.11, 1 }, Solid = { 0.03, 1.3 }, Strong = { 0, 1.1 } }
local HOOD = { "UpperTorso", V(0, 0.2, 0.28), V(0.7, 0.6, 0.39) } -- pushed back
local BAG = { "UpperTorso", V(0, -0.22, 0.5), V(0.62, 0.86, 0.46) }

-- How far out of an ellipsoid a point of its limb is: 1 on its surface
local function depth(own: Vector3, size: Vector3, room: number, way: string?): number
	local x, y, z = own.X / (size.X + room), own.Y / (size.Y + room), own.Z / (size.Z + room)
	if way == "flat" then
		return (math.abs(x) ^ 3 + math.abs(y) ^ 3 + math.abs(z) ^ 3) ^ (1 / 3)
	end
	return math.sqrt(x * x + y * y + z * z)
end

-- chain: points along the hair from its tie, in the space of the head. loose: how freely it swings,
-- 1 for a ponytail. thick: room it needs over the shirt. roof: under a hat, a point and a normal that it stays below.
-- build: the body it falls on; hood: one lies on its back. curtain: it is one of several that carry one sheet of hair between them.
function Strand.new(chain: { Vector3 }, opts: { loose: number?, roof: { Vector3 }?, bag: boolean?, thick: number?, build: string?, hood: boolean?, curtain: boolean? }?): any
	local o = opts or {}
	local s: any = { rest = chain, long = {}, p = {}, v = {}, turn = {}, seed = chain[1].X * 7 + chain[1].Y, loose = o.loose or 1, roof = o.roof, bag = o.bag, thick = o.thick or ROOM, fresh = true }
	local n = #chain - 1
	local girth = BUILDS[o.build or ""]
	s.body = table.clone(BODY)
	if girth then
		local b = BODY[TRUNK] :: any
		s.body[TRUNK] = { b[1], b[2] + V(0, 0, girth[1]), b[3] * V(1, 1, girth[2]), b[4] }
	end
	if o.hood then
		table.insert(s.body, HOOD)
	end
	-- Where hair was laid close to the head on purpose, the head does not push it off again
	s.lies = {}
	for i, b in BODY do
		if b[1] == "Head" then
			local own = {}
			for k = 1, n do
				own[k] = math.min(depth(chain[k + 1] - b[2] :: Vector3, b[3] :: Vector3, ROOM), 1)
			end
			s.lies[i] = own
		end
	end
	s.over = {}
	for k = 1, n do
		s.over[k] = if o.roof then math.max((chain[k + 1] - o.roof[1]):Dot(o.roof[2]) + ROOM, 0) else 0
	end
	for k = 1, n do
		s.long[k] = (chain[k + 1] - chain[k]).Magnitude
		s.turn[k] = CFrame.identity
	end
	-- A curtain is one with the hair above it: it gives way little up there, and neighbours stay in step
	if o.curtain then
		s.bend = {}
		for k = 1, n do
			s.bend[k] = 0.36 * k
		end
		s.seed = chain[1].X * 1.6 + chain[1].Z
	-- Something as wide as the head that hangs by one chain would come out of the hair above with its upper
	-- edge if a shoulder turned it hard there
	elseif s.loose < 0.5 then
		s.bend = {}
		for k = 1, n do
			s.bend[k] = 0.1 + 0.8 * ((k - 1) / math.max(n - 1, 1)) ^ 0.8
		end
	end
	return s
end

local function outside(p: Vector3, limb: CFrame, mid: Vector3, size: Vector3, room: number, least: number, way: string?): Vector3
	local own = limb:PointToObjectSpace(p) - mid
	local r = depth(own, size, room, way)
	if r >= least or r < 1e-4 then
		return p
	end
	if way == "across" then
		local x = own.X / (size.X + room)
		local wide = math.sqrt((1 - x * x) / math.max(r * r - x * x, 1e-6))
		return limb * (own * V(1, wide, wide) + mid)
	end
	if way == "flat" then
		-- Straight out of the surface. Away from the middle would be along the back rather than off it, and the
		-- length of the link would undo that
		local x, y, z = own.X / (size.X + room), own.Y / (size.Y + room), own.Z / (size.Z + room)
		local out = V(x * math.abs(x) / (size.X + room), y * math.abs(y) / (size.Y + room), z * math.abs(z) / (size.Z + room)) / (r * r)
		return limb * (own + out * ((least - r) / out:Dot(out)) + mid)
	end
	return limb * (own * (least / r) + mid)
end

-- One frame. `limbs`: the rider's parts by name. `gust`: the wind, in studs a second.
function Strand.step(s: any, limbs: { [string]: BasePart }, dt: number, t: number, gust: Vector3?)
	local head, trunk = limbs.Head.CFrame, limbs.UpperTorso.CFrame
	local rest, p, v, long, n = s.rest, s.p, s.v, s.long, #s.long
	local body, lies, above = s.body, s.lies, s.over
	local at = head * rest[1]
	local turn = head.Rotation
	if s.fresh or dt > 0.25 or (at - s.at).Magnitude > 400 * dt + 6 then -- just put on, or set down somewhere else
		for k = 1, n do
			p[k], v[k] = turn * (rest[k + 1] - rest[1]), Vector3.zero
		end
		s.fresh, s.at, s.speed = false, at, Vector3.zero
		return
	end
	if dt <= 0 then
		return
	end
	local speed = (at - s.at) / dt
	speed = s.speed + (speed - s.speed) * (1 - math.exp(-28 * dt)) -- a frame that comes late is not a blow
	local jolt = (s.speed - speed) / dt
	if jolt.Magnitude > JOLT then
		jolt = jolt.Unit * JOLT
	end
	s.at, s.speed = at, speed
	local air = (gust or Vector3.zero) - speed
	local rush = air.Magnitude
	-- Rough air: hair flutters across the wind, more the faster one goes
	local flap = math.min(rush, 130) * 0.42
	local side = head.RightVector
	local seed, rate = s.seed, 5 + math.min(rush, 120) * 0.09
	local tip = turn * V(0, -1, 0)
	local lean = V(0, -1, 0) - tip -- what gravity does beyond the hair's own hang
	local roofAt, roofUp = nil, nil
	if s.roof then
		roofAt, roofUp = head * s.roof[1] - at, turn * s.roof[2]
	end
	-- How far hair may bend counts from the way it hangs off the head. In a tuck the chest lies nearly flat under
	-- a level head: it may bend that much further there, or the limit would hold it inside the back
	local bow = if s.bend then math.max(math.acos(math.clamp(head.UpVector:Dot(trunk.UpVector), -1, 1)) - 0.25, 0) else 0
	local todo = math.clamp(math.ceil(dt / STEP), 1, 6)
	local h = dt / todo
	for _ = 1, todo do
		local last = Vector3.zero
		for k = 1, n do
			local own = turn * (rest[k + 1] - rest[1])
			local free = k / n
			local most = if s.bend then math.min(s.bend[k] + bow, math.pi) else math.pi
			local beat = t * rate - k * 1.15 + seed
			local a = (own - p[k]) * (FIRM[k] / s.loose) - v[k] * CALM[k] + jolt * (0.55 + 0.45 * free) + (lean * GRAVITY + (air - v[k]) * AIR + side * (math.sin(beat) + 0.5 * math.sin(beat * 2.3 + 1)) * flap + Vector3.yAxis * math.sin(beat * 1.37 + 2) * flap * 0.5) * free * s.loose
			local was = p[k]
			local to = was + (v[k] + a * h) * h
			local way = to - last
			to = last + (if way.Magnitude > 1e-4 then way.Unit else tip) * long[k]
			-- Out of the head, the back and the brim, then back to its length from the link before it, until
			-- one no longer undoes the other
			for _ = 1, 8 do
				local before = to
				local world = to + at
				for i, b in body do
					local own_ = lies[i] -- the head: it moves with the hair
					world = outside(world, if own_ then head else trunk, b[2], b[3], if own_ then ROOM else s.thick, if own_ then own_[k] else 1, b[4])
				end
				if s.bag then
					world = outside(world, trunk, BAG[2], BAG[3], s.thick, 1)
				end
				to = world - at
				if roofUp then
					local off = to - roofAt
					local over = off:Dot(roofUp)
					to -= roofUp * math.max(over + ROOM - above[k] - math.max((off - roofUp * over).Magnitude - BRIM, 0), 0)
				end
				way = to - last
				if way.Magnitude > 1e-4 then
					way = way.Unit
					if s.bend then
						local hang = (turn * (rest[k + 1] - rest[k])).Unit
						local off = math.acos(math.clamp(way:Dot(hang), -1, 1))
						if off > most then -- between the two, as far over as it may go
							way = (hang * math.sin(off - most) + way * math.sin(most)).Unit
						end
					end
					to = last + way * long[k]
				end
				if (to - before).Magnitude < 0.01 then
					break
				end
			end
			local pace = (to - was) / h
			v[k] = if pace.Magnitude > 60 then pace.Unit * 60 else pace
			p[k] = to
			last = to
		end
	end
	s.dt = dt
end

-- How a link has turned from the way it was made, in the space of the head.
local function swing(from: Vector3, to: Vector3): CFrame
	local axis = from:Cross(to)
	local sin, cos = axis.Magnitude, from:Dot(to)
	if sin < 1e-5 then
		return CFrame.identity
	end
	return CFrame.fromAxisAngle(axis / sin, math.atan2(sin, cos))
end

-- Where each link is now, as a move from where it was made, in the space of the head.
function Strand.links(s: any, head: CFrame): { CFrame }
	local back = head.Rotation:Inverse()
	local rest, p, out = s.rest, s.p, s.turn
	local last = Vector3.zero
	for k = 1, #s.long do
		local now = back * p[k]
		local base = rest[k]
		out[k] = CFrame.new(rest[1] + last) * swing((rest[k + 1] - base).Unit, (now - last).Unit) * CFrame.new(-base)
		last = now
	end
	return out
end

-- The whole tail as one stiff piece, for where a mesh may not bend: it points where most of it goes.
function Strand.whole(s: any, head: CFrame): CFrame
	local rest, n = s.rest, #s.long
	local mid = math.max(n - 1, 1)
	local now = head.Rotation:Inverse() * s.p[mid]
	return CFrame.new(rest[1]) * swing((rest[mid + 1] - rest[1]).Unit, now.Unit) * CFrame.new(-rest[1])
end

-- The bones of a curtain: one that stays with the head, then those of each chain in turn. Which point
-- of the hair follows which was worked out in art/.
function Strand.bones(chains: { { Vector3 } }): { any }
	local rig = { { index = 1, name = "Held", bind = CFrame.identity } }
	for _, chain in chains do
		for k = 1, #chain - 1 do
			table.insert(rig, { index = #rig + 1, name = "Link" .. #rig, bind = CFrame.new(chain[k]) })
		end
	end
	return rig
end

-- Gives a shape bones along the chain, so that it bends in a curve. Vertices share the two nearest links.
function Strand.rig(shape: any, chain: { Vector3 })
	local n = #chain - 1
	local rig = {}
	for k = 1, n do
		rig[k] = { index = k, name = "Link" .. k, bind = CFrame.new(chain[k]) }
	end
	local total, start = 0, {}
	for k = 1, n do
		start[k] = total
		total += (chain[k + 1] - chain[k]).Magnitude
	end
	local which, much = table.create(#shape.p), table.create(#shape.p)
	for i, p in shape.p do
		local best, along = math.huge, 0
		for k = 1, n do
			local a, way = chain[k], chain[k + 1] - chain[k]
			local x = math.clamp((p - a):Dot(way) / way:Dot(way), 0, 1)
			local far = (p - a - way * x).Magnitude
			if far < best then
				best, along = far, k + x -- 1 at the tie, n + 1 at the tip
			end
		end
		local mid = math.clamp(along - 0.5, 1, n) -- the middle of a link is all its own
		local k = math.min(math.floor(mid), n)
		local x = mid - k
		x = x * x * (3 - 2 * x)
		if x < 0.02 or k == n then
			which[i], much[i] = { k }, { 1 }
		elseif x > 0.98 then
			which[i], much[i] = { k + 1 }, { 1 }
		else
			which[i], much[i] = { k, k + 1 }, { 1 - x, x }
		end
	end
	shape.j, shape.w, shape.rig = which, much, rig
end

return Strand
