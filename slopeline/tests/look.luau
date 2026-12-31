-- Writes out what the graphics system has built around the camera, so it can be drawn and
-- looked at:   lune run tests/look <outdir> <course> <preset 1-5> <rain 0-1> <seconds> [seconds...]
-- HUB="x,y,z,tx,ty,tz" looks from one spot of the summit at another, measured from the middle of the
-- plaza; several, with "/" between them, are drawn each time. HUB=menu looks through the menu's own camera.
-- FULL=1 paints every map in its full size, for close views.
-- BARE=1 shows the game where Roblox does not allow meshes made in it.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local G = require("./session")
local Mock = G.Mock
local raw = Mock.raw
Mock.meshApi = process.env.BARE == nil
local OUT, id, level, rain = process.args[1], process.args[2], tonumber(process.args[3]), tonumber(process.args[4])
-- The coast is drawn as the server lays it, column by column: { top, what it is, how far down it goes }.
-- Past its rim the height function goes on, but there is no land. (The mountain is laid in two goes
-- and drawn from its height functions below.)
local laid = {}
if id == "Coastal" and not process.env.HUB then
	Mock.onVoxels = function(region, mats, occs)
		local o = region.CFrame.Position - region.Size / 2
		for a = 1, #mats do for b = 1, 16 do
			for y = #mats[a], 1, -1 do
				local occ, what = occs[a][y][b], mats[a][y][b].Name
				if occ > 0 and what ~= "Water" then
					local low = y
					while low > 1 and occs[a][low - 1][b] > 0 do low -= 1 end
					laid[(o.X / 4 + a - 1) * 65536 + o.Z / 4 + b - 1] = { o.Y + (y - 1 + occ) * 4, what, o.Y + (low - 1) * 4 }
					break
				end
			end
		end end
	end
end
local W, L = Mock.service("Workspace"), Mock.service("Lighting")
local RS = Mock.service("ReplicatedStorage")
G.waitFor("built", function() return RS:GetAttribute("Ready_" .. id) end, 200)
local a = G.join("Ada", 101)
if not process.env.FULL then
	for _, p in a.mod("Gfx").Presets do p.texture //= 2 end -- half-size maps draw much the same and take a quarter of the time
end
G.waitFor("menu", function() return G.button(a, "PLAY") end, 30)
local State, Mood, Ride = a.mod("State"), a.mod("Mood"), a.mod("Ride")
local Weather = a.C.require(G.shared.Weather)
local Land = a.C.require(G.shared.Land)
local real = Weather.at
local KIND = process.env.WEATHER
Weather.at = function(place, t)
	local sky = real(place, 0, KIND)
	if KIND then return sky end
	sky.rain, sky.snow = if place == "Alpine" then 0 else rain, if place == "Alpine" then math.max(rain, sky.snow) else 0
	sky.wet = if place == "Alpine" then 0 else math.max(rain, sky.wet)
	sky.cloud = math.max(sky.cloud, rain)
	return sky
end
State.set("graphics", level)
-- Rays only look for a roof overhead, which is all the light asks about.
local walls = {}
for _, w in Mock.service("CollectionService"):GetTagged("Wall") do
	if w.Size.X * w.Size.Z > 300 and w.Size.Y < 26 then table.insert(walls, w) end
end
Mock.raycast = function(from, dir)
	if dir.Y < 8 or dir.X ~= 0 or dir.Z ~= 0 then return nil end
	for _, w in walls do
		local p = w.CFrame:PointToObjectSpace(from)
		if math.abs(p.X) < w.Size.X / 2 and math.abs(p.Z) < w.Size.Z / 2 and p.Y < 0 and -p.Y < dir.Y then return { Instance = w, Position = from, Distance = -p.Y } end
	end
	return nil
end
local hub = process.env.HUB
if hub then id = "Hub" end
if not hub then
a.nav("play", id, "Free")
G.autopilot(a, {})
G.waitFor("live", function() return Ride.phase == "live" end, 20)
if process.env.AT then Mock.run(8, 1 / 20) end -- time for the mountains to grow
end
local course = not hub and a.C.require(G.shared.Courses).get(id) or nil

local saved = {}
local function map(content)
	if not content then -- the dirt on walls has no map for how rough it is: plain and dull
		fs.writeFile(`{OUT}/{id}_dull.raw`, string.rep("\255", 16))
		return `{id}_dull.raw`
	end
	local d = Mock.contentData(content)
	if not saved[d] then
		saved[d] = #saved + 1
		table.insert(saved, d)
		fs.writeFile(`{OUT}/{id}_{saved[d]}.raw`, d.pixels)
	end
	return `{id}_{saved[d]}.raw`
end
local function maps(set) local o = {} for k, c in set do o[k] = map(c) end return o end
local function dump(name, from)
	if from and from ~= "menu" then
		local n = {}
		for w in string.gmatch(from, "[^,]+") do table.insert(n, tonumber(w)) end
		local V3 = a.C.env.Vector3
		local mid = a.C.require(G.shared.Places).Hub
		-- As somebody on foot sees it: the menu's rider is gone, and everything has the detail it shows from here.
		if a.mod("State").scene ~= "walk" then a.nav("walk") end
		Mock.camera.CFrame, Mock.camera.FieldOfView = a.C.env.CFrame.lookAt(mid + V3.new(n[1], n[2], n[3]), mid + V3.new(n[4], n[5], n[6])), 70
		Mock.run(3, 1 / 15)
	end
	local eye = Mock.camera.CFrame.Position
	local parts, meshes, list, lamps = {}, {}, {}, {}
	local index = {}
	Mock.solveJoints(a.player.Character)
	local room = W:FindFirstChild("SlopelineShowroom")
	for _, m in if room then room:GetChildren() else {} do
		if m:IsA("Model") then Mock.solveJoints(m) end
	end
	for _, p in W:GetDescendants() do
		if p:IsA("BasePart") and p.Transparency < 1 and (p.CFrame.Position - eye).Magnitude - p.Size.Magnitude / 2 < (if p.Size.Magnitude <= 250 then 1500 else 3e4) and p.CFrame.Position.Y < 9000 then
			local e = { c = { p.CFrame:GetComponents() }, s = { p.Size.X, p.Size.Y, p.Size.Z }, dark = not p.CastShadow, h = p.Color:ToHex(), m = p.Material.Name, a = p.Transparency }
			if raw[p].props._mesh then
				local d = Mock.posed(p)
				if not index[d] then
					local v, n, t, ink = {}, {}, {}, if d.c then {} else nil
					local f = {}
					for _, x in d.f do for k = 1, 3 do
						local q, m, u = d.v[x[k]], d.n[x.n[k]], d.t[x.t[k]]
						if ink then local c = d.c[x.c[k]] table.insert(ink, c.R) table.insert(ink, c.G) table.insert(ink, c.B) end
						table.insert(v, q.X) table.insert(v, q.Y) table.insert(v, q.Z) table.insert(n, m.X) table.insert(n, m.Y) table.insert(n, m.Z) table.insert(t, u.X) table.insert(t, u.Y)
					end end
					table.insert(meshes, { v = v, n = n, t = t, c = ink })
					index[d] = #meshes
				end
				e.mesh = index[d]
				local o = raw[p].props._size
				e.g = { p.Size.X / o.X, p.Size.Y / o.Y, p.Size.Z / o.Z }
				local sa = p:FindFirstChildWhichIsA("SurfaceAppearance")
				if sa then e.maps, e.tint, e.cut = maps(raw[sa].props._maps), (if sa.Color then sa.Color:ToHex() else "ffffff"), sa.AlphaMode.Name == "Transparency" e.over = sa.AlphaMode.Name == "Overlay" e.skin = sa.Name
				elseif p.TextureContent then -- it has no roughness of its own: as dull as its material, which here is always a dull one
					e.maps, e.tint, e.skin = maps({ ColorMap = p.TextureContent }), "ffffff", "Texture"
					e.maps.RoughnessMap = map(nil)
				end
			else
				e.k = if p.ClassName == "WedgePart" then "Wedge" elseif p.ClassName == "CornerWedgePart" then "Corner" elseif p.ClassName == "Part" then if p.Shape.Name == "CornerWedge" then "Corner" else p.Shape.Name else "Block"
				for _, x in p:GetChildren() do
					if x.ClassName == "Texture" then
						e.skins = e.skins or {}
						table.insert(e.skins, { face = x.Face.Name, map = map(x.ColorMapContent), rough = map(x.RoughnessMapContent), u = x.StudsPerTileU, v = x.StudsPerTileV, ou = x.OffsetStudsU, ov = x.OffsetStudsV, a = x.Transparency })
					end
				end
			end
			for _, gui in p:GetChildren() do
				local label = gui:IsA("SurfaceGui") and gui:FindFirstChildOfClass("TextLabel")
				if label then
					e.words = e.words or {}
					table.insert(e.words, { face = gui.Face.Name, text = label.Text, ink = label.TextColor3:ToHex(), tall = label.Size.Y.Scale })
				end
			end
			table.insert(list, e)
		end
		if p.ClassName == "SpotLight" and p.Enabled and p.Brightness > 0 then
			local q = p.Parent.Position
			table.insert(lamps, { q.X, q.Y, q.Z, p.Color:ToHex(), p.Brightness, p.Range, p.Shadows })
		end
	end
	local land = {}
	local style = if hub then { } else Land.Styles[course.def.theme]
	if style then
		local ground, paint
		if hub then
			ground, paint = G.server.require(G.serverScript.Hub).ground, function(_, _, _, slope) return { Name = if slope > 1.2 then "Rock" else "Snow" } end
		else
			ground, paint = Land.forCourse(course, style), Land.painter(course.def.theme, course.top, course.bottom)
			if id == "Alpine" then -- server/Highlands goes on where the roadside ends
				local Realm, near = a.C.require(G.shared.Realm), ground
				Realm.load()
				ground = function(x, z)
					local h, edge, under = near(x, z)
					if edge < Realm.EDGE then return h, edge, under end
					local best = math.huge
					for i = 1, course.n, 16 do local p = course.main.P[i] best = math.min(best, (p.X - x) ^ 2 + (p.Z - z) ^ 2) end
					return Realm.lie(x, z, near), if best < 1000 ^ 2 then 99 else 1e4, nil -- the players' own country from there
				end
			end
		end
		-- A fine sheet round the eye and a coarse one round that, as far as a place streams in.
		local function sheet(step, half, hole)
			local x0, z0, d = eye.X // step * step, eye.Z // step * step, {}
			for x = x0 - half * step, x0 + half * step, step do
				for z = z0 - half * step, z0 + half * step, step do
					if math.max(math.abs(x - eye.X), math.abs(z - eye.Z)) < hole then table.insert(d, 0) table.insert(d, "") continue end
					local h, edge, under = ground(x, z)
					if under then -- leave the mouth of a tunnel open
						for _, o in { { 8, 0 }, { -8, 0 }, { 0, 8 }, { 0, -8 } } do if select(3, ground(x + o[1], z + o[2])) == nil and ground(x + o[1], z + o[2]) < under then edge = 1e4 end end
					end
					local dx, dz = ground(x + 2, z) - h, ground(x, z + 2) - h
					local slope = math.max(math.abs(dx), math.abs(dz)) / 2
					-- Beyond the roadside, the lie of the land is told as server/Highlands tells it.
					local what = if edge == 99 then paint(x, h, z, slope, edge, dx / 2, dz / 2, 0, 0) else paint(x, h, z, slope, edge)
					table.insert(d, math.floor(h * 10) / 10) table.insert(d, if edge > (style.reach or 330) then "" else what.Name)
				end
			end
			return { x = x0 - half * step, z = z0 - half * step, n = half * 2 + 1, step = step, d = d }
		end
		if next(laid) then
			-- Hill over a tunnel: its roof ends at the mouth, which stays open.
			local bored = {}
			local function roof(key)
				if bored[key] == nil then
					local x, z = (key + 32768) // 65536, (key + 32768) % 65536 - 32768
					bored[key] = select(3, ground(x * 4 + 2, z * 4 + 2)) ~= nil
				end
				return bored[key]
			end
			local function parted(key, own, other)
				local beside = laid[other]
				return not beside or math.abs(own[1] - beside[1]) > 20 and roof(key) ~= roof(other)
			end
			local function sheet(step, half, hole)
				local x0, z0, n, d = (eye.X // step - half) * step, (eye.Z // step - half) * step, half * 2 + 1, {}
				local k = step / 4
				for a = 0, n - 1 do
					for b = 0, n - 1 do
						local key = (x0 / 4 + a * k) * 65536 + z0 / 4 + b * k
						local own = laid[key]
						local whole = own and not (parted(key, own, key + k * 65536) or parted(key, own, key + k) or parted(key, own, key + k * 65537))
						local x, z = math.abs(x0 + a * step - eye.X), math.abs(z0 + b * step - eye.Z)
						table.insert(d, if own then math.floor(own[1] * 10) / 10 else 0)
						table.insert(d, if whole and math.max(x, z) >= hole then own[2] else "")
					end
				end
				return { x = x0 + 2, z = z0 + 2, n = n, step = step, d = d }
			end
			land = sheet(4, 136, 0)
			land.far = sheet(8, 190, 536)
			-- The rim and the mouths of tunnels, as walls as deep as the land is there.
			local walls = {}
			for key, own in laid do
				local x, z = (key + 32768) // 65536, (key + 32768) % 65536 - 32768
				if math.max(math.abs(x * 4 - eye.X), math.abs(z * 4 - eye.Z)) > 1520 then continue end
				for _, way in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
					local other = key + way[1] * 65536 + way[2]
					if not parted(key, own, other) or laid[other] and not roof(key) then continue end
					local m = walls[own[2]] or { v = {}, n = {}, t = {} }
					walls[own[2]] = m
					local cx, cz = x * 4 + 2 + way[1] * 2, z * 4 + 2 + way[2] * 2
					for _, c in { { -2, 1 }, { -2, 3 }, { 2, 1 }, { 2, 1 }, { -2, 3 }, { 2, 3 } } do
						table.insert(m.v, cx + way[2] * c[1]) table.insert(m.v, own[c[2]]) table.insert(m.v, cz - way[1] * c[1])
						table.insert(m.n, way[1]) table.insert(m.n, 0) table.insert(m.n, way[2])
						table.insert(m.t, c[1] / 4) table.insert(m.t, own[c[2]] / 4)
					end
				end
			end
			for what, m in walls do
				table.insert(meshes, m)
				table.insert(list, { c = { 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1 }, s = { 1, 1, 1 }, g = { 1, 1, 1 }, mesh = #meshes, dark = true, h = ({ Sand = "cbb688", Sandstone = "b08a5a", Limestone = "c8b98e", Ground = "5c4c3b" })[what] or "77805a", m = "Rock", a = 0 })
			end
		else
			land = sheet(5, 110, 0)
			if not hub then land.far = sheet(16, 95, 534) end
		end
	end
	-- Emitters as they run, so that what is in the air can be judged too.
	local fx = {}
	local function keys(seq) if not seq then return { { 0, 0 }, { 1, 0 } } end local o = {} for _, k in seq.Keypoints do table.insert(o, { k.Time, k.Value }) end return o end
	for _, e in W:GetDescendants() do
		if e:IsA("ParticleEmitter") and e.Enabled and e.Rate > 0 then
			local p, none = e.Parent, { X = 0, Y = 0, Z = 0 }
			if p:IsA("Attachment") then p = { Name = p.Name, CFrame = p.Parent.CFrame * p.CFrame, Size = none } end
			local spread, acc = e.SpreadAngle or none, e.Acceleration or none
			table.insert(fx, { name = p.Name, c = { p.CFrame:GetComponents() }, s = { p.Size.X, p.Size.Y, p.Size.Z }, face = if e.EmissionDirection then e.EmissionDirection.Name else 'Top', volume = true, follows = true, rate = e.Rate, life = { e.Lifetime.Min, e.Lifetime.Max }, speed = { e.Speed.Min, e.Speed.Max }, spread = { spread.X, spread.Y }, acc = { acc.X, acc.Y, acc.Z }, drag = e.Drag or 0, wind = if e.WindAffectsDrag then { W.GlobalWind.X, W.GlobalWind.Y, W.GlobalWind.Z } else nil, size = keys(e.Size), alpha = keys(e.Transparency), squash = keys(e.Squash), along = e.Orientation ~= nil and e.Orientation.Name == "VelocityParallel", color = e.Color.Keypoints[1].Value:ToHex(), emit = e.LightEmission or 0 })
		end
	end
	local sky, grade = W.Terrain:FindFirstChildOfClass("Clouds"), L.SlopelineGrade
	local v = Ride.st and Ride.st.vel or Mock.camera.CFrame.LookVector * 0
	local sun = L:GetSunDirection()
	local air, t = L.SlopelineAir, W.Terrain
	local text = serde.encode("json", {
		parts = list, meshes = meshes, lamps = lamps, land = land, cam = { Mock.camera.CFrame:GetComponents() }, fov = Mock.camera.FieldOfView, rain = Mood.sky.rain, snow = Mood.sky.snow,
		sea = if style and style.sea then Land.seaLevel(course) else nil, water = t.WaterColor:ToHex(), waves = t.WaterWaveSize,
		sun = { sun.X, sun.Y, sun.Z }, bright = L.Brightness, shift = L.ColorShift_Top:ToHex(), ambient = L.Ambient:ToHex(), outdoor = L.OutdoorAmbient:ToHex(), exposure = L.ExposureCompensation, bloom = L.SlopelineBloom.Intensity,
		air = { air.Density, air.Color:ToHex(), air.Decay:ToHex(), air.Haze }, shadows = L.GlobalShadows, cloud = Mood.sky.cloud,
		offset = air.Offset, glare = air.Glare, contrast = grade.Contrast, saturation = grade.Saturation, soft = L.ShadowSoftness, ao = L.AmbientOcclusionIntensity, ed = L.EnvironmentDiffuseScale, es = L.EnvironmentSpecularScale,
		clouds = sky.Enabled, cover = sky.Cover, thick = sky.Density, puff = sky.Color:ToHex(), fx = fx, vel = { v.X, v.Y, v.Z },
	})
	if #fx == 0 then -- under a roof; an empty table would be written as an object
		text = string.gsub(text, '"fx":{}', '"fx":[]')
	end
	fs.writeFile(`{OUT}/{name}.json`, text)
	print("shot", name, #list .. " parts", #meshes .. " meshes", "s=" .. (if hub then 0 else math.floor(Ride.st.s)))
end
-- AT="s,s,..." jumps down the course instead of riding all of it, to LEAD studs (110) before each place.
-- The longer the lead, the more of the scenery has had its time to be made, as it has in a real ride.
if process.env.AT then
	local Track = a.C.require(G.shared.Track)
	local lead = tonumber(process.env.LEAD or "110") :: number
	for w in string.gmatch(process.env.AT, "[^,]+") do
		local s = tonumber(w) :: number
		local there = false
		for k = 0, 3 do -- a rider who falls is put back to the last checkpoint: once more then, from nearer by
			local st, from = Ride.st, math.max(s - math.max(lead * (1 - k * 0.3), 110), course.startS + 5)
			local cf = Track.point(course.main, from, 0)
			st.path, st.s, st.i, st.pos = course.main, from, (Track.split(course.main, from)), cf.Position
			st.vel, st.yaw = cf.LookVector * 55, math.atan2(cf.LookVector.X, -cf.LookVector.Z)
			a.mod("CameraRig").snap()
			Mock.run(3, 1 / 20)
			for _ = 1, 40 do
				if Ride.st.s >= s then break end
				Mock.run(0.5, 1 / 20)
			end
			there = math.abs(Ride.st.s - s) < 160
			if there then break end
		end
		if there then
			dump(`{id}_{level}_{KIND or math.floor(rain * 10)}_s{w}`)
		else
			print("NO PICTURE at s=" .. w .. ": the rider stands at s=" .. math.floor(Ride.st.s))
		end
	end
end
local t0 = 0
for k = 5, #process.args do
	local t = tonumber(process.args[k])
	Mock.run(t - t0, 1 / 30)
	t0 = t
	for n, from in if hub then string.split(hub, "/") else { false } do
		dump(`{id}_{level}_{KIND or math.floor(rain * 10)}_{t}{if n > 1 then "_" .. n else ""}`, from)
		if k < #process.args and a.mod("State").scene == "walk" and n == #string.split(hub, "/") then a.nav("home") end
		Mock.run(1 / 30, 1 / 30) -- gives the menu its camera back
	end
end
for _, e in Mock.errors do print("ERROR", e) end
process.exit(0)
