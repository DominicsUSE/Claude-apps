--!nonstrict
--!optimize 2
-- Long hair that hangs from a point of the head: tails and braids. A short chain is worked out for
-- each, in a frame that moves with the head but does not turn, so speed itself cannot upset it. What
-- pulls on the chain is its own shape, gravity once the head tips, the air rushing past, and every
-- jolt of the head: a push, a landing, a turn. It never goes into the skull, the neck, the back or
-- a bag, and under a hat it never rises through the brim. Where something is in its way it goes round that
-- in one curve: no link turns far from the one before it, and what is left over is shared by all of them.

local Strand = {}

local V = Vector3.new
local GRAVITY = 62
local STEP = 1 / 120
local AIR = 1.05 -- how hard air drags hair along, per second
local FIRM = { 420, 150, 80, 52, 40, 34 } -- how much each link wants its own shape: stiff at the tie
local CALM = { 17, 9, 6.5, 5.5, 5, 5 } -- and how soon it stops swinging
local JOLT = 520 -- the hardest shove of the head that is passed on

local ROOM = 0.07 -- between the middle of a tail and what it slides over
local TAILS = 0.1 -- and between that and a shirt, which bulges over the shoulder blades of one who bends
local BRIM = 0.75 -- how far out brims and peaks go: past them hair may rise again
-- How far a link may turn from the way it follows on the one before it, from the tie on. Hair as wide as the head
-- may do so least where it comes out of the hair above, or its upper edge would show there
local TAIL = { 0.55, 0.5, 0.48, 0.48, 0.5, 0.5 }
local PLAIT = { 0.5, 0.45, 0.42, 0.42, 0.45, 0.45 }
local SHEET = { 0.28, 0.5, 0.5, 0.46, 0.46, 0.46 }
-- Under a hat the rim covers that edge, and there is little room between the rim and a shoulder
local COVERED = { 0.7, 0.8, 0.7, 0.5, 0.46, 0.46 }
local WIDE = { 0.12, 0.3, 0.36, 0.4, 0.4, 0.4 }
local SLACK = 0.14 -- how much nearer or further apart the chains of one sheet may come, as a share of the way between them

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
local RIDGE, AHEAD = 0.8, 0.08 -- how high the shoulders are, and how far back a braid may get that was laid in front of them; more above them
-- How far back the trunk of a build lies, and how deep it is, against the average
local BUILDS: { [string]: { number } } = { Slight = { -0.07, 0.9 }, Lean = { -0.04, 0.95 }, Curvy = { -0.11, 1 }, Solid = { 0.03, 1.3 }, Strong = { 0, 1.1 } }
local HOOD = { "UpperTorso", V(0, 0.12, 0.1), V(0.85, 0.85, 0.5) } -- pushed back: it stands round the neck and hangs behind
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
	local s: any = { rest = chain, long = {}, p = {}, v = {}, turn = {}, seed = chain[1].X * 7 + chain[1].Y, loose = o.loose or 1, roof = o.roof, thick = o.thick or TAILS, fresh = true }
	local n = #chain - 1
	-- Where hair was laid close to the head on purpose, the head does not push it off again
	s.skull, s.chest = {}, {}
	for i, b in BODY do
		if b[1] == "Head" then
			local lies = {}
			for k = 1, n do
				lies[k] = math.min(depth(chain[k + 1] - b[2] :: Vector3, b[3] :: Vector3, ROOM), 1)
			end
			table.insert(s.skull, { b[2], b[3], b[4], lies })
		else
			local girth = if i == TRUNK then BUILDS[o.build or ""] else nil
			table.insert(s.chest, if girth then { b[2] + V(0, 0, girth[1]), b[3] * V(1, 1, girth[2]), b[4], s.thick } else { b[2], b[3], b[4], s.thick })
		end
	end
	if o.hood then
		-- A tail as wide as the neck has braids on its inside as well, and they are the first to meet it
		table.insert(s.chest, { HOOD[2], HOOD[3], nil, s.thick + (if s.loose < 0.5 then 0.06 else 0) })
	end
	if o.bag then
		table.insert(s.chest, { BAG[2], BAG[3], nil, s.thick })
	end
	s.over = {}
	for k = 1, n do
		s.over[k] = if o.roof then math.max((chain[k + 1] - o.roof[1]):Dot(o.roof[2]) + ROOM, 0) else 0
	end
	for k = 1, n do
		s.long[k] = (chain[k + 1] - chain[k]).Magnitude
		s.turn[k] = CFrame.identity
	end
	-- Which way each link hangs, how near to the back that is (-1 for a lock in front of the shoulders, which never lies on it)
	-- and how much of the way down: the further down, the more it goes with the back when that is bowed
	s.way, s.lay, s.cos, s.sin, s.hard, s.hold = {}, {}, {}, {}, {}, {}
	local most = if o.curtain then (if o.roof then COVERED else SHEET) elseif s.loose < 0.5 then WIDE elseif s.loose < 1 then PLAIT else TAIL
	s.tail = most == TAIL
	for k = 1, n do
		s.way[k] = (chain[k + 1] - chain[k]).Unit
		local mid = (chain[k] + chain[k + 1]) / 2
		local behind = math.clamp((chain[k + 1].Z - 0.05) / 0.25, 0, 1)
		s.lay[k] = if chain[k + 1].Z < -0.25 then -1 else behind * behind * (3 - 2 * behind) * math.clamp(-mid.Y / 0.85, 0, 1)
		local bend = most[math.min(k, #most)]
		s.cos[k], s.sin[k] = math.cos(bend), math.sin(bend)
		local give = bend + (if most == WIDE then 0.35 else 0.2)
		s.hard[k], s.hold[k] = math.cos(give), math.sin(give)
	end
	if o.curtain then
		s.seed = chain[1].X * 1.6 + chain[1].Z -- neighbours stay in step
		-- Each has a lane of its own down the back, as far from the spine as it was cut
		s.lane, s.bend = {}, {}
		-- How much more it bends on the back, how much more it gives way there, and how much it may be pushed beyond that.
		-- Below a hat it bends far as it is, and is not to fold over a shoulder
		s.more, s.give, s.spare = 0.35, 0.35, 0.2
		if o.roof then
			s.more, s.give, s.spare = -0.2, 0.13, 0.14
		end
		for k = 1, n do
			s.lane[k], s.bend[k] = chain[k + 1].X, most[math.min(k, #most)]
		end
	end
	return s
end

-- Chains side by side that carry one sheet: they keep their distance, so that the sheet keeps its width.
function Strand.beside(a: any, b: any)
	for s, o in { [a] = b, [b] = a } do
		local off = {}
		for k = 1, math.min(#s.long, #o.long) do
			off[k] = s.rest[k + 1] - o.rest[k + 1]
		end
		s.beside = s.beside or {}
		local known = false -- another level of detail hangs on the same chains
		for _, other in s.beside do
			known = known or other.s == o
		end
		if not known then
			table.insert(s.beside, { s = o, off = off })
		end
	end
end

-- v, turned the way that takes the direction a to the direction b
local function carried(v: Vector3, a: Vector3, b: Vector3): Vector3
	local c = 1 + a:Dot(b)
	if c < 1e-3 then
		return v
	end
	local m = a + b
	return v - m * (v:Dot(m) / c) + b * (2 * v:Dot(a))
end

-- The direction d, brought back to where it is no further from e than an angle allows.
local function within(d: Vector3, e: Vector3, cos: number, sin: number): Vector3
	local c = d:Dot(e)
	if c >= cos then
		return d
	end
	local side = d - e * c
	local m = side.Magnitude
	return if m < 1e-4 then e else e * cos + side * (sin / m)
end

-- A point in the space of a limb, moved out of an ellipsoid. lay: how much this is hair of the back of the head,
-- below nothing for a lock that belongs in front of the shoulders. tail: a single one, which is pushed up and back,
-- hardly to one side: a hat above it would squeeze it out over the arm, and there it would stay
local function outside(p: Vector3, mid: Vector3, size: Vector3, way: string?, room: number, least: number, lay: number, tail: boolean?): Vector3
	local own = p - mid
	local r = depth(own, size, room, way)
	if r >= least or r < 1e-4 then
		return p
	end
	if way == "across" or tail and way ~= "flat" and lay > 0.2 then
		-- A front lock finds its way to the front from a little behind the ridge too, or it would come to rest on top
		local x, y, z = own.X / (size.X + room), own.Y / (size.Y + room), own.Z / (size.Z + room)
		local left = 1 - x * x
		local ridge = if lay < 0 then math.min(0.4, math.sqrt(math.max(left, 0)) * 0.8) else 0
		local a, b = math.max(y * y + (z - ridge) ^ 2, 1e-6), ridge * (z - ridge)
		local far = (math.sqrt(math.max(b * b - a * (ridge * ridge - left), 0)) - b) / a
		return V(own.X, own.Y * far, (ridge + (z - ridge) * far) * (size.Z + room)) + mid
	end
	if way == "flat" then
		-- Straight out of the surface. Away from the middle would be along the back rather than off it, and the
		-- length of the link would undo that
		local x, y, z = own.X / (size.X + room), own.Y / (size.Y + room), own.Z / (size.Z + room)
		if lay > 0.3 and r < 0.85 then -- the chest was swung through it: it belongs behind that, whatever side is nearest
			return V(own.X, own.Y, (size.Z + room) * (1 - math.abs(x) ^ 3 - math.abs(y) ^ 3) ^ (1 / 3)) + mid
		end
		local out = V(x * math.abs(x) / (size.X + room), y * math.abs(y) / (size.Y + room), z * math.abs(z) / (size.Z + room)) / (r * r)
		local to = if tail and lay > 0 then out * V(1 - math.min(lay * 3, 1) * 0.9, 1, 1) else out
		return own + to * ((least - r) / out:Dot(to)) + mid
	end
	return own * (least / r) + mid
end

-- A point behind the back, moved straight out of it as far as `out` says, or down on it as far as `down` says.
local function laid(p: Vector3, trunk: CFrame, s: any, out: number, down: number): Vector3
	local own = trunk:PointToObjectSpace(p)
	local z = -1
	for _, b in s.chest do
		local mid, size, room = b[1], b[2], b[4]
		local x, y = math.abs(own.X - mid.X) / (size.X + room), math.abs(own.Y - mid.Y) / (size.Y + room)
		local left = if b[3] == "flat" then math.max(1 - x * x * x - y * y * y, 0) ^ (1 / 3) else math.sqrt(math.max(1 - x * x - y * y, 0))
		if left > 0 then
			z = math.max(z, mid.Z + (size.Z + room) * left)
		end
	end
	if z < 0 or own.Z < -0.1 then
		return p
	end
	return trunk * V(own.X, own.Y, own.Z + (z - own.Z) * (if z > own.Z then out else down))
end

-- One frame. `limbs`: the rider's parts by name. `gust`: the wind, in studs a second.
function Strand.step(s: any, limbs: { [string]: BasePart }, dt: number, t: number, gust: Vector3?)
	local head, trunk = limbs.Head.CFrame, limbs.UpperTorso.CFrame
	local rest, p, v, long, n = s.rest, s.p, s.v, s.long, #s.long
	local skull, chest, above = s.skull, s.chest, s.over
	local at = head * rest[1]
	local turn = head.Rotation
	-- How far the flutter has come. It beats faster the faster the head goes, which is the same for all chains of a sheet.
	-- It has to be counted up: the clock times a rate that changes leaps about, the more the later it is
	local went = (gust or Vector3.zero) * dt - (head.Position - (s.mid or head.Position))
	s.beat = (s.beat or 0) + 5 * dt + math.min(went.Magnitude, 120 * dt) * 0.09
	s.mid = head.Position
	-- The way it hangs. Where the chest is bowed under the head, hair at the back lies down along that, more so with
	-- every link: laid like that it only touches the shirt, and need not be pushed out of it to wherever that is near
	local own, way, lay, d = s.own, s.now, s.lay, s.d
	if not own then
		own, way = {}, {}
		d = {}
		s.own, s.now, s.to, s.d = own, way, {}, d
	end
	local up, over = head.UpVector, trunk.UpVector
	local bow = math.acos(math.clamp(up:Dot(over), -1, 1))
	local low = math.clamp((bow - 0.2) / 0.5, 0, 1) * math.clamp(over:Dot(head.LookVector) * 4, 0, 1)
	local down = bow * low
	local axis = if down > 0.01 then up:Cross(over).Unit else nil
	local lane, across, off = s.lane, trunk.RightVector, -trunk.LookVector
	if lane and low ~= s.low then
		-- On the back it has to bend to the side as well as down, and where a shoulder comes up under it, at the root
		s.low = low
		for k = 1, n do
			local lies = math.max(lay[k], 0) * low
			local bend, most = s.bend[k] + lies * s.more, s.bend[k] + lies * (if k == 1 then 0.4 else s.give) + s.spare
			s.cos[k], s.sin[k], s.hard[k], s.hold[k] = math.cos(bend), math.sin(bend), math.cos(most), math.sin(most)
		end
	end
	local sum = Vector3.zero
	for k = 1, n do
		local w = turn * s.way[k]
		if axis and lay[k] > 0.01 then
			w = CFrame.fromAxisAngle(axis, down * lay[k]) * w
			if lane then
				-- The head looks to one side over a bowed chest, and hangs over there. The sheet comes back to the
				-- spine all the same, half of it on either side
				local x = math.clamp((lane[k] - trunk:PointToObjectSpace(at + sum).X) / long[k] * 0.7, -0.6, 0.6)
				w = w:Lerp(across * x - over * math.sqrt(1 - x * x), lay[k] * low * 0.85).Unit
			end
		end
		way[k] = w
		if lay[k] > 0.01 then -- on it, and straight out of it, not to one side
			w = laid(at + sum + w * long[k], trunk, s, math.min(lay[k] * 3, 1), lay[k] * low) - at - sum
			w = within(w.Unit, if k == 1 then way[1] else carried(way[k], way[k - 1], d[k - 1]), s.cos[k], s.sin[k])
		end
		d[k] = w
		sum += w * long[k]
		own[k] = sum
	end
	if s.fresh or dt > 0.25 or (at - s.at).Magnitude > 400 * dt + 6 then -- just put on, or set down somewhere else
		for k = 1, n do
			p[k], v[k] = own[k], Vector3.zero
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
	local count = s.beat + s.seed
	local lean = V(0, -1, 0) - turn * V(0, -1, 0) -- what gravity does beyond the hair's own hang
	local roofAt, roofUp = nil, nil
	if s.roof then
		roofAt, roofUp = head * s.roof[1] - at, turn * s.roof[2]
	end
	local cos, sin, hard, hold, to = s.cos, s.sin, s.hard, s.hold, s.to

	-- Out of the head, the back and the brim
	local function clear(q: Vector3, k: number): Vector3
		local was = head:PointToObjectSpace(q + at)
		local now = was
		for _, b in skull do
			now = outside(now, b[1], b[2], b[3], ROOM, b[4][k], 0)
		end
		if now ~= was then
			q = head * now - at
		end
		was = trunk:PointToObjectSpace(q + at)
		now = was
		if lay[k] < 0 and not lane then -- blown over the shoulder a braid would hang on that and stick out behind
			now -= V(0, 0, math.max(now.Z - AHEAD - math.max(now.Y - RIDGE, 0) * 1.6, 0))
		end
		-- A sheet that lies on the back keeps its lanes over a hood as well. Hair too short to get there may give way to
		-- the side: up and back is where its own head is
		local single = s.tail or lane and lay[n] > 0.5 and lay[k] * low > 0.25
		for _, b in chest do
			now = outside(now, b[1], b[2], b[3], b[4], 1, lay[k], single)
		end
		if now ~= was then
			q = trunk * now - at
		end
		if roofUp then
			local off = q - roofAt
			local high = off:Dot(roofUp)
			q -= roofUp * math.max(high + ROOM - above[k] - math.max((off - roofUp * high).Magnitude - BRIM, 0), 0)
		end
		return q
	end

	local todo = math.clamp(math.ceil(dt / STEP), 1, 6)
	local h = dt / todo
	for _ = 1, todo do
		for k = 1, n do
			local free = k / n
			local beat = count - k * 1.15
			local wind = (air - v[k]) * AIR + side * (math.sin(beat) + 0.5 * math.sin(beat * 2.3 + 1)) * flap + Vector3.yAxis * math.sin(beat * 1.37 + 2) * flap * 0.5
			local lies = math.max(lay[k], 0) * low
			if lane and lies > 0 and not s.roof then
				-- In the lee of the head less air reaches it. That runs along the back, hardly across it, and lifts nothing
				-- off. Below a hat it starts out further down, and the air straightens what folds over a shoulder
				wind = wind * (1 - 0.6 * lies) - (across * (wind:Dot(across) * 0.3) + off * (math.max(wind:Dot(off), 0) * 0.4)) * lies
			end
			local a = (own[k] - p[k]) * (FIRM[k] / s.loose) - v[k] * CALM[k] + jolt * (0.55 + 0.45 * free) + (lean * GRAVITY * (1 - lies) + wind) * free * s.loose
			to[k] = p[k] + (v[k] + a * h) * h
		end
		for _, o in s.beside or {} do
			if o.s.fresh then
				continue
			end
			local tie = turn * (o.s.rest[1] - s.rest[1])
			for k, apart in o.off do
				-- The way between them turns with the hair. On the back they lie side by side whichever way the head is turned
				local want = o.s.p[k] + (tie + carried(turn * apart, turn * s.way[k], way[k])):Lerp(own[k] - o.s.own[k], math.max(lay[k], 0) * low)
				local gap = want - to[k]
				local m, room = gap.Magnitude, apart.Magnitude * SLACK
				if m > room then
					to[k] += gap * ((1 - room / m) * 0.45)
				end
			end
		end
		-- As the links lie now, round what is in their way. A link that has to turn takes those above it along, from the
		-- tip up, and then none turns further from the one before it than hair bends
		for _ = 1, 4 do
			local last = Vector3.zero
			for k = 1, n do
				local w = to[k] - last
				d[k] = if w.Magnitude > 1e-4 then w.Unit else way[k]
				last = to[k]
			end
			for k = n, 2, -1 do
				local w = within(d[k - 1], carried(way[k - 1], way[k], d[k]), cos[k], sin[k])
				if w ~= d[k - 1] then
					d[k - 1] = w
					to[k - 1] = (if k > 2 then to[k - 2] else Vector3.zero) + w * long[k - 1]
				end
			end
			local off = 0
			last = Vector3.zero
			for k = 1, n do
				local w = to[k] - last
				d[k] = within(if w.Magnitude > 1e-4 then w.Unit else way[k], if k == 1 then way[1] else carried(way[k], way[k - 1], d[k - 1]), cos[k], sin[k])
				local free = last + d[k] * long[k]
				to[k] = clear(free, k)
				off = math.max(off, (to[k] - free).Magnitude)
				last = to[k]
			end
			if off < 0.01 then
				break
			end
		end
		-- And every link its own length, until that and what it lies on no longer undo each other
		local last = Vector3.zero
		for k = 1, n do
			local q = to[k]
			for _ = 1, 6 do
				local w = q - last
				local before = last + (if w.Magnitude > 1e-4 then w.Unit else way[k]) * long[k]
				q = clear(before, k)
				if (q - before).Magnitude < 0.01 then
					q = before
					break
				end
				q = last + (q - last).Unit * long[k]
			end
			-- Where there is no room at all it rather gives in to the shirt than folds
			local w = (q - last).Unit
			d[k] = within(w, if k == 1 then way[1] else carried(way[k], way[k - 1], d[k - 1]), hard[k], hold[k])
			if d[k] ~= w then
				q = last + d[k] * long[k]
			end
			local pace = (q - p[k]) / h
			v[k] = if pace.Magnitude > 60 then pace.Unit * 60 else pace
			p[k] = q
			last = q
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
