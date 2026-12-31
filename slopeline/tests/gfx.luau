-- The graphics system on a real course: every preset changes what is drawn, rain wets the
-- road, levels of detail hold steady, and nothing breaks or stays behind when Roblox
-- refuses meshes and images.   lune run tests/gfx <course> [off]
local process = require("@lune/process")
local G = require("./session")
local Mock = G.Mock
local raw = Mock.raw
local id, off = process.args[1] or "Coastal", process.args[2] == "off"
Mock.meshApi = not off
local fails = 0
local function check(ok, msg)
	if not ok then fails += 1 end
	print((if ok then "  ok    " else "  FAIL  ") .. msg)
	for _, e in Mock.errors do print("  ERROR " .. tostring(e)) fails += 1 end
	table.clear(Mock.errors)
end
local W, L = Mock.service("Workspace"), Mock.service("Lighting")
local RS = Mock.service("ReplicatedStorage")
G.waitFor("built", function() return RS:GetAttribute("Ready_" .. id) end, 200)
local a = G.join("Ada", 101)
for _, e in Mock.errors do print("ERROR " .. e) end
local Gfx, Paint = a.mod("Gfx"), a.mod("Paint")
for _, p in Gfx.Presets do p.texture = p.texture // 16 end -- small maps keep this quick
G.waitFor("menu", function() return G.button(a, "PLAY") end, 30)
local Ride, State, Mood, Surfaces, Foliage, Lamps, Wind, Scatter = a.mod("Ride"), a.mod("State"), a.mod("Mood"), a.mod("Surfaces"), a.mod("Foliage"), a.mod("Lamps"), a.mod("Wind"), a.mod("Scatter")
local Weather = a.C.require(G.shared.Weather)

---------------------------------------------------------------- pure parts
do
	local wettest, driest, jump, last = 0, 1, 0, nil
	for t = 0, 480 * 12 do
		local sky = Weather.at(id, t)
		wettest, driest = math.max(wettest, sky.wet), math.min(driest, sky.wet)
		if last then jump = math.max(jump, math.abs(sky.wet - last.wet), math.abs(sky.rain - last.rain), math.abs(sky.cloud - last.cloud), math.abs((sky.clock - last.clock + 12) % 24 - 12)) end
		last = sky
	end
	check(jump < 0.08, string.format("weather never jumps (%.3f a second at most)", jump))
	check(if id == "Alpine" then wettest == 0 else wettest > 0.55, string.format("ground water goes from %.2f to %.2f", driest, wettest))
	local g = Gfx.governor(false)
	local start = g.level
	for _ = 1, 40 do Gfx.govern(g, 60) end
	check(start == 3 and g.level == 4, "automatic climbs to Ultra on a fast machine, never Cinematic")
	for _ = 1, 40 do Gfx.govern(g, 24) end
	check(g.level == 1, "and falls to Low on a slow one")
	g = Gfx.governor(false)
	local swaps, was = 0, g.level
	for _ = 1, 400 do Gfx.govern(g, if g.level >= 3 then 35 else 60) if g.level ~= was then swaps += 1 was = g.level end end
	check(swaps == 1, "and does not bounce between two (" .. swaps .. " change)")
	local level, flips = 1, 0
	for k = 1, 200 do local n = Foliage.level(110 + math.sin(k) * 4, level, 110, 420) if n ~= level then flips += 1 level = n end end
	check(flips <= 1, "a tree on the line between two levels stays put")
	local worst = 0
	for k = 0, 200 do local _, w1 = Surfaces.flowAt(k * 0.0377, 1) local _, w2 = Surfaces.flowAt(k * 0.0377, 2) worst = math.max(worst, math.abs(w1 + w2 - 1)) end
	check(worst < 1e-6, "the two layers of running water always add up to one")
end

---------------------------------------------------------------- on the road
Mood.set(id)
a.nav("play", id, "Free")
G.autopilot(a, {})
check(G.waitFor("live", function() return Ride.phase == "live" end, 20), "riding")
local dress = a.mod("Wardrobe").of(a.player.Character)
if not off then check(dress and dress.shown and #dress.shown > 20 and dress.level == 0, "the rider is fully dressed when the run starts") end
-- The camera has to be where the rider is for distances to mean anything.
local function run(t) Mock.run(t, 1 / 30) end
local function census(name)
	local n = 0
	for _, x in W[name]:GetChildren() do n += 1 end
	return n
end
local function hidden()
	local n, seams = 0, 0
	for _, p in Mock.service("CollectionService"):GetTagged("Road") do if p.Transparency == 1 then n += 1 end end
	return n
end
local seen = {}
local painted, least, blank = 0, math.huge, 0 -- finer maps come in the middle of the ride and change over where they lie
State.on("Repainted", function() painted += 1 end)
for level = 1, 5 do
	State.set("graphics", level)
	local before = Mock.clock
	for _ = 1, if level == 4 then 10 else 0 do
		run(0.1)
		least = math.min(least, Surfaces.live)
	end
	for _ = 1, if off then 2 elseif level == 4 then 8 else 9 do
		run(1)
		if level >= 4 then blank = math.max(blank, #Mock.blank()) end
	end
	local q = Gfx.q
	local r = {
		shadows = L.GlobalShadows, ao = L.AmbientOcclusionIntensity, road = Surfaces.live, dirty = Surfaces.dirty, lamps = Lamps.lit, sway = Wind.moving,
		near = Foliage.counts[0], mid = Foliage.counts[1], bloom = L.SlopelineBloom.Intensity, clouds = W.Terrain.SlopelineClouds.Enabled, dof = L.SlopelineFocus.Enabled, plants = census("SlopelineScatter"),
	}
	local shadowed = 0
	for _, p in W:GetChildren() do if p.Name == "Lamplight" and p.SpotLight.Shadows then shadowed += 1 end end
	seen[level] = r
	print(string.format("  %-9s shadows=%s ao=%.2f road=%d walls=%d lamps=%d/%d sway=%d trees near=%d mid=%d bloom=%.2f clouds=%s focus=%s plants=%d", q.name, tostring(r.shadows), r.ao, r.road, r.dirty, r.lamps, shadowed, r.sway, r.near, r.mid, r.bloom, tostring(r.clouds), tostring(r.dof), r.plants))
	assert(shadowed <= q.lightShadows and r.lamps <= q.lights and r.dirty <= q.walls and r.sway <= q.sway, "over the preset's limits")
end
check(#Mock.errors == 0, "every preset runs")
check(not seen[1].shadows and seen[3].shadows and seen[1].ao < seen[3].ao and seen[3].ao < seen[5].ao and seen[5].dof and not seen[4].dof, "lighting follows the preset")
if off then
	check(Paint.failed and seen[5].road == 0 and seen[5].near == 0 and hidden() == 0, "with Roblox's setting off the simple world stays whole")
	local told = 0
	for _, w in Mock.warnings do if w:find("Allow Mesh / Image") then told += 1 end end
	check(told == 1, "and the owner is told once (" .. told .. ")")
else
	check(seen[1].road == 0 and seen[2].road > 0 and seen[2].road < seen[3].road and seen[3].road < seen[5].road, "more road gets real surfaces")
	if id ~= "Neon" then
		check(seen[1].near + seen[1].mid == 0 and seen[3].near + seen[3].mid > 0 and seen[5].near + seen[5].mid > seen[2].near + seen[2].mid, "more trees get real meshes")
		check(seen[3].sway > 0 and Scatter.detailed(), "plants move in the wind")
	else
		check(seen[4].lamps > seen[2].lamps and seen[1].lamps == 0, "more lamps give light")
	end
	-- Every hidden box has a mesh over it, and the mesh follows the road.
	local Track = a.C.require(G.shared.Track)
	local st = Ride.st
	local far, count = 0, 0
	for _, p in W.SlopelineRoad:GetChildren() do
		if p.Name == "asphalt" then
			local d = Mock.contentData(raw[p].props._mesh)
			for k = 1, #d.v, 23 do
				local v = p.CFrame * d.v[k]
				local best = math.huge
				for _, path in st.course.paths do for i = path.i0, path.i1 do best = math.min(best, (path.P[i] - v).Magnitude - path.half[i]) end end
				far, count = math.max(far, best), count + 1
			end
		end
	end
	check(count > 50 and far < 1.5, string.format("road meshes lie on the road (%d points, %.2f studs out at most)", count, far))

	check(painted >= 3 and least >= seen[3].road - 1 and blank == 0, `{painted} maps painted again in the ride: {least} of {seen[3].road} stretches of road stay, {blank} parts go blank`)

	-- Rain.
	local film
	local function wetness(w)
		Weather.at = function(place, t) return { clock = 17, cloud = 1, rain = w, snow = 0, wet = w, wind = Vector3 and Vector3.zero or a.C.require(G.shared.Track).point(st.course.main, 100).Position * 0 } end
		run(3)
		local alpha, n = 0, 0
		for _, p in W.SlopelineRoad:GetChildren() do if p.Name == "puddle" then alpha += 1 - p.Transparency n += 1 end end
		return alpha / math.max(n, 1)
	end
	local real = Weather.at
	local dry, wet = wetness(0), wetness(0.9)
	check(dry == 0 and wet > 0.5, string.format("puddles follow the rain (%.2f dry, %.2f wet)", dry, wet))
	check(Surfaces.flowing > 0 and L.Brightness < 3, "water runs down the road and the sky darkens (" .. Surfaces.flowing .. " stretches)")
	local moved = false
	for _, m in raw do if m.class == "EditableMesh" and m.t and not m.destroyed then moved = moved or #m.t > 0 end end
	check(moved, "the running water is live geometry")
	wetness(0)
	check(Surfaces.flowing == 0, "and stops when it dries")
	Weather.at = real
end

-- Under a roof: no rain and wider eyes.
do
	-- The Alpine galleries let daylight in at the side, so there the eyes stay as they are: hold the rider in the tunnel.
	local function run(t)
		for _ = 1, t * 10 do
			if id == "Alpine" and not off then
				local Track, st = a.C.require(G.shared.Track), Ride.st
				st.path, st.s, st.i, st.pos = st.course.main, 1900, (Track.split(st.course.main, 1900)), Track.point(st.course.main, 1900, 0, 2).Position
			end
			Mock.run(0.1, 1 / 30)
		end
	end
	run(3)
	local e = L.ExposureCompensation
	local roof = Mock.make("Part", "Roof") roof:AddTag("Wall")
	Mock.raycast = function(from, dir) return if dir.Y > 30 then { Instance = roof, Position = from, Distance = 1 } else nil end
	run(3)
	check(Mood.covered and L.ExposureCompensation > e + 0.3 and W.Weather:GetChildren()[2].Rate == 0, "a tunnel stops the rain and lifts the exposure")
	Mock.raycast = nil
	run(3)
	check(not Mood.covered and math.abs(L.ExposureCompensation - e) < 0.12, "and daylight settles it again")
end

---------------------------------------------------------------- leaving
G.call(a.mod("UI/Router").nav.leave)
run(4)
check(census("SlopelineRoad") == 0 and hidden() == 0, "leaving takes the surfaces away and shows the boxes again")
for _ = 1, 20 do -- one that is being baked closes soon
	if Mock.open <= 2 then break end
	run(1)
end
check(Mock.open <= 2, "no editable mesh is left open (" .. Mock.open .. ")")
check(Mock.crowd <= Mock.room, "at most " .. Mock.crowd .. " meshes were open at once")
local held, room = 0, 0
for _, i in raw do if i.class == "EditableImage" and not i.destroyed then held += 1 room += i.size.X * i.size.Y * 4 end end
print(string.format("  %d images stay open for the skins, %.0f MB", held, room / 2 ^ 20))
print(string.format("  %d meshes and %d images made in all", Mock.meshes, Mock.images))
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
