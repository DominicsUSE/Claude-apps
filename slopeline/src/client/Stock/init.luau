--!nonstrict
--!optimize 2
-- The sculpted things riders wear. Each module under `Stock` is one item: heads, hair, clothes,
-- shoes and gear, modelled in art/ and packed small. This unpacks them and hands out pieces.
--
-- Everything was cut on one body in one relaxed pose. What sits on a single limb (a shoe, a
-- helmet) comes in that limb's space. Cloth and skin come in the pose they were cut in, with a
-- weight per bone for every point: the usual limbs, and one helper half way round each joint,
-- which keeps an elbow round however far it bends.

local EncodingService = game:GetService("EncodingService")
local HttpService = game:GetService("HttpService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Body = require(Shared.Body)
local Fits = require(script.Fits) :: any
local Frames = require(script.Frames)
local Shapes = require(script.Parent.Shapes)
local Slim = require(script.Slim) :: any
local Ears = require(script.Ears) :: any

local Stock = {}

local V = Vector3.new
local readu8 = buffer.readu8

export type Chunk = { frame: string?, at: number, points: number, faces: number, tones: number, skin: number, uv: { number }? }

-- Every bone by name, and in the order items count them. `bind`: where it stood when the clothes
-- were cut. `pre`: takes that to where it is on a body at rest. `share`: how much of its joint's
-- turn it takes. `still`: it swings with its limb and does not spin.
local rig: { any } = {}
for k, f in Frames.list do
	local bind = f.turn + f.from
	rig[k] = { index = k, name = f.name, joint = f.joint, up = f.up, share = f.share, still = f.still, at = f.at, bind = bind, turn = f.turn, back = f.turn:Inverse(), from = f.from }
	rig[f.name] = rig[k]
end
for _, r in Frames.list do
	local own = rig[r.name]
	local up = own.up and rig[own.up]
	own.parent = up and up.index
	own.pre = if up then own.bind:ToObjectSpace(up.bind) * CFrame.new(own.at - up.at) else CFrame.identity
end
for _, build in Frames.builds :: any do
	build.data = EncodingService:Base64Decode(buffer.fromstring(build.data))
end
Stock.rig = rig

local open: { [string]: any } = {}

local function chunkSize(c: any): number
	return c[2] * (8 + c[4] + c[5] * 2 + (if c[6] then 4 else 0)) + c[3] * 6
end

-- An item, unpacked. Kept: a dozen riders share a few items.
function Stock.item(name: string): any?
	local got = open[name]
	if got ~= nil then
		return got or nil
	end
	local module = script:FindFirstChild(name)
	if not module then
		warn(`Slopeline: nothing called {name} in stock`)
		open[name] = false
		return nil
	end
	local data = EncodingService:DecompressBuffer(EncodingService:Base64Decode(buffer.fromstring(require(module) :: any)), Enum.CompressionAlgorithm.Zstd)
	local head = buffer.readu32(data, 0)
	local item = HttpService:JSONDecode(buffer.readstring(data, 4, head))
	local at = 4 + head
	for _, part in item.parts do
		for _, level in part.lod do
			for k, c in level do
				level[k] = { frame = if c[1] < 0 then nil else rig[c[1] + 1].name, at = at, points = c[2], faces = c[3], tones = c[4], skin = c[5], uv = if c[6] then { c[6], c[7], c[8] } else nil }
				at += chunkSize(c)
			end
		end
	end
	assert(at == buffer.len(data), name)
	item.data = data
	open[name] = item
	return item
end

---------------------------------------------------------------- builds

-- How far a body type moves the cloth and skin around a point of the cutting pose.
local function push(build: any, p: Vector3): Vector3
	local n = build.size
	local q = (p - build.from) / build.cell
	local x, y, z = math.clamp(q.X, 0, n[1] - 1.001), math.clamp(q.Y, 0, n[2] - 1.001), math.clamp(q.Z, 0, n[3] - 1.001)
	local i, j, k = x // 1, y // 1, z // 1
	x, y, z = x - i, y - j, z - k
	local data, ny, nz = build.data, n[2], n[3]
	local function at(a: number, b: number, c: number): Vector3
		local o = ((a * ny + b) * nz + c) * 3
		return V(buffer.readi8(data, o), buffer.readi8(data, o + 1), buffer.readi8(data, o + 2))
	end
	local low = at(i, j, k):Lerp(at(i, j, k + 1), z):Lerp(at(i, j + 1, k):Lerp(at(i, j + 1, k + 1), z), y)
	local high = at(i + 1, j, k):Lerp(at(i + 1, j, k + 1), z):Lerp(at(i + 1, j + 1, k):Lerp(at(i + 1, j + 1, k + 1), z), y)
	return low:Lerp(high, x) * build.unit
end

---------------------------------------------------------------- one thing worn over another

export type Fit = {
	pads: { string }?, -- joints with a pad strapped over this
	bag: string?, -- a bag worn over this
	boots: boolean?, -- these go under long trousers
	bare: { string }?, -- joints where this pad sits on skin and not on cloth
}

-- Loose cloth under a strapped-on pad is pulled in against the limb. For each joint: how wide it
-- may be there, where the middle of the limb runs, and how far along the limb the pad reaches.
local PADS = {
	Knee = { wide = 0.285, mid = 0.055, up = 0.15, down = 0.5, reach = 0.33 },
	Elbow = { wide = 0.225, mid = -0.05, up = -0.2, down = -0.2, reach = 0.2 },
}
local FADE = 0.24

local function strapped(which: { string }, p: Vector3): Vector3
	local side = if p.X < 0 then "Left" else "Right"
	for _, joint in which do
		local pad, on = PADS[joint], rig[side .. joint .. ".1"]
		local q = on.turn:Inverse() * (p - on.from)
		local far = math.abs(q.Y)
		if far > pad.reach + FADE then
			continue
		end
		local z = q.Z - pad.mid - far * (if q.Y > 0 then pad.up else pad.down)
		local r = math.sqrt(q.X * q.X + z * z)
		if r > pad.wide and r < 0.75 then
			-- Less toward the crotch, where one side's cloth meets the other's
			local loose = math.clamp(math.max((far - pad.reach) / FADE, (0.2 - math.abs(p.X)) / 0.14), 0, 1)
			local k = (pad.wide + (r - pad.wide) * (0.06 + 0.94 * loose * loose * (3 - 2 * loose))) / r
			return on.turn * V(q.X * k, q.Y, q.Z + z * (k - 1)) + on.from
		end
	end
	return p
end

-- Pads are cut to go over cloth. On a bare leg or arm they close up by as much as that is thick.
local function snug(which: { string }, p: Vector3): Vector3
	local side = if p.X < 0 then "Left" else "Right"
	for _, joint in which do
		local pad, on = PADS[joint], rig[side .. joint .. ".1"]
		local q = on.turn:Inverse() * (p - on.from)
		if math.abs(q.Y) < 0.6 then
			local z = q.Z - pad.mid - math.abs(q.Y) * (if q.Y > 0 then pad.up else pad.down)
			local r = math.max(math.sqrt(q.X * q.X + z * z), 0.05)
			local k = -0.07 * math.clamp((0.2 - q.Y) / 0.2, 0, 1) / r
			return on.turn * V(q.X * (1 + k), q.Y, q.Z + z * k) + on.from
		end
	end
	return p
end

-- Cloth under a bag and its straps goes no further out than they do. The points under each bag
-- are sorted into cells, so that a point of cloth only looks at those beside it.
local CELL, BESIDE = 0.2, 0.2
local sorted: { [string]: any } = {}

local function cell(x: number, y: number, z: number): number
	return (x + 32) * 4096 + (y + 32) * 64 + z + 32
end

local function under(bag: string): { [number]: { any } }
	if sorted[bag] then
		return sorted[bag]
	end
	local by, list = {}, Fits[bag]
	for k = 1, #list, 7 do
		local at, out = V(list[k], list[k + 1], list[k + 2]), V(list[k + 3], list[k + 4], list[k + 5])
		local spot = { at = at, out = out, room = list[k + 6] - 0.012 }
		local a, b = at - out * 0.06, at + out * 0.36
		local low, high = (a:Min(b) - Vector3.one * BESIDE) / CELL, (a:Max(b) + Vector3.one * BESIDE) / CELL
		for x = math.floor(low.X), math.floor(high.X) do
			for y = math.floor(low.Y), math.floor(high.Y) do
				for z = math.floor(low.Z), math.floor(high.Z) do
					local id = cell(x, y, z)
					by[id] = by[id] or {}
					table.insert(by[id], spot)
				end
			end
		end
	end
	sorted[bag] = by
	return by
end

local function pressed(by: { [number]: { any } }, p: Vector3): Vector3
	local list = by[cell(math.floor(p.X / CELL), math.floor(p.Y / CELL), math.floor(p.Z / CELL))]
	if not list then
		return p
	end
	local best, spot, high = BESIDE * BESIDE, nil :: any, 0
	for _, s in list do
		local d = p - s.at
		local h = d:Dot(s.out)
		local far = math.max(d:Dot(d) - h * h, 0)
		if far < best and h > -0.1 and h < 0.4 then
			best, spot, high = far, s, h
		end
	end
	if not spot or high <= spot.room then
		return p
	end
	-- A collar and a hood lie over the straps
	local round = math.sqrt(p.X * p.X + (p.Z + 0.05) ^ 2)
	local open = math.clamp(math.max((4.72 - p.Y) / 0.12, (round - 0.44) / 0.12), 0, 1)
	return p - spot.out * ((high - spot.room) * open * math.clamp((BESIDE - math.sqrt(best)) / 0.11, 0, 1))
end

-- The part of a shoe above the ankle goes narrow enough for a trouser leg.
local ANKLE = 0.08
local function booted(p: Vector3): Vector3
	local k = 1 - 0.34 * math.clamp((p.Y - 0.28) / 0.2, 0, 1)
	return V(p.X * k, p.Y, ANKLE + (p.Z - ANKLE) * k)
end

-- Hair is cut on the largest of the heads. The others are slimmer at the nape, and hair moves in to
-- meet them. Slim has how far, by angle round the skull and up it. art/hair.py: slimmed
-- What hair tied at the nape stays below: just under the edge of a hat, and a brim that points back
local ROOF = { V(0, 5.54, 0) - Body.Limbs.Head[1], V(0, 1, 0.43).Unit }
local CORE = V(Slim.core[1], Slim.core[2], Slim.core[3])
local function slimmer(face: string, p: Vector3): Vector3
	local grid, wide = Slim[face], Slim.wide
	local d = p - CORE
	local x = math.clamp((math.deg(math.atan2(d.X, -d.Z)) + 180) / 15, 0, Slim.round - 1.001)
	local y = math.clamp((math.deg(math.asin(math.clamp(d.Y / math.max(d.Magnitude, 1e-6), -1, 1))) - Slim.low) / 10, 0, wide - 1.001)
	local i, j = math.floor(x), math.floor(y)
	local at, u, v = i * wide + j + 1, x - i, y - j
	local far = (grid[at] * (1 - v) + grid[at + 1] * v) * (1 - u) + (grid[at + wide] * (1 - v) + grid[at + wide + 1] * v) * u
	local way = V(d.X, d.Y * 0.25, d.Z)
	-- What hangs down past the neck lies on the shoulders, and those are the same for every face
	return if way.Magnitude > 1e-6 then way.Unit * (far / 1000 * math.clamp((d.Y + 0.95) / 0.35, 0, 1)) else Vector3.zero
end

-- An ear under long hair is laid into the head, or its rim would come through the hair on those faces that
-- have it stand off, and on all of them when the hair swings. x: where the skin is under it, by height and depth, as art/hair.py found it.
local function laid(face: string, p: Vector3): Vector3
	local e, x = Ears[face], math.abs(p.X)
	if not e or x < 0.25 then
		return p
	end
	local off = math.max(e[1] - p.Y, p.Y - e[2], e[3] - p.Z, p.Z - e[4], 0)
	local y, z, k = p.Y - Ears.at[1], p.Z - Ears.at[2], e[5]
	local skin = k[1] + k[2] * y + k[3] * z + k[4] * y * y + k[5] * y * z + k[6] * z * z - 0.018
	if off > 0.05 or x <= skin then
		return p
	end
	return V(math.sign(p.X) * (skin + (x - skin) * (0.06 + 0.94 * off / 0.05)), p.Y, p.Z)
end

-- Clipped hair is thinner than heads differ. It follows them all over, straight out from the middle of
-- the skull: art/hair.py: neared
local function nearer(face: string, p: Vector3): Vector3
	local t = Slim.near
	local grid, wide = t[face], t.wide
	local d = p - CORE
	local x = math.clamp((math.deg(math.atan2(d.X, -d.Z)) + 180) / 10, 0, t.round - 1.001)
	local y = math.clamp((math.deg(math.asin(math.clamp(d.Y / math.max(d.Magnitude, 1e-6), -1, 1))) - t.low) / 10, 0, wide - 1.001)
	local i, j = math.floor(x), math.floor(y)
	local at, u, v = i * wide + j + 1, x - i, y - j
	local far = (grid[at] * (1 - v) + grid[at + 1] * v) * (1 - u) + (grid[at + wide] * (1 - v) + grid[at + wide + 1] * v) * u
	return if d.Magnitude > 1e-6 then d.Unit * (far / 1000) else Vector3.zero
end

-- And skin shows between it. Of the three shades such a point has, the first is its light and the second
-- says how much of the skin the hair hides there.
local function thin(s: any, skin: Color3, hair: Color3)
	for k, c in s.c do
		local full = math.min(c // 256 % 256 / 200, 1)
		local mix, light = skin:Lerp(hair, full), c // 65536
		-- PaintHair's `stubble` is thin in its first third and even below that
		s.t[k] = Vector2.new(s.t[k].X, if full < 0.72 then 0.01 + 0.33 * full / 0.72 else 0.37 + 0.61 * math.clamp(s.t[k].Y, 0, 1))
		s.c[k] = math.min(math.round(mix.R * light), 200) * 65536 + math.min(math.round(mix.G * light), 200) * 256 + math.min(math.round(mix.B * light), 200)
	end
end

---------------------------------------------------------------- shapes

local TRUNK = { LowerTorso = true, UpperTorso = true, ["Waist.1"] = true, ["LeftShoulder.1"] = true, ["RightShoulder.1"] = true }

-- One chunk as a shape: in the space of its limb, or in the cutting pose with bones to it.
local function shape(item: any, c: Chunk, build: any?, fit: Fit?, slim: string?, flat: string?, near: boolean?, sheer: boolean?): any
	local data, at, n = item.data, c.at, c.points
	local s = Shapes.new()
	local p, nn, tones = s.p, s.n, table.create(n)
	local on = c.frame and rig[c.frame]
	local home = if on then Body.Limbs[c.frame :: string][1] else V(0, 0, 0)
	local x, y, z, a, b = 0, 0, 0, 0, 0
	local t, t2, t3 = 0, 0, 0
	local normals, tone = at + n * 6, at + n * 8
	for k = 0, n - 1 do
		local d = readu8(data, at + k) + readu8(data, at + n * 3 + k) * 256
		x += if d % 2 == 0 then d / 2 else -(d + 1) / 2
		d = readu8(data, at + n + k) + readu8(data, at + n * 4 + k) * 256
		y += if d % 2 == 0 then d / 2 else -(d + 1) / 2
		d = readu8(data, at + n * 2 + k) + readu8(data, at + n * 5 + k) * 256
		z += if d % 2 == 0 then d / 2 else -(d + 1) / 2
		t = (t + readu8(data, tone + k)) % 256
		if c.tones == 1 then
			t2, t3 = t, t
		else
			t2, t3 = (t2 + readu8(data, tone + n + k)) % 256, (t3 + readu8(data, tone + n * 2 + k)) % 256
		end
		local at_ = V(x, y, z) / Frames.unit
		if build then
			at_ += if on then on.back * push(build, on.turn * (at_ - on.at) + on.from) else push(build, at_)
		end
		if fit and fit.boots and c.frame and string.find(c.frame, "Foot") then
			local ankle = V((on :: any).at.X, 0, 0)
			at_ = booted(at_ - ankle) + ankle
		end
		if slim then
			at_ += if near then nearer(slim, at_) elseif sheer then slimmer(slim, at_):Lerp(nearer(slim, at_), math.min(t2 / 200, 1)) else slimmer(slim, at_)
		elseif flat then
			at_ = laid(flat, at_)
		end
		p[k + 1] = at_ - home
		a, b = (a + readu8(data, normals + k)) % 256, (b + readu8(data, normals + n + k)) % 256
		local u, v = (a - 127) / 127, (b - 127) / 127
		local w = 1 - math.abs(u) - math.abs(v)
		if w < 0 then
			u, v = (1 - math.abs(v)) * (if u >= 0 then 1 else -1), (1 - math.abs(u)) * (if v >= 0 then 1 else -1)
		end
		nn[k + 1] = V(u, v, w).Unit
		-- Hairs at an edge go from the hair onto the skin: the second of their shades says how far
		tones[k + 1] = if sheer then t * 0x10101 else t * 65536 + t2 * 256 + t3
	end
	s.c = tones
	local skin = tone + n * c.tones
	if c.skin > 0 then
		local many = c.skin
		local which, much = table.create(n), table.create(n)
		local i, w = table.create(many, 0), table.create(many, 0)
		for k = 0, n - 1 do
			local bones, weights = {}, {}
			for q = 1, many do
				i[q] = (i[q] + readu8(data, skin + (q - 1) * n + k)) % 256
				w[q] = (w[q] + readu8(data, skin + (many + q - 1) * n + k)) % 256
				if w[q] > 0 then
					table.insert(bones, i[q] + 1)
					table.insert(weights, w[q] / 255)
				end
			end
			which[k + 1], much[k + 1] = bones, weights
		end
		s.j, s.w, s.rig = which, much, rig
		if fit and not on then
			local bag = if fit.bag then under(fit.bag) else nil
			for k, at_ in p do
				if fit.pads then
					at_ = strapped(fit.pads, at_)
				end
				if fit.bare then
					at_ = snug(fit.bare, at_)
				end
				if bag then
					local trunk = 0
					for q, i_ in which[k] do
						trunk += if TRUNK[rig[i_].name] then much[k][q] else 0
					end
					if trunk > 0.45 then
						at_ = pressed(bag, at_)
					end
				end
				p[k] = at_
			end
		end
	end
	local f, faces = s.f, skin + n * c.skin * 2
	if c.uv then
		local u0, v0, unit = c.uv[1], c.uv[2], c.uv[3]
		local u, v = 0, 0
		for k = 0, n - 1 do
			local d = readu8(data, faces + k) + readu8(data, faces + n * 2 + k) * 256
			u += if d % 2 == 0 then d / 2 else -(d + 1) / 2
			d = readu8(data, faces + n + k) + readu8(data, faces + n * 3 + k) * 256
			v += if d % 2 == 0 then d / 2 else -(d + 1) / 2
			s.t[k + 1] = Vector2.new(u0 + u * unit, v0 + v * unit)
		end
		faces += n * 4
	end
	local top, m = 0, c.faces * 3
	for k = 0, m - 1 do
		local d = readu8(data, faces + k) + readu8(data, faces + m + k) * 256
		f[k + 1] = top - d + 1
		if d == 0 then
			top += 1
		end
	end
	return s
end

-- The same shape cut up by limb, each piece in its limb's space at rest: for when Roblox will not
-- bend a mesh for us. Pieces share a row of faces, which hides most of the cut.
function Stock.cut(s: any): { { limb: string, shape: any } }
	local limb: { number } = {}
	for k, bones in s.j do
		local sum, best, top = {}, 0, bones[1]
		for q, i in bones do
			local r = rig[i]
			local whole = if r.share < 1 then i else r.index
			sum[whole] = (sum[whole] or 0) + s.w[k][q]
			if sum[whole] > best then
				best, top = sum[whole], whole
			end
		end
		local r = rig[top]
		if r.share < 1 then -- a helper: give it to the limb that hangs from the joint
			for _, x in rig do
				if x.joint == r.joint and x.share == 1 then
					top = x.index
					break
				end
			end
		end
		limb[k] = top
	end
	local out: { [number]: any } = {}
	local f = s.f
	for k = 1, #f, 3 do
		local a, b, c = f[k], f[k + 1], f[k + 2]
		for _, on in { limb[a], if limb[b] ~= limb[a] then limb[b] else 0, if limb[c] ~= limb[a] and limb[c] ~= limb[b] then limb[c] else 0 } do
			if on == 0 then
				continue
			end
			local r = rig[on]
			local piece = out[on]
			if not piece then
				piece = { limb = r.name, shape = Shapes.new(), seen = {} }
				piece.shape.c = {}
				out[on] = piece
			end
			local own, home = piece.shape, Body.Limbs[r.name][1]
			for _, i in { a, b, c } do
				local id = piece.seen[i]
				if not id then
					id = #own.p + 1
					piece.seen[i] = id
					own.p[id] = r.back * (s.p[i] - r.from) + r.at - home
					own.n[id] = r.back * s.n[i]
					own.c[id] = s.c[i]
				end
				table.insert(own.f, id)
			end
		end
	end
	local list = {}
	for _, piece in out do
		table.insert(list, piece)
	end
	return list
end

export type Take = {
	dyes: { [string]: Color3 }, -- what colour each role is
	when: { [string]: boolean }?, -- which of an item's versions to use
	build: string?, -- body type
	fit: Fit?, -- what else is worn that this has to give way to
	fitted: string?, -- a name for that
	slim: string?, -- the face that hair has to meet
	roof: boolean?, -- hair is tied under the brim of a hat
	bag: boolean?, -- and there is a bag on the back it falls on
	hood: boolean?, -- or a hood
	trunk: string?, -- and the build of that
	ears: string?, -- the face whose ears are laid flat, because hair covers them
}

-- Which ways of wearing an item it was made for: hair has one for each kind of hat.
function Stock.ways(name: string): { [string]: boolean }
	local item, out = Stock.item(name), {}
	for _, part in if item then item.parts else {} do
		if part.when then
			out[part.when] = true
		end
	end
	return out
end

-- Whether hair worn this way covers the ears.
function Stock.covers(name: string, way: string): boolean
	local item = Stock.item(name)
	for _, part in if item then item.parts else {} do
		if part.when == way and part.ears then
			return true
		end
	end
	return false
end

-- The pieces of an item, as `Tailor` lists them. See Tailor.Piece.
function Stock.take(name: string, take: Take, list: { any })
	local item = Stock.item(name)
	if not item then
		return
	end
	local build = take.build and Frames.builds[take.build] or nil
	for index, part in item.parts do
		if part.when and not (take.when and take.when[part.when]) then
			continue
		elseif part.face and part.face ~= (take :: any).face then
			continue
		end
		-- Which chunk each limb has at each level; cloth has one chunk for all of them
		local by: { [string]: { any } } = {}
		for level, chunks in part.lod do
			for _, c in chunks do
				local on = c.frame or "Skin"
				by[on] = by[on] or {}
				by[on][level] = c
			end
		end
		for on, levels in by do
			local skin = on == "Skin"
			local soft = build ~= nil and not part.name and not part.chains
			local home = if skin then nil else Body.Limbs[on][1]
			-- What hangs from a point moves as a whole, with the point
			local slide = if take.slim and part.pivot then slimmer(take.slim, V(part.pivot[1], part.pivot[2], part.pivot[3])) else Vector3.zero
			local slim = if take.slim and not part.pivot then take.slim else nil
			local flat = if not part.name then take.ears else nil
			local chain, chains = nil, nil
			if part.chain then
				chain = {}
				for k, q in part.chain do
					chain[k] = V(q[1], q[2], q[3]) - (home :: Vector3) + slide
				end
			elseif part.chains then -- a curtain of hair, one with that of the head
				chains = {}
				for i, points in part.chains do
					chains[i] = {}
					for k, q in points do
						local p = V(q[1], q[2], q[3])
						chains[i][k] = p - (home :: Vector3) + (if slim then slimmer(slim, p) else Vector3.zero)
					end
				end
			end
			table.insert(list, {
				limb = if skin then "LowerTorso" else on,
				skin = skin,
				garment = name,
				key = `{name}/{index}/{on}{if part.near then `/{take.dyes.skin:ToHex()}{take.dyes[part.role]:ToHex()}` else ""}{if soft then "/" .. (take.build :: string) else ""}{if take.fitted then "/" .. take.fitted else ""}{if take.slim then "/" .. take.slim else ""}{if flat then "/flat" else ""}`,
				dye = if part.near then take.dyes[part.role] else nil,
				color = if part.near then Color3.new(1, 1, 1) elseif part.color then Color3.fromHex(part.color) else take.dyes[part.role] or take.dyes.main or Color3.new(1, 1, 1),
				-- Roblox's Fabric is a chunky knit at a fixed size, far too big for clothes. Plaster is matte
				-- and plain, so the painted checks and folds show.
				material = if part.mat == "Fabric" or part.near then Enum.Material.Plaster else (Enum.Material :: any)[part.mat],
				name = part.name,
				pivot = if part.pivot then V(part.pivot[1], part.pivot[2], part.pivot[3]) - (home :: Vector3) + slide else nil,
				chain = chain,
				chains = chains,
				link = part.link,
				loose = part.loose,
				thick = part.thick,
				roof = if (part.chain or part.chains) and take.roof then ROOF else nil,
				bag = (part.chain or part.chains) ~= nil and take.bag,
				hood = (part.chain or part.chains) ~= nil and take.hood,
				build = if part.chain or part.chains then take.trunk else nil,
				map = if part.near then "stubble" else part.map, -- its mesh has the colours of skin and hair too, for where there are no maps
				shut = part.shut,
				alpha = part.alpha,
				shine = part.shine,
				fine = levels[2] == nil,
				coarse = levels[1] == nil,
				make = function(level: number)
					local c = levels[level + 1]
					if not c then
						return Shapes.new()
					end
					local s = shape(item, c, if soft then build else nil, take.fit, slim, flat, part.near, part.map == "wisps")
					if part.near then
						thin(s, take.dyes.skin, take.dyes[part.role])
					end
					if slide ~= Vector3.zero then
						for k, p in s.p do
							s.p[k] = p + slide
						end
					end
					return s
				end,
			})
		end
	end
end

return Stock
