-- Streaming played out: what is more than 1536 studs from the rider leaves their client, and comes back later as
-- a new copy or as the very same instance, with whatever this client had set on it. Roblox may do either.
--   lune run tests/stream [Coastal|Neon] [same|fresh] [watch]
local process = require("@lune/process")
local Mock = require("./mock")
local ID, HOW = process.args[1] or "Coastal", process.args[2] or "same"
Mock.meshApi, Mock.virtualServerClock = true, true
local raw, W = Mock.raw, Mock.service("Workspace")
local shared = Mock.mount(Mock.service("ReplicatedStorage"), Mock.ROOT .. "/src/shared", "Shared")
local server = Mock.mount(Mock.service("ServerScriptService"), Mock.ROOT .. "/src/server", "Server")
local S = Mock.environment("server")
S.require(shared.Net)
local player = Mock.addPlayer("Ada", 101)
local client = Mock.mount(player.PlayerScripts, Mock.ROOT .. "/src/client", "Client")
local C = Mock.environment("client", player)
Mock.currentPlayer = player
local none = function() end
C.cache[client.Paint] = setmetatable({ failed = false, skin = function() return true end, dress = none }, { __index = function() return none end })

local fails = 0
local function check(ok, what) print((if ok then "  ok    " else "  FAIL  ") .. what) if not ok then fails += 1 end end
local task, Vector3 = S.env.task, Mock.Vector3
local units, made = {}, {} -- what streams as one; how the server made each part
local gone, back = 0, 0

local function note(d) made[d] = if d:IsA("BasePart") then { d.Transparency, d.Color } else {} end
local function gather(at)
	for _, c in at:GetChildren() do
		if not (c:IsA("Model") or c:IsA("BasePart")) then
			gather(c)
		elseif not (c:IsA("Model") and c.ModelStreamingMode and c.ModelStreamingMode.Name:find("Persistent")) then
			local list, mid, r = {}, Vector3.zero, 0
			for _, d in c:GetDescendants() do if d:IsA("BasePart") then table.insert(list, d) end end
			if c:IsA("BasePart") then table.insert(list, c) end
			for _, p in list do mid += p.Position / #list end
			for _, p in list do r = math.max(r, (p.Position - mid).Magnitude + p.Size.Magnitude / 2) end
			if #list > 0 then table.insert(units, { it = c, home = at, mid = mid, r = r, here = true }) end
		end
	end
end
local function copy(it) -- as the server made it, tags and all
	local from = it:GetDescendants()
	table.insert(from, it)
	for _, d in from do if not made[d] then d:Destroy() elseif made[d][2] then d.Transparency, d.Color = made[d][1], made[d][2] end end
	local new = it:Clone()
	local to
	from, to = it:GetDescendants(), new:GetDescendants()
	table.insert(from, it) table.insert(to, new)
	for k, d in from do made[to[k]], made[d] = made[d], nil for t in raw[d].tags do to[k]:AddTag(t) end end
	it:Destroy()
	return new
end
local function stream(focus)
	for _, u in units do
		local d = (u.mid - focus).Magnitude - u.r
		if u.here and d > 1536 then
			u.it.Parent, u.here = nil, false
			gone += 1
		elseif not u.here and d < 1450 then
			if HOW == "fresh" then u.it = copy(u.it) end
			u.it.Parent, u.here = u.home, true
			back += 1
		end
	end
end

local over = false
Mock.spawn(function()
	local Courses, Track = S.require(shared.Courses), S.require(shared.Track)
	local Terrain = S.require(server.Terrain)
	Terrain.flood, Terrain.fill = none, none
	local world = Mock.make("Folder", "World", W)
	local course = Courses.get(ID)
	S.require(server.CourseWorld).build(course, world)
	for _, d in world:GetDescendants() do note(d) end
	gather(world)

	local State, Gfx = C.require(client.State), C.require(client.Gfx)
	State.profile = { settings = { scenery = true }, equipped = {}, dyes = {} }
	State.scene = "ride"
	for k, v in Gfx.Presets[3] do Gfx.q[k] = v end
	Gfx.level = 3
	local Foliage, Surfaces, Scatter, Life, Lamps, Wardrobe = C.require(client.Foliage), C.require(client.Surfaces), C.require(client.Scatter), C.require(client.Life), C.require(client.Lamps), C.require(client.Wardrobe)
	for _, m in { Foliage, Surfaces, Scatter, Life, Lamps, Wardrobe } do if m.init then m.init() end end
	local cam = W.CurrentCamera
	local function put(s)
		local at = Track.point(course.main, s, 0, 7).Position
		cam.CFrame = Mock.CFrame.lookAt(at, Track.point(course.main, math.min(s + 30, course.length - 10), 0, 5).Position)
		stream(at)
	end
	local function ride(from, to, speed)
		while (to - from) * speed > 0 do put(from) for _ = 1, 4 do task.wait() end from += speed * 4 / 30 end
	end
	local function start() Scatter.unload() Surfaces.unload() Scatter.load(ID) Surfaces.load(ID) Foliage.load(ID) end
	-- A road or a plant with neither the server's parts nor a mesh of ours is a hole in the world.
	local function whole(where)
		local eye, roads, holes, plants, bare = cam.CFrame.Position, 0, 0, 0, 0
		local meshes = {}
		for _, p in W.SlopelineFoliage:GetDescendants() do if p:IsA("BasePart") then table.insert(meshes, p.Position) end end
		for d, was in made do
			if not d:IsDescendantOf(W) then continue end
			if d:IsA("BasePart") and d:HasTag("Road") then
				roads += 1
				if d.Transparency == 1 and was[1] == 0 and (d.Position - eye).Magnitude > Gfx.q.road + 140 then holes += 1 end
			elseif d:IsA("Model") and d:HasTag("Grown") then
				local n, seen = 0, 0
				local own = {} -- a house by the road stands well beside its place, so look where its parts are
				for _, p in d:GetDescendants() do if p:IsA("BasePart") then n += 1 table.insert(own, p.Position) if p.Transparency < 1 then seen += 1 end end end
				plants += 1
				if n > 0 and seen == 0 then
					local covered = false
					for _, at in own do
						for _, x in meshes do if Vector3.new(x.X - at.X, 0, x.Z - at.Z).Magnitude < 14 then covered = true break end end
						if covered then break end
					end
					if not covered then bare += 1 end
				end
			end
		end
		check(roads > 0 and holes == 0 and bare == 0, `{where}: {holes} of {roads} road pieces and {bare} of {plants} plants are missing ({gone} left, {back} came back)`)
	end
	print(ID, if HOW == "fresh" then "comes back as new copies" else "comes back as it left")
	start()
	if process.args[3] == "watch" then -- the focus goes to a rider far behind at once, the camera only when they are here
		put(course.finishS - 40) task.wait(3) whole("at the finish")
		stream(Track.point(course.main, 1500, 0, 7).Position) task.wait(1.5) whole("Watch pressed")
		put(1500) task.wait(2) whole("watching a rider far behind")
		put(course.finishS - 1000) task.wait(3) whole("until they come in")
	else
		put(60) task.wait(2) whole("at the start")
		ride(60, course.finishS, 400) task.wait(1) whole("at the finish")
		ride(course.finishS, 1500, -1500) task.wait(1) whole("back up the course")
		start() put(60) task.wait(3) whole("riding again")
		ride(60, 2600, 400) task.wait(1) whole("a while later")
	end
	check(gone > 50 and back > 20, "enough has come and gone")
	Scatter.unload() Surfaces.unload()
	Gfx.q.meshes = false State.fire("Graphics") Gfx.q.walls = 0 Gfx.q.lights = 0
	cam.CFrame = Mock.CFrame.new(0, 90000, 0) task.wait(4)
	local other = 0
	for d, was in made do if d:IsA("BasePart") and d:IsDescendantOf(W) and (d.Transparency ~= was[1] or d.Color ~= was[2]) then other += 1 end end
	check(other == 0, `let go of, {other} parts are not as the server made them`)

	-- Another rider, who is dressed once and whole however they come back.
	local Body, Board, Catalog = S.require(shared.Body), S.require(shared.Board), S.require(shared.Catalog)
	local bob = Mock.addPlayer("Bo", 202)
	local function body()
		local m = Body.rig()
		m:SetAttribute("Wear", Catalog.Riders[1].wear)
		Board.build((Catalog.unpack("Starter Maple NoSticker Steel Cream"))).Parent = m
		raw[bob].props.Character = m
		return m
	end
	local function parts(m) local n = 0 for _, p in m:GetDescendants() do if p:IsA("BasePart") then n += 1 end end return n end
	local function bare(m) local n = 0 for name in Body.Limbs do if name ~= "HumanoidRootPart" and m[name].Transparency == 0 then n += 1 end end return n end
	Gfx.q.meshes = true
	local m = body()
	cam.CFrame = m:GetPivot() * Mock.CFrame.new(0, 4, 12)
	m.Parent = W
	Mock.signalOf(bob, "CharacterAdded"):Fire(m)
	task.wait(5)
	local full = parts(m)
	check(Wardrobe.of(m) and bare(m) == 0, `a rider is dressed: {full} parts`)
	for _, how in { "same, unannounced", "same, announced", "new, unannounced", "new, announced" } do
		m.Parent = nil
		task.wait(1)
		if how:find("new") then m:Destroy() m = body() end
		m.Parent = W
		if how:find(", announced") then Mock.signalOf(bob, "CharacterAdded"):Fire(m) end
		task.wait(6)
		check(Wardrobe.of(m) and bare(m) == 0 and parts(m) == full, `back ({how}): {parts(m)} parts, {bare(m)} bare limbs`)
	end
	over = true
end)
for _ = 1, 60000 do if over or #Mock.errors > 0 then break end Mock.step(1 / 30) end
for _, e in Mock.errors do check(false, e) end
check(over, "ran to the end")
print(if fails == 0 then "ALL PASS" else fails .. " FAILED")
process.exit(if fails == 0 then 0 else 1)
