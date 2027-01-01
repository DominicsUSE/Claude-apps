--!nonstrict
-- Puts the cut pieces from `Tailor` on riders, on the menu's rider and on every board in sight.
--
-- The server only says what is worn, in one attribute. Each client builds the looks itself, so
-- they cost no network traffic, and it can show far riders with a tenth of the triangles.
-- Pieces of one garment that share a limb and a colour are joined into one mesh and cached:
-- eight riders in the same hoodie share one hoodie. Where Roblox does not allow meshes made in
-- the game, riders fall back to rounded parts and boards to the plain ones the server built.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Board = require(Shared.Board)
local Body = require(Shared.Body)
local Catalog = require(Shared.Catalog)
local Gfx = require(script.Parent.Gfx)
local Paint = require(script.Parent.Paint)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)
local Stock = require(script.Parent.Stock)
local Strand = require(script.Parent.Strand)
local Tailor = require(script.Parent.Tailor)

local Wardrobe = {}

local A = CFrame.Angles
local CACHE = 700 -- meshes kept before the least recently worn are thrown out

local dressed: { [Instance]: any } = {}
local cache: { [string]: any } = {}
local cached = 0
local clock = 0
local queue: { any } = {}
local working = false

---------------------------------------------------------------- pieces into parts

-- Joins the pieces of a garment that move and look the same.
local function group(pieces: { any }): { any }
	local out, index = {}, {}
	for _, p in pieces do
		local garment = p.garment or p.key:match("^[^/]+")
		local id = `{garment}|{p.limb}|{p.color:ToHex()}|{p.material.Name}|{p.name}|{p.alpha}|{p.shine}|{p.deck}|{p.id}|{p.map}|{if p.garment then p.skin else p.fine}`
		local g = index[id]
		if not g then
			g = { limb = p.limb, skin = p.skin, color = p.color, material = p.material, name = p.name, pivot = p.pivot, chain = p.chain, chains = p.chains, build = p.build, link = p.link, loose = p.loose, thick = p.thick, roof = p.roof, bag = p.bag, hood = p.hood, map = p.map, shut = p.shut, alpha = p.alpha, shine = p.shine, deck = p.deck, wheel = p.wheel, at = p.at, fine = true, coarse = true, pieces = {} }
			g.dye = p.dye -- what a stand-in for it is coloured, where the mesh has its colours in itself
			index[id] = g
			table.insert(out, g)
		end
		table.insert(g.pieces, p)
		g.fine, g.coarse = g.fine and p.fine == true, g.coarse and p.coarse == true
	end
	for _, g in out do
		local keys = {}
		for k, p in g.pieces do
			keys[k] = p.key
		end
		g.key = table.concat(keys, ",")
	end
	return out
end

local function prune()
	local list = {}
	for key, c in cache do
		table.insert(list, { key, c.used })
	end
	table.sort(list, function(a, b)
		return a[2] < b[2]
	end)
	for k = 1, #list // 3 do
		local c = cache[list[k][1]]
		if c.part then
			c.part:Destroy()
		end
		cache[list[k][1]] = nil
		cached -= 1
	end
end

-- One shape out of all the pieces of a group.
local function join(g: any, level: number): any
	local shape = Shapes.new()
	for _, p in g.pieces do
		if level > 0 and p.fine then
			continue
		end
		local one = p.make(level)
		local base = #shape.p
		for _, list in { "c", "j", "w" } do
			if one[list] then
				shape[list] = shape[list] or {}
				table.move(one[list], 1, #one[list], base + 1, shape[list])
			end
		end
		shape.rig = one.rig
		table.move(one.p, 1, #one.p, base + 1, shape.p)
		table.move(one.n, 1, #one.n, base + 1, shape.n)
		table.move(one.t, 1, #one.t, base + 1, shape.t)
		for _, v in one.f do
			table.insert(shape.f, v + base)
		end
	end
	return shape
end

-- The finished mesh for a group. Yields the first time anybody wears it. Cloth is one mesh that
-- bends; where Roblox will not bend it, `cuts` has it in pieces, one to a limb.
local function mesh(g: any, level: number): any
	local key = `{g.key}#{level}`
	local c = cache[key]
	if not c then
		local shape = join(g, level)
		c = { tris = #shape.f // 3 }
		if #shape.f == 0 then
			c.empty = true
		else
			local part, offset
			local hangs = (g.chain and not g.link or g.chains) and level == 0
			if hangs and not Shapes.stiff then
				if g.chains then
					shape.rig = Strand.bones(g.chains)
				else
					Strand.rig(shape, g.chain)
				end
				part, offset = Shapes.bake(shape, false, true)
				if not part then
					shape = join(g, level) -- the first try has moved it to its middle
				end
			end
			if hangs then
				shape.j = nil
			end
			if not part and not (g.skin and Shapes.stiff) then
				part, offset = Shapes.bake(shape, false, true)
			end
			if part then
				c.part, c.offset = part, offset
			elseif Shapes.failed or not g.skin then
				return nil -- not allowed, or out of room for now
			else
				c.cuts = {}
				for _, cut in Stock.cut(join(g, level)) do
					local piece, at = Shapes.bake(cut.shape, false, true)
					if not piece then
						return nil
					end
					table.insert(c.cuts, { limb = cut.limb, part = piece, offset = at })
				end
			end
		end
		if not cache[key] then
			cached += 1
		end
		cache[key] = c
	end
	c.used = clock
	return c
end

-- Single hairs are nothing but their map: without it they do not show, and it has to bring the colour.
local SHEER = "wisps"
local function cover(g: any, p: BasePart)
	Paint.dress(p, g.map, if g.map == SHEER then g.color elseif g.map == "stubble" then g.dye else nil)
	if g.map == SHEER and p:FindFirstChildWhichIsA("SurfaceAppearance") then
		p.Transparency = 0
	end
end

local function part(g: any, limb: BasePart, p: BasePart, at: CFrame, into: Instance, tint: any?): any
	p.Name = g.name or "Piece"
	p.Color, p.Material = g.color, g.material
	p.Transparency, p.Reflectance = g.alpha or 0, g.shine or 0
	p.CastShadow = not g.fine
	if tint then -- a ghost: one colour, one material, no shadow
		p.Color, p.Material, p.Transparency, p.Reflectance = tint[1], tint[2], tint[3], 0
		p.CastShadow = false
	end
	p.Anchored, p.Massless = false, true
	p.CanCollide, p.CanTouch, p.CanQuery = false, false, false
	p.CFrame = limb.CFrame * at
	local weld = Instance.new("Weld")
	weld.Part0, weld.Part1, weld.C0 = limb, p, at
	weld.Parent = p
	if g.map == SHEER then
		p.Transparency = 1
	end
	if g.map and not tint then
		cover(g, p) -- no map yet: it comes when it is painted
	end
	p.Parent = into
	return { part = p, weld = weld, at = at, g = g }
end

-- Plain stand-ins, for places where meshes may not be made: what a sculpted piece has on each limb.
local spans: { [string]: { any } } = {}
local function span(g: any, piece: any): { any }
	local got = spans[piece.key]
	if not got then
		got = {}
		spans[piece.key] = got
		local s = piece.make(1)
		if #s.p == 0 then
			return got
		end
		for _, cut in if s.j then Stock.cut(s) else { { limb = g.limb, shape = s } } do
			local mid, size = Shapes.centre(cut.shape)
			table.insert(got, { limb = cut.limb, at = mid, size = size, room = size.X * size.Y * size.Z })
		end
	end
	return got
end

-- A classic avatar in the colours of the clothes: limbs, shoes and bags are boxes, while heads, hair
-- and hats are round.
local function plain(d: any, groups: { any }, into: Instance, list: { any })
	local function add(g: any, limb: string, at: CFrame, size: Vector3, ball: boolean?)
		local p = Instance.new("Part")
		p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		p.Size = size
		if ball then
			local mesh_ = Instance.new("SpecialMesh")
			mesh_.MeshType = Enum.MeshType.Sphere
			mesh_.Parent = p
		end
		table.insert(list, part(g, d.limbs[limb], p, at, into, d.tint))
		if g.dye and not d.tint then
			p.Color = g.dye
		end
	end
	local cloth, most = {}, {}
	local function better(t: any, key: string, room: number, g: any, e: any)
		if not t[key] or t[key].room < room then
			t[key] = { room = room, g = g, e = e }
		end
	end
	for _, g in groups do
		for _, piece in g.pieces do
			if piece.block then
				add(g, g.limb, piece.block[1], piece.block[2])
			elseif piece.egg then
				add(g, g.limb, CFrame.new(piece.egg[1]), piece.egg[2], true)
			elseif piece.garment and not piece.fine then
				local list_ = span(g, piece)
				local top = false
				for _, e in list_ do
					top = top or e.limb == "UpperTorso" and e.size.Y > 0.7 -- a waistband only just reaches it
				end
				for _, e in list_ do
					if e.limb == "Head" then
						if e.size.Magnitude >= 0.12 then
							add(g, "Head", CFrame.new(e.at), e.size, true)
						end
					elseif g.skin then
						-- A top hangs over the hips but does not dress the legs, and any cloth goes over skin
						if not (top and e.limb:find("Leg")) then
							better(cloth, e.limb, e.room * (if piece.garment == "Skin" then 0.001 elseif top then 10 else 1), g, e)
						end
					else
						better(most, `{piece.garment}/{e.limb}`, e.room, g, e)
						if e.limb:find("Foot") and e.size.Y < 0.3 then
							better(most, `sole/{e.limb}`, e.size.X * e.size.Z, g, e)
						end
					end
				end
			end
		end
	end
	for limb, w in cloth do
		local size = Body.Limbs[limb][2]
		add(w.g, limb, CFrame.identity, if w.room < 0.01 then size else size * Vector3.new(1.15, 1, 1.15))
	end
	for _, w in most do
		local at, size = w.e.at, w.e.size
		local back = at.Z + size.Z / 2
		if w.e.limb == "UpperTorso" and back > 0.5 then -- a bag: what is behind the back, without its straps
			at, size = Vector3.new(at.X, at.Y, (0.38 + back) / 2), Vector3.new(size.X * 0.8, size.Y * 0.8, back - 0.38)
		elseif w.e.limb == "UpperTorso" and at.Z < 0 then
			continue -- a buckle or a print is no box on the chest
		end
		add(w.g, w.e.limb, CFrame.new(at), size)
	end
end

---------------------------------------------------------------- bones

local HIPS = Stock.rig.LowerTorso

-- Bends everything a rider wears the way their joints are turned. Call it after posing.
function Wardrobe.bend(d: any)
	if not d.bones or #d.bones == 0 then
		return
	end
	local half, still = d.half, d.still
	for joint, own in still do
		-- The joint's turn without the part that spins the limb about its own length
		local axis, turn = (own * joint.Transform):ToAxisAngle()
		local spin = 2 * math.atan2(axis.Y * math.sin(turn / 2), math.cos(turn / 2))
		d.calm[joint] = joint.Transform * CFrame.Angles(0, -spin, 0)
	end
	for joint in half do
		half[joint] = CFrame.identity:Lerp(d.calm[joint] or joint.Transform, 0.5)
	end
	for _, b in d.bones do
		b.bone.Transform = b.pre * (if b.still then d.calm[b.joint] elseif b.half then half[b.joint] else b.joint.Transform)
	end
end

-- Every bone in what a rider wears, with the joint it follows.
local function bones(d: any, list: { any })
	d.bones, d.half, d.still, d.calm = {}, {}, {}, {}
	for _, w in list do
		if not w.g.skin then
			continue
		end
		for _, b in w.part:GetDescendants() do
			local r = b:IsA("Bone") and Stock.rig[b.Name]
			if r and r.up then
				local joint = d.joints[r.joint]
				if r.still then
					d.still[joint], d.calm[joint] = r.pre, CFrame.identity
				elseif r.share < 1 then
					d.half[joint] = CFrame.identity
				end
				table.insert(d.bones, { bone = b, pre = r.pre, joint = joint, half = r.share < 1, still = r.still })
			end
		end
	end
	Wardrobe.bend(d)
end

---------------------------------------------------------------- dressing

local function alive(d: any): boolean
	return not d.gone and d.model.Parent ~= nil
end

local function tidy(list: { any }?)
	for _, w in list or {} do
		w.part:Destroy()
	end
end

-- Something that hangs from the head: finds or starts the chain that moves it. A band rides on a link.
local function hung(d: any, g: any, chain: { Vector3 }): any
	local id = `{chain[1]}`
	local h = d.hangs[id]
	if not h then
		h = { strand = Strand.new(chain, { loose = g.loose, thick = g.thick, roof = g.roof, bag = g.bag, hood = g.hood, build = g.build, curtain = g.chains ~= nil }), bones = {}, stiff = {}, bands = {} }
		d.hangs[id] = h
	end
	return h
end

-- Hair that is one with its lengths: each of its chains moves the bones that are its own. Where
-- meshes do not bend it stays as it is.
local function drape(d: any, w: any)
	local first, last = 1, nil
	for i, chain in w.g.chains do
		local h = nil
		for k = 1, #chain - 1 do
			local bone = w.part:FindFirstChild("Link" .. first + k - 1)
			if bone then
				h = h or hung(d, w.g, chain)
				table.insert(h.bones, { bone = bone, link = k, bind = CFrame.new(chain[k]) })
			end
		end
		first += #chain - 1
		-- The outermost two swing in front of the shoulders, each by itself. The rest is one sheet
		h = if i > 1 and i < #w.g.chains then h else nil
		if h and last then
			Strand.beside(last.strand, h.strand)
		end
		last = h
	end
end

local function hang(d: any, w: any)
	local g = w.g
	local h = hung(d, g, g.chain)
	local found = false
	for _, b in w.part:GetChildren() do
		if b:IsA("Bone") then
			table.insert(h.bones, { bone = b, link = tonumber(string.match(b.Name, "%d+")), bind = CFrame.new(g.chain[tonumber(string.match(b.Name, "%d+"))]) })
			found = true
		end
	end
	if g.link then
		table.insert(h.bands, w)
	elseif not found then
		table.insert(h.stiff, w)
	end
end

-- Builds a look at one level of detail, then swaps it in all at once.
local function build(d: any, level: number)
	local look = d.look
	local made, left, wrong = {}, 0, nil
	local since = os.clock()
	-- All pieces are asked for together. Each takes a few frames, and one after the other a rider
	-- stood on the grid in plain boxes.
	for k, g in d.groups do
		if (level > 0 and g.fine) or (level == 0 and g.coarse) then
			continue
		end
		made[k] = false
		if not Shapes.failed then
			left += 1
			task.spawn(function()
				local ok, c = pcall(mesh, g, level)
				if ok then
					made[k] = c or false
				else
					wrong = c
				end
				left -= 1
			end)
		end
		if os.clock() - since > 0.004 then
			task.wait()
			since = os.clock()
		end
		if not alive(d) or d.look ~= look then
			return
		end
	end
	while left > 0 do
		task.wait()
	end
	if wrong then
		error(wrong, 0)
	end
	if not alive(d) or d.look ~= look then
		return
	end
	if d.board and Shapes.failed then
		d.level = level -- the server's own board stays
		return
	end
	local list = {}
	for _, limb in d.limbs do
		if not limb:IsDescendantOf(d.model) then
			return -- streamed out while we worked
		end
	end
	local without, short = {}, false -- groups that got no mesh
	for k, g in d.groups do
		local c = made[k]
		if c == nil or (c and c.empty) then
			continue
		end
		short = short or not c
		if c and c.cuts then
			for _, cut in c.cuts do
				table.insert(list, part(g, d.limbs[cut.limb], cut.part:Clone(), CFrame.new(cut.offset), d.model, d.tint))
			end
		elseif c and g.skin then
			local at = CFrame.new(HIPS.at - Body.Limbs.LowerTorso[1]) * (HIPS.bind - c.offset):Inverse()
			table.insert(list, part(g, d.limbs.LowerTorso, c.part:Clone(), at, d.model, d.tint))
		elseif c then
			local p = c.part:Clone()
			local at = CFrame.new((c.offset + (g.at or Vector3.zero)) * d.scale)
			if d.scale ~= 1 then
				p.Size *= d.scale
			end
			table.insert(list, part(g, d.limbs[g.limb], p, at, d.model, d.tint))
		elseif not d.board then
			table.insert(without, g)
		end
	end
	plain(d, without, d.model, list)
	tidy(d.shown)
	d.shown, d.level = list, level
	d.tries = if short then (d.tries or 0) + 1 else 0
	d.again = if short and d.tries < 5 and not Shapes.failed then clock + 10 else nil -- there may be room for them then
	d.named, d.hangs = {}, {}
	d.wheels, d.deck = {}, {}
	for _, w in list do
		if w.g.chains then
			drape(d, w)
		elseif w.g.chain then
			hang(d, w)
		elseif w.g.name then
			table.insert(d.named, w)
		elseif w.g.wheel then
			w.hub = CFrame.new(w.g.at * d.scale)
			table.insert(d.wheels, w)
		elseif w.g.deck then
			table.insert(d.deck, w)
		end
	end
	if not d.board then
		bones(d, list)
	end
	d.mouth = nil
	for _, p in d.hide do
		p.Transparency = 1
	end
	if d.ready then
		d.ready(d)
	end
end

local function work()
	if working then
		return
	end
	working = true
	task.spawn(function()
		while #queue > 0 do
			-- Nearest first; the menu's rider before anyone.
			local best = 1
			for k, job in queue do
				if job.d.rank < queue[best].d.rank then
					best = k
				end
			end
			local job = table.remove(queue, best)
			job.d.queued, job.d.making = nil, job.level
			if alive(job.d) then
				local ok, err = pcall(build, job.d, job.level)
				if not ok then
					warn("Slopeline: could not dress a rider:", err)
				end
			end
			job.d.making = nil
		end
		if cached > CACHE then
			prune()
		end
		working = false
	end)
end

local function ask(d: any, level: number)
	if d.queued == level and not d.stale then
		return
	end
	d.stale = false
	for k, job in queue do
		if job.d == d then
			table.remove(queue, k)
			break
		end
	end
	d.queued = level
	table.insert(queue, { d = d, level = level })
	work()
end

-- Dresses a model that has our skeleton. `look` is a string from Catalog.pack.
function Wardrobe.wear(model: Model, look: string, opts: any?): any
	local d = dressed[model]
	if d and d.look == look then
		return d
	end
	if not d then
		local limbs, hide, joints = {}, {}, {}
		for _, j in Body.Joints do
			local p = model:FindFirstChild(j[3])
			joints[j[1]] = p and p:FindFirstChild(j[1])
			if not joints[j[1]] then
				return nil
			end
		end
		for name in Body.Limbs do
			local p = model:FindFirstChild(name)
			if not p then
				return nil
			end
			limbs[name] = p
			if name ~= "HumanoidRootPart" then
				table.insert(hide, p)
			end
		end
		d = { model = model, limbs = limbs, joints = joints, hide = hide, scale = 1, rank = 1e6, centre = limbs.HumanoidRootPart, blink = 2, mood = "easy", lid = 0, brow = 0 }
		for k, v in opts or {} do
			d[k] = v
		end
		dressed[model] = d
	end
	d.look = look
	local equipped, dyes = Catalog.unpack(look)
	d.groups = group(Tailor.rider(equipped, dyes))
	d.stale = true
	ask(d, d.level or d.fixed or 1)
	return d
end

-- The same for a board, which hides the plain one it was built as.
function Wardrobe.board(model: Model, opts: any?): any
	local root = model:FindFirstChild("Root") :: BasePart?
	local look = model:GetAttribute("Look")
	if not root or not look or dressed[model] then
		return dressed[model]
	end
	local d = { model = model, board = true, limbs = { Root = root }, hide = {}, scale = root.Size.X, rank = 1e6, centre = root, look = look }
	for k, v in opts or {} do
		d[k] = v
	end
	for _, p in model:GetChildren() do
		if p:IsA("BasePart") and p ~= root then
			table.insert(d.hide, p)
		end
	end
	d.groups = group(Tailor.board((Catalog.unpack(look))))
	dressed[model] = d
	d.stale = true
	ask(d, d.fixed or 1)
	return d
end

function Wardrobe.of(model: Instance?): any
	return if model then dressed[model] else nil
end

function Wardrobe.drop(model: Instance)
	local d = dressed[model]
	if d then
		d.gone = true
		dressed[model] = nil
		-- Roblox may bring the very same model back: it leaves as the server made it.
		tidy(d.shown)
		d.shown = nil
		for _, p in d.hide do
			p.Transparency = 0
		end
	end
end

---------------------------------------------------------------- moving parts

-- lid: how far shut, from 0 to 1.
local MOODS = {
	easy = { lid = 0.06, brow = 0, tilt = 0, mouth = "MouthEasy" },
	set = { lid = 0.24, brow = -0.024, tilt = -0.2, mouth = "MouthSet" },
	strain = { lid = 0.34, brow = 0.02, tilt = 0.18, mouth = "MouthOpen" },
	joy = { lid = 0.14, brow = 0.03, tilt = 0.06, mouth = "MouthOpen" },
}

-- Tails and braids, one frame on.
local function sway(d: any, dt: number, t: number)
	local head = d.limbs.Head.CFrame
	for _, h in d.hangs do
		Strand.step(h.strand, d.limbs, dt, t, workspace.GlobalWind * 0.35)
		local links = Strand.links(h.strand, head)
		for _, b in h.bones do
			b.bone.Transform = b.bind:Inverse() * links[b.link] * b.bind
		end
		if #h.stiff > 0 then
			local whole = Strand.whole(h.strand, head)
			for _, w in h.stiff do
				w.weld.C0 = whole * w.at
			end
			for _, w in h.bands do
				w.weld.C0 = whole * w.at
			end
		else
			for _, w in h.bands do
				w.weld.C0 = links[w.g.link] * w.at
			end
		end
	end
end

-- Eyes, brows, mouth and hair that hangs.
function Wardrobe.face(d: any, mood: string, dt: number, t: number)
	if not d.named then
		return
	end
	local want = MOODS[mood] or MOODS.easy
	local mouth = if d.level == 0 then want.mouth else "MouthEasy" -- the only one made for a distance
	if d.mouth ~= mouth then
		d.mouth = mouth
		for _, w in d.named do
			if string.sub(w.part.Name, 1, 5) == "Mouth" then
				w.part.Transparency = if w.part.Name == mouth then 0 else 1
			end
		end
	end
	if d.level ~= 0 then
		return
	end
	sway(d, dt, t)
	local rate = 1 - math.exp(-9 * dt)
	d.lid += (want.lid - d.lid) * rate
	d.brow += (want.brow - d.brow) * rate
	d.tilt = (d.tilt or 0) + (want.tilt - (d.tilt or 0)) * rate
	d.blink -= dt
	if d.blink < 0 then
		d.blink = 1.8 + math.random() * 3.6
	end
	local shut = math.clamp(1 - math.abs(d.blink - 0.08) / 0.08, 0, 1)
	for _, w in d.named do
		local name, pivot = w.part.Name, w.g.pivot
		if name == "LidLeft" or name == "LidRight" then
			w.weld.C0 = CFrame.new(pivot) * A(w.g.shut * (d.lid + (1 - d.lid) * shut), 0, 0) * CFrame.new(-pivot) * w.at
		elseif name == "BrowLeft" or name == "BrowRight" then
			local side = if name == "BrowLeft" then 1 else -1
			w.weld.C0 = CFrame.new(pivot + Vector3.new(0, d.brow, 0)) * A(0, 0, side * d.tilt) * CFrame.new(-pivot) * w.at
		end
	end
end

-- Wheels turned by `spin`, and the deck leaning on its trucks by `tilt`.
function Wardrobe.roll(d: any, spin: number, tilt: number)
	if not d.shown then
		return
	end
	for _, w in d.wheels do
		w.weld.C0 = w.hub * A(-spin, 0, 0) * w.hub:Inverse() * w.at
	end
	if math.abs(tilt - (d.lean or 0)) > 0.002 then
		d.lean = tilt
		local h = CFrame.new(0, Board.Pivot * d.scale, 0)
		local cf = h * A(0, 0, tilt) * h:Inverse()
		for _, w in d.deck do
			w.weld.C0 = cf * w.at
		end
	end
end

---------------------------------------------------------------- who is in sight

local wait_ = 0
local function look(dt: number)
	clock += dt
	wait_ -= dt
	if wait_ > 0 then
		return
	end
	wait_ = 0.25
	local camera = workspace.CurrentCamera
	local eye = camera.CFrame.Position
	local zoom = math.tan(math.rad(camera.FieldOfView) / 2) / math.tan(math.rad(35))
	local near = 26 + Gfx.q.near * 0.5
	-- A rider who streamed out and in again need not be announced by CharacterAdded.
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local worn = character and character.Parent and character:GetAttribute("Wear")
		local d = character and dressed[character]
		if worn and (not d or d.look ~= worn) then
			Wardrobe.wear(character, worn, { first = player == Players.LocalPlayer })
		end
	end
	for model, d in dressed do
		if not model.Parent then
			if not d.keep then
				Wardrobe.drop(model)
			end
			continue
		end
		local far = (d.centre.Position - eye).Magnitude * zoom
		d.rank = if d.first then 0 else far
		local level = d.fixed or (if far < near * (if d.level == 0 then 1.12 else 1) then 0 else 1)
		if d.again and clock > d.again or level ~= d.level and level ~= d.queued and level ~= d.making then
			d.again = nil
			ask(d, level)
		end
	end
end

local function follow(player: Player)
	local function onCharacter(character: Model)
		local function dress()
			local worn = character:GetAttribute("Wear")
			if not worn or not character.Parent then
				return
			end
			for name in Body.Limbs do
				if not character:WaitForChild(name, 10) then
					return
				end
			end
			if character.Parent and character:GetAttribute("Wear") == worn then
				Wardrobe.wear(character, worn, { first = player == Players.LocalPlayer })
			end
		end
		character:GetAttributeChangedSignal("Wear"):Connect(dress)
		dress()
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

function Wardrobe.init()
	local function lay(name: string)
		for _, d in dressed do
			for _, w in d.shown or {} do
				if w.g.map == name and not d.tint then
					cover(w.g, w.part)
				end
			end
		end
	end
	State.on("Painted", lay)
	State.on("Repainted", lay)
	for _, player in Players:GetPlayers() do
		follow(player)
	end
	Players.PlayerAdded:Connect(follow)
	local function onBoard(model: Instance)
		if model:IsDescendantOf(workspace) and model:WaitForChild("Root", 10) then
			Wardrobe.board(model :: Model)
		end
	end
	for _, model in CollectionService:GetTagged("Board") do
		task.spawn(onBoard, model)
	end
	CollectionService:GetInstanceAddedSignal("Board"):Connect(onBoard)
	CollectionService:GetInstanceRemovedSignal("Board"):Connect(Wardrobe.drop)
	RunService.Heartbeat:Connect(look)
end

return Wardrobe
