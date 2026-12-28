-- A bot rides every course, main line and shortcuts, and the numbers have to
-- describe a game: finishable, the right length, no stuck states, no blow-ups.
local Loader = require("./loader")
local process = require("@lune/process")
local Vector3 = require("@lune/roblox").Vector3
local root = process.cwd:gsub("/$", "") .. "/src/shared"
local Courses = Loader.require(root .. "/Courses")
local Track = Loader.require(root .. "/Track")
local Physics = Loader.require(root .. "/Physics")

local failures = 0
local function check(ok, msg)
	if not ok then failures += 1 end
	print((if ok then "  ok    " else "  FAIL  ") .. msg)
end

local function run(course, opts)
	local st = Physics.new(course, course.startS, opts.lat or 0)
	local dt, t = 1 / 120, 0
	local log = { bails = {}, lands = 0, sketchy = 0, scrapes = 0, boosts = 0, maxAir = 0, top = 0, knocks = 0, branch = 0, trickBail = 0 }
	local lastCp, cp = course.startS, 1
	local input = { steer = 0, push = true, brake = false, tuck = false, jump = false, grab = false, draft = false }
	while t < 420 and st.s < course.finishS do
		t += dt
		local v = st.vel.Magnitude
		local ahead = math.clamp(v * 0.55, 18, 70)
		local path = st.path
		local wantLat = opts.lat or 0
		if opts.branch then
			for _, b in course.branches do
				if st.i > b.i0 + 3 and st.i < b.i1 - 60 / Track.DS then path = b; wantLat = 0 end
				-- line up early
				if st.i > b.i0 - 60 and st.i <= b.i0 + 3 then
					wantLat = (b.P[b.i0] - course.main.P[b.i0]):Dot(course.main.R[b.i0])
				end
			end
		end
		if st.path ~= course.main then log.branch += dt end
		if opts.dodge then
			for _, o in course.obstacles do
				if o.path == path and o.s > st.s and o.s < st.s + v * 1.5 then
					local ol = Track.obstacleLat(o, t + (o.s - st.s) / math.max(v, 20))
					if math.abs(wantLat - ol) < o.hl + 4 then
						local half = path.half[st.i] - 5
						wantLat = if ol > 0 then ol - o.hl - 5 else ol + o.hl + 5
						wantLat = math.clamp(wantLat, -half, half)
					end
				end
			end
		end
		local target = Track.point(path, math.min(st.s + ahead, course.length - 20), wantLat).Position
		local to = target - st.pos
		local want = math.atan2(to.X, -to.Z)
		local moving = math.atan2(st.vel.X, -st.vel.Z)
		if v < 5 then moving = st.yaw end
		local err = (want - moving + math.pi) % (2 * math.pi) - math.pi
		input.steer = math.clamp(err * 4, -1, 1)
		input.tuck = opts.tuck and math.abs(err) < 0.12
		input.brake = opts.careful and v > 80 and math.abs(err) > 0.25 or false
		if opts.hold then input.steer = 0 input.tuck = false input.brake = false end
		input.trick = nil
		if opts.tricks and st.mode == "air" and st.airTime > 0.1 and not st.trick and st.height > 3.5 and st.vel.Y > -8 then input.trick = "Kickflip" end
		Physics.step(st, input, dt, t)
		if st.pos ~= st.pos then error("NaN at s=" .. st.s) end
		for _, e in st.events do
			if e.kind == "bail" then
				table.insert(log.bails, string.format("%s@%d", e.reason, st.s))
			elseif e.kind == "recover" then
				local back = course.startS
				for _, c in course.checkpoints do if c < st.s then back = c end end
				Physics.place(st, back, 0)
			elseif e.kind == "land" then
				log.lands += 1; log.maxAir = math.max(log.maxAir, e.air)
				if e.quality ~= "clean" then log.sketchy += 1 end
			elseif e.kind == "scrape" then log.scrapes += 1
			elseif e.kind == "boost" then log.boosts += 1
			elseif e.kind == "knock" then log.knocks += 1 end
		end
		table.clear(st.events)
		log.top = math.max(log.top, st.vel.Magnitude)
	end
	log.time, log.s = t, st.s
	return log
end

local function show(name, l)
	print(string.format("  %-9s %6.1fs top %3d lands %d (%d sketchy) air %.2f scrapes %d boosts %d knocks %d branch %.1fs bails %d %s",
		name, l.time, l.top, l.lands, l.sketchy, l.maxAir, l.scrapes, l.boosts, l.knocks, l.branch, #l.bails, table.concat(l.bails, ", ")))
end

for _, id in Courses.Order do
	local c = Courses.get(id)
	print(string.format("%s  length %d  finish %d  drop %d  checkpoints %d", id, c.length, c.finishS, c.top - c.bottom, #c.checkpoints))
	for _, p in Track.validate(c) do check(false, p) end
	-- the corridor must not fold back over itself
	local near = math.huge
	for i = 1, c.n, 6 do for j = i + 160, c.n, 6 do
		local d = (c.main.P[i] - c.main.P[j]) * Vector3.new(1, 0, 1)
		near = math.min(near, d.Magnitude)
	end end
	check(near > 260, string.format("corridor clearance %d studs", near))
	local normal = run(c, { dodge = true }); show("normal", normal)
	local fast = run(c, { dodge = true, tuck = true, careful = true, tricks = true }); show("fast", fast)
	local cut = run(c, { dodge = true, tuck = true, branch = true, careful = true }); show("shortcut", cut)
	local idle = run(c, { hold = true }); show("hands-off", idle)
	check(normal.s >= c.finishS and #normal.bails <= 1, "a steady rider finishes")
	check(normal.time > 95 and normal.time < 240, "steady run is 1.5 to 4 minutes")
	check(fast.time < normal.time, "tucking and tricks are faster")
	check(cut.branch > 2, "shortcut is reachable and rideable")
	check(cut.time < fast.time, "shortcut pays when ridden cleanly")
	check(fast.maxAir > 0.8, "ramps give real air")
	check(idle.time > normal.time * 1.08, "steering beats holding one key")
end
print(if failures == 0 then "ALL PASS" else failures .. " FAILED")
process.exit(if failures == 0 then 0 else 1)
