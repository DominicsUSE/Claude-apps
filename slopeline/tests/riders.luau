-- Draws riders for looking at:  lune run tests/riders <outdir> <set>
--   wear: a row of outfits     pose: one rider in every stance     ride: the same, at 60 studs a second     tuck: and bowed down for speed     fall: meshes switched off     stiff: meshes that do not bend
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local G = require("./session")
local Mock = G.Mock
local raw = Mock.raw
local OUT, SET = process.args[1], process.args[2]
Mock.meshApi = SET ~= "fall"
Mock.stiff = SET == "stiff"
G.waitFor("boot", function() return Mock.service("ReplicatedStorage"):GetAttribute("Boot") == "Ready" end, 60)
local a = G.join("Ada", 101)
Mock.run(1, 1 / 30)
local Body, Board, Catalog = a.C.require(G.shared.Body), a.C.require(G.shared.Board), a.C.require(G.shared.Catalog)
local Wardrobe, Poser = a.mod("Wardrobe"), a.mod("Poser")
local W = Mock.service("Workspace")
local folder = Mock.make("Folder", "Looks", W)
local CF, V3 = Mock.CFrame, Mock.Vector3

local OUTFITS = {}
for k, r in Catalog.Riders do OUTFITS[k] = r.wear end
if process.args[3] then OUTFITS = process.args[3]:split("/") end -- looks of your own, a slash between each
local BOARDS = { "Starter Maple NoSticker Steel Cream", "Street Bolt Peaks BlackTruck Cream", "Carbon Contour RaceNumber Gold Cherry", "Longboard Skyline Collage RedTruck Cream", "Pintail Rays Hazard BlueTruck Cream" }
local rigs = {}
local function add(look, board, at, stance, extra)
	local m = Body.rig()
	m.Parent = folder
	local root = m.PrimaryPart
	root.Anchored = true
	local equipped = Catalog.unpack(board)
	local b = Board.build(equipped)
	local weld = Mock.make("Weld", "Mount", b.PrimaryPart)
	weld.Part0, weld.Part1 = root, b.PrimaryPart
	weld.C0 = CF.Angles(0, math.pi / 2, 0) * CF.new(0, -(Body.RootY + Board.DeckHeight), 0)
	b.Parent = m
	root.CFrame = at * CF.new(0, Body.RootY + Board.DeckHeight, 0) * CF.Angles(0, -math.pi / 2, 0)
	local far = SET == "far"
	m:SetAttribute("Wear", look)
	Wardrobe.wear(m, look, { fixed = if far then 1 else 0, keep = true })
	Wardrobe.board(b, { fixed = if far then 1 else 0, keep = true })
	table.insert(rigs, { rig = Poser.rig(m, b), stance = stance, extra = extra or {}, model = m, at = at })
end
if SET == "pose" then
	for k, p in { { "idle" }, { "roll" }, { "roll", steer = 1 }, { "roll", steer = -1 }, { "push", hold = 0.2 }, { "push", hold = 0.62 }, { "tuck" }, { "tuck", steer = 0.8 }, { "brake" }, { "air", hold = 0.14 }, { "air" }, { "air", trick = "Kickflip", x = 0.45 }, { "air", trick = "Shove", x = 0.35 }, { "air", trick = "Grab", x = 0.7 }, { "bail", hold = 0.3 }, { "bail", hold = 1 }, { "cheer" }, { "show" } } do
		add(OUTFITS[(k - 1) % #OUTFITS + 1], BOARDS[(k - 1) % 5 + 1], CF.new(((k - 1) % 6) * 6, 5000, (k - 1) // 6 * 11), p[1], p)
	end
elseif SET == "style" then
	-- One rider in each riding style: rolling, turning, tucked
	for k, style in { "Easy", "Low", "Surf", "Square" } do
		for n, p in { { "roll" }, { "roll", steer = 1 }, { "tuck" } } do
			add(OUTFITS[k] .. " " .. style, BOARDS[k], CF.new((k - 1) * 6, 5000, (n - 1) * 11), p[1], p)
		end
	end
else
	for k, look in OUTFITS do add(look, BOARDS[(k - 1) % 5 + 1], CF.new((k - 1) * 4.4, 5000, 0) * CF.Angles(0, math.pi / 2 * 0.62, 0), if SET == "ride" then "roll" elseif SET == "tuck" then "tuck" else "idle") end
end
local Wardrobe_ = Wardrobe
print("dressed", G.waitFor("dressed", function()
	for _, r in rigs do if not Wardrobe_.of(r.model).shown then return false end end
	return true
end, 300))
for _, r in rigs do
	local e = r.extra
	local root, home = r.model.PrimaryPart, nil
	home = root.CFrame
	for k = 1, 60 do
		if SET == "ride" or SET == "tuck" then -- on the move, so that hair blows: it ends where it stood
			root.CFrame = home * CF.new((60 - k) * 60 / 30, 0, 0) -- they stand sideways and look along the board
		end
		Mock.solveJoints(r.model) -- hair falls over the body as it stands now
		Poser.pose(r.rig, if e.hold then "roll" else r.stance, e.steer or 0, nil, 0, 60, 1 / 30, k / 30, 10)
	end
	if e.hold then for k = 1, math.max(math.floor(e.hold * 60), 1) do r.rig.push = r.rig.push if r.stance == "push" then r.rig.push = e.hold end Poser.pose(r.rig, r.stance, e.steer or 0, nil, 0, 60, 1 / 60, 2 + k / 60, 20) end end
	if e.trick then for k = 0, 20 do Poser.pose(r.rig, r.stance, 0, e.trick, e.x * k / 20, 60, 1 / 60, 2 + k / 60, 0) end end
	Mock.solveJoints(r.model)
end
local saved = {}
local function map(content)
	local d = Mock.contentData(content)
	if not saved[d] then
		saved[d] = `map{#saved + 1}.raw`
		table.insert(saved, d)
		fs.writeFile(`{OUT}/{saved[d]}`, d.pixels)
	end
	return saved[d]
end
Mock.run(6, 1 / 20) -- until the strands are painted
local list, meshes, index, tris = {}, {}, {}, 0
for _, p in folder:GetDescendants() do
	if p:IsA("BasePart") and p.Transparency < 1 then
		local q = p.CFrame - V3.new(0, 5000, 0)
		local e = { c = { q:GetComponents() }, s = { p.Size.X, p.Size.Y, p.Size.Z }, h = p.Color:ToHex(), m = p.Material.Name, a = p.Transparency }
		if raw[p].props._mesh then
			local d = Mock.posed(p)
			tris += #d.f
			if not index[d] then
				local v, n, t, ink = {}, {}, {}, if d.c then {} else nil
				local function r(x) return math.round(x * 1000) / 1000 end
				if ink then for _, x in d.f do for k = 1, 3 do local c = d.c[x.c[k]] table.insert(ink, r(c.R)) table.insert(ink, r(c.G)) table.insert(ink, r(c.B)) end end end
				for _, x in d.f do for k = 1, 3 do
					local c, m, u = d.v[x[k]], d.n[x.n[k]], d.t[x.t[k]]
					for _, w in { c.X, c.Y, c.Z } do table.insert(v, r(w)) end for _, w in { m.X, m.Y, m.Z } do table.insert(n, r(w)) end table.insert(t, r(u.X)) table.insert(t, r(u.Y))
				end end
				table.insert(meshes, { v = v, n = n, t = t, c = ink })
				index[d] = #meshes
			end
			e.mesh = index[d]
			local o = raw[p].props._size
			e.g = { p.Size.X / o.X, p.Size.Y / o.Y, p.Size.Z / o.Z }
			local sa = p:FindFirstChildWhichIsA("SurfaceAppearance")
			if sa then
				e.maps, e.tint, e.over = {}, if sa.Color then sa.Color:ToHex() else "ffffff", sa.AlphaMode.Name == "Overlay"
				e.blend = sa.Name == "wisps" or sa.Name == "stubble"
				for k, c in raw[sa].props._maps do e.maps[k] = map(c) end
			end
		else
			e.k = if p:FindFirstChildOfClass("SpecialMesh") then "Egg" else p.Shape.Name
		end
		table.insert(list, e)
	end
end
for x = -2, 8 do for z = -2, 5 do table.insert(list, { k = "Block", c = { x * 6, -0.5, z * 11, 1, 0, 0, 0, 1, 0, 0, 0, 1 }, s = { 6, 1, 11 }, h = "8a9099", m = "Concrete", a = 0 }) end end
fs.writeFile(`{OUT}/{SET}.json`, serde.encode("json", { parts = list, meshes = meshes, lamps = {}, land = {}, cam = { 0, 3, 20, 1, 0, 0, 0, 1, 0, 0, 0, 1 }, fov = 40, rain = 0, snow = 0, water = "336699", waves = 0.1, sun = { -0.45, 0.72, -0.55 }, bright = 2.6, shift = "fff4e0", ambient = "6a7078", outdoor = "98a4b4", exposure = 0, bloom = 0.3, air = { 0.1, "c8d8ea", "8094b0", 0 }, shadows = true, cloud = 0.3 }))
print(SET, #list, "parts", #meshes, "meshes", tris, "triangles", "per rider " .. tris // #rigs)
for _, e in Mock.errors do print("ERROR", e) end
for _, w in Mock.warnings do print("WARN", w) end
process.exit(#Mock.errors)
