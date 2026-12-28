--!nonstrict
-- The road up close. The server builds it from boxes; near the camera those are hidden and
-- replaced by smooth strips that follow the true curve and carry real surface maps:
-- asphalt, worn paint, cracks and stains, and in the rain a wet film, puddles and water
-- running downhill. Walls and rails gather dirt and rust. If Roblox will not allow meshes
-- or images, the boxes stay and nothing is lost.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Courses = require(Shared.Courses)
local Road = require(Shared.Road)
local Track = require(Shared.Track)
local Land = require(Shared.Land)
local Gfx = require(script.Parent.Gfx)
local Mood = require(script.Parent.Mood)
local Paint = require(script.Parent.Paint)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)

local Surfaces = {}

local DS = Track.DS
local GROUP = 72 -- studs of road in one mesh, or a little more
local TILE = { asphalt = 14, line = 7, wear = 61, puddle = 47, runoff = 10 }

export type Group = {
	path: any,
	spans: { { number } }, -- { first, last, number }
	at: Vector3,
	keys: { string },
	roofed: boolean,
	d: number,
	road: BasePart?,
	film: BasePart?,
	parts: { BasePart },
	flow: { any }?,
}

local folder: Folder = nil :: any
local course: any = nil
local groups: { Group } = {}
local swapped: { [string]: boolean } = {} -- spans whose boxes are hidden
local boxes: { [string]: { BasePart } } = {}
local tar: Color3?, chalk: Color3? = nil, nil
local walls: { [BasePart]: { Texture } } = {}
local building, trip = false, 0
local nextLook, nextWall, nextFlow = 0, 0, 0

Surfaces.live = 0 -- stretches of road shown in detail
Surfaces.flowing = 0
Surfaces.dirty = 0

---------------------------------------------------------------- shapes of a stretch

local function rowsOf(path: any, i: number, j: number, left: (half: number) -> number, right: (half: number) -> number): { { any } }
	local rows = {}
	for k = i, j do
		local s = (k - 1) * DS
		local half = path.half[k]
		table.insert(rows, { CFrame.fromMatrix(path.P[k], path.R[k], path.U[k], -path.T[k]), left(half), right(half), s })
	end
	return rows
end

local function whole(group: Group): { { any } }
	local first, last = group.spans[1][1], group.spans[#group.spans][2]
	return rowsOf(group.path, first, last, function(h)
		return -h
	end, function(h)
		return h
	end)
end

-- Paint: a line along each edge that is not over another road, and dashes down the middle.
local function lines(group: Group, lift: number): any
	local path, shape = group.path, nil
	for _, span in group.spans do
		local i, j, n = span[1], span[2], span[3]
		for side = -1, 1, 2 do
			local a = path.P[i] + path.R[i] * (side * path.half[i])
			local b = path.P[j] + path.R[j] * (side * path.half[j])
			if not (Road.covered(course, path, i, a, 0.5) or Road.covered(course, path, j, b, 0.5)) then
				shape = Shapes.ribbon(rowsOf(path, i, j, function(h)
					return side * (h - 1.6) - 0.3
				end, function(h)
					return side * (h - 1.6) + 0.3
				end), 1, TILE.line, lift, 0, shape)
			end
		end
		if n % 2 == 0 and path == course.main then
			local s0, s1 = (i - 1) * DS, (j - 1) * DS
			local mid, long = (s0 + s1) / 2, math.min((s1 - s0) * 0.7, 14) / 2
			local rows = {}
			for k = -2, 2 do
				local s = mid + long * k / 2
				table.insert(rows, { Track.point(path, s), -0.35, 0.35, s })
			end
			shape = Shapes.ribbon(rows, 1, TILE.line, lift, 0, shape)
		end
	end
	return shape
end

---------------------------------------------------------------- building and removing

local function hide(key: string, on: boolean)
	swapped[key] = on or nil
	for _, p in boxes[key] or {} do
		p.Transparency = if on then 1 else 0
	end
end

local function drop(group: Group)
	for _, key in group.keys do
		hide(key, false)
	end
	for _, p in group.parts do
		p:Destroy()
	end
	if group.flow then
		for _, layer in group.flow do
			layer.part:Destroy()
			layer.mesh:Destroy()
		end
		group.flow = nil
	end
	table.clear(group.parts)
	if group.road then
		Surfaces.live -= 1
	end
	group.road, group.film = nil, nil
end

local function put(shape: any, skinName: string, tint: Color3?, keep: boolean?): (BasePart?, any?, { number }?)
	local part, offset, mesh, uvs = Shapes.bake(shape, keep)
	if not part then
		return nil
	end
	part.Name = skinName
	part.CFrame = CFrame.new(offset)
	part.Material = Enum.Material.Asphalt
	part.CastShadow = false
	local skin = Paint.skin(skinName)
	if skin then
		skin = skin:Clone()
		if tint then
			skin.Color = tint
		end
		skin.Parent = part
	end
	return part, mesh, uvs
end

-- The boxes are painted darker and bluer than stone, to look right flat. The maps bring their
-- own shadows between the stones, so the colour goes most of the way to real asphalt, and is
-- raised because the maps are drawn light enough to be tinted.
local STONE = Color3.fromRGB(116, 113, 110)
local function tinted(box: Color3): Color3
	local c = box:Lerp(STONE, 0.6)
	return Color3.new(math.min(c.R / 0.68, 1), math.min(c.G / 0.68, 1), math.min(c.B / 0.68, 1))
end

-- Snow, or sand and grit, lying along each edge: in over the tarmac by a wandering amount, heaped
-- behind the rail. Not where the edge is a bridge, a wall, or another road.
local function banks(group: Group): { BasePart }
	local out = {}
	local path = group.path
	if path ~= course.main or course.def.theme == "Neon" then
		return out
	end
	for side = -1, 1, 2 do
		local shape = nil
		for _, span in group.spans do
			local i, j = span[1], span[2]
			local s = (i - 1) * DS
			local bare = false
			for _, zone in course.zones do
				local kind = zone.kind
				bare = bare or ((kind == "bridge" or kind == "boardwalk" or kind == "gallery" or kind == "tunnel" or kind == "town") and s > zone.s0 - 30 and s < zone.s1 + 10)
			end
			local a = path.P[i] + path.R[i] * (side * path.half[i])
			local b = path.P[j] + path.R[j] * (side * path.half[j])
			if not bare and not (Road.covered(course, path, i, a, 3) or Road.covered(course, path, j, b, 3)) then
				shape = Shapes.bank(whole({ path = path, spans = { span } } :: any), side, if course.def.theme == "Alpine" then 0.95 else 0.3, if course.def.theme == "Alpine" then 2.6 else 1.6, 8, shape)
			end
		end
		if shape then
			local part, offset = Shapes.bake(shape)
			if part then
				local snow = Land.snowy(course, group.at.Y)
				part.Name = "bank"
				part.CFrame = CFrame.new(offset)
				part.Material = if snow then Enum.Material.Snow else Enum.Material.Ground
				part.Color = if snow then Color3.fromRGB(228, 235, 243) elseif course.def.theme == "Alpine" then Color3.fromRGB(116, 106, 88) else Color3.fromRGB(176, 152, 114)
				part.CastShadow = false
				table.insert(out, part)
			end
		end
	end
	return out
end

local function build(group: Group)
	local mine = trip
	local sink = if group.path ~= course.main then -0.1 else 0
	local rows = whole(group)
	local road = put(Shapes.ribbon(rows, 4, TILE.asphalt, sink, 4), "asphalt", tinted(tar :: Color3))
	if not road then
		return
	end
	local made = { road }
	local film: BasePart? = nil
	local function add(p: BasePart?)
		if p then
			table.insert(made, p)
		end
		return p
	end
	local paint = lines(group, sink + 0.06)
	if paint then
		add(put(paint, "line", chalk))
	end
	if Gfx.q.wear then
		add(put(Shapes.ribbon(rows, 4, TILE.wear, sink + 0.04, 0), "wear"))
	end
	film = add(put(Shapes.ribbon(rows, 4, TILE.puddle, sink + 0.08, 0), "puddle"))
	if film then
		film.Transparency = 1
	end
	for _, bank in banks(group) do
		add(bank)
	end
	if mine ~= trip then -- the course changed while Roblox was working
		for _, p in made do
			p:Destroy()
		end
		return
	end
	for _, p in made do
		p.Parent = folder
	end
	group.parts, group.road, group.film = made, road, film
	Surfaces.live += 1
	for _, key in group.keys do
		hide(key, true)
	end
end

---------------------------------------------------------------- water running downhill

local PERIOD = 1.3 -- seconds a layer travels before it starts again, unseen

local function startFlow(group: Group)
	local mine = trip
	local rows = whole(group)
	local layers = {}
	for k = 1, 2 do
		local shape = Shapes.ribbon(rows, 3, TILE.runoff, (if group.path ~= course.main then -0.1 else 0) + 0.09 + k * 0.01, 0)
		-- Which way water would run at each point, in the road's own directions.
		local flow = {}
		for r, row in rows do
			local cf: CFrame = row[1]
			local across, along = -cf.RightVector.Y, -cf.LookVector.Y
			for _ = 0, 3 do
				table.insert(flow, Vector2.new(across, along))
			end
		end
		local base = table.clone(shape.t)
		local part, mesh, uvs = put(shape, "runoff", nil, true)
		if not part or not mesh or mine ~= trip then
			if part then
				part:Destroy()
			end
			if mesh then
				mesh:Destroy()
			end
			for _, layer in layers do
				layer.part:Destroy()
				layer.mesh:Destroy()
			end
			return
		end
		part.Transparency = 1
		part.Parent = folder
		layers[k] = { part = part, mesh = mesh, uvs = uvs, base = base, flow = flow }
	end
	group.flow = layers
end

-- Two copies of the ripples slide along the slope and take turns: each fades out before it
-- has stretched too far and starts again while the other covers for it, so no loop shows.
function Surfaces.flowAt(now: number, layer: number): (number, number)
	local phase = (now / PERIOD + layer * 0.5) % 1
	return phase, 1 - math.abs(phase * 2 - 1)
end

local function runFlow(now: number, wet: number)
	for _, group in groups do
		local flow = group.flow
		if flow then
			for k, layer in flow do
				local phase, weight = Surfaces.flowAt(now, k)
				layer.part.Transparency = 1 - weight * wet
				local carry = phase * PERIOD * 34 / TILE.runoff
				for v, id in layer.uvs do
					layer.mesh:SetUV(id, layer.base[v] - layer.flow[v] * carry)
				end
			end
		end
	end
end

---------------------------------------------------------------- walls

local SIDES = { Enum.NormalId.Left, Enum.NormalId.Right }
local ENDS = { Enum.NormalId.Front, Enum.NormalId.Back }

local function soil(wall: BasePart, maps: { [string]: any }, metal: boolean)
	local list = {}
	local size, at = wall.Size, wall.Position
	-- No two walls show the same stretch of dirt.
	local a, b = math.noise(at.X / 7.3, at.Y / 5.1, at.Z / 7.7) * 90, math.noise(at.Z / 3.1, at.X / 3.7, 4.4) * 90
	local function on(face: Enum.NormalId)
		local t = Instance.new("Texture")
		t.Face = face
		t.ColorMapContent = maps.ColorMap
		t.RoughnessMapContent = maps.RoughnessMap
		if maps.NormalMap then
			t.NormalMapContent = maps.NormalMap
		end
		t.StudsPerTileU = if metal then 9 else 22
		t.StudsPerTileV = if metal then 9 else math.clamp(size.Y, 8, 40)
		t.OffsetStudsU, t.OffsetStudsV = a, if metal then b else 0
		t.Transparency = 0.1 + math.abs(b) / 90 * 0.45
		t.Parent = wall
		table.insert(list, t)
	end
	for _, face in SIDES do
		on(face)
	end
	if math.min(size.X, size.Z) > 6 then
		for _, face in ENDS do
			on(face)
		end
	end
	walls[wall] = list
end

local function clean(wall: BasePart)
	for _, t in walls[wall] do
		t:Destroy()
	end
	walls[wall] = nil
end

local function lookAtWalls(eye: Vector3)
	local most = Gfx.q.walls
	local picked: { { any } } = {}
	if most > 0 then
		for _, wall in CollectionService:GetTagged("Wall") do
			local d = (wall.Position - eye).Magnitude - wall.Size.Magnitude / 2
			if d < 190 then
				table.insert(picked, { wall, d })
			end
		end
		table.sort(picked, function(a, b)
			return a[2] < b[2]
		end)
	end
	local keep = {}
	for k = 1, math.min(most, #picked) do
		keep[picked[k][1]] = true
	end
	for wall in walls do
		if not keep[wall] then
			clean(wall)
		end
	end
	local count = 0
	for wall in keep do
		if not walls[wall] then
			local metal = wall.Material == Enum.Material.Metal
			local maps = Paint.surface(if metal then "rust" else "grime")
			if maps then
				soil(wall, maps, metal)
			end
		end
		if walls[wall] then
			count += 1
		end
	end
	Surfaces.dirty = count
end

---------------------------------------------------------------- keeping up with the camera

local function look(eye: Vector3)
	local q = Gfx.q
	local best: Group? = nil
	local ready = q.road > 0 and tar ~= nil and chalk ~= nil and Paint.skin("asphalt") ~= nil and Paint.skin("line") ~= nil and Paint.skin("puddle") ~= nil
	if ready and q.wear then
		ready = Paint.skin("wear") ~= nil
	end
	for _, group in groups do
		group.d = (group.at - eye).Magnitude
		if group.road then
			if group.d > q.road + 70 then
				drop(group)
			end
		elseif ready and group.d < q.road and (not best or group.d < best.d) then
			best = group
		end
	end
	local wet = Mood.sky.wet
	local flows = 0
	local raining = wet > 0.25 and q.flow > 0 and Paint.skin("runoff") ~= nil
	table.sort(groups, function(a, b)
		return a.d < b.d
	end)
	local pour: Group? = nil
	for _, group in groups do
		if raining and flows < q.flow and group.road and not group.roofed then
			flows += 1
			if not group.flow then
				pour = pour or group
			end
		elseif group.flow then
			for _, layer in group.flow do
				layer.part:Destroy()
				layer.mesh:Destroy()
			end
			group.flow = nil
		end
		if group.film then
			local cover = if group.roofed then wet * 0.3 else wet
			group.film.Transparency = if cover < 0.02 then 1 else 1 - cover
		end
	end
	Surfaces.flowing = flows
	-- One at a time: Roblox makes meshes in the background and the camera only needs the next.
	if not building and not Shapes.failed and (best or pour) then
		building = true
		task.spawn(function()
			local ok, why = pcall(function()
				if best then
					build(best)
				else
					startFlow(pour :: Group)
				end
			end)
			building = false
			if not ok then
				warn("Slopeline road surface: " .. tostring(why))
			end
		end)
	end
end

local function step()
	local now = os.clock()
	local eye = workspace.CurrentCamera.CFrame.Position
	if course and now > nextLook then
		nextLook = now + 0.1
		look(eye)
	end
	if now > nextWall then
		nextWall = now + 0.7
		lookAtWalls(eye)
	end
	if Surfaces.flowing > 0 and now > nextFlow then
		nextFlow = now + 1 / 30
		runFlow(now, Mood.sky.wet)
	end
end

local function reset()
	trip += 1
	for _, group in groups do
		drop(group)
	end
	for wall in walls do
		clean(wall)
	end
end

function Surfaces.load(id: string)
	Surfaces.unload()
	course = Courses.get(id)
	for _, path in course.paths do
		local group: Group? = nil
		for n, span in Road.spans(course, path) do
			local i, j = span[1], span[2]
			if course.surface[i] ~= "Asphalt" or Track.isGap(path, (i - 0.5) * DS) then
				group = nil
				continue
			end
			if not group or (i - group.spans[1][1]) * DS >= GROUP then
				group = { path = path, spans = {}, keys = {}, parts = {}, at = path.P[i], roofed = false, d = 0 } :: any
				table.insert(groups, group :: Group)
			end
			local g = group :: Group
			table.insert(g.spans, { i, j, n })
			table.insert(g.keys, Road.key(course, path, n))
			g.at = path.P[(g.spans[1][1] + j) // 2]
			local s = (i - 1) * DS
			for _, zone in course.zones do
				if (zone.kind == "gallery" or zone.kind == "tunnel") and path == course.main and s >= zone.s0 and s <= zone.s1 then
					g.roofed = true
				end
			end
		end
	end
end

function Surfaces.unload()
	reset()
	table.clear(groups)
	Surfaces.flowing = 0
	course, tar, chalk = nil, nil, nil
end

function Surfaces.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelineRoad"
	folder.Parent = workspace
	local function arrived(p: Instance)
		if not p:IsA("BasePart") then
			return
		end
		local key = p:GetAttribute("Span")
		if type(key) ~= "string" then
			return
		end
		local list = boxes[key] or {}
		boxes[key] = list
		table.insert(list, p)
		if swapped[key] then
			p.Transparency = 1
		end
	end
	for _, p in CollectionService:GetTagged("Road") do
		arrived(p)
	end
	CollectionService:GetInstanceAddedSignal("Road"):Connect(arrived)
	CollectionService:GetInstanceRemovedSignal("Road"):Connect(function(p)
		local key = p:GetAttribute("Span")
		local list = boxes[key]
		local k = list and table.find(list, p)
		if k then
			table.remove(list, k)
			if #list == 0 then
				boxes[key] = nil
			end
		end
	end)
	-- Forget a wall that streams out.
	CollectionService:GetInstanceRemovedSignal("Wall"):Connect(function(wall)
		if walls[wall :: BasePart] then
			clean(wall :: BasePart)
		end
	end)
	State.on("Graphics", reset)
	State.on("Repainted", reset)
	RunService.PreRender:Connect(step)
	-- The course's own colours, read off the boxes.
	task.spawn(function()
		while true do
			if course and not tar then
				for _, group in groups do
					for _, p in boxes[group.keys[1]] or {} do
						if p:GetAttribute("Patch") then
							continue
						elseif p.Size.Y > 3 then
							tar = p.Color
						else
							chalk = p.Color
						end
					end
					if tar and chalk then
						break
					end
				end
			end
			task.wait(0.25)
		end
	end)
end

return Surfaces
