--!strict
--!optimize 2
-- Turns a course definition into a smooth ribbon of frames and answers
-- "where on the road is this point?" for physics, the server's progress
-- tracker, the camera, the world builder and the UI.
--
-- Axis convention, used everywhere in the project:
--   T = downhill along the road, R = rider's right, U = road surface up.
--   Board and character CFrames look down T (-Z is forward), +X is R.

local Track = {}

Track.DS = 4 -- studs of centreline per sample
local DS = Track.DS

export type Path = {
	i0: number,
	i1: number,
	P: { [number]: Vector3 },
	T: { [number]: Vector3 },
	R: { [number]: Vector3 },
	U: { [number]: Vector3 },
	half: { [number]: number },
	gap0: number?,
	gap1: number?,
	name: string,
}

export type Ramp = {
	path: Path,
	s0: number,
	len: number,
	height: number,
	lat: number,
	half: number,
	kind: string, -- "kicker" ends in a lip, "roller" is a smooth hump
}

export type Obstacle = {
	id: number,
	path: Path,
	kind: string,
	s: number,
	lat: number,
	hs: number, -- half length along the road
	hl: number, -- half width across it
	height: number,
	soft: boolean,
	sway: number, -- 0 for static
	period: number,
	phase: number,
}

export type Pad = { id: number, path: Path, s0: number, s1: number, lat: number, half: number }
export type Bolt = { id: number, path: Path, s: number, lat: number, h: number }
export type Zone = { kind: string, s0: number, s1: number, side: number }

export type Course = {
	id: string,
	def: any,
	main: Path,
	branches: { Path },
	paths: { Path },
	n: number,
	length: number,
	startS: number,
	finishS: number,
	checkpoints: { number }, -- s of each gate; the finish is the last one
	ramps: { Ramp },
	obstacles: { Obstacle },
	pads: { Pad },
	bolts: { Bolt },
	zones: { Zone },
	surface: { string },
	curvature: { number },
	grade: { number },
	top: number,
	bottom: number,
}

local function blur(a: { number }, radius: number)
	-- Two box passes: continuous curvature, so the road eases into every corner.
	local n = #a
	for _ = 1, 2 do
		local out = table.create(n, 0)
		local sum = 0
		for i = 1 - radius, 1 + radius do
			sum += a[math.clamp(i, 1, n)]
		end
		for i = 1, n do
			out[i] = sum / (2 * radius + 1)
			sum += a[math.clamp(i + radius + 1, 1, n)] - a[math.clamp(i - radius, 1, n)]
		end
		for i = 1, n do
			a[i] = out[i]
		end
	end
end

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end
Track.smooth = smooth

local function frame(tangent: Vector3, bank: number): (Vector3, Vector3)
	local r0 = tangent:Cross(Vector3.yAxis).Unit
	local u0 = r0:Cross(tangent)
	local c, s = math.cos(bank), math.sin(bank)
	return r0 * c - u0 * s, u0 * c + r0 * s
end

function Track.build(def: any): Course
	local kappa: { number }, grade: { number }, half: { number }, surface: { string } = {}, {}, {}, {}
	local starts: { number } = {}
	local count = 0
	for k, seg in def.segments do
		starts[k] = count * DS
		local steps = math.floor(seg.len / DS + 0.5)
		for _ = 1, steps do
			count += 1
			kappa[count] = math.rad(seg.turn or 0) / (steps * DS)
			grade[count] = (seg.grade or 8) / 100
			half[count] = (seg.width or def.width) / 2
			surface[count] = seg.surface or def.surface or "Asphalt"
		end
	end
	blur(kappa, 14)
	blur(grade, 18)
	blur(half, 10)

	local main: Path = { i0 = 1, i1 = count, P = {}, T = {}, R = {}, U = {}, half = half :: any, name = "main" }
	local p: Vector3 = def.origin
	local yaw = math.rad(def.heading or 0)
	for i = 1, count do
		local t = Vector3.new(math.sin(yaw), -grade[i], -math.cos(yaw)).Unit
		local r, u = frame(t, math.clamp(kappa[i] * 30, -0.22, 0.22))
		main.P[i], main.T[i], main.R[i], main.U[i] = p, t, r, u
		yaw += kappa[i] * DS
		p += t * DS
	end

	local course: Course = {
		id = def.id,
		def = def,
		main = main,
		branches = {},
		paths = { main },
		n = count,
		length = count * DS,
		startS = 60,
		finishS = 0,
		checkpoints = {},
		ramps = {},
		obstacles = {},
		pads = {},
		bolts = {},
		zones = {},
		surface = surface,
		curvature = kappa,
		grade = grade,
		top = main.P[1].Y,
		bottom = main.P[count].Y,
	}

	-- Branches are lateral offsets of the main line, so branch sample i always
	-- corresponds to main sample i and progress never needs translating.
	local branchAt: { [number]: Path } = {}
	for k, seg in def.segments do
		local b = seg.branch
		if b then
			-- Starts a little after the segment does, clear of any checkpoint gate.
			local i0 = math.floor((starts[k] + 60) / DS) + 1
			local i1 = math.floor((starts[k] + seg.len) / DS)
			local path: Path = { i0 = i0, i1 = i1, P = {}, T = {}, R = {}, U = {}, half = {}, name = b.name or "shortcut" }
			local bh = (b.width or 26) / 2
			for i = i0, i1 do
				local x = (i - i0) / (i1 - i0)
				local ease = smooth(math.min(x, 1 - x) / 0.34)
				local side = if b.offset > 0 then 1 else -1
				local inner = side * math.max(half[i] - bh, 0)
				local lateral = inner + (b.offset - inner) * ease
				local lift = (b.lift or 0) * smooth((math.min(x, 1 - x) - 0.16) / 0.3)
				path.P[i] = main.P[i] + main.R[i] * lateral + Vector3.yAxis * lift
				path.half[i] = bh
			end
			for i = i0, i1 do
				local t = (path.P[math.min(i + 1, i1)] - path.P[math.max(i - 1, i0)]).Unit
				local r = t:Cross(main.U[i]).Unit
				path.T[i], path.R[i], path.U[i] = t, r, r:Cross(t)
			end
			if b.gap then
				path.gap0 = (i0 - 1 + (i1 - i0) * b.gap[1]) * DS
				path.gap1 = (i0 - 1 + (i1 - i0) * b.gap[2]) * DS
			end
			table.insert(course.branches, path)
			table.insert(course.paths, path)
			branchAt[k] = path
		end
	end

	-- Features are authored per segment as a fraction along it.
	for k, seg in def.segments do
		local s0 = starts[k]
		local function onPath(f: any): (Path, number)
			if f.branch then
				local path = branchAt[k]
				assert(path, `{def.id} segment {k}: feature asks for a branch that is not there`)
				return path, (path.i0 - 1 + (path.i1 - path.i0) * f.at) * DS
			end
			return main, s0 + seg.len * f.at
		end
		for _, f in seg.ramps or {} do
			local path, s = onPath(f)
			table.insert(course.ramps, {
				path = path,
				s0 = s,
				len = f.len or 36,
				height = f.height or 6,
				lat = f.lat or 0,
				half = (f.width or 18) / 2,
				kind = f.kind or "kicker",
			})
		end
		for _, f in seg.obstacles or {} do
			local path, s = onPath(f)
			local shape = Track.ObstacleShapes[f.kind]
			assert(shape, `{def.id}: unknown obstacle {f.kind}`)
			table.insert(course.obstacles, {
				id = #course.obstacles + 1,
				path = path,
				kind = f.kind,
				s = s,
				lat = f.lat or 0,
				hs = shape.hs,
				hl = shape.hl,
				height = shape.height,
				soft = shape.soft,
				sway = f.sway or 0,
				period = f.period or 6,
				phase = f.phase or 0,
			})
		end
		for _, f in seg.boosts or {} do
			local path, s = onPath(f)
			table.insert(course.pads, { id = #course.pads + 1, path = path, s0 = s, s1 = s + 22, lat = f.lat or 0, half = 5 })
		end
		for _, f in seg.bolts or {} do
			local path, s = onPath(f)
			for j = 0, (f.count or 5) - 1 do
				local x = if (f.count or 5) > 1 then j / ((f.count or 5) - 1) else 0
				table.insert(course.bolts, {
					id = #course.bolts + 1,
					path = path,
					s = s + j * (f.gap or 26),
					lat = (f.lat or 0) + ((f.to or f.lat or 0) - (f.lat or 0)) * x,
					h = 2.6 + (f.arc or 0) * math.sin(math.pi * x),
				})
			end
		end
		if seg.checkpoint then
			table.insert(course.checkpoints, s0 + 8)
		end
		if seg.finish then
			course.finishS = s0 + 8
			table.insert(course.checkpoints, s0 + 8)
		end
		if seg.zone then
			table.insert(course.zones, { kind = seg.zone, s0 = s0, s1 = s0 + seg.len, side = seg.side or 1 })
		end
	end
	return course
end

Track.ObstacleShapes = {
	Cone = { hs = 1.1, hl = 1.1, height = 3, soft = true },
	Tyres = { hs = 2, hl = 3.2, height = 3, soft = true },
	Barrier = { hs = 1.2, hl = 5, height = 3.6, soft = false },
	Crates = { hs = 2.4, hl = 3, height = 5.4, soft = false },
	Snowball = { hs = 4, hl = 4, height = 8, soft = false },
	Buoy = { hs = 3, hl = 3, height = 7, soft = false },
	Gate = { hs = 1.2, hl = 7.5, height = 6, soft = false },
	Van = { hs = 9, hl = 4.2, height = 8, soft = false },
} :: { [string]: { hs: number, hl: number, height: number, soft: boolean } }

-- Walks from sample `i` to the pair of planes that contain `pos`.
-- Returns sample, fraction, lateral offset, height above the bare road, inside?
function Track.locate(path: Path, pos: Vector3, i: number, limit: number?): (number, number, number, number, boolean)
	local P, T = path.P, path.T
	local lo, hi = path.i0, path.i1 - 1
	i = math.clamp(i, lo, hi)
	local budget = limit or 48
	local d0 = (pos - P[i]):Dot(T[i])
	local d1 = (pos - P[i + 1]):Dot(T[i + 1])
	while budget > 0 do
		if d0 < 0 and i > lo then
			i -= 1
			d1 = d0
			d0 = (pos - P[i]):Dot(T[i])
		elseif d1 >= 0 and i < hi then
			i += 1
			d0 = d1
			d1 = (pos - P[i + 1]):Dot(T[i + 1])
		else
			break
		end
		budget -= 1
	end
	local span = d0 - d1
	local t = if span > 1e-6 then d0 / span else 0
	local inside = t >= 0 and t <= 1
	t = math.clamp(t, 0, 1)
	local rel = pos - P[i]:Lerp(P[i + 1], t)
	local r = path.R[i]:Lerp(path.R[i + 1], t)
	local u = path.U[i]:Lerp(path.U[i + 1], t)
	return i, t, rel:Dot(r), rel:Dot(u), inside
end

function Track.frameAt(path: Path, i: number, t: number): (Vector3, Vector3, Vector3, Vector3)
	local T = path.T[i]:Lerp(path.T[i + 1], t).Unit
	local U = path.U[i]:Lerp(path.U[i + 1], t)
	local R = T:Cross(U).Unit
	return path.P[i]:Lerp(path.P[i + 1], t), T, R, R:Cross(T)
end

function Track.split(path: Path, s: number): (number, number)
	local x = s / DS + 1
	local i = math.clamp(math.floor(x), path.i0, path.i1 - 1)
	return i, math.clamp(x - i, 0, 1)
end

function Track.point(path: Path, s: number, lat: number?, h: number?): CFrame
	local i, t = Track.split(path, s)
	local P, T, R, U = Track.frameAt(path, i, t)
	return CFrame.fromMatrix(P + R * (lat or 0) + U * (h or 0), R, U, -T)
end

function Track.halfAt(path: Path, s: number): number
	local i, t = Track.split(path, s)
	return path.half[i] + (path.half[i + 1] - path.half[i]) * t
end

-- Extra height that ramps add to the bare road.
function Track.lift(course: Course, path: Path, s: number, lat: number): number
	local best = 0
	for _, r in course.ramps do
		if r.path == path then
			local u = (s - r.s0) / r.len
			if u >= 0 and u <= 1 then
				local edge = r.half - math.abs(lat - r.lat)
				if edge > 0 then
					local h = if r.kind == "roller"
						then r.height * math.sin(math.pi * u) ^ 2
						else r.height * u ^ 1.5
					best = math.max(best, h * math.min(edge / 2.5, 1))
				end
			end
		end
	end
	return best
end

function Track.isGap(path: Path, s: number): boolean
	return path.gap0 ~= nil and s > path.gap0 and s < path.gap1 :: number
end

function Track.obstacleLat(o: Obstacle, now: number): number
	if o.sway == 0 then
		return o.lat
	end
	return o.lat + o.sway * math.sin((now / o.period + o.phase) * math.pi * 2)
end

-- Which path carries this point, starting from a hint. Used wherever a rider
-- can cross between the main road and a shortcut.
function Track.resolve(course: Course, current: Path, pos: Vector3, i: number, margin: number): (Path?, number, number, number, number)
	local ci, ct, clat, ch, inside = Track.locate(current, pos, i)
	if inside and math.abs(clat) <= current.half[ci] + margin then
		return current, ci, ct, clat, ch
	end
	for _, path in course.paths do
		if path ~= current and ci >= path.i0 - 2 and ci <= path.i1 + 2 then
			local pi, pt, plat, ph, ok = Track.locate(path, pos, ci)
			if ok and math.abs(plat) <= path.half[pi] + margin and math.abs(ph) < 60 then
				return path, pi, pt, plat, ph
			end
		end
	end
	return nil, ci, ct, clat, ch
end

-- Normalised elevation profile (1 at the start, 0 at the end) for signs and the HUD.
function Track.profile(course: Course, columns: number): { number }
	local out = {}
	local span = math.max(course.top - course.bottom, 1)
	for c = 1, columns do
		local s = course.startS + (course.finishS - course.startS) * (c - 1) / (columns - 1)
		out[c] = (Track.point(course.main, s).Position.Y - course.bottom) / span
	end
	return out
end

function Track.validate(course: Course): { string }
	local problems = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(problems, `{course.id}: {message}`)
		end
	end
	check(course.finishS > 0, "no finish segment")
	check(#course.checkpoints >= 3, "needs at least two checkpoints before the finish")
	for k = 2, #course.checkpoints do
		check(course.checkpoints[k] > course.checkpoints[k - 1], "checkpoints out of order")
	end
	for _, s in course.checkpoints do
		local i = s / DS + 1
		for _, b in course.branches do
			check(i < b.i0 or i > b.i1, `checkpoint at {s} sits inside a branch`)
		end
	end
	for _, r in course.ramps do
		check(r.s0 + r.len < course.finishS, "ramp past the finish")
	end
	return problems
end

return Track
