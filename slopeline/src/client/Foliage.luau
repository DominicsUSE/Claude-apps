--!nonstrict
-- Trees and rocks. Each one the server placed is swapped for a detailed mesh near the camera,
-- a lighter one further out, and left as the simple parts it was built from beyond that.
-- Meshes are shared by every copy, so Roblox draws a forest in a few batches.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Gfx = require(script.Parent.Gfx)
local Paint = require(script.Parent.Paint)
local Peaks = require(script.Parent.Peaks)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)
local Wind = require(script.Parent.Wind)

local Foliage = {}

local V = Vector3.new
local FADE = 0.35 -- seconds for one level to appear over another

local function seated(make: any): any
	return function(lod: number, variant: number)
		return make(lod, variant, true)
	end
end

-- What stands in for each kind, at two levels. `skin` is a painted map, `flex` how far it bends.
local KINDS: { [string]: any } = {
	Pine = { variants = 3, pieces = {
		{ make = Shapes.pineTrunk, material = Enum.Material.Wood, flex = 0.035, rate = 1.1 },
		{ make = Shapes.pineCrown, skin = "needles", snowy = "snowy", flex = 0.05, rate = 1.1 },
	} },
	Palm = { variants = 2, pieces = {
		{ make = Shapes.palmTrunk, material = Enum.Material.Wood, flex = 0.05, rate = 0.8 },
		{ make = Shapes.palmCrown, skin = "frond", flex = 0.075, rate = 1.3 },
	} },
	Rock = { variants = 4, grow = V(4.2, 4.2, 4.6), pieces = {
		{ make = Shapes.rock, copy = true, flex = 0, rate = 0 },
		{ make = Shapes.rockSnow, only = "snow", like = "Cap", flex = 0, rate = 0 },
	} },
	-- `like` names the part a piece takes its colour from.
	Fan = { variants = 4, pieces = {
		{ make = Shapes.fanLegs, like = "Legs", flex = 0, rate = 0 },
		{ make = Shapes.fanTop, like = "Top", flex = 0, rate = 0 },
		{ make = Shapes.fanHead, like = "Head", flex = 0, rate = 0 },
		{ make = Shapes.fanHat, like = "Hat", flex = 0, rate = 0 },
	} },
	Sitter = { variants = 4, pieces = {
		{ make = seated(Shapes.fanLegs), like = "Legs", flex = 0, rate = 0 },
		{ make = seated(Shapes.fanTop), like = "Top", flex = 0, rate = 0 },
		{ make = seated(Shapes.fanHead), like = "Head", flex = 0, rate = 0 },
		{ make = seated(Shapes.fanHat), like = "Hat", flex = 0, rate = 0 },
	} },
}

type Standing = { part: BasePart, key: string }
type Tree = { model: Model, kind: string, cf: CFrame, scale: number, snow: number, variant: number, level: number, shown: { Standing }, d: number }

local folder: Folder = nil :: any
local trees: { [Model]: Tree } = {}
local originals: { [string]: { part: BasePart, offset: Vector3 } } = {}
local asked: { [string]: boolean } = {}
local free: { [string]: { BasePart } } = {}
local fading: { any } = {}
local baking: { () -> () } = {}
local bakery = false
local nextLook = 0

Foliage.counts = { [0] = 0, 0, 0 }

-- Which level a thing at this distance should be shown at. Changing back takes a tenth more
-- distance than changing did, so nothing flickers on the line.
function Foliage.level(d: number, now: number, near: number, far: number): number
	local a = near * (if now == 0 then 1.1 else 1)
	local b = far * (if now <= 1 then 1.1 else 1)
	return if d < a then 0 elseif d < b then 1 else 2
end

-- The mesh for a piece, made the first time anything asks. Nil until then.
local function original(kind: string, k: number, lod: number, variant: number): any
	local key = `{kind}{k}{lod}{variant}`
	if not originals[key] and not asked[key] and not Shapes.failed then
		asked[key] = true
		table.insert(baking, function()
			local part, offset = Shapes.bake(KINDS[kind].pieces[k].make(lod, variant))
			if part then
				part.Name = kind
				part.DoubleSided = true
				originals[key] = { part = part, offset = offset }
			else
				asked[key] = nil
			end
		end)
		if not bakery then
			bakery = true
			task.spawn(function()
				while #baking > 0 do
					table.remove(baking, 1)()
					task.wait()
				end
				bakery = false
			end)
		end
	end
	return originals[key]
end

local function takeBack(list: { Standing })
	for _, s in list do
		Wind.drop(s.part)
		s.part.Parent = nil
		free[s.key] = free[s.key] or {}
		table.insert(free[s.key], s.part)
	end
end

local function boxes(tree: Tree, on: boolean)
	for _, p in tree.model:GetChildren() do
		if p:IsA("BasePart") then
			p.Transparency = if on then 0 else 1
		end
	end
end

-- Everything a tree needs at a level, or nil while some of it is still being made.
local function pieces(tree: Tree, lod: number): { Standing }?
	local def = KINDS[tree.kind]
	for k, piece in def.pieces do
		if piece.only == "snow" and tree.snow <= 0 then
			continue
		end
		local skin = if piece.skin then (if tree.snow > 0.35 and piece.snowy then piece.snowy else piece.skin) else nil
		if not original(tree.kind, k, lod, tree.variant) or (skin and not Paint.skin(skin)) then
			return nil
		end
	end
	local out = {}
	local first = tree.model:FindFirstChildWhichIsA("BasePart") :: BasePart
	for k, piece in def.pieces do
		if piece.only == "snow" and tree.snow <= 0 then
			continue
		end
		local like = if piece.like then tree.model:FindFirstChild(piece.like) or first else first
		local source = originals[`{tree.kind}{k}{lod}{tree.variant}`]
		local skin = if piece.skin then (if tree.snow > 0.35 and piece.snowy then piece.snowy else piece.skin) else nil
		local key = `{tree.kind}{k}{lod}{tree.variant}{skin}`
		local part = free[key] and table.remove(free[key])
		if not part then
			part = source.part:Clone()
			if skin then
				(Paint.skin(skin) :: any):Clone().Parent = part
			end
		end
		if piece.copy or piece.like then
			part.Material, part.Color = like.Material, like.Color
		elseif piece.material then
			part.Material, part.Color = piece.material, like.Color
		end
		local grow = (def.grow or Vector3.one) * tree.scale
		part.Size = source.part.Size * grow
		local offset = CFrame.new(source.offset * grow)
		part.CFrame = tree.cf * offset
		part.Transparency = 1
		part.Parent = folder
		if piece.flex > 0 then
			Wind.add(part, tree.cf, offset, piece.flex, piece.rate / math.sqrt(tree.scale))
		end
		table.insert(out, { part = part, key = key })
	end
	return out
end

local function show(tree: Tree, level: number)
	local next: { Standing } = {}
	if level < 2 then
		local made = pieces(tree, level)
		if not made then
			return
		end
		next = made
	else
		boxes(tree, true)
	end
	-- The new one appears over the old, which leaves once it is hidden behind it.
	table.insert(fading, { tree = tree, new = next, old = tree.shown, level = level, t = 0 })
	Foliage.counts[tree.level] -= 1
	Foliage.counts[level] += 1
	tree.level, tree.shown = level, next
end

local function settle(f: any)
	for _, s in f.new do
		s.part.Transparency = 0
	end
	if f.level < 2 and trees[f.tree.model] and f.tree.level == f.level then
		boxes(f.tree, false)
	end
	takeBack(f.old)
end

local function look()
	local q = Gfx.q
	local camera = workspace.CurrentCamera
	local eye = camera.CFrame.Position
	-- What matters is how large a thing looks: a narrow view brings far things close.
	local zoom = math.tan(math.rad(camera.FieldOfView) / 2) / math.tan(math.rad(35))
	local busy = {}
	for _, f in fading do
		busy[f.tree] = true
	end
	for _, tree in trees do
		tree.d = (tree.cf.Position - eye).Magnitude * zoom / math.max(tree.scale, 0.4)
		local want = if q.meshes and not Shapes.failed then Foliage.level(tree.d, tree.level, q.near, q.far) else 2
		if want ~= tree.level and not busy[tree] and #fading < 24 then
			show(tree, want)
		end
	end
end

local function clear()
	for _, f in fading do
		settle(f)
	end
	table.clear(fading)
	for _, tree in trees do
		if tree.level < 2 then
			boxes(tree, true)
			takeBack(tree.shown)
			Foliage.counts[tree.level] -= 1
			Foliage.counts[2] += 1
			tree.level, tree.shown = 2, {}
		end
	end
	-- Their maps may have been painted again, so start with new copies.
	for _, list in free do
		for _, p in list do
			p:Destroy()
		end
	end
	table.clear(free)
end

function Foliage.init()
	Peaks.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelineFoliage"
	folder.Parent = workspace
	local function arrived(model: Instance)
		local cf = model:GetAttribute("At")
		if not KINDS[model.Name] or typeof(cf) ~= "CFrame" then
			return
		end
		local p = cf.Position
		trees[model :: Model] = {
			model = model :: Model, kind = model.Name, cf = cf, scale = model:GetAttribute("Scale") :: number, snow = model:GetAttribute("Snow") :: number,
			variant = math.floor(math.abs(p.X * 7.3 + p.Z * 3.1)) % KINDS[model.Name].variants + 1,
			level = 2, shown = {}, d = 0,
		}
		Foliage.counts[2] += 1
	end
	for _, model in CollectionService:GetTagged("Grown") do
		arrived(model)
	end
	CollectionService:GetInstanceAddedSignal("Grown"):Connect(arrived)
	CollectionService:GetInstanceRemovedSignal("Grown"):Connect(function(model)
		local tree = trees[model :: Model]
		if tree then
			trees[model :: Model] = nil
			for k = #fading, 1, -1 do
				if fading[k].tree == tree then
					takeBack(fading[k].old)
					table.remove(fading, k)
				end
			end
			takeBack(tree.shown)
			Foliage.counts[tree.level] -= 1
		end
	end)
	State.on("Graphics", clear)
	State.on("Repainted", clear)
	RunService.PreRender:Connect(function(dt)
		local now = os.clock()
		if now > nextLook then
			nextLook = now + 0.2
			look()
		end
		for k = #fading, 1, -1 do
			local f = fading[k]
			f.t += dt / FADE
			if f.t >= 1 then
				settle(f)
				table.remove(fading, k)
			else
				for _, s in f.new do
					s.part.Transparency = 1 - f.t
				end
				if f.level == 2 then -- going back to parts, the mesh thins out over them
					for _, s in f.old do
						s.part.Transparency = f.t
					end
				end
			end
		end
	end)
end

return Foliage
