--!nonstrict
-- Trees and rocks. Each one the server placed is swapped for a detailed mesh near the camera,
-- a lighter one further out, and left as the simple parts it was built from beyond that.
-- Meshes are shared by every copy, so Roblox draws a forest in a few batches.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Alps = require(script.Parent.Alps)
local Gfx = require(script.Parent.Gfx)
local Paint = require(script.Parent.Paint)
local Peaks = require(script.Parent.Peaks)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)
local Wind = require(script.Parent.Wind)

local Foliage = {}

local V = Vector3.new
local FADE = 0.35 -- seconds for one level to appear over another
local SEEN = 240 -- studs within which such a change would be noticed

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

-- Anything else is looked up among the models in `Alps`, which bring their own levels of
-- detail and how far each one reaches. `reach` is for High; other settings stretch it.
local HIGH_NEAR, HIGH_FAR = 110, 420

type Standing = { part: BasePart, key: string, clear: number? }
-- `last`: the level that means the server's own parts.
type Tree = { model: Model, kind: string, shape: string, item: any?, last: number, cf: CFrame, scale: number, snow: number, variant: number, level: number, want: number, shown: { Standing }, d: number, here: boolean }

local folder: Folder = nil :: any
local trees: { [Model]: Tree } = {}
local ROUND = 5 -- they are gone through in so many parts, each looked at five times a second
local rounds: { { [Model]: Tree } } = {}
local originals: { [string]: { part: BasePart, offset: Vector3, tint: Color3?, item: any? } } = {}
local asked: { [string]: any } = {}
local free: { [string]: { BasePart } } = {}
local SPARE = 20 -- parts kept for each mesh when nothing shows them
local wears: { [string]: string } = {} -- which painted map the parts under a key wear
local fading: { any } = {}
local baking: { any } = {} -- { d: how near the closest tree waiting for it is, run }
local bakery, cooking = false, 0
local nextLook = 0
local BEYOND = 4500 -- further than this is another course
local prepared: { [string]: boolean } = {} -- kinds and variants whose every level has been asked for
local coming: Tree? = nil -- the nearest seen whose kind and variant has not

-- Things shown in full, in a lighter form, and as plain parts
Foliage.counts = { [0] = 0, 0, 0 }

local function counted(tree: Tree, by: number)
	local k = if tree.level == tree.last then 2 elseif tree.level == 0 then 0 else 1
	Foliage.counts[k] += by
end

-- Which level a thing at this distance should be shown at. Changing back takes a tenth more
-- distance than changing did, so nothing flickers on the line.
function Foliage.level(d: number, now: number, near: number, far: number): number
	local a = near * (if now == 0 then 1.1 else 1)
	local b = far * (if now <= 1 then 1.1 else 1)
	return if d < a then 0 elseif d < b then 1 else 2
end

-- The same for a model with its own list of distances. It is never swapped for parts.
function Foliage.step(d: number, now: number, reach: { number }, near: number, far: number): number
	for k = 0, #reach - 2 do
		local edge = reach[k + 1] * (if k == 0 then near / HIGH_NEAR else far / HIGH_FAR)
		if d < edge * (if now <= k then 1.1 else 1) then
			return k
		end
	end
	return #reach - 1
end

local function parts(tree: Tree, lod: number): { any }
	return if tree.item then tree.item.variants[tree.variant][lod + 1] else KINDS[tree.kind].pieces
end

-- Makes what is waiting, nearest first: a few thousandths of a second of work in each frame,
-- and several at a time, since most of a mesh's making is waiting for Roblox.
local function bake()
	while #baking > 0 do
		local started = os.clock()
		while #baking > 0 and cooking < (if State.racing() then 6 else 12) and os.clock() - started < 0.004 do
			local best = 1
			for k, order in baking do
				if order.d < baking[best].d then
					best = k
				end
			end
			local order = baking[best]
			baking[best] = baking[#baking]
			baking[#baking] = nil
			cooking += 1
			task.spawn(function()
				local fine, why = pcall(order.run) -- one that fails must not keep its place for ever
				cooking -= 1
				if not fine then
					warn("Slopeline: " .. tostring(why))
				end
			end)
		end
		task.wait()
	end
	bakery = false
end

-- The mesh for a piece, made the first time anything asks. Nil until then.
local function original(tree: Tree, k: number, lod: number): any
	local kind, item, variant = tree.kind, tree.item, tree.variant
	local key = `{kind}{k}{lod}{variant}`
	if originals[key] or Shapes.failed then
		return originals[key]
	elseif asked[key] then
		asked[key].d = math.min(asked[key].d, tree.d)
		return nil
	end
	local order = { d = tree.d }
	function order.run()
		local piece = parts(tree, lod)[k]
		local shape = if item then Alps.shape(item, piece, Shapes.breathe) else piece.make(lod, variant)
		-- A skin hides the colours of its mesh, so what they come to on average tints the skin instead.
		local tint: Color3? = nil
		if item and piece.skin and shape.c and #shape.c > 0 then
			local r, g, b = 0, 0, 0
			for _, c in shape.c do
				r, g, b = r + c // 65536, g + c // 256 % 256, b + c % 256
			end
			local whole = #shape.c * 200
			tint = Color3.new(math.min(r / whole, 1), math.min(g / whole, 1), math.min(b / whole, 1))
		end
		local part, offset = Shapes.bake(shape)
		if asked[key] ~= order then -- let go of in the meantime
			if part then
				part:Destroy()
			end
		elseif part then
			part.Name = kind
			part.DoubleSided = item == nil or piece.skin ~= nil
			if item then
				part.Color, part.Material = Color3.fromHex(piece.color or "FFFFFF"), Enum.Material[piece.mat or "SmoothPlastic"]
				part.Transparency = piece.alpha or 0
			end
			originals[key] = { part = part, offset = offset, tint = tint, item = item }
		else
			asked[key] = nil
		end
	end
	asked[key] = order
	table.insert(baking, order)
	if not bakery then
		bakery = true
		task.spawn(bake)
	end
	return nil
end

local function takeBack(list: { Standing })
	for _, s in list do
		Wind.drop(s.part)
		local spare = free[s.key] or {}
		free[s.key] = spare
		if #spare < SPARE then
			s.part.Parent = nil
			table.insert(spare, s.part)
		else
			s.part:Destroy()
		end
	end
end

local function boxes(tree: Tree, on: boolean)
	for _, p in tree.model:GetChildren() do
		if p:IsA("BasePart") then
			p.Transparency = if on then 0 else 1
		end
	end
end

-- The painted map a piece of a tree wears.
local function coat(tree: Tree, piece: any): string?
	return if tree.snow > 0.35 and piece.skin and piece.snowy then piece.snowy else piece.skin
end

-- Everything a tree needs at a level, or nil while some of it is still being made.
local function pieces(tree: Tree, lod: number): { Standing }?
	local def, list = KINDS[tree.kind], parts(tree, lod)
	local ready = true
	for k, piece in list do
		if piece.only == "snow" and tree.snow <= 0 then
			continue
		end
		local skin = coat(tree, piece)
		if not original(tree, k, lod) or (skin and not Paint.skin(skin)) then
			ready = false
		end
	end
	if not ready then
		return nil
	end
	local out = {}
	local first = tree.model:FindFirstChildWhichIsA("BasePart") :: BasePart
	-- What casts no shadow as plain parts casts none as a mesh. Cliffs and drifts have no such parts and keep theirs.
	local casts = first == nil
	for _, p in tree.model:GetChildren() do
		casts = casts or p:IsA("BasePart") and p.CastShadow
	end
	for k, piece in list do
		if piece.only == "snow" and tree.snow <= 0 then
			continue
		end
		local like = if piece.like or piece.role then tree.model:FindFirstChild(piece.like or piece.role) or first else first
		local source = originals[`{tree.kind}{k}{lod}{tree.variant}`]
		local skin = coat(tree, piece)
		local key = `{tree.kind}{k}{lod}{tree.variant}{skin}`
		local part = free[key] and table.remove(free[key])
		if not part then
			part = source.part:Clone()
			if skin then
				wears[key] = skin
				Paint.dress(part, skin, source.tint)
			end
		end
		if piece.copy or piece.like or piece.role then
			part.Material, part.Color = like.Material, like.Color
		elseif piece.material then
			part.Material, part.Color = piece.material, like.Color
		end
		local grow = (def and def.grow or Vector3.one) * tree.scale
		part.Size = source.part.Size * grow
		local offset = CFrame.new(source.offset * grow)
		part.CFrame = tree.cf * offset
		part.Transparency = 1
		part.CastShadow = casts
		part.Parent = folder
		if (piece.flex or 0) > 0 then
			Wind.add(part, tree.cf, offset, piece.flex, (piece.rate or 1) / math.sqrt(tree.scale))
		end
		table.insert(out, { part = part, key = key, clear = piece.alpha })
	end
	return out
end

local function settle(f: any)
	for _, s in f.new do
		s.part.Transparency = s.clear or 0
	end
	if f.level < f.tree.last and trees[f.tree.model] and f.tree.level == f.level then
		boxes(f.tree, false)
	end
	takeBack(f.old)
end

local function show(tree: Tree, level: number): boolean
	local next: { Standing } = {}
	if level < tree.last then
		local made = pieces(tree, level)
		if not made then
			return false
		end
		next = made
	else
		boxes(tree, true)
	end
	-- The new one appears over the old, which leaves once it is hidden behind it. Far away, or
	-- in place of plain parts, nobody sees it change.
	local f = { tree = tree, new = next, old = tree.shown, level = level, t = 0 }
	counted(tree, -1)
	local plain = tree.item and tree.level == tree.last
	tree.level, tree.shown = level, next
	counted(tree, 1)
	if plain or tree.item and tree.d > SEEN then
		settle(f)
	else
		table.insert(fading, f)
	end
	return true
end

local function look(part: { [Model]: Tree })
	local q = Gfx.q
	local camera = workspace.CurrentCamera
	local eye = camera.CFrame.Position
	-- What matters is how large a thing looks: a narrow view brings far things close.
	local zoom = math.tan(math.rad(camera.FieldOfView) / 2) / math.tan(math.rad(35))
	local busy, due = {}, {}
	for _, f in fading do
		busy[f.tree] = true
	end
	for _, tree in part do
		local far = (tree.cf.Position - eye).Magnitude
		tree.d, tree.here = far * zoom / math.max(tree.scale, 0.4), far < BEYOND
		if tree.here and tree.item and not prepared[tree.shape] and (not coming or tree.d < (coming :: Tree).d) then
			coming = tree
		end
		local want = tree.last
		if q.meshes and not Shapes.failed and (tree.here or not tree.item) then
			want = if tree.item then Foliage.step(tree.d, tree.level, tree.item.reach, q.near, q.far) else Foliage.level(tree.d, tree.level, q.near, q.far)
		end
		if want ~= tree.level and not busy[tree] then
			tree.want = want
			table.insert(due, tree)
		end
	end
	if #due > 40 then
		table.sort(due, function(a, b)
			return a.d < b.d
		end)
	end
	local swaps = 0
	for _, tree in due do
		if swaps >= 30 then
			break
		elseif #fading >= 40 and (tree.d <= SEEN or not tree.item) then -- far changes do not fade and need not wait
			continue
		end
		-- Until that level is made, a lighter one stands in for the plain parts.
		local got = show(tree, tree.want)
		for lighter = tree.want + 1, if tree.item and tree.level == tree.last then tree.last - 1 else 0 do
			if got then
				break
			end
			got = show(tree, lighter)
		end
		swaps += if got then 1 else 0
	end
end

-- With nothing else to make, makes what the ride will need further down the road, a tree a time.
local function prepare()
	local tree = coming
	if not tree or #baking > 0 or not Gfx.q.meshes then
		return
	end
	prepared[tree.shape], coming = true, nil
	for lod = 0, tree.last - 1 do
		for k, piece in parts(tree, lod) do
			original(tree, k, lod)
			local skin = coat(tree, piece)
			if skin then
				Paint.skin(skin) -- asked for now, it is there when the tree is near
			end
		end
	end
end

local function clear()
	for _, f in fading do
		settle(f)
	end
	table.clear(fading)
	for _, tree in trees do
		if tree.level < tree.last then
			boxes(tree, true)
			takeBack(tree.shown)
			counted(tree, -1)
			tree.level, tree.shown = tree.last, {}
			counted(tree, 1)
		end
	end
end

-- Lets go of every mesh made for the models in `Alps`, and of the models.
local function forget()
	clear()
	for _, list in free do
		for _, p in list do
			p:Destroy()
		end
	end
	table.clear(free)
	for key, source in originals do
		if source.item then
			source.part:Destroy()
			originals[key] = nil
		end
	end
	table.clear(baking)
	table.clear(asked)
	table.clear(prepared)
	coming = nil
	Alps.rest()
end

-- On to another course, which needs none of what was made for the last one.
local place: string? = nil
function Foliage.load(id: string)
	if place and place ~= id then
		forget()
	end
	place = id
end

-- A map was painted again: what wears it changes over, and spares are made new when needed.
local function redress(name: string)
	local function each(list: { Standing })
		for _, s in list do
			if wears[s.key] == name then
				Paint.dress(s.part, name)
			end
		end
	end
	for _, tree in trees do
		each(tree.shown)
	end
	for _, f in fading do
		each(f.old)
	end
	for key, list in free do
		if wears[key] == name then
			for _, p in list do
				p:Destroy()
			end
			free[key] = nil
		end
	end
end

function Foliage.init()
	Peaks.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelineFoliage"
	folder.Parent = workspace
	for k = 1, ROUND do
		rounds[k] = {}
	end
	local count, turn = 0, 0
	local function arrived(model: Instance)
		local cf = model:GetAttribute("At")
		local item = if KINDS[model.Name] then nil else Alps.item(model.Name)
		if not (KINDS[model.Name] or item) or typeof(cf) ~= "CFrame" then
			return
		end
		local p = cf.Position
		local last, variants = if item then #item.reach else 2, if item then #item.variants else KINDS[model.Name].variants
		local variant = model:GetAttribute("Variant") or math.floor(math.abs(p.X * 7.3 + p.Z * 3.1)) % variants + 1
		local tree: Tree = {
			model = model :: Model, kind = model.Name, shape = `{model.Name}{variant}`, item = item, last = last, cf = cf, scale = model:GetAttribute("Scale") :: number, snow = model:GetAttribute("Snow") :: number,
			variant = variant,
			level = last, want = last, shown = {}, d = 0, here = false,
		}
		trees[tree.model] = tree
		count = count % ROUND + 1
		rounds[count][tree.model] = tree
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
			for _, part in rounds do
				part[model :: Model] = nil
			end
			for k = #fading, 1, -1 do
				if fading[k].tree == tree then
					takeBack(fading[k].old)
					table.remove(fading, k)
				end
			end
			takeBack(tree.shown)
			counted(tree, -1)
		end
	end)
	State.on("Graphics", function()
		if not Gfx.q.meshes then
			forget()
		end
	end)
	State.on("Repainted", redress)
	RunService.PreRender:Connect(function(dt)
		local now = os.clock()
		if now > nextLook then
			nextLook = now + 0.2 / ROUND
			turn = turn % ROUND + 1
			look(rounds[turn])
			prepare()
		end
		for k = #fading, 1, -1 do
			local f = fading[k]
			f.t += dt / FADE
			if f.t >= 1 then
				settle(f)
				table.remove(fading, k)
			else
				for _, s in f.new do
					s.part.Transparency = 1 - f.t * (1 - (s.clear or 0))
				end
				if f.level == f.tree.last then -- going back to parts, the mesh thins out over them
					for _, s in f.old do
						s.part.Transparency = f.t
					end
				end
			end
		end
	end)
end

return Foliage
