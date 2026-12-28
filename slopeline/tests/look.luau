-- Writes out what the graphics system has built around the camera, so it can be drawn and
-- looked at:   lune run tests/look <outdir> <course> <preset 1-5> <rain 0-1> <seconds> [seconds...]
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local G = require("./session")
local Mock = G.Mock
local raw = Mock.raw
Mock.meshApi = true
local OUT, id, level, rain = process.args[1], process.args[2], tonumber(process.args[3]), tonumber(process.args[4])
local W, L = Mock.service("Workspace"), Mock.service("Lighting")
local RS = Mock.service("ReplicatedStorage")
G.waitFor("built", function() return RS:GetAttribute("Ready_" .. id) end, 200)
local a = G.join("Ada", 101)
for _, p in a.mod("Gfx").Presets do p.texture //= 2 end -- half-size maps draw the same and take a quarter of the time
G.waitFor("menu", function() return G.button(a, "Drop in") end, 30)
local State, Mood, Ride = a.mod("State"), a.mod("Mood"), a.mod("Ride")
local Weather = a.C.require(G.shared.Weather)
local Land = a.C.require(G.shared.Land)
local real = Weather.at
Weather.at = function(place, t)
	local sky = real(place, 0)
	sky.rain, sky.snow = if place == "Alpine" then 0 else rain, if place == "Alpine" then math.max(rain, 0.2) else 0
	sky.wet = if place == "Alpine" then 0 else math.max(rain, sky.wet)
	sky.cloud = math.max(sky.cloud, rain)
	return sky
end
State.set("graphics", level)
a.nav("play", id, "Free")
G.autopilot(a, {})
G.waitFor("live", function() return Ride.phase == "live" end, 20)
local course = a.C.require(G.shared.Courses).get(id)

local saved = {}
local function map(content)
	local d = Mock.contentData(content)
	if not saved[d] then
		saved[d] = #saved + 1
		table.insert(saved, d)
		fs.writeFile(`{OUT}/{id}_{saved[d]}.raw`, d.pixels)
	end
	return `{id}_{saved[d]}.raw`
end
local function maps(set) local o = {} for k, c in set do o[k] = map(c) end return o end
local function dump(name)
	local eye = Mock.camera.CFrame.Position
	local parts, meshes, list, lamps = {}, {}, {}, {}
	local index = {}
	Mock.solveJoints(a.player.Character)
	for _, p in W:GetDescendants() do
		if p:IsA("BasePart") and p.Transparency < 1 and (p.CFrame.Position - eye).Magnitude - p.Size.Magnitude / 2 < 1500 and p.CFrame.Position.Y < 9000 then
			local e = { c = { p.CFrame:GetComponents() }, s = { p.Size.X, p.Size.Y, p.Size.Z }, h = p.Color:ToHex(), m = p.Material.Name, a = p.Transparency }
			if raw[p].props._mesh then
				local d = Mock.contentData(raw[p].props._mesh)
				if not index[d] then
					local v, n, t = {}, {}, {}
					local f = {}
					for _, x in d.f do for k = 1, 3 do
						local q, m, u = d.v[x[k]], d.n[x.n[k]], d.t[x.t[k]]
						table.insert(v, q.X) table.insert(v, q.Y) table.insert(v, q.Z) table.insert(n, m.X) table.insert(n, m.Y) table.insert(n, m.Z) table.insert(t, u.X) table.insert(t, u.Y)
					end end
					table.insert(meshes, { v = v, n = n, t = t })
					index[d] = #meshes
				end
				e.mesh = index[d]
				local o = raw[p].props._size
				e.g = { p.Size.X / o.X, p.Size.Y / o.Y, p.Size.Z / o.Z }
				local sa = p:FindFirstChildWhichIsA("SurfaceAppearance")
				if sa then e.maps, e.tint, e.cut = maps(raw[sa].props._maps), (if sa.Color then sa.Color:ToHex() else "ffffff"), sa.AlphaMode.Name == "Transparency" e.skin = sa.Name end
			else
				e.k = if p.ClassName == "WedgePart" then "Wedge" elseif p.ClassName == "Part" then if p.Shape.Name == "CornerWedge" then "Corner" else p.Shape.Name else "Block"
				for _, x in p:GetChildren() do
					if x.ClassName == "Texture" then
						e.skins = e.skins or {}
						table.insert(e.skins, { face = x.Face.Name, map = map(x.ColorMapContent), rough = map(x.RoughnessMapContent), u = x.StudsPerTileU, v = x.StudsPerTileV, ou = x.OffsetStudsU, ov = x.OffsetStudsV, a = x.Transparency })
					end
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
	local style = Land.Styles[course.def.theme]
	if style then
		local ground, paint = Land.forCourse(course, style), Land.painter(course.def.theme, course.top, course.bottom)
		local x0, z0 = eye.X // 8 * 8, eye.Z // 8 * 8
		for x = x0 - 640, x0 + 640, 8 do
			for z = z0 - 640, z0 + 640, 8 do
				local h, edge = ground(x, z)
				local dx, dz = ground(x + 2, z) - h, ground(x, z + 2) - h
				table.insert(land, math.floor(h * 10) / 10) table.insert(land, if edge > 420 then "" else paint(x, h, z, math.max(math.abs(dx), math.abs(dz)) / 2, edge).Name)
			end
		end
		land = { x = x0 - 640, z = z0 - 640, n = 161, d = land }
	end
	local sun = L:GetSunDirection()
	local air, t = L.SlopelineAir, W.Terrain
	fs.writeFile(`{OUT}/{name}.json`, serde.encode("json", {
		parts = list, meshes = meshes, lamps = lamps, land = land, cam = { Mock.camera.CFrame:GetComponents() }, fov = Mock.camera.FieldOfView, rain = Mood.sky.rain, snow = Mood.sky.snow,
		sea = if style and style.sea then Land.seaLevel(course) else nil, water = t.WaterColor:ToHex(), waves = t.WaterWaveSize,
		sun = { sun.X, sun.Y, sun.Z }, bright = L.Brightness, shift = L.ColorShift_Top:ToHex(), ambient = L.Ambient:ToHex(), outdoor = L.OutdoorAmbient:ToHex(), exposure = L.ExposureCompensation, bloom = L.SlopelineBloom.Intensity,
		air = { air.Density, air.Color:ToHex(), air.Decay:ToHex(), air.Haze }, shadows = L.GlobalShadows, cloud = Mood.sky.cloud,
	}))
	print("shot", name, #list .. " parts", #meshes .. " meshes", "s=" .. math.floor(Ride.st.s))
end
local t0 = 0
for k = 5, #process.args do
	local t = tonumber(process.args[k])
	Mock.run(t - t0, 1 / 30)
	t0 = t
	dump(`{id}_{level}_{math.floor(rain * 10)}_{t}`)
end
for _, e in Mock.errors do print("ERROR", e) end
process.exit(0)
