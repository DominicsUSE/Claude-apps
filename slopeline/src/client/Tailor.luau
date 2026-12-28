--!nonstrict
--!optimize 2
-- Cuts riders and boards: given what somebody wears, lists every piece of them. A piece is a
-- shape, a colour and the limb it moves with. `Wardrobe` turns pieces into things you can see.
--
-- Pieces are drawn in body space (see shared/Body): soles at 0, chest toward -Z, arms down.
-- Everything is generated here, so there is nothing to download and nothing to moderate.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Board = require(Shared.Board)
local Body = require(Shared.Body)
local Catalog = require(Shared.Catalog)
local Shapes = require(script.Parent.Shapes)

local Tailor = {}

local V = Vector3.new
local M = Enum.Material
local rgb = Color3.fromRGB
local sin, cos, pi, abs = math.sin, math.cos, math.pi, math.abs
local noise = math.noise

export type Piece = {
	limb: string,
	key: string, -- the same key is the same mesh, whoever wears it
	make: (number) -> any, -- level of detail, 0 (close) or 1
	color: Color3,
	material: Enum.Material,
	fine: boolean?, -- left out from a distance, and where meshes are not allowed
	name: string?, -- pieces that move by themselves
	pivot: Vector3?, -- what a named piece turns about, in the limb's own space
	alpha: number?,
	shine: number?,
	egg: { any }?, -- without meshes: an ellipsoid (centre, size) in the limb's space
	block: { any }?, -- or a box (cframe, size)
	deck: boolean?, -- tilts with the deck rather than the trucks
}

local function shade(c: Color3, k: number): Color3
	return c:Lerp(Color3.new(), k)
end
local function tint(c: Color3, k: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), k)
end

-- Cloth hangs unevenly: broad folds with finer ones across them.
local function folds(amount: number, seed: number, tight: number?)
	local f = tight or 1
	return function(turn: number, along: number): number
		local x, z = sin(turn), cos(turn)
		return amount * (noise(x * 1.1 + seed, z * 1.1, along * 1.5 * f) + noise(x * 1.9, z * 1.9 + seed, along * 2.9 * f) * 0.45)
	end
end

local RUBBER, CLOTH, LEATHER, PLASTIC, METAL = M.Rubber, M.Fabric, M.Leather, M.SmoothPlastic, M.Metal

---------------------------------------------------------------- the cutting table

local function table_(style: string)
	local B = { list = {} :: { Piece }, style = style, n = 0, hand = "" }

	local function add(limb: string, color: Color3, material: Enum.Material, make, o: any, egg: any?, block: any?)
		B.n += 1
		local piece = {
			limb = limb, key = `{B.style}/{B.n}{if o.hand then B.hand else ""}{o.key or ""}`, make = make, color = color, material = material,
			fine = o.fine, name = o.name, pivot = o.pivot, alpha = o.alpha, shine = o.shine, egg = if o.fine then nil else egg, block = if o.fine then nil else block, deck = o.deck,
		}
		table.insert(B.list, piece)
		return piece
	end
	B.add = add

	local function home(limb: string): Vector3
		return Body.Limbs[limb][1]
	end

	-- Rings are { x from the limb's middle, y, z, half width, half depth, squareness, slope }.
	function B.loft(limb: string, color: Color3, material: Enum.Material, rings: { { number } }, o: any?)
		local opts = o or {}
		local c = home(limb)
		local own = {}
		local low, high = V(9, 9, 9), V(-9, -9, -9)
		for k, r in rings do
			local q = { r[1], r[2] - c.Y, r[3] - c.Z, r[4], r[5], r[6] or 2, r[7] or 0 }
			own[k] = q
			local half = if opts.upright then V(q[4], q[5], 0) else V(q[4], 0, q[5])
			low, high = low:Min(V(q[1], q[2], q[3]) - half), high:Max(V(q[1], q[2], q[3]) + half)
		end
		local sides = opts.sides or 18
		return add(limb, color, material, function(lod)
			return Shapes.loft(Shapes.new(), own, {
				sides = if lod == 0 then math.ceil(sides * 0.84) else math.max(sides // 2, 6), steps = if lod == 0 then math.min(opts.steps or 3, if opts.steps == 4 then 3 else 2) else 1,
				fold = if lod == 0 then opts.fold else nil, arc = opts.arc, upright = opts.upright, open = opts.open,
			})
		end, opts, if opts.arc then nil else { (low + high) / 2, (high - low) * V(1, 1.18, 1) })
	end

	function B.slab(limb: string, color: Color3, material: Enum.Material, cf: CFrame, size: Vector3, round: number, o: any?)
		local own = CFrame.new(V(0, -home(limb).Y, -home(limb).Z)) * cf
		return add(limb, color, material, function(lod)
			return Shapes.slab(Shapes.new(), own, size, round, if lod == 0 then 16 else 8)
		end, o or {}, nil, { own, size })
	end

	function B.ball(limb: string, color: Color3, material: Enum.Material, at: Vector3, radius: Vector3, o: any?)
		local own = at - V(0, home(limb).Y, home(limb).Z)
		local opts = o or {}
		return add(limb, color, material, function(lod)
			return Shapes.ball(Shapes.new(), own, radius, if lod == 0 then opts.sides or 14 else 8)
		end, opts, { own, radius * 2 })
	end

	-- Several cords in one mesh. Each is a list of { x, y, z, radius }.
	function B.cords(limb: string, color: Color3, material: Enum.Material, cords: { { { number } } }, o: any?)
		local opts = o or {}
		local c = home(limb)
		return add(limb, color, material, function(lod)
			local s = Shapes.new()
			for _, cord in cords do
				local own = {}
				for k, p in cord do
					own[k] = { p[1], p[2] - c.Y, p[3] - c.Z, p[4] }
				end
				Shapes.cord(s, own, if lod == 0 then opts.sides or 6 else 4, if lod == 0 then opts.steps or 3 else 1)
			end
			return s
		end, opts, opts.egg)
	end

	-- Any shape at all, drawn in body space and moved to the limb.
	function B.free(limb: string, color: Color3, material: Enum.Material, draw: (any, number) -> (), o: any?)
		local opts = o or {}
		local c = V(0, home(limb).Y, home(limb).Z)
		return add(limb, color, material, function(lod)
			local s = Shapes.new()
			draw(s, lod)
			for k, p in s.p do
				s.p[k] = p - c
			end
			return s
		end, opts, if opts.egg then { opts.egg[1] - c, opts.egg[2] } else nil)
	end

	-- Once for each side of the body. The same mesh serves both unless a piece says `hand`.
	function B.pair(draw: (string, number) -> ())
		local first = B.n
		for _, side in { "Left", "Right" } do
			B.n = first
			B.hand = side:sub(1, 1)
			draw(side, if side == "Left" then -1 else 1)
		end
		B.hand = ""
	end
	return B
end

---------------------------------------------------------------- the head

-- Half width, half depth and middle of a bare head at each height.
local HEAD = {
	{ 4.95, 0.13, 0.13, -0.13 }, { 5.0, 0.225, 0.22, -0.11 }, { 5.08, 0.315, 0.32, -0.085 }, { 5.2, 0.385, 0.4, -0.05 }, { 5.36, 0.43, 0.445, -0.02 },
	{ 5.52, 0.452, 0.472, 0 }, { 5.7, 0.462, 0.488, 0.015 }, { 5.86, 0.425, 0.452, 0.025 }, { 5.98, 0.34, 0.365, 0.025 }, { 6.06, 0.2, 0.215, 0.025 }, { 6.085, 0.03, 0.03, 0.025 },
}
local form = { wide = 1, tall = 1, jaw = 1 } -- the head being cut

local function up(y: number): number
	return 5.5 + (y - 5.5) * form.tall
end
local function skull(y: number): (number, number, number) -- half width, half depth, middle
	local a, b = HEAD[1], HEAD[#HEAD]
	for k = 1, #HEAD - 1 do
		if y >= HEAD[k][1] and y <= HEAD[k + 1][1] then
			a, b = HEAD[k], HEAD[k + 1]
			break
		end
	end
	if y <= HEAD[1][1] then
		b = a
	elseif y >= HEAD[#HEAD][1] then
		a = b
	end
	local t = if a == b then 0 else (y - a[1]) / (b[1] - a[1])
	local jaw = 1 + (form.jaw - 1) * math.clamp((5.42 - y) / 0.25, 0, 1)
	return (a[2] + (b[2] - a[2]) * t) * form.wide * jaw, a[3] + (b[3] - a[3]) * t, a[4] + (b[4] - a[4]) * t
end
-- The front of the face at a height and a distance from the middle.
local function front(x: number, y: number): number
	local rx, rz, cz = skull(y)
	local k = math.clamp(x / rx, -0.98, 0.98)
	return cz - rz * (1 - abs(k) ^ 2.3) ^ (1 / 2.3)
end

-- A cap standing `off` from the skull, from a sloping hem up over the crown. It follows the
-- head point by point, so nothing shows through however the hem is cut.
local function cap(B, c: Color3, off: number, hemFront: number, hemBack: number, key: any, fold: ((number) -> number)?)
	local mine = form
	B.free("Head", c, M.Fabric, function(s, lod)
		local was = form
		form = mine
		local sides, rows = if lod == 0 then 26 else 12, if lod == 0 then 9 else 5
		local function at(a: number, k: number): Vector3
			local turn = a / sides * pi * 2
			local hem = (hemFront + hemBack) / 2 + (hemFront - hemBack) / 2 * cos(turn)
			local t = k / rows
			local y = hem + (6.085 - hem) * sin(t * pi / 2)
			local rx, rz, cz = skull(y)
			local out = off * (if k <= 0 then 0.6 else 1) * math.sqrt(math.max(1 - t * t, 0)) + (if fold then fold(turn) * (1 - t) else 0)
			if t >= 1 then
				rx, rz, out = 0, 0, 0
			end
			local x, z = sin(turn), -cos(turn)
			return V(math.sign(x) * abs(x) ^ 0.9 * (rx + out), up(y) + off * t, cz + math.sign(z) * abs(z) ^ 0.9 * (rz + out))
		end
		local function normal(a: number, k: number): Vector3
			local n = (at(a + 0.5, k) - at(a - 0.5, k)):Cross(at(a, math.min(k + 0.5, rows)) - at(a, math.max(k - 0.5, 0)))
			local away = at(a, k) - V(0, 5.4, 0)
			if n.Magnitude < 1e-7 or k >= rows then
				return Vector3.yAxis
			end
			return if n:Dot(away) < 0 then -n.Unit else n.Unit
		end
		for a = 0, sides - 1 do
			for k = 0, rows - 1 do
				Shapes.patch(s, at(a, k), at(a + 1, k), at(a + 1, k + 1), at(a, k + 1), nil, { normal(a, k), normal(a + 1, k), normal(a + 1, k + 1), normal(a, k + 1) })
			end
		end
		form = was
	end, { key = key, egg = { V(0, up((6.12 + math.max(hemFront, hemBack)) / 2), 0.02), V(0.98 * mine.wide, 6.2 - (hemFront + hemBack) / 2, 1.02) } })
end

-- Points spread evenly over the crown, with the way out from the skull at each.
local function crown(count: number, low: number): { { Vector3 } }
	local out = {}
	for k = 1, count do
		local h = (k - 0.5) / count -- 0 at the top
		local y = 6.06 - (6.06 - low) * h
		local turn = k * 2.39996
		local rx, rz, cz = skull(y)
		local n = V(sin(turn), 1.25 * (1 - h) ^ 1.5, cos(turn)).Unit
		out[k] = { V(sin(turn) * rx, up(y), cz + cos(turn) * rz), n }
	end
	return out
end

local function lock(s: any, root: Vector3, way: Vector3, long: number, thick: number, fall: number, sides: number)
	local p, d = root - way * 0.04, way
	local row = {}
	for k = 0, 3 do
		table.insert(row, { p.X, p.Y, p.Z, thick * ({ 0.8, 1, 0.72, 0.06 })[k + 1] })
		d = (d - Vector3.yAxis * fall).Unit
		p += d * long / 3
	end
	Shapes.cord(s, row, sides, 2)
end

local HAIR: { [string]: any } = {}

function HAIR.Buzz(B, c)
	cap(B, c:Lerp(rgb(150, 120, 100), 0.12), 0.018, 5.78, 5.22, "")
end
function HAIR.Crop(B, c, cover)
	cap(B, shade(c, 0.12), if cover == 0 then 0.05 else 0.035, 5.76, 5.24, cover)
	if cover == 0 then
		B.free("Head", c, M.Fabric, function(s, lod)
			local rng = Random.new(5)
			for _, at in crown(if lod == 0 then 84 else 28, 5.74) do
				local back = math.clamp(at[1].Z + 0.2, 0, 1)
				lock(s, at[1] + at[2] * 0.03, (at[2] * 0.55 + V(rng:NextNumber(-0.35, 0.35), 0.15, -1 + back * 0.5)).Unit, rng:NextNumber(0.26, 0.38), if lod == 0 then 0.07 else 0.1, 0.12, if lod == 0 then 5 else 4)
			end
		end, { egg = { V(0, up(5.95), 0.02), V(0.98, 0.5, 1.04) } })
	end
end
function HAIR.Messy(B, c, cover)
	cap(B, shade(c, 0.15), if cover == 0 then 0.05 else 0.02, 5.74, 5.12, cover)
	if cover == 0 then
		B.free("Head", c, M.Fabric, function(s, lod)
			local rng = Random.new(11)
			for k, at in crown(if lod == 0 then 74 else 26, 5.5) do
				if at[1].Z < -0.22 and at[1].Y < up(5.82) then
					continue -- not over the eyes
				end
				local way = (at[2] * 0.75 + V(0.25 * sin(k), 0.35, 0.75)).Unit
				lock(s, at[1], way, rng:NextNumber(0.3, 0.52), if lod == 0 then 0.07 else 0.1, 0.22, if lod == 0 then 6 else 4)
			end
			for k = -3, 3 do -- a few that fell forward
				local x = k * 0.1
				lock(s, V(x, up(5.93), front(x, 5.9) + 0.03), V(0.35, 0.4, -0.75).Unit, 0.34, 0.052, 0.5, 6)
			end
		end, { egg = { V(0, up(5.9), 0.08), V(1.12, 0.78, 1.2) } })
	end
end
-- Hair hanging round the back and sides of the head, open at the face.
local function curtain(B, c: Color3, bottom: number, flare: number, cover: number)
	local top = if cover == 2 then 5.3 else 5.86
	local rx, rz, cz = skull(5.6)
	local rings = { { 0, up(top), cz + 0.02, rx + 0.05, rz + 0.05, 2.2 }, { 0, up((top + 5.2) / 2), cz + 0.02, rx + 0.09, rz + 0.08, 2.2 } }
	table.insert(rings, { 0, up(math.min(5.15, top - 0.06)), cz + 0.04, rx + 0.1, rz + 0.07, 2.2 })
	table.insert(rings, { 0, (5.15 + bottom) / 2, cz + 0.05, rx + 0.09 + flare * 0.4, rz + 0.04, 2.3 })
	table.insert(rings, { 0, bottom, cz + 0.04, rx + 0.02 + flare, rz - 0.02, 2.3 })
	table.insert(rings, { 0, bottom + 0.05, cz + 0.02, rx - 0.12 + flare, rz - 0.14, 2.3 })
	B.loft("Head", c, M.Fabric, rings, { sides = 34, steps = 4, arc = if cover == 2 then { 0.27, 0.73 } else { 0.185, 0.815 }, key = `{cover}`, fold = function(turn, along)
		return sin(turn * 17 + noise(along * 0.8, turn) * 2) * 0.014 + noise(turn * 3, along * 0.6) * 0.03
	end })
end
local function fringe(B, c: Color3, low: number, sweep: number)
	B.free("Head", c, M.Fabric, function(s, lod)
		for k = -5, 5 do
			local x = k * 0.078
			lock(s, V(x * 0.7, up(6.02), front(x * 0.7, 6) + 0.12), V(sweep + x * 0.5, 0.15, -1).Unit, 0.62 - abs(k) * 0.02 + low, 0.066, 0.62, if lod == 0 then 7 else 4)
		end
	end)
end
function HAIR.Bob(B, c, cover)
	if cover < 2 then
		cap(B, shade(c, 0.06), if cover == 0 then 0.075 else 0.015, 5.92, 5.5, cover)
	end
	curtain(B, c, 4.98, 0.05, cover)
	if cover == 0 then
		fringe(B, c, 0, 0.12)
	end
end
function HAIR.Flow(B, c, cover)
	if cover < 2 then
		cap(B, shade(c, 0.06), if cover == 0 then 0.08 else 0.015, 5.95, 5.5, cover)
	end
	curtain(B, c, 4.42, 0.1, cover)
	if cover == 0 then
		fringe(B, c, -0.18, 0.7)
	end
end
function HAIR.Ponytail(B, c, cover, second)
	if cover < 2 then
		cap(B, shade(c, 0.08), if cover == 0 then 0.04 else 0.012, 5.86, 5.2, cover, function(turn)
			return sin(turn * 22) * 0.006
		end)
	end
	local y = if cover == 0 then 5.86 else 5.2
	B.ball("Head", second, CLOTH, V(0, up(y), 0.53), V(0.1, 0.1, 0.06), { key = `{cover}` })
	B.loft("Head", c, M.Fabric, { { 0, up(y) + 0.02, 0.53, 0.06, 0.05 }, { 0, up(y) + 0.03, 0.66, 0.12, 0.1 }, { 0, up(y) - 0.2, 0.8, 0.14, 0.12 }, { 0, up(y) - 0.55, 0.82, 0.12, 0.1 }, { 0, up(y) - 0.9, 0.76, 0.03, 0.03 } }, { sides = 14, key = `t{cover}`, name = "Tail", pivot = V(0, up(y) - 5.5, 0.55), fold = function(turn, along)
		return sin(turn * 9 + along) * 0.008
	end })
end
function HAIR.Curls(B, c, cover)
	cap(B, shade(c, 0.2), if cover == 0 then 0.06 else 0.02, 5.78, 5.12, cover)
	B.free("Head", c, M.Fabric, function(s, lod)
		local rng = Random.new(7)
		for _, at in crown(if lod == 0 then 78 else 30, if cover == 0 then 5.24 else 5.3) do
			local low = at[1].Y < up(5.72)
			if (at[1].Z < -0.12 and low) or (cover > 0 and at[1].Y > up(5.5)) then
				continue
			end
			local r = rng:NextNumber(0.1, 0.155) * (if lod == 0 then 1 else 1.4) * (if cover > 0 then 0.7 else 1)
			Shapes.ball(s, at[1] + V(at[2].X, at[2].Y, at[2].Z) * r * 0.75, V(r, r * 0.95, r), if lod == 0 then 8 else 5)
		end
	end, { key = `{cover}`, egg = if cover == 0 then { V(0, up(5.8), 0.08), V(1.3, 1, 1.3) } else nil })
end
function HAIR.Braids(B, c, cover, second)
	if cover < 2 then
		cap(B, shade(c, 0.08), if cover == 0 then 0.045 else 0.012, 5.84, 5.2, cover, function(turn)
			return sin(turn * 26) * 0.007
		end)
	end
	B.pair(function(_, side)
		B.free("Head", c, M.Fabric, function(s, lod)
			for k = 0, 8 do
				local t = k / 8
				local x, z = side * (0.45 + 0.05 * sin(t * 3)), 0.1 - t * 0.42
				Shapes.ball(s, V(x + side * 0.03 * cos(k * pi), up(5.24) - t * 0.92, z), V(0.085, 0.078, 0.085) * (1 - t * 0.25), if lod == 0 then 10 else 6)
			end
		end, { hand = true, egg = { V(side * 0.47, 4.85, -0.08), V(0.18, 1, 0.2) } })
		B.ball("Head", second, CLOTH, V(side * 0.47, up(5.24) - 1, -0.34), V(0.05, 0.05, 0.05), { hand = true, fine = true })
	end)
end
function HAIR.Mohawk(B, c, cover)
	cap(B, shade(c, 0.55), 0.012, 5.72, 5.24, "")
	if cover == 0 then
		B.free("Head", c, M.Fabric, function(s, lod)
			for k = 0, 15 do
				local t = k / 15
				local a = -0.95 + t * 2.75 -- round from the forehead to the nape
				local root = V(0, up(5.6) + cos(a) * 0.46, 0.02 + sin(a) * 0.47)
				local way = V(0, cos(a - 0.25), sin(a - 0.25) + 0.25).Unit
				for _, x in { -0.045, 0, 0.045 } do
					lock(s, root + V(x, 0, 0), (way + V(x * 2, 0, 0)).Unit, 0.46 * (0.65 + 0.35 * sin(t * pi)), 0.066, 0.05, if lod == 0 then 6 else 4)
				end
			end
		end, { egg = { V(0, up(6.05), 0.1), V(0.2, 0.7, 1.2) } })
	end
end
function HAIR.Bald() end

local function face(B, item: any, skin: Color3, hair: Color3)
	local x, y = 0.172 * form.wide, up(5.49)
	local z = front(x, 5.49) + 0.052
	local lip = skin:Lerp(rgb(150, 58, 54), 0.42)
	B.pair(function(side, s)
		local c = V(s * x, y, z)
		local own = c - V(0, 5.5, 0)
		B.ball("Head", rgb(244, 243, 238), PLASTIC, c, V(0.098, 0.078, 0.07), { hand = true, sides = 16 })
		B.ball("Head", item.eye, PLASTIC, c + V(0, -0.002, -0.054), V(0.047, 0.05, 0.022), { hand = true })
		B.ball("Head", rgb(18, 16, 18), PLASTIC, c + V(0, -0.002, -0.069), V(0.024, 0.027, 0.012), { hand = true, fine = true })
		B.ball("Head", rgb(255, 255, 255), M.Neon, c + V(0.018, 0.02, -0.078), V(0.009, 0.01, 0.006), { hand = true, fine = true, sides = 8 })
		-- Upper lid with a lash line. It turns about the eye, so the eye can narrow and blink.
		B.loft("Head", shade(skin, 0.09), PLASTIC, { { s * x, y + 0.026, z - 0.004, 0.105, 0.078 }, { s * x, y + 0.05, z, 0.098, 0.072 }, { s * x, y + 0.078, z + 0.006, 0.066, 0.05 }, { s * x, y + 0.092, z + 0.012, 0.01, 0.01 } }, { hand = true, name = "Lid" .. side, pivot = own, steps = 2 })
		B.cords("Head", rgb(30, 22, 22), PLASTIC, { { { s * x - 0.1, y + 0.014, z - 0.02, 0.006 }, { s * x - 0.06, y + 0.028, z - 0.064, 0.011 }, { s * x, y + 0.032, z - 0.08, 0.013 }, { s * x + 0.06, y + 0.028, z - 0.064, 0.011 }, { s * x + 0.1, y + 0.014, z - 0.02, 0.006 } } }, { hand = true, name = "Lid" .. side, pivot = own, fine = true })
		local by, r = y + 0.165, if item.heavy then 0.031 else 0.023
		B.cords("Head", shade(hair, 0.25), M.Fabric, { { { s * (x - 0.11), by - 0.008, front(x - 0.11, 5.65) - 0.004, r * 0.85 }, { s * x, by + 0.024, front(x, 5.66) - 0.008, r }, { s * (x + 0.075), by + 0.018, front(x + 0.075, 5.66) - 0.004, r * 0.8 }, { s * (x + 0.13), by - 0.014, front(x + 0.13, 5.63) + 0.004, r * 0.35 } } }, { hand = true, name = "Brow" .. side, pivot = V(s * x, by - 5.5, z), egg = { V(s * x, by + 0.01 - 5.5, front(x, 5.66)), V(0.24, 0.045, 0.05) } })
		-- Ear: a rim with a hollow in it
		local ex = skull(5.44)
		B.ball("Head", shade(skin, 0.04), PLASTIC, V(s * (ex + 0.012), up(5.44), 0.05), V(0.05, 0.118, 0.078), { hand = true })
		B.ball("Head", shade(skin, 0.24), PLASTIC, V(s * (ex + 0.045), up(5.45), 0.045), V(0.022, 0.066, 0.042), { hand = true, fine = true })
	end)
	-- Nose: bridge, tip, wings
	local nz = front(0, 5.34)
	B.cords("Head", shade(skin, 0.03), PLASTIC, { { { 0, up(5.55), front(0, 5.55) + 0.012, 0.03 }, { 0, up(5.44), front(0, 5.44) - 0.016, 0.038 }, { 0, up(5.345), nz - 0.05, 0.052 }, { 0, up(5.3), nz - 0.034, 0.038 }, { 0, up(5.285), nz + 0.02, 0.02 } } }, { sides = 10, egg = { V(0, up(5.36) - 5.5, nz - 0.02), V(0.1, 0.2, 0.12) } })
	B.pair(function(_, s)
		B.ball("Head", shade(skin, 0.06), PLASTIC, V(s * 0.047, up(5.318), nz - 0.012), V(0.03, 0.027, 0.036), { hand = true, fine = true, sides = 10 })
	end)
	-- Three mouths, one shown at a time
	local my = up(5.155)
	local function mouth(name: string, w: number, curve: number, thick: number, color: Color3, egg: boolean)
		local pts = {}
		for k = -3, 3 do
			local u = k / 3
			table.insert(pts, { u * w, my + curve * (u * u - 0.35), front(u * w, 5.155) - 0.004, thick * (1 - 0.55 * u * u) })
		end
		B.cords("Head", color, PLASTIC, { pts }, { name = name, key = `{item.mouth}`, sides = 8, egg = if egg then { V(0, my - 5.5, front(0, 5.155)), V(w * 2, 0.035, 0.04) } else nil })
	end
	mouth("MouthEasy", 0.125, 0.012 + item.mouth * 0.03, 0.02, lip, true)
	mouth("MouthSet", 0.105, -0.016, 0.016, shade(lip, 0.1), false)
	-- Open: teeth behind a dark gap
	B.ball("Head", rgb(66, 24, 26), PLASTIC, V(0, my - 0.012, front(0, 5.15) + 0.018), V(0.115, 0.055, 0.032), { name = "MouthOpen", fine = true })
	B.ball("Head", rgb(246, 244, 238), PLASTIC, V(0, my + 0.012, front(0, 5.15) + 0.01), V(0.094, 0.026, 0.032), { name = "MouthOpen", fine = true })
	if item.freckles then
		B.free("Head", skin:Lerp(rgb(150, 78, 42), 0.5), PLASTIC, function(s)
			local rng = Random.new(3)
			for _ = 1, 26 do
				local fx, fy = rng:NextNumber(-0.27, 0.27), rng:NextNumber(5.26, 5.42)
				Shapes.ball(s, V(fx, up(fy), front(fx, fy) + 0.002), V(0.0095, 0.0085, 0.006), 6)
			end
		end, { fine = true })
	end
	if item.plaster then
		B.slab("Head", rgb(226, 178, 138), CLOTH, CFrame.new(0, up(5.43), front(0, 5.43) - 0.038) * CFrame.Angles(-0.15, 0, 0.12), V(0.27, 0.075, 0.05), 0.02, {})
	end
	if item.beard then
		local rings = {}
		for _, yy in { 4.935, 4.985, 5.08, 5.2, 5.33, 5.46 } do
			local a, b, c = skull(yy)
			local out = 0.028 * math.clamp((5.5 - yy) / 0.2, 0.2, 1)
			table.insert(rings, { 0, up(yy), c, a + out, b + out, 2.3 })
		end
		-- Two sides that stop short of the mouth, and the chin below it.
		for k, arc in { { 0.1, 0.3 }, { 0.7, 0.9 } } do
			B.loft("Head", shade(hair, 0.1), M.Fabric, rings, { arc = arc, sides = 12, steps = 2, key = `b{k}` })
		end
		local chin = { rings[1], rings[2], rings[3] }
		B.loft("Head", shade(hair, 0.1), M.Fabric, chin, { arc = { -0.12, 0.12 }, sides = 12, steps = 3 })
		B.cords("Head", shade(hair, 0.1), M.Fabric, { { { -0.15, my + 0.034, front(0.15, 5.19) + 0.002, 0.018 }, { -0.08, my + 0.054, front(0.08, 5.2) - 0.006, 0.032 }, { 0, my + 0.062, front(0, 5.21) - 0.006, 0.026 }, { 0.08, my + 0.054, front(0.08, 5.2) - 0.006, 0.032 }, { 0.15, my + 0.034, front(0.15, 5.19) + 0.002, 0.018 } } }, { sides = 8 })
	end
end

---------------------------------------------------------------- skin under the clothes

local function flesh(B, skin: Color3, bareArms: boolean, bareShins: boolean, bareHands: boolean)
	local rings = {}
	for k, h in HEAD do
		local a, b, c = skull(h[1])
		rings[k] = { 0, up(h[1]), c, a, b, if k < 4 then 2.1 else 2.3 }
	end
	B.loft("Head", skin, PLASTIC, rings, { sides = 28, steps = 3, key = `{form.wide}{form.tall}{form.jaw}` })
	B.loft("UpperTorso", shade(skin, 0.05), PLASTIC, { { 0, 4.62, 0.05, 0.26, 0.2 }, { 0, 4.78, 0.04, 0.2, 0.185 }, { 0, 4.95, 0.02, 0.172, 0.178 }, { 0, 5.2, -0.01, 0.178, 0.185 } }, { sides = 16 })
	B.pair(function(side, s)
		if bareArms then
			B.loft(side .. "UpperArm", skin, PLASTIC, { { 0, 4.55, 0, 0.13, 0.13 }, { 0, 4.3, 0, 0.158, 0.165 }, { 0, 4, 0, 0.145, 0.15 }, { 0, 3.7, 0, 0.118, 0.122 }, { 0, 3.6, 0, 0.1, 0.1 } })
			B.loft(side .. "LowerArm", skin, PLASTIC, { { 0, 3.72, 0, 0.09, 0.09 }, { 0, 3.62, 0, 0.122, 0.12 }, { 0, 3.42, 0, 0.135, 0.128 }, { 0, 3.1, 0, 0.108, 0.1 }, { 0, 2.82, 0, 0.082, 0.09 }, { 0, 2.72, 0, 0.07, 0.085 } })
		end
		if bareShins then
			B.loft(side .. "UpperLeg", skin, PLASTIC, { { 0, 2.5, 0, 0.2, 0.21 }, { 0, 2.1, 0, 0.19, 0.2 }, { 0, 1.8, 0, 0.172, 0.18 }, { 0, 1.66, 0, 0.165, 0.172 }, { 0, 1.55, 0, 0.12, 0.13 } })
			B.ball(side .. "UpperLeg", skin, PLASTIC, V(0, 1.68, 0), V(0.176, 0.176, 0.184), {})
			B.loft(side .. "LowerLeg", skin, PLASTIC, { { 0, 1.78, 0, 0.15, 0.15 }, { 0, 1.66, -0.01, 0.178, 0.185 }, { 0, 1.4, 0.03, 0.172, 0.19 }, { 0, 1.05, 0.02, 0.14, 0.15 }, { 0, 0.6, 0, 0.1, 0.11 }, { 0, 0.3, 0, 0.1, 0.12 } })
		end
		if bareHands then
			Tailor.hand(B, side, s, skin, PLASTIC, 1)
		end
	end)
end

-- A relaxed hand: palm, four curled fingers, thumb forward.
function Tailor.hand(B, side: string, s: number, color: Color3, material: Enum.Material, fat: number)
	B.free(side .. "Hand", color, material, function(shape, lod)
		local n = if lod == 0 then 8 else 5
		Shapes.loft(shape, { { 0, 2.79, 0, 0.066 * fat, 0.082 * fat }, { 0, 2.72, 0, 0.07 * fat, 0.1 * fat, 2.5 }, { 0, 2.6, 0, 0.068 * fat, 0.128 * fat, 2.8 }, { 0, 2.5, 0, 0.06 * fat, 0.122 * fat, 2.8 }, { 0, 2.47, 0, 0.03, 0.09 } }, { sides = if lod == 0 then 14 else 8, steps = if lod == 0 then 2 else 1 })
		for k = 0, 3 do
			local z, long = -0.092 + k * 0.061, ({ 0.92, 1, 0.96, 0.8 })[k + 1]
			local r = 0.031 * fat
			Shapes.cord(shape, { { 0, 2.54, z, r }, { -s * 0.012, 2.44, z * 1.02, r * 1.02 }, { -s * 0.05, 2.54 - 0.17 * long, z, r * 0.95 }, { -s * 0.1, 2.54 - 0.22 * long, z * 0.98, r * 0.86 }, { -s * 0.122, 2.54 - 0.215 * long, z * 0.98, 0.006 } }, n, if lod == 0 then 2 else 1)
		end
		local r = 0.036 * fat
		Shapes.cord(shape, { { 0, 2.68, -0.07, r }, { -s * 0.03, 2.6, -0.15, r * 1.05 }, { -s * 0.06, 2.51, -0.178, r * 0.9 }, { -s * 0.075, 2.455, -0.18, 0.006 } }, n, if lod == 0 then 2 else 1)
	end, { hand = true, key = `{fat}`, egg = { V(0, 2.58, 0), V(0.14, 0.4, 0.26) * fat } })
end

---------------------------------------------------------------- tops

local function torsoRings(e: number): { { number } }
	return {
		{ 0, 3.29, 0, 0.35 + e, 0.23 + e }, { 0, 3.37, 0, 0.415 + e * 1.15, 0.28 + e * 1.15, 2.2 }, { 0, 3.6, -0.01, 0.425 + e * 1.1, 0.285 + e * 1.1, 2.3 }, { 0, 3.95, -0.015, 0.465 + e, 0.31 + e, 2.35 },
		{ 0, 4.3, -0.015, 0.55 + e, 0.335 + e, 2.4 }, { 0, 4.52, 0, 0.62 + e, 0.32 + e, 2.3 }, { 0, 4.66, 0.012, 0.6 + e, 0.28 + e * 0.9, 2.1 }, { 0, 4.77, 0.025, 0.43 + e, 0.24 + e * 0.7 }, { 0, 4.86, 0.035, 0.23 + e * 0.6, 0.21 + e * 0.5 },
	}
end

-- The shared cut of every top. `ease` is how far it stands off the body.
local function torso(B, c: Color3, material: Enum.Material, ease: number, amount: number, seed: number, o: any?)
	local e = ease
	B.loft("UpperTorso", c, material, torsoRings(e), { sides = 28, steps = 3, fold = folds(amount, seed), key = (o and o.key) or "" })
end
-- Part of the same torso cut a little larger: yokes, bands and side panels. `arc` as in loft.
local function band(B, c: Color3, material: Enum.Material, ease: number, amount: number, seed: number, y0: number, y1: number, arc: { number }?, key: string)
	local all, rings = torsoRings(ease + 0.026), {}
	for _, r in all do
		r[6] = r[6] or 2
	end
	for _, r in Shapes.curve(all, 4) do
		if r[2] >= y0 and r[2] <= y1 then
			table.insert(rings, r)
		end
	end
	B.loft("UpperTorso", c, material, rings, { sides = if arc then 14 else 28, steps = 1, arc = arc, open = true, key = key, fold = folds(amount, seed) })
end
local function hem(B, c: Color3, material: Enum.Material, ease: number, bottom: number, ribbed: boolean)
	B.loft("LowerTorso", c, material, { { 0, 3.44, 0, 0.36 + ease, 0.24 + ease }, { 0, 3.34, 0, 0.415 + ease, 0.28 + ease, 2.2 }, { 0, bottom + 0.06, 0, 0.43 + ease, 0.29 + ease, 2.3 }, { 0, bottom, 0, 0.415 + ease, 0.275 + ease, 2.3 }, { 0, bottom + 0.02, 0, 0.36 + ease, 0.22 + ease, 2.3 } }, { sides = if ribbed then 44 else 26, steps = 2, open = true, fold = if ribbed then function(turn)
		return sin(turn * 40) * 0.007
	end else folds(0.02, 4) })
end
-- r1 at the shoulder, r2 at the cuff. The two halves overlap inside the elbow.
local function sleeves(B, c: Color3, material: Enum.Material, r1: number, r2: number, amount: number, seed: number, cuff: { any }?)
	B.pair(function(side, s)
		B.loft(side .. "UpperArm", c, material, { { -s * 0.2, 4.72, 0, 0.05, 0.08 }, { -s * 0.13, 4.72, 0, r1 * 0.6, r1 * 0.78 }, { -s * 0.04, 4.63, 0, r1 * 0.88, r1 * 1.02 }, { 0, 4.46, 0, r1 * 0.96, r1 * 1.06 }, { 0, 4.25, 0, r1 * 0.97, r1 * 1.02 }, { 0, 4, 0, r1 * 0.9, r1 * 0.94 }, { 0, 3.72, 0, r1 * 0.88, r1 * 0.92 }, { 0, 3.58, 0, r1 * 0.72, r1 * 0.76 } }, { hand = true, sides = 20, steps = 4, fold = folds(amount, seed, 1.5) })
		B.loft(side .. "LowerArm", c, material, { { 0, 3.76, 0, r1 * 0.7, r1 * 0.72 }, { 0, 3.66, 0, r1 * 0.87, r1 * 0.9 }, { 0, 3.42, 0, r1 * 0.86, r1 * 0.9 }, { 0, 3.15, 0, (r1 + r2) * 0.45, (r1 + r2) * 0.47 }, { 0, 2.96, 0, r2 * 1.16, r2 * 1.18 }, { 0, 2.88, 0, r2 * 0.95, r2 * 0.97 } }, { sides = 20, steps = 4, fold = folds(amount * 1.1, seed + 3, 1.8) })
		if cuff then
			B.loft(side .. "LowerArm", cuff[1], material, { { 0, 2.95, 0, r2 * 0.98, r2 }, { 0, 2.9, 0, r2 * 1.04, r2 * 1.06 }, { 0, 2.78, 0, r2 * 0.94, r2 * 0.98 }, { 0, 2.765, 0, r2 * 0.7, r2 * 0.76 } }, { sides = 26, steps = 2, fold = if cuff[2] then function(turn)
				return sin(turn * 26) * 0.005
			end else nil })
		end
	end)
end
-- The front of a torso cut with `torso`, for things sewn onto it.
local function chest(ease: number, x: number, y: number): number
	local rows = { { 3.38, 0.415 + ease * 1.15, 0.28 + ease * 1.15 }, { 3.6, 0.425 + ease * 1.1, 0.295 + ease * 1.1 }, { 3.95, 0.47 + ease, 0.325 + ease }, { 4.3, 0.545 + ease, 0.35 + ease }, { 4.52, 0.62 + ease, 0.32 + ease }, { 4.66, 0.6 + ease, 0.268 + ease * 0.9 }, { 4.86, 0.25 + ease * 0.6, 0.175 + ease * 0.5 } }
	local a, b = rows[1], rows[2]
	for k = 1, #rows - 1 do
		if y >= rows[k][1] then
			a, b = rows[k], rows[k + 1]
		end
	end
	local t = math.clamp((y - a[1]) / (b[1] - a[1]), 0, 1)
	local rx, rz = a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
	return -rz * (1 - math.min(abs(x) / rx, 0.99) ^ 2.35) ^ (1 / 2.35)
end
local function zip(B, c: Color3, ease: number, top: number, bottom: number)
	local pts = {}
	for k = 0, 8 do
		local y = bottom + (top - bottom) * k / 8
		table.insert(pts, { 0, y, chest(ease, 0, y) - 0.006, 0.014 })
	end
	B.cords("UpperTorso", c, METAL, { pts }, { fine = true, sides = 6, steps = 1 })
end
-- A flat panel that follows the chest: prints, stripes, pockets, numbers.
local function patch(B, c: Color3, material: Enum.Material, ease: number, x0: number, x1: number, y0: number, y1: number, out: number, inside: ((number, number) -> boolean)?, o: any?)
	local opts = o or {}
	B.free("UpperTorso", c, material, function(s, lod)
		local nx = if inside then (if lod == 0 then 36 else 18) else 8
		local ny = if inside then (if lod == 0 then 36 else 18) else 6
		local flip = if opts.back then -1 else 1
		local function at(u: number, v: number): Vector3
			local x, y = x0 + (x1 - x0) * u, y0 + (y1 - y0) * v
			return V(x * flip, y, (chest(ease, x, y) - out) * flip)
		end
		for i = 0, nx - 1 do
			for j = 0, ny - 1 do
				if not inside or inside((i + 0.5) / nx, (j + 0.5) / ny) then
					local a, b, c2, d = at(i / nx, j / ny), at((i + 1) / nx, j / ny), at((i + 1) / nx, (j + 1) / ny), at(i / nx, (j + 1) / ny)
					local n = (b - a):Cross(d - a)
					n = (if n.Z * flip > 0 then -n else n).Unit
					Shapes.patch(s, a, b, c2, d, n)
				end
			end
		end
	end, { fine = opts.fine, key = opts.key })
end

-- Prints for the tee: a mountain over a road, in one ink.
local function peaksPrint(u: number, v: number): boolean
	if v > 0.34 then
		local ridge = 1 - math.min(abs(u - 0.36) * 2, 0.62 + abs(u - 0.76) * 2.2)
		local h = 0.34 + ridge * 0.62
		return v < h and not (v > h - 0.17 and v < h - 0.12 - 0.03 * sin(u * 60))
	end
	return v > 0.05 and v < 0.28 and abs(u - 0.5) < 0.46 and not (abs(v - 0.165) < 0.025 and (u * 7) % 1 < 0.6)
end
local function seven(u: number, v: number): boolean
	return (v > 0.76 and v < 0.95 and u > 0.14 and u < 0.86) or (v <= 0.78 and v > 0.05 and abs(u - (0.3 + v * 0.5)) < 0.13)
end

local TOP: { [string]: any } = {}

function TOP.Hoodie(B, a, b)
	torso(B, a, CLOTH, 0.085, 0.075, 1)
	hem(B, shade(a, 0.08), CLOTH, 0.085, 3.02, true)
	sleeves(B, a, CLOTH, 0.232, 0.128, 0.075, 2, { shade(a, 0.08), true })
	-- Hood lying down the back, doubled over at the collar
	B.loft("UpperTorso", a, CLOTH, { { 0, 4.7, 0.05, 0.3, 0.25 }, { 0, 4.8, 0.06, 0.37, 0.3, 2.2, 0.18 }, { 0, 4.94, 0.075, 0.375, 0.305, 2.2, 0.26 }, { 0, 5.0, 0.08, 0.33, 0.265, 2.2, 0.28 }, { 0, 4.93, 0.07, 0.275, 0.225, 2, 0.2 }, { 0, 4.8, 0.05, 0.22, 0.19, 2, 0.1 } }, { sides = 26, steps = 3, open = true, fold = folds(0.03, 9) })
	B.loft("UpperTorso", shade(a, 0.05), CLOTH, { { 0, 4.96, 0.32, 0.27, 0.08 }, { 0, 4.86, 0.42, 0.36, 0.13 }, { 0, 4.62, 0.47, 0.33, 0.14 }, { 0, 4.36, 0.45, 0.2, 0.09 }, { 0, 4.24, 0.42, 0.04, 0.03 } }, { sides = 20, steps = 3, fold = folds(0.05, 12) })
	-- Front pocket, drawstrings with metal ends
	patch(B, shade(a, 0.05), CLOTH, 0.085, -0.31, 0.31, 3.42, 3.78, 0.045, function(u, v)
		return abs(u - 0.5) < 0.5 - math.max(v - 0.35, 0) * 0.28
	end)
	B.pair(function(_, s)
		B.cords("UpperTorso", b, CLOTH, { { { s * 0.12, 4.86, -0.27, 0.017 }, { s * 0.13, 4.7, -0.36, 0.017 }, { s * 0.14, 4.52, -0.42, 0.016 }, { s * 0.135, 4.26, -0.455, 0.016 } } }, { hand = true })
		B.cords("UpperTorso", rgb(190, 194, 200), METAL, { { { s * 0.135, 4.27, -0.455, 0.02 }, { s * 0.135, 4.19, -0.458, 0.02 } } }, { hand = true, fine = true, steps = 1 })
	end)
	patch(B, b, PLASTIC, 0.085, 0.16, 0.34, 4.28, 4.42, 0.04, function(u, v)
		return (u + v * 0.35) % 0.5 < 0.27 -- a small slanted mark on the chest
	end, { fine = true })
end
function TOP.Tee(B, a, b)
	torso(B, a, CLOTH, 0.075, 0.06, 5)
	hem(B, a, CLOTH, 0.088, 2.86, false)
	B.pair(function(side, s)
		B.loft(side .. "UpperArm", a, CLOTH, { { -s * 0.2, 4.72, 0, 0.05, 0.08 }, { -s * 0.13, 4.72, 0, 0.14, 0.18 }, { -s * 0.03, 4.62, 0, 0.21, 0.235 }, { 0, 4.4, 0, 0.23, 0.245 }, { 0, 4.02, 0, 0.245, 0.25 }, { 0, 3.99, 0, 0.23, 0.235 }, { 0, 4.05, 0, 0.17, 0.18 } }, { hand = true, sides = 20, steps = 3, open = true, fold = folds(0.05, 7) })
	end)
	B.loft("UpperTorso", shade(a, 0.1), CLOTH, { { 0, 4.8, 0.03, 0.25, 0.23 }, { 0, 4.86, 0.03, 0.262, 0.245 }, { 0, 4.9, 0.03, 0.235, 0.22 }, { 0, 4.86, 0.03, 0.205, 0.195 } }, { sides = 22, steps = 2, open = true })
	patch(B, b, PLASTIC, 0.075, -0.27, 0.27, 3.95, 4.5, 0.036, peaksPrint)
end
function TOP.Sweat(B, a, b)
	torso(B, a, CLOTH, 0.075, 0.06, 15)
	hem(B, shade(a, 0.1), CLOTH, 0.075, 3.04, true)
	sleeves(B, b, CLOTH, 0.22, 0.122, 0.065, 17, { shade(a, 0.1), true })
	B.loft("UpperTorso", shade(a, 0.1), CLOTH, { { 0, 4.78, 0.03, 0.26, 0.24 }, { 0, 4.86, 0.03, 0.28, 0.26 }, { 0, 4.92, 0.03, 0.245, 0.23 }, { 0, 4.86, 0.03, 0.205, 0.195 } }, { sides = 40, steps = 2, open = true, fold = function(turn)
		return sin(turn * 36) * 0.005
	end })
	patch(B, b, PLASTIC, 0.075, -0.3, 0.3, 4.16, 4.34, 0.036, function(u, v)
		return abs(v - 0.5) < 0.2 or abs(abs(v - 0.5) - 0.4) < 0.08
	end)
end
function TOP.Skate(B, a, b)
	torso(B, a, CLOTH, 0.095, 0.05, 21)
	hem(B, shade(b, 0.1), CLOTH, 0.095, 3.04, true)
	sleeves(B, b, LEATHER, 0.226, 0.128, 0.05, 23, { shade(b, 0.1), true })
	B.loft("UpperTorso", shade(b, 0.1), CLOTH, { { 0, 4.76, 0.03, 0.27, 0.245 }, { 0, 4.86, 0.03, 0.3, 0.275 }, { 0, 4.97, 0.03, 0.27, 0.25 }, { 0, 4.88, 0.03, 0.21, 0.2 } }, { sides = 40, steps = 2, open = true, fold = function(turn)
		return sin(turn * 36) * 0.005
	end })
	zip(B, shade(a, 0.35), 0.1, 4.8, 3.4)
	B.free("UpperTorso", rgb(214, 216, 220), METAL, function(s)
		for k = 0, 5 do
			local y = 3.5 + k * 0.235
			Shapes.ball(s, V(-0.05, y, chest(0.095, 0.05, y) - 0.02), V(0.026, 0.026, 0.014), 10)
		end
	end, { fine = true })
	B.pair(function(_, s)
		B.slab("UpperTorso", b, LEATHER, CFrame.new(s * 0.3, 3.72, chest(0.095, 0.3, 3.72) - 0.012) * CFrame.Angles(0, -s * 0.5, s * 0.5), V(0.045, 0.27, 0.03), 0.012, { hand = true })
	end)
	patch(B, b, PLASTIC, 0.095, 0.14, 0.36, 4.12, 4.42, 0.032, seven)
	patch(B, b, PLASTIC, 0.095, -0.32, 0.32, 3.86, 4.5, 0.032, peaksPrint, { back = true, key = "back" })
end
function TOP.Wind(B, a, b)
	torso(B, a, CLOTH, 0.08, 0.06, 31)
	hem(B, b, CLOTH, 0.092, 3, false)
	sleeves(B, a, CLOTH, 0.22, 0.125, 0.07, 33, { b, false })
	-- The yoke and collar are the second colour
	band(B, b, CLOTH, 0.08, 0.06, 31, 4.3, 4.84, nil, "yoke")
	B.loft("UpperTorso", b, CLOTH, { { 0, 4.76, 0.03, 0.27, 0.245 }, { 0, 4.92, 0.03, 0.29, 0.27 }, { 0, 5.08, 0.02, 0.275, 0.265 }, { 0, 5.09, 0.02, 0.25, 0.24 }, { 0, 4.9, 0.03, 0.22, 0.21 } }, { sides = 24, steps = 3, open = true, fold = folds(0.02, 36) })
	zip(B, shade(a, 0.4), 0.09, 4.84, 3.4)
	B.pair(function(side)
		B.loft(side .. "UpperArm", b, CLOTH, { { 0, 4.3, 0, 0.222, 0.234 }, { 0, 4.27, 0, 0.246, 0.256 }, { 0, 4.12, 0, 0.242, 0.252 }, { 0, 4.09, 0, 0.215, 0.225 } }, { sides = 20, steps = 1 })
	end)
end
function TOP.Shell(B, a, b)
	torso(B, a, CLOTH, 0.06, 0.035, 41)
	hem(B, b, CLOTH, 0.07, 2.94, false)
	sleeves(B, a, CLOTH, 0.205, 0.118, 0.04, 43, { b, false })
	B.loft("UpperTorso", b, CLOTH, { { 0, 4.74, 0.03, 0.27, 0.245 }, { 0, 4.92, 0.03, 0.275, 0.26 }, { 0, 5.12, 0.01, 0.265, 0.265 }, { 0, 5.13, 0.01, 0.24, 0.24 }, { 0, 4.9, 0.03, 0.21, 0.205 } }, { sides = 24, steps = 3, open = true })
	-- Side panels, taped seams, reflective chest band
	band(B, b, CLOTH, 0.06, 0.035, 41, 3.4, 4.32, { 0.15, 0.35 }, "right")
	band(B, b, CLOTH, 0.06, 0.035, 41, 3.4, 4.32, { 0.65, 0.85 }, "left")
	band(B, rgb(232, 236, 240), PLASTIC, 0.062, 0.035, 41, 4.33, 4.46, nil, "tape")
	zip(B, b, 0.07, 4.84, 3.4)
	B.pair(function(side, s)
		B.loft(side .. "UpperArm", rgb(232, 236, 240), PLASTIC, { { 0, 4.12, 0, 0.196, 0.204 }, { 0, 4.11, 0, 0.206, 0.214 }, { 0, 4.05, 0, 0.204, 0.212 }, { 0, 4.04, 0, 0.19, 0.198 } }, { sides = 20, steps = 1 })
		B.slab("UpperTorso", b, PLASTIC, CFrame.new(s * 0.24, 4.12, chest(0.06, 0.24, 4.12) - 0.014) * CFrame.Angles(0, -s * 0.3, 0), V(0.16, 0.02, 0.02), 0.008, { hand = true, fine = true })
	end)
end
function TOP.Armour(B, a, b)
	torso(B, a, CLOTH, 0.05, 0.025, 51)
	hem(B, a, CLOTH, 0.05, 2.96, false)
	sleeves(B, a, CLOTH, 0.19, 0.115, 0.03, 53, { shade(a, 0.2), false })
	B.loft("UpperTorso", shade(a, 0.15), CLOTH, { { 0, 4.76, 0.03, 0.26, 0.24 }, { 0, 4.92, 0.03, 0.262, 0.25 }, { 0, 5.0, 0.02, 0.245, 0.235 }, { 0, 4.88, 0.03, 0.205, 0.2 } }, { sides = 24, steps = 2, open = true })
	-- Chest plates, spine, shoulder and elbow caps
	B.pair(function(side, s)
		B.free("UpperTorso", b, PLASTIC, function(shape, lod)
			for k, box in { { 0.23, 4.36, 0.4, 0.34 }, { 0.2, 4, 0.34, 0.3 } } do
				local y = box[2]
				Shapes.slab(shape, CFrame.new(s * box[1], y, chest(0.05, box[1], y) - 0.012) * CFrame.Angles(0.06 * (3 - k * 2), -s * 0.34, 0), V(box[3], box[4], 0.09), 0.044, if lod == 0 then 20 else 8)
			end
		end, { hand = true, egg = { V(s * 0.24, 4.2, -0.4), V(0.4, 0.6, 0.12) } })
		B.loft(side .. "UpperArm", b, PLASTIC, { { s * 0.05, 4.86, 0, 0.03, 0.03 }, { s * 0.05, 4.83, 0, 0.15, 0.16 }, { s * 0.05, 4.7, 0, 0.225, 0.235, 2.4 }, { s * 0.05, 4.46, 0, 0.225, 0.235, 2.4 }, { s * 0.045, 4.42, 0, 0.205, 0.215, 2.4 } }, { hand = true, sides = 20, steps = 3, open = true })
		B.loft(side .. "UpperArm", shade(b, 0.25), PLASTIC, { { s * 0.03, 4.42, 0, 0.19, 0.2, 2.4 }, { s * 0.03, 4.4, 0, 0.212, 0.222, 2.4 }, { s * 0.02, 4.22, 0, 0.208, 0.218, 2.4 }, { s * 0.02, 4.2, 0, 0.19, 0.2, 2.4 } }, { hand = true, sides = 20, steps = 1 })
		B.ball(side .. "LowerArm", b, PLASTIC, V(s * 0.03, 3.62, 0.075), V(0.17, 0.2, 0.13), { hand = true })
		B.slab(side .. "LowerArm", shade(b, 0.25), PLASTIC, CFrame.new(s * 0.03, 3.3, 0.125) * CFrame.Angles(0.06, 0, 0), V(0.16, 0.36, 0.06), 0.028, { hand = true })
	end)
	B.free("UpperTorso", b, PLASTIC, function(s, lod)
		for k = 0, 5 do
			local y = 3.46 + k * 0.215
			Shapes.slab(s, CFrame.new(0, y, 0.35 + (if k > 2 then 0.03 else 0.015)) * CFrame.Angles(-0.1, 0, 0), V(0.3 + 0.03 * k, 0.17, 0.09), 0.04, if lod == 0 then 16 else 8)
		end
	end, { egg = { V(0, 4, 0.38), V(0.4, 1.2, 0.16) } })
	patch(B, rgb(236, 236, 232), PLASTIC, 0.05, -0.05, 0.05, 4.14, 4.3, 0.03, seven, { fine = true })
end

---------------------------------------------------------------- bottoms

local function hips(B, c: Color3, material: Enum.Material, ease: number, amount: number, seed: number)
	B.loft("LowerTorso", c, material, { { 0, 3.42, 0, 0.34 + ease, 0.22 + ease }, { 0, 3.36, 0, 0.385 + ease, 0.255 + ease, 2.2 }, { 0, 3.1, 0, 0.42 + ease, 0.285 + ease, 2.3 }, { 0, 2.9, 0.005, 0.43 + ease, 0.29 + ease, 2.4 }, { 0, 2.74, 0.005, 0.36 + ease, 0.24 + ease, 2.4 }, { 0, 2.66, 0.005, 0.16, 0.14 } }, { sides = 26, steps = 3, fold = folds(amount, seed) })
end
-- Radius at the hip, above and below the knee, at the calf and at the hem.
local function legs(B, c: Color3, material: Enum.Material, r: { number }, bottom: number, amount: number, seed: number)
	B.pair(function(side, s)
		B.loft(side .. "UpperLeg", c, material, { { 0, 3.12, 0, r[1] * 0.75, r[1] * 0.8 }, { 0, 2.95, 0, r[1] * 0.98, r[1] * 1.05 }, { s * 0.01, 2.6, 0, r[1], r[1] * 1.08 }, { s * 0.01, 2.2, 0, (r[1] + r[2]) / 2, (r[1] + r[2]) / 2 * 1.05 }, { 0, 1.78, -0.005, r[2], r[2] * 1.04 }, { 0, 1.62, -0.005, r[2] * 0.92, r[2] * 0.96 }, { 0, 1.54, 0, r[2] * 0.7, r[2] * 0.74 } }, { hand = true, sides = 22, steps = 4, fold = folds(amount, seed) })
		B.loft(side .. "LowerLeg", c, material, { { 0, 1.8, 0, r[2] * 0.72, r[2] * 0.76 }, { 0, 1.68, -0.005, r[2] * 0.98, r[2] * 1.03 }, { 0, 1.4, 0.01, r[3], r[3] * 1.05 }, { 0, 0.95, 0.01, r[4], r[4] * 1.04 }, { 0, bottom + 0.14, 0, r[5] * 1.05, r[5] * 1.12 }, { 0, bottom, 0, r[5], r[5] * 1.08 }, { 0, bottom + 0.03, 0, r[5] * 0.75, r[5] * 0.8 } }, { sides = 22, steps = 4, open = true, fold = folds(amount * 1.15, seed + 5, 1.5) })
	end)
end
local BOTTOM: { [string]: any } = {}

function BOTTOM.Loose(B, a, b)
	hips(B, a, CLOTH, 0.05, 0.03, 61)
	legs(B, a, CLOTH, { 0.262, 0.236, 0.232, 0.228, 0.225 }, 0.2, 0.075, 62)
	B.pair(function(_, s) -- front pockets
		B.cords("LowerTorso", shade(a, 0.28), CLOTH, { { { s * 0.24, 3.27, -0.31, 0.01 }, { s * 0.36, 3.12, -0.27, 0.01 }, { s * 0.455, 3.05, -0.14, 0.01 } } }, { hand = true, fine = true })
	end)
end
function BOTTOM.Jeans(B, a, b)
	hips(B, a, CLOTH, 0.03, 0.02, 71)
	legs(B, a, CLOTH, { 0.24, 0.198, 0.19, 0.175, 0.17 }, 0.34, 0.05, 72)
	B.pair(function(side, s)
		-- Turned-up hem, side seam in the second colour, stitched pockets
		B.loft(side .. "LowerLeg", tint(a, 0.35), CLOTH, { { 0, 0.5, 0, 0.17, 0.185 }, { 0, 0.49, 0, 0.196, 0.21 }, { 0, 0.33, 0, 0.198, 0.212 }, { 0, 0.32, 0, 0.18, 0.195 } }, { sides = 22, steps = 1 })
		B.cords(side .. "UpperLeg", b, CLOTH, { { { s * 0.244, 2.9, 0, 0.007 }, { s * 0.252, 2.55, 0, 0.007 }, { s * 0.228, 2.15, 0, 0.007 }, { s * 0.206, 1.75, 0, 0.007 } } }, { hand = true, fine = true })
		B.cords("LowerTorso", b, CLOTH, { { { s * 0.22, 3.27, -0.293, 0.007 }, { s * 0.31, 3.14, -0.27, 0.007 }, { s * 0.435, 3.08, -0.12, 0.007 } }, { { s * 0.1, 3.2, 0.32, 0.007 }, { s * 0.1, 3.0, 0.335, 0.007 }, { s * 0.2, 2.93, 0.325, 0.007 }, { s * 0.3, 3.0, 0.295, 0.007 }, { s * 0.3, 3.2, 0.28, 0.007 } } }, { hand = true, fine = true, steps = 1 })
	end)
	B.cords("LowerTorso", b, CLOTH, { { { 0, 3.27, -0.322, 0.008 }, { 0.012, 3.05, -0.328, 0.008 }, { 0, 2.9, -0.322, 0.008 } } }, { fine = true })
end
function BOTTOM.Shorts(B, a, b)
	hips(B, a, CLOTH, 0.055, 0.03, 81)
	B.pair(function(side, s)
		B.loft(side .. "UpperLeg", a, CLOTH, { { 0, 3.12, 0, 0.2, 0.21 }, { 0, 2.95, 0, 0.262, 0.28 }, { s * 0.01, 2.55, 0, 0.275, 0.29 }, { s * 0.015, 2.1, 0, 0.29, 0.3 }, { s * 0.015, 1.84, 0, 0.29, 0.3 }, { s * 0.015, 1.87, 0, 0.2, 0.21 } }, { hand = true, sides = 22, steps = 4, open = true, fold = folds(0.06, 82) })
		-- Socks to mid calf, with two bands
		B.loft(side .. "LowerLeg", b, CLOTH, { { 0, 1.16, 0.02, 0.146, 0.158 }, { 0, 1.14, 0.02, 0.163, 0.175 }, { 0, 1.0, 0.02, 0.152, 0.165 }, { 0, 0.62, 0, 0.116, 0.128 }, { 0, 0.3, 0, 0.112, 0.132 } }, { sides = 26, steps = 3, fold = function(turn)
			return sin(turn * 26) * 0.004
		end })
		B.loft(side .. "LowerLeg", a, CLOTH, { { 0, 1.09, 0.02, 0.152, 0.164 }, { 0, 1.085, 0.02, 0.168, 0.18 }, { 0, 1.035, 0.02, 0.164, 0.177 }, { 0, 1.03, 0.02, 0.15, 0.162 } }, { sides = 20, steps = 1 })
	end)
	B.cords("LowerTorso", b, CLOTH, { { { -0.02, 3.3, -0.315, 0.013 }, { -0.05, 3.18, -0.352, 0.013 }, { -0.06, 3.04, -0.358, 0.013 } }, { { 0.02, 3.3, -0.315, 0.013 }, { 0.04, 3.16, -0.352, 0.013 }, { 0.07, 3.0, -0.358, 0.013 } } }, { fine = true })
end
function BOTTOM.Track(B, a, b)
	hips(B, a, CLOTH, 0.035, 0.02, 91)
	legs(B, a, CLOTH, { 0.238, 0.196, 0.182, 0.15, 0.128 }, 0.36, 0.045, 92)
	B.pair(function(side, s)
		local arc = if s < 0 then { 0.7, 0.8 } else { 0.2, 0.3 }
		B.loft(side .. "UpperLeg", b, CLOTH, { { 0, 2.95, 0, 0.245, 0.262 }, { s * 0.01, 2.6, 0, 0.25, 0.27 }, { s * 0.01, 2.2, 0, 0.229, 0.24 }, { 0, 1.76, 0, 0.208, 0.216 } }, { hand = true, arc = arc, sides = 5, steps = 4, fold = folds(0.045, 92) })
		B.loft(side .. "LowerLeg", b, CLOTH, { { 0, 1.66, 0, 0.206, 0.216 }, { 0, 1.4, 0.01, 0.195, 0.204 }, { 0, 0.95, 0.01, 0.163, 0.169 }, { 0, 0.52, 0, 0.148, 0.156 } }, { hand = true, arc = arc, sides = 5, steps = 4, fold = folds(0.052, 97, 1.5) })
	end)
end
function BOTTOM.Cargo(B, a, b)
	hips(B, a, CLOTH, 0.05, 0.03, 101)
	legs(B, a, CLOTH, { 0.255, 0.222, 0.21, 0.19, 0.155 }, 0.3, 0.07, 102)
	B.pair(function(side, s)
		-- Bellows pocket with a flap and a buckle, and a smaller one on the shin
		B.slab(side .. "UpperLeg", shade(a, 0.06), CLOTH, CFrame.new(s * 0.275, 2.2, 0.01), V(0.12, 0.42, 0.34), 0.05, { hand = true })
		B.slab(side .. "UpperLeg", shade(a, 0.14), CLOTH, CFrame.new(s * 0.288, 2.38, 0.01), V(0.13, 0.12, 0.37), 0.035, { hand = true })
		B.slab(side .. "UpperLeg", b, PLASTIC, CFrame.new(s * 0.355, 2.33, 0.01), V(0.02, 0.07, 0.07), 0.008, { hand = true, fine = true })
		B.slab(side .. "LowerLeg", shade(a, 0.06), CLOTH, CFrame.new(s * 0.2, 1.12, 0.02), V(0.08, 0.28, 0.22), 0.035, { hand = true })
		B.slab(side .. "LowerLeg", shade(a, 0.14), CLOTH, CFrame.new(s * 0.21, 1.24, 0.02), V(0.085, 0.08, 0.24), 0.025, { hand = true })
		B.cords(side .. "LowerLeg", b, CLOTH, { { { s * 0.13, 0.42, -0.09, 0.012 }, { s * 0.19, 0.3, -0.12, 0.012 }, { s * 0.2, 0.18, -0.1, 0.012 } } }, { hand = true, fine = true })
	end)
end
function BOTTOM.Guard(B, a, b)
	hips(B, a, CLOTH, 0.03, 0.015, 111)
	legs(B, a, CLOTH, { 0.232, 0.19, 0.182, 0.158, 0.138 }, 0.34, 0.026, 112)
	B.pair(function(side, s)
		-- Knee armour in three plates that slide over one another
		B.loft(side .. "LowerLeg", b, PLASTIC, { { 0, 1.92, -0.02, 0.1, 0.1 }, { 0, 1.88, -0.03, 0.17, 0.185, 2.5 }, { 0, 1.72, -0.035, 0.205, 0.22, 2.5 }, { 0, 1.58, -0.03, 0.2, 0.215, 2.5 }, { 0, 1.55, -0.03, 0.18, 0.195, 2.5 } }, { arc = { -0.23, 0.23 }, sides = 16, steps = 3 })
		B.loft(side .. "LowerLeg", shade(b, 0.2), PLASTIC, { { 0, 1.56, -0.02, 0.17, 0.185, 2.5 }, { 0, 1.54, -0.025, 0.195, 0.21, 2.5 }, { 0, 1.24, -0.015, 0.18, 0.195, 2.5 }, { 0, 1.2, -0.01, 0.16, 0.175, 2.5 } }, { arc = { -0.2, 0.2 }, sides = 14, steps = 2 })
		B.loft(side .. "UpperLeg", shade(b, 0.2), PLASTIC, { { 0, 2.24, 0, 0.19, 0.2, 2.4 }, { 0, 2.22, -0.01, 0.224, 0.236, 2.4 }, { 0, 1.94, -0.015, 0.21, 0.222, 2.4 }, { 0, 1.9, -0.01, 0.185, 0.195, 2.4 } }, { arc = { -0.2, 0.2 }, sides = 14, steps = 2 })
		B.slab(side .. "UpperLeg", b, PLASTIC, CFrame.new(s * 0.235, 2.6, 0), V(0.05, 0.4, 0.2), 0.022, { hand = true })
		B.cords(side .. "LowerLeg", b, METAL, { { { s * 0.148, 0.75, 0.05, 0.01 }, { s * 0.145, 0.4, 0.04, 0.01 } } }, { hand = true, fine = true })
	end)
end

---------------------------------------------------------------- shoes

-- Heel to toe: { z, height of the middle, half width, half height }.
local LAST = { { 0.27, 0.2, 0.09, 0.1 }, { 0.24, 0.23, 0.145, 0.15 }, { 0.1, 0.25, 0.168, 0.19 }, { -0.08, 0.235, 0.174, 0.17 }, { -0.28, 0.2, 0.19, 0.125 }, { -0.48, 0.17, 0.198, 0.095 }, { -0.63, 0.15, 0.165, 0.072 }, { -0.7, 0.135, 0.08, 0.045 } }

local function sole(B, side: string, c: Color3, thick: number, grow: number, material: Enum.Material?, o: any?)
	local rings = {}
	for k, r in LAST do
		rings[k] = { 0, thick / 2, r[1] + (if k == 1 then 0.035 elseif k == #LAST then -0.03 else 0), r[3] + grow * (if k == 1 or k == #LAST then 0.8 else 1), thick / 2, 5 }
	end
	B.loft(side .. "Foot", c, material or RUBBER, rings, { upright = true, sides = 24, steps = 3, key = (o and o.key) or "" })
end
local function upper(B, side: string, c: Color3, material: Enum.Material, fat: number, lift: number)
	local rings = {}
	for k, r in LAST do
		rings[k] = { 0, r[2] + lift, r[1], r[3] * fat, r[4] * (0.5 + fat * 0.5), 2.4 }
	end
	B.loft(side .. "Foot", c, material, rings, { upright = true, sides = 22, steps = 4 })
end
local function laces(B, side: string, c: Color3, rows: number, z0: number, y0: number, z1: number, y1: number, w: number, r: number)
	local cords = {}
	for k = 0, rows - 1 do
		local t = k / (rows - 1)
		local y, z = y0 + (y1 - y0) * t, z0 + (z1 - z0) * t
		table.insert(cords, { { -w, y - 0.035, z, r }, { -w * 0.4, y + 0.012, z - 0.012, r }, { w * 0.4, y + 0.012, z - 0.012, r }, { w, y - 0.035, z, r } })
	end
	for _, s in { -1, 1 } do -- the bow
		table.insert(cords, { { 0, y1 + 0.03, z1, r }, { s * 0.075, y1 + 0.07, z1 - 0.045, r }, { s * 0.12, y1 + 0.02, z1 - 0.06, r }, { s * 0.03, y1 + 0.02, z1 - 0.015, r } })
	end
	B.cords(side .. "Foot", c, CLOTH, cords, { fine = true, sides = 6 })
end
local function collar(B, side: string, c: Color3, top: number, r: number, fat: number)
	B.loft(side .. "Foot", c, CLOTH, { { 0, 0.3, 0.06, r * 0.98, r * 1.25, 2.2 }, { 0, top - 0.05, 0.03, r + fat, r * 1.12 + fat, 2.2, 0.12 }, { 0, top, 0.03, r + fat * 0.7, r * 1.1 + fat * 0.7, 2.2, 0.12 }, { 0, top - 0.06, 0.03, r * 0.72, r * 0.8, 2.2, 0.12 } }, { sides = 20, steps = 3, open = true })
end
local function stitch(B, side: string, c: Color3, y: number, grow: number)
	local cords = {}
	for _, s in { -1, 1 } do
		local row = {}
		for k = 2, #LAST - 1 do
			table.insert(row, { s * (LAST[k][3] + grow), y, LAST[k][1], 0.007 })
		end
		table.insert(cords, row)
	end
	B.cords(side .. "Foot", c, CLOTH, cords, { fine = true, sides = 5 })
end

local SHOES: { [string]: any } = {}
function SHOES.Canvas(B, a, b)
	B.pair(function(side)
		sole(B, side, b, 0.11, 0.012)
		sole(B, side, shade(b, 0.55), 0.028, 0.016, nil, { key = "t" })
		upper(B, side, a, CLOTH, 0.96, 0)
		collar(B, side, shade(a, 0.12), 0.46, 0.135, 0.016)
		B.ball(side .. "Foot", b, RUBBER, V(0, 0.12, -0.58), V(0.165, 0.1, 0.14), {})
		laces(B, side, b, 5, -0.36, 0.3, -0.12, 0.44, 0.07, 0.014)
		stitch(B, side, shade(b, 0.2), 0.12, 0)
	end)
end
function SHOES.Puffy(B, a, b)
	B.pair(function(side)
		sole(B, side, rgb(176, 122, 70), 0.13, 0.026)
		upper(B, side, a, LEATHER, 1.08, 0.01)
		collar(B, side, shade(a, 0.08), 0.5, 0.15, 0.036)
		-- Fat tongue, toe cap, side panel
		B.slab(side .. "Foot", b, CLOTH, CFrame.new(0, 0.46, -0.16) * CFrame.Angles(-0.75, 0, 0), V(0.2, 0.1, 0.36), 0.045, {})
		B.pair(function(_, s)
			B.cords(side .. "Foot", b, LEATHER, { { { s * 0.185, 0.17, 0.1, 0.022 }, { s * 0.196, 0.26, -0.06, 0.026 }, { s * 0.2, 0.18, -0.24, 0.024 }, { s * 0.195, 0.3, -0.3, 0.012 } } }, { hand = true, key = side })
		end)
		laces(B, side, tint(b, 0.6), 5, -0.42, 0.29, -0.16, 0.46, 0.085, 0.022)
		stitch(B, side, tint(a, 0.4), 0.16, 0.016)
	end)
end
function SHOES.High(B, a, b)
	B.pair(function(side)
		sole(B, side, b, 0.12, 0.016)
		upper(B, side, a, LEATHER, 1, 0)
		collar(B, side, a, 0.72, 0.142, 0.022)
		B.ball(side .. "Foot", b, RUBBER, V(0, 0.13, -0.57), V(0.175, 0.1, 0.15), {})
		B.slab(side .. "Foot", b, CLOTH, CFrame.new(0, 0.6, -0.13) * CFrame.Angles(-1.25, 0, 0), V(0.15, 0.05, 0.36), 0.022, {})
		laces(B, side, b, 7, -0.38, 0.29, -0.15, 0.68, 0.078, 0.015)
		B.pair(function(_, s)
			B.ball(side .. "Foot", b, PLASTIC, V(s * 0.166, 0.53, 0.04), V(0.014, 0.06, 0.06), { hand = true, fine = true, key = side })
		end)
		stitch(B, side, shade(b, 0.2), 0.14, 0.006)
	end)
end
function SHOES.Trail(B, a, b)
	B.pair(function(side)
		B.free(side .. "Foot", shade(a, 0.55), RUBBER, function(s) -- lugs
			for k = 0, 8 do
				for _, x in { -0.1, 0.1 } do
					Shapes.slab(s, CFrame.new(x, 0.02, 0.22 - k * 0.1), V(0.13, 0.04, 0.055), 0.01, 8)
				end
			end
		end, { fine = true })
		local rings = {}
		for k, r in LAST do
			rings[k] = { 0, 0.105, r[1] + (if k == 1 then 0.06 elseif k == #LAST then -0.02 else 0), r[3] + 0.03, 0.07 + 0.018 * cos(k * 1.7), 3.2 }
		end
		B.loft(side .. "Foot", tint(b, 0.15), RUBBER, rings, { upright = true, sides = 22, steps = 3 })
		upper(B, side, a, CLOTH, 0.98, 0.03)
		collar(B, side, b, 0.5, 0.138, 0.024)
		B.ball(side .. "Foot", b, RUBBER, V(0, 0.19, -0.6), V(0.15, 0.09, 0.12), {})
		B.cords(side .. "Foot", b, CLOTH, { { { -0.05, 0.42, 0.24, 0.016 }, { -0.04, 0.56, 0.3, 0.016 }, { 0.04, 0.56, 0.3, 0.016 }, { 0.05, 0.42, 0.24, 0.016 } } }, { fine = true })
		B.pair(function(_, s)
			B.cords(side .. "Foot", b, PLASTIC, { { { s * 0.172, 0.2, 0.12, 0.012 }, { s * 0.185, 0.3, -0.02, 0.018 }, { s * 0.195, 0.2, -0.16, 0.018 }, { s * 0.19, 0.27, -0.3, 0.012 } } }, { hand = true, key = side })
		end)
		laces(B, side, b, 5, -0.38, 0.32, -0.13, 0.46, 0.075, 0.014)
	end)
end

---------------------------------------------------------------- helmets, hats and glasses

local WEAR: { [string]: any } = {}
local DARK = rgb(30, 31, 35)

local function strap(B, c: Color3)
	B.pair(function(_, s)
		B.cords("Head", c, CLOTH, { { { s * 0.48, 5.62, -0.1, 0.016 }, { s * 0.46, 5.3, -0.12, 0.016 }, { s * 0.34, 5.02, -0.18, 0.016 }, { s * 0.1, 4.9, -0.24, 0.016 }, { 0, 4.89, -0.25, 0.016 } }, { { s * 0.48, 5.6, 0.2, 0.014 }, { s * 0.46, 5.3, 0, 0.014 }, { s * 0.45, 5.22, -0.11, 0.014 } } }, { hand = true, fine = true })
	end)
	B.slab("Head", DARK, PLASTIC, CFrame.new(0.2, 4.945, -0.22) * CFrame.Angles(0, 0, 0.35), V(0.11, 0.05, 0.05), 0.015, { fine = true })
end

function WEAR.Beanie(B, a, b)
	B.loft("Head", a, CLOTH, { { 0, up(5.74), 0.02, 0.51, 0.54, 2.1, -0.3 }, { 0, up(5.9), 0.03, 0.5, 0.53, 2.1, -0.2 }, { 0, up(6.06), 0.05, 0.43, 0.46, 2, -0.1 }, { 0, up(6.2), 0.08, 0.28, 0.31 }, { 0, up(6.27), 0.1, 0.1, 0.12 }, { 0, up(6.28), 0.1, 0.01, 0.01 } }, { sides = 48, steps = 3, fold = function(turn, along)
		return sin(turn * 30) * 0.008 + noise(turn * 2, along * 2) * 0.03
	end })
	B.loft("Head", shade(a, 0.1), CLOTH, { { 0, up(5.84), 0.02, 0.5, 0.53, 2.1, -0.3 }, { 0, up(5.83), 0.02, 0.548, 0.578, 2.1, -0.3 }, { 0, up(5.64), 0.02, 0.548, 0.578, 2.1, -0.3 }, { 0, up(5.62), 0.02, 0.5, 0.53, 2.1, -0.3 } }, { sides = 60, steps = 2, open = true, fold = function(turn)
		return sin(turn * 44) * 0.007
	end })
	B.slab("Head", b, CLOTH, CFrame.new(0.2, up(5.9), -0.515) * CFrame.Angles(-0.05, -0.38, 0), V(0.16, 0.11, 0.03), 0.01, {})
end
function WEAR.Cap(B, a, b)
	B.loft("Head", a, CLOTH, { { 0, up(5.72), 0.02, 0.5, 0.53, 2.1, -0.16 }, { 0, up(5.9), 0.03, 0.495, 0.525, 2.1, -0.08 }, { 0, up(6.06), 0.03, 0.42, 0.45 }, { 0, up(6.16), 0.03, 0.26, 0.28 }, { 0, up(6.19), 0.03, 0.02, 0.02 } }, { sides = 30, steps = 3 })
	B.free("Head", b, CLOTH, function(s, lod) -- the peak: a bent half moon
		local n = if lod == 0 then 14 else 6
		for _, face in { 1, -1 } do
			for i = 0, n - 1 do
				for j = 0, 4 do
					local function at(p: number, q: number): Vector3
						local t = (p / n - 0.5) * pi * 0.86
						local reach = 0.5 + q / 5 * 0.42 * cos(t) ^ 0.6
						local x = sin(t) * (0.5 + q / 5 * 0.05)
						return V(x, up(5.8) - (x * 1.1) ^ 2 * 0.42 - (reach - 0.5) * 0.18 + face * 0.014, 0.03 - reach * cos(t) ^ 0.75)
					end
					local p1, p2, p3, p4 = at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)
					local normal = (p2 - p1):Cross(p4 - p1)
					if normal.Magnitude > 1e-7 then
						normal = normal.Unit
						Shapes.patch(s, p1, p2, p3, p4, if normal.Y * face < 0 then -normal else normal)
					end
				end
			end
		end
	end, { egg = { V(0, up(5.74), -0.62), V(0.85, 0.06, 0.6) } })
	B.ball("Head", b, CLOTH, V(0, up(6.2), 0.03), V(0.035, 0.02, 0.035), { fine = true })
	B.slab("Head", b, CLOTH, CFrame.new(0, up(5.95), -0.495) * CFrame.Angles(0.16, 0, 0), V(0.24, 0.17, 0.04), 0.03, {})
end
function WEAR.Bucket(B, a, b)
	B.loft("Head", a, PLASTIC, { { 0, up(5.6), 0.05, 0.53, 0.58, 2.2, -0.12 }, { 0, up(5.64), 0.05, 0.572, 0.625, 2.2, -0.12 }, { 0, up(5.86), 0.05, 0.575, 0.625, 2.2, -0.05 }, { 0, up(6.08), 0.05, 0.5, 0.55, 2.1 }, { 0, up(6.23), 0.05, 0.32, 0.36 }, { 0, up(6.29), 0.05, 0.02, 0.02 } }, { sides = 34, steps = 4, open = true })
	B.loft("Head", DARK, RUBBER, { { 0, up(5.63), 0.05, 0.57, 0.62, 2.2, -0.12 }, { 0, up(5.6), 0.05, 0.585, 0.636, 2.2, -0.12 }, { 0, up(5.57), 0.05, 0.56, 0.61, 2.2, -0.12 }, { 0, up(5.6), 0.05, 0.47, 0.5, 2.2, -0.12 } }, { sides = 30, steps = 2, open = true })
	B.free("Head", DARK, PLASTIC, function(s, lod) -- vents
		for _, v in { { -0.13, 0.9 }, { 0.13, 0.9 }, { -0.13, 0.25 }, { 0.13, 0.25 }, { -0.13, -0.4 }, { 0.13, -0.4 } } do
			local a2 = v[2]
			local y, z = up(5.72) + cos(a2) * 0.56, 0.05 - sin(a2) * 0.58
			Shapes.slab(s, CFrame.new(v[1], y - 0.005, z) * CFrame.Angles(-a2, 0, 0) * CFrame.Angles(0, 0, -v[1] * 0.8), V(0.075, 0.035, 0.25), 0.017, if lod == 0 then 14 else 8)
		end
	end, {})
	B.free("Head", b, PLASTIC, function(s) -- a band of paint over the middle
		for k = 0, 16 do
			local p1, p2 = -1.15 + k / 16.99 * 2.6, -1.15 + (k + 1) / 16.99 * 2.6
			local function at(p: number, x: number): Vector3
				return V(x, up(5.72) + cos(p) * 0.572 * (1 - (x * 0.35) ^ 2), 0.05 - sin(p) * 0.628)
			end
			local q1, q2, q3, q4 = at(p1, -0.045), at(p1, 0.045), at(p2, 0.045), at(p2, -0.045)
			local n = (q2 - q1):Cross(q4 - q1).Unit
			Shapes.patch(s, q1, q2, q3, q4, if n:Dot(q1 - V(0, 5.6, 0.05)) < 0 then -n else n)
		end
	end, { fine = true })
	strap(B, DARK)
end
function WEAR.Cans(B, a, b)
	local arc = {}
	for k = -6, 6 do
		local t = k / 6 * 1.42
		table.insert(arc, { sin(t) * 0.56, up(5.55) + cos(t) * 0.66, 0.04, 0.035 })
	end
	B.cords("Head", a, PLASTIC, { arc }, { sides = 10, steps = 2 })
	B.pair(function(_, s)
		B.slab("Head", a, PLASTIC, CFrame.new(s * 0.565, up(5.47), 0.04), V(0.13, 0.36, 0.32), 0.06, { hand = true })
		B.slab("Head", DARK, LEATHER, CFrame.new(s * 0.495, up(5.47), 0.04), V(0.09, 0.32, 0.28), 0.042, { hand = true })
		B.ball("Head", b, METAL, V(s * 0.632, up(5.47), 0.04), V(0.012, 0.09, 0.09), { hand = true })
	end)
end
function WEAR.Full(B, a, b)
	-- Crown, then the sides and chin bar with the face left open between them
	B.loft("Head", a, PLASTIC, { { 0, up(5.7), 0.05, 0.6, 0.655, 2.3, -0.1 }, { 0, up(5.86), 0.05, 0.605, 0.66, 2.3, -0.05 }, { 0, up(6.08), 0.05, 0.53, 0.585, 2.2 }, { 0, up(6.25), 0.05, 0.35, 0.39 }, { 0, up(6.32), 0.05, 0.02, 0.02 } }, { sides = 34, steps = 4, open = true })
	B.loft("Head", a, PLASTIC, { { 0, 4.9, 0.02, 0.46, 0.52, 2.4 }, { 0, 4.95, 0.02, 0.53, 0.59, 2.4 }, { 0, 5.2, 0.03, 0.585, 0.64, 2.4 }, { 0, 5.5, 0.05, 0.6, 0.655, 2.3 }, { 0, up(5.72), 0.05, 0.6, 0.655, 2.3, -0.1 } }, { arc = { 0.17, 0.83 }, sides = 30, steps = 3 })
	B.loft("Head", a, PLASTIC, { { 0, 4.9, -0.12, 0.46, 0.46, 2.6 }, { 0, 4.95, -0.14, 0.53, 0.53, 2.6 }, { 0, 5.12, -0.16, 0.565, 0.56, 2.6 }, { 0, 5.24, -0.14, 0.565, 0.54, 2.6 }, { 0, 5.27, -0.12, 0.53, 0.48, 2.6 } }, { arc = { -0.24, 0.24 }, sides = 24, steps = 3 })
	B.loft("Head", b:Lerp(rgb(22, 26, 32), 0.55), M.Glass, { { 0, 5.18, -0.02, 0.54, 0.6, 2.4 }, { 0, 5.4, 0, 0.565, 0.625, 2.4 }, { 0, up(5.66), 0.02, 0.57, 0.63, 2.4, -0.1 }, { 0, up(5.76), 0.03, 0.56, 0.62, 2.4, -0.1 } }, { arc = { -0.21, 0.21 }, sides = 20, steps = 3, alpha = 0.12, shine = 0.25 })
	-- Peak, paint, vents
	B.slab("Head", b, PLASTIC, CFrame.new(0, up(6.0), -0.76) * CFrame.Angles(0.22, 0, 0), V(0.72, 0.055, 0.42), 0.026, {})
	B.pair(function(_, s)
		B.loft("Head", b, PLASTIC, { { 0, 5.24, 0.03, 0.592, 0.647, 2.4 }, { 0, 5.42, 0.045, 0.608, 0.663, 2.35 }, { 0, 5.6, 0.05, 0.61, 0.665, 2.3 } }, { hand = true, arc = if s < 0 then { 0.56, 0.8 } else { 0.2, 0.44 }, sides = 12, steps = 3 })
		B.slab("Head", DARK, PLASTIC, CFrame.new(s * 0.19, 5.08, -0.695) * CFrame.Angles(0, s * -0.22, s * 0.2), V(0.17, 0.05, 0.04), 0.015, { hand = true, fine = true })
		B.ball("Head", DARK, METAL, V(s * 0.6, up(5.56), -0.04), V(0.03, 0.055, 0.055), { hand = true, fine = true })
	end)
end
function WEAR.Aero(B, a, b)
	local rings = { { 0.92, 5.78, 0.03, 0.04 }, { 0.78, 5.79, 0.16, 0.13 }, { 0.5, 5.79, 0.36, 0.27 }, { 0.2, 5.77, 0.53, 0.42 }, { -0.1, 5.75, 0.585, 0.5 }, { -0.38, 5.74, 0.535, 0.45 }, { -0.56, 5.76, 0.38, 0.33 }, { -0.64, 5.8, 0.16, 0.15 }, { -0.665, 5.81, 0.02, 0.02 } }
	local own = {}
	for k, r in rings do
		own[k] = { 0, up(r[2]) + 0.06, r[1], r[3], r[4], 2.3 }
	end
	B.loft("Head", a, PLASTIC, own, { upright = true, sides = 34, steps = 4 })
	B.free("Head", b, PLASTIC, function(s, lod)
		for _, x in { -0.2, 0, 0.2 } do -- three long vents
			Shapes.slab(s, CFrame.new(x, up(6.255) - x * x * 1.2, 0.08) * CFrame.Angles(0.1, 0, -x * 0.9), V(0.075, 0.09, 0.55), 0.035, if lod == 0 then 14 else 8)
		end
	end, {})
	B.loft("Head", b:Lerp(rgb(20, 24, 30), 0.5), M.Glass, { { 0, 5.28, -0.03, 0.5, 0.56, 2.4 }, { 0, 5.46, -0.02, 0.535, 0.59, 2.4 }, { 0, up(5.68), 0, 0.555, 0.61, 2.4, -0.06 } }, { arc = { -0.23, 0.23 }, sides = 20, steps = 3, alpha = 0.15, shine = 0.3 })
	B.pair(function(_, s)
		B.slab("Head", a, PLASTIC, CFrame.new(s * 0.52, 5.44, 0.1) * CFrame.Angles(0.15, 0, s * 0.06), V(0.09, 0.5, 0.42), 0.04, { hand = true })
	end)
	strap(B, DARK)
end

local EYES: { [string]: any } = {}
function EYES.Shades(B, a, b)
	local y, w = up(5.5), 0.178
	B.pair(function(_, s)
		local z = front(w, 5.5) - 0.045
		B.slab("Head", a, PLASTIC, CFrame.new(s * w, y, z) * CFrame.Angles(0, -s * 0.24, 0), V(0.29, 0.21, 0.045), 0.02, { hand = true })
		B.slab("Head", b:Lerp(rgb(16, 18, 22), 0.4), M.Glass, CFrame.new(s * w, y, z - 0.012) * CFrame.Angles(0, -s * 0.24, 0), V(0.235, 0.155, 0.045), 0.018, { hand = true, shine = 0.25 })
		B.cords("Head", a, PLASTIC, { { { s * 0.31, y + 0.05, z + 0.05, 0.019 }, { s * 0.45, y + 0.045, -0.2, 0.019 }, { s * 0.485, y + 0.02, 0.05, 0.017 }, { s * 0.48, y - 0.05, 0.12, 0.013 } } }, { hand = true })
	end)
	B.cords("Head", a, PLASTIC, { { { -0.06, y + 0.03, front(0, 5.5) - 0.04, 0.019 }, { 0, y + 0.05, front(0, 5.5) - 0.05, 0.019 }, { 0.06, y + 0.03, front(0, 5.5) - 0.04, 0.019 } } }, {})
end
function EYES.Wrap(B, a, b)
	local rx, rz, cz = skull(5.5)
	B.loft("Head", b, M.Glass, { { 0, up(5.38), cz - 0.01, rx + 0.02, rz + 0.035, 2.4 }, { 0, up(5.48), cz - 0.02, rx + 0.045, rz + 0.06, 2.4 }, { 0, up(5.6), cz - 0.015, rx + 0.04, rz + 0.05, 2.4 } }, { arc = { -0.2, 0.2 }, sides = 20, steps = 3, shine = 0.35, alpha = 0.05 })
	B.loft("Head", a, PLASTIC, { { 0, up(5.585), cz - 0.015, rx + 0.03, rz + 0.045, 2.4 }, { 0, up(5.595), cz - 0.015, rx + 0.056, rz + 0.07, 2.4 }, { 0, up(5.635), cz - 0.01, rx + 0.052, rz + 0.066, 2.4 }, { 0, up(5.645), cz - 0.01, rx + 0.025, rz + 0.04, 2.4 } }, { arc = { -0.27, 0.27 }, sides = 22, steps = 1 })
end
function EYES.Goggles(B, a, b)
	local rx, rz, cz = skull(5.5)
	B.loft("Head", a, RUBBER, { { 0, up(5.31), cz - 0.02, rx - 0.02, rz + 0.01, 2.5 }, { 0, up(5.33), cz - 0.05, rx + 0.03, rz + 0.07, 2.5 }, { 0, up(5.69), cz - 0.04, rx + 0.035, rz + 0.07, 2.5 }, { 0, up(5.71), cz - 0.02, rx - 0.02, rz + 0.01, 2.5 } }, { arc = { -0.19, 0.19 }, sides = 20, steps = 2 })
	B.loft("Head", b, M.Glass, { { 0, up(5.36), cz - 0.05, rx + 0.02, rz + 0.075, 2.5 }, { 0, up(5.5), cz - 0.06, rx + 0.045, rz + 0.1, 2.5 }, { 0, up(5.66), cz - 0.05, rx + 0.025, rz + 0.08, 2.5 } }, { arc = { -0.165, 0.165 }, sides = 18, steps = 3, shine = 0.4 })
	B.loft("Head", shade(a, 0.2), CLOTH, { { 0, up(5.44), cz, rx + 0.03, rz + 0.03, 2.3 }, { 0, up(5.445), cz, rx + 0.065, rz + 0.065, 2.3 }, { 0, up(5.575), cz, rx + 0.07, rz + 0.07, 2.3 }, { 0, up(5.58), cz, rx + 0.03, rz + 0.03, 2.3 } }, { arc = { 0.17, 0.83 }, sides = 26, steps = 1 })
end

---------------------------------------------------------------- pads and bags

local ELBOW = { Hoodie = 0.222, Tee = 0.13, Sweat = 0.212, SkateJacket = 0.216, Wind = 0.212, Shell = 0.196, Armour = 0.18 }
local KNEE = { Loose = 0.25, Jeans = 0.212, Shorts = 0.185, Track = 0.21, Cargo = 0.238, Guard = 0.225 }
local function cappedPad(B, limb: string, y: number, z: number, w: number, a: Color3, b: Color3, facing: number)
	local r = w / 2
	B.loft(limb, a, CLOTH, { { 0, y + 0.24, 0, r * 0.98, r * 1.02 }, { 0, y + 0.22, 0, r * 1.14, r * 1.18, 2.3 }, { 0, y - 0.22, 0, r * 1.12, r * 1.16, 2.3 }, { 0, y - 0.24, 0, r * 0.96, r } }, { sides = 18, steps = 1, fold = folds(0.02, y) })
	B.loft(limb, b, PLASTIC, { { 0, y + 0.17, z * 0.6, r * 0.5, 0.05 }, { 0, y + 0.1, z, r * 0.85, 0.12, 2.6 }, { 0, y - 0.02, z * 1.12, r * 0.92, 0.14, 2.6 }, { 0, y - 0.13, z, r * 0.8, 0.11, 2.6 }, { 0, y - 0.19, z * 0.6, r * 0.45, 0.05 } }, { sides = 18, steps = 3 })
	B.free(limb, shade(a, 0.35), RUBBER, function(s) -- two straps
		for _, dy in { 0.15, -0.15 } do
			local ring = {}
			for k = 0, 16 do
				local t = k / 16 * pi * 2
				table.insert(ring, { sin(t) * r * 1.17, y + dy, cos(t) * r * 1.2, 0.022 })
			end
			Shapes.cord(s, ring, 5, 1)
		end
	end, { fine = true })
end
local PADS: { [string]: any } = {}
function PADS.Gloves(B, a, b)
	B.pair(function(side, s)
		Tailor.hand(B, side, s, a, LEATHER, 1.16)
		B.loft(side .. "LowerArm", b, CLOTH, { { 0, 2.94, 0, 0.1, 0.108 }, { 0, 2.92, 0, 0.135, 0.142 }, { 0, 2.78, 0, 0.126, 0.134 }, { 0, 2.75, 0, 0.09, 0.1 } }, { sides = 18, steps = 1 })
		B.slab(side .. "Hand", b, PLASTIC, CFrame.new(-s * 0.095, 2.6, 0.005), V(0.05, 0.17, 0.2), 0.022, { hand = true })
	end)
end
function PADS.Knees(B, a, b, top, bottom)
	local elbow, knee = ELBOW[top], KNEE[bottom]
	B.pair(function(side)
		if bottom ~= "Guard" then -- those have their own
			cappedPad(B, side .. "LowerLeg", 1.68, -knee * 0.95, knee * 2, a, b, -1)
		end
		if top ~= "Armour" then
			cappedPad(B, side .. "LowerArm", 3.6, elbow * 0.95, elbow * 2, a, b, 1)
		end
	end)
end
function PADS.FullSet(B, a, b, top, bottom)
	PADS.Knees(B, a, b, top, bottom)
	PADS.Gloves(B, a, b)
	B.pair(function(side, s)
		B.slab(side .. "LowerArm", b, PLASTIC, CFrame.new(s * 0.13, 2.9, 0) * CFrame.Angles(0, 0, s * 0.06), V(0.04, 0.34, 0.12), 0.018, { hand = true })
	end)
end

local BACK: { [string]: any } = {}
function BACK.HipBag(B, a, b)
	B.slab("UpperTorso", a, CLOTH, CFrame.new(0.05, 4.05, 0.5) * CFrame.Angles(0.05, 0, -0.45), V(0.72, 0.32, 0.2), 0.09, {})
	B.slab("UpperTorso", b, PLASTIC, CFrame.new(0.05, 4.1, 0.605) * CFrame.Angles(0.05, 0, -0.45), V(0.5, 0.022, 0.02), 0.008, { fine = true })
	B.cords("UpperTorso", shade(a, 0.25), CLOTH, { { { -0.3, 4.2, 0.46, 0.03 }, { -0.5, 4.52, 0.3, 0.03 }, { -0.42, 4.76, 0, 0.03 }, { -0.28, 4.62, -0.34, 0.03 }, { 0, 4.3, -0.455, 0.03 }, { 0.3, 3.95, -0.4, 0.03 }, { 0.58, 3.72, -0.1, 0.03 }, { 0.5, 3.75, 0.3, 0.03 }, { 0.36, 3.9, 0.46, 0.03 } } }, { sides = 6, steps = 3 })
end
function BACK.Pack(B, a, b)
	B.slab("UpperTorso", a, CLOTH, CFrame.new(0, 4.02, 0.56) * CFrame.Angles(-0.04, 0, 0), V(0.78, 1.16, 0.38), 0.14, {})
	B.slab("UpperTorso", shade(a, 0.08), CLOTH, CFrame.new(0, 3.78, 0.77), V(0.58, 0.5, 0.14), 0.06, {})
	B.loft("UpperTorso", shade(a, 0.05), CLOTH, { { -0.4, 4.63, 0.55, 0.02, 0.02 }, { 0, 4.63, 0.55, 0.4, 0.17, 3 }, { 0, 4.72, 0.55, 0.37, 0.13, 3 }, { 0, 4.76, 0.55, 0.3, 0.06, 3 } }, { sides = 18, steps = 2 })
	B.pair(function(_, s)
		B.cords("UpperTorso", b, CLOTH, { { { s * 0.3, 4.52, 0.42, 0.045 }, { s * 0.36, 4.82, 0.12, 0.05 }, { s * 0.36, 4.68, -0.24, 0.05 }, { s * 0.36, 4.3, -0.4, 0.048 }, { s * 0.42, 3.9, -0.34, 0.04 }, { s * 0.55, 3.62, -0.05, 0.032 }, { s * 0.44, 3.55, 0.36, 0.03 } } }, { hand = true, sides = 8 })
		B.slab("UpperTorso", b, LEATHER, CFrame.new(s * 0.18, 4.4, 0.765), V(0.07, 0.42, 0.03), 0.012, { hand = true, fine = true })
	end)
	B.loft("UpperTorso", rgb(196, 202, 208), METAL, { { 0.47, 3.6, 0.56, 0.09, 0.09 }, { 0.47, 3.98, 0.56, 0.09, 0.09 }, { 0.47, 4.02, 0.56, 0.05, 0.05 }, { 0.47, 4.1, 0.56, 0.05, 0.05 } }, { sides = 14, steps = 1 })
end
function BACK.Bib(B, a, b, ease)
	for _, back in { false, true } do
		patch(B, a, CLOTH, ease, -0.3, 0.3, 3.86, 4.42, 0.05, nil, { back = back, key = `p{back}{ease}` })
		patch(B, b, PLASTIC, ease, -0.3, 0.3, 4.36, 4.42, 0.058, nil, { back = back, key = `s{back}{ease}` })
		patch(B, rgb(24, 25, 28), PLASTIC, ease, -0.13, 0.13, 3.91, 4.33, 0.06, if back then function(u, v)
			return seven(1 - u, v)
		end else function(u, v)
			return seven(1 - u, v)
		end, { back = back, key = `n{back}{ease}` })
	end
end

local EASE = { Hoodie = 0.085, Tee = 0.075, Sweat = 0.075, SkateJacket = 0.095, Wind = 0.09, Shell = 0.075, Armour = 0.075 }

---------------------------------------------------------------- the whole rider

-- Every piece of a rider wearing `equipped`, dyed with `dyes` (see Catalog.pack).
function Tailor.rider(equipped: { [string]: string }, dyes: { [string]: { number } }?): { Piece }
	local function worn(slot: string): any
		return Catalog.worn(equipped, slot)
	end
	local list = {}
	local function take(style: string, cut: any, ...)
		local B = table_(style)
		cut(B, ...)
		table.move(B.list, 1, #B.list, #list + 1, list)
	end
	local skin, head = worn("Skin").color, worn("Shape")
	form = head
	local top, bottom, shoes, hat, eyes, pads, back = worn("Top"), worn("Bottom"), worn("Shoes"), worn("Headwear"), worn("Eyewear"), worn("Pads"), worn("Back")
	local hair = worn("Hair")
	local hairColor = Catalog.colors(hair, dyes)
	local ta, tb = Catalog.colors(top, dyes)
	local gloved = pads.id == "Gloves" or pads.id == "FullSet"
	local cover = if hat.id == "Full" or hat.id == "Aero" then 2 elseif hat.id == "BareHead" or hat.id == "Cans" then 0 else 1

	take("Flesh", flesh, skin, top.id == "Tee", bottom.id == "Shorts", not gloved)
	take(`Face{head.id}{worn("Face").id}`, face, worn("Face"), skin, hairColor)
	take(`Hair{head.id}{hair.id}{cover}`, HAIR[hair.id], hairColor, cover, tb)
	take(top.id, if top.id == "SkateJacket" then TOP.Skate else TOP[top.id], ta, tb)
	local a, b = Catalog.colors(bottom, dyes)
	take(bottom.id, BOTTOM[bottom.id], a, b)
	a, b = Catalog.colors(shoes, dyes)
	take(shoes.id, if shoes.id == "TrailShoe" then SHOES.Trail else SHOES[shoes.id], a, b)
	if WEAR[hat.id] then
		a, b = Catalog.colors(hat, dyes)
		take(`{hat.id}{head.id}`, WEAR[hat.id], a, b)
	end
	if EYES[eyes.id] and cover < 2 then
		a, b = Catalog.colors(eyes, dyes)
		take(`{eyes.id}{head.id}`, EYES[eyes.id], a, b)
	end
	if PADS[pads.id] then
		a, b = Catalog.colors(pads, dyes)
		take(pads.id .. (if pads.id == "Gloves" then "" else top.id .. bottom.id), PADS[pads.id], a, b, top.id, bottom.id)
	end
	if BACK[back.id] then
		a, b = Catalog.colors(back, dyes)
		take(back.id, BACK[back.id], a, b, EASE[top.id])
	end
	return list
end

---------------------------------------------------------------- the board

local GRIP = rgb(33, 34, 38)

-- The deck as a surface: `u` runs edge to edge and `v` nose to tail, both from -1 to 1.
local function deckShape(shape: any)
	local W, L = shape.width, shape.length
	local flat = L * 0.6
	local y0 = Board.DeckHeight - 0.05
	local D = {}
	function D.half(z: number): number
		local d = abs(z)
		local r = W / 2 * (if shape.pin and z > 0 then 1.9 else 1.12)
		local from = L / 2 - r
		local wide = W / 2
		if d > from then
			wide *= math.sqrt(math.max(1 - ((d - from) / r) ^ 2, 0))
		end
		-- A waist between the trucks, so it does not look sawn from a plank
		return math.max(wide * (1 - 0.045 * cos(math.clamp(z / (L / 2), -1, 1) * pi) ^ 2), 0.012)
	end
	function D.at(u: number, v: number, off: number): Vector3
		local z = L / 2 * v
		local x = D.half(z) * u
		local d = abs(z) - flat / 2
		local y = y0 + off + 0.075 * (x / (W / 2)) ^ 2 -- concave
		if d > 0 then
			local kick = math.tan(math.rad(if z < 0 then shape.nose else shape.tail))
			y += kick * d * math.min(d / 0.5, 1) ^ 0.7
		end
		return V(x, y, z)
	end
	function D.normal(u: number, v: number, off: number): Vector3
		local e = 0.01
		local a = D.at(math.min(u + e, 1), v, off) - D.at(math.max(u - e, -1), v, off)
		local b = D.at(u, math.min(v + e, 0.995), off) - D.at(u, math.max(v - e, -0.995), off)
		local n = b:Cross(a)
		return if n.Magnitude > 1e-9 then (if n.Y < 0 then -n else n).Unit else Vector3.yAxis
	end
	-- Rows bunch up toward the ends, where the outline turns fastest.
	function D.row(k: number, n: number): number
		return -cos(k / n * pi) * 0.86 + (k / n * 2 - 1) * 0.14
	end
	return D
end

-- Covers part of the deck, above or below it. `inside(x, z)` in -1..1 says which cells to keep.
local function sheet(s: any, D: any, off: number, down: boolean, nu: number, nv: number, inset: number, inside: ((number, number) -> boolean)?)
	local flip = if down then -1 else 1
	for j = 0, nv - 1 do
		local v0, v1 = D.row(j, nv), D.row(j + 1, nv)
		for i = 0, nu - 1 do
			local u0, u1 = (i / nu * 2 - 1) * inset, ((i + 1) / nu * 2 - 1) * inset
			if not inside or inside((u0 + u1) / 2, (v0 + v1) / 2) then
				Shapes.patch(s, D.at(u0, v0, off), D.at(u1, v0, off), D.at(u1, v1, off), D.at(u0, v1, off), nil, { D.normal(u0, v0, off) * flip, D.normal(u1, v0, off) * flip, D.normal(u1, v1, off) * flip, D.normal(u0, v1, off) * flip })
			end
		end
	end
end

-- What is painted under the deck. x is edge to edge, z nose to tail.
local INK: { [string]: (number, number) -> boolean } = {
	stripe = function(x, z)
		return abs(x) < 0.3 or abs(abs(x) - 0.44) < 0.045
	end,
	split = function(x, z)
		return z > 0.06 + x * 0.24 or abs(z - x * 0.24 + 0.05) < 0.02
	end,
	chevron = function(x, z)
		return (z * 3.2 + abs(x) * 0.9) % 1 < 0.42
	end,
	dots = function(x, z)
		local row = math.floor(z * 5 + 0.5)
		local c = if row % 2 == 0 then 0.42 else -0.42
		return (x - c) ^ 2 * 0.5 + ((z * 5 - row) * 0.55) ^ 2 < 0.045
	end,
	checker = function(x, z)
		return (math.floor(x * 2 + 10) + math.floor(z * 7 + 40)) % 2 == 0
	end,
	skyline = function(x, z)
		local ridge = 0.05 + 0.4 * abs(noise(x * 1.7 + 4.2, 0.3)) + 0.25 * (1 - abs(x - 0.2)) + noise(x * 7, 2.2) * 0.07
		return (z > ridge and z < ridge + 0.05) or z > ridge + 0.11 or ((x + 0.35) ^ 2 * 0.09 + (z + 0.42) ^ 2 < 0.018)
	end,
	contour = function(x, z)
		return (noise(x * 0.9 + 3.1, z * 2.1, 1.7) * 9 + 20) % 1 < 0.17
	end,
	bolt = function(x, z)
		local c = if z < -0.08 then -0.2 - (z + 0.08) * 0.75 elseif z < 0.12 then 0.35 - (z + 0.08) * 3.4 else -0.05 - (z - 0.12) * 0.55
		return abs(z) < 0.86 and abs(x - c) < 0.3 * (1 - math.max(z, 0) * 0.95) and abs(x) < 0.92
	end,
	rays = function(x, z)
		local dx, dz = x * 0.3, z - 0.74
		return dx * dx + dz * dz < 0.02 or (dx * dx + dz * dz > 0.032 and (math.atan2(dx, -dz) * 3.8 + 0.5) % 1 < 0.5)
	end,
}

-- Sticker drawings: x and y in -1..1, the answer is which ink, or nil for the board showing through.
local STICKS: { [string]: (number, number) -> number? } = {
	number = function(x, y)
		if x * x + y * y > 1 then
			return nil
		end
		return if seven(0.5 + x * 0.75, 0.5 - y * 0.75) then 2 else 1
	end,
	peaks = function(x, y)
		local d = x * x + y * y
		if d > 1 then
			return nil
		elseif d > 0.78 then
			return 2
		end
		local h = math.max(0.45 - abs(x + 0.28) * 1.3, 0.62 - abs(x - 0.22) * 1.5, 0.2 - abs(x - 0.62) * 1.2)
		return if -y < h - 0.25 then (if -y > h - 0.52 then 1 else 2) else 3
	end,
	hazard = function(x, y)
		return if (x * 1.6 + y * 0.9) % 0.8 < 0.4 then 3 else 2
	end,
	nut = function(x, y)
		local a = (math.atan2(y, x) + pi) % (pi / 3) - pi / 6
		local r = math.sqrt(x * x + y * y) * cos(a)
		return if r > 0.92 or x * x + y * y < 0.16 then nil else 3
	end,
}

-- Every piece of a board, in the space of its "Root": the road is y = 0 and -Z the nose.
function Tailor.board(equipped: { [string]: string }): { Piece }
	local function worn(slot: string): any
		return Catalog.worn(equipped, slot)
	end
	local shape, deck, wheels, trucks, sticker = worn("Board"), worn("Deck"), worn("Wheels"), worn("Trucks"), worn("Sticker")
	local W, L, r = shape.width, shape.length, shape.wheel
	local flat = L * 0.6
	local D = deckShape(shape)
	local B = { list = {}, n = 0 }
	local style = `Board{shape.id}`
	local function add(name: string, color: Color3, material: Enum.Material, draw: (any, number) -> (), o: any?)
		local piece = { limb = "Root", key = `{style}/{name}`, make = function(lod)
			local s = Shapes.new()
			draw(s, lod)
			return s
		end, color = color, material = material }
		for k, v in o or {} do
			piece[k] = v
		end
		table.insert(B.list, piece)
	end
	local thick = 0.1
	local carbon = shape.id == "Carbon"

	add("deck" .. thick, deck.base, if carbon then PLASTIC else M.Wood, function(s, lod)
		sheet(s, D, -thick, true, if lod == 0 then 8 else 4, if lod == 0 then 40 else 16, 1)
	end, { deck = true })
	-- The edge, in plies
	for k, c in { shade(deck.base, 0.1), if carbon then rgb(40, 42, 46) else rgb(222, 184, 132), shade(deck.base, 0.3) } do
		add("ply" .. k, c, M.Wood, function(s, lod)
			local n = if lod == 0 then 40 else 16
			local hi, lo = -thick * (k - 1) / 3, -thick * k / 3
			for _, side in { -1, 1 } do
				for j = 0, n - 1 do
					local v0, v1 = D.row(j, n), D.row(j + 1, n)
					local a, b = D.at(side, v0, hi), D.at(side, v1, hi)
					local along = b - a
					local out = V(side * (abs(along.Z) + 1e-4), 0, -side * along.X * math.sign(along.Z + 1e-9)).Unit
					Shapes.patch(s, a, b, D.at(side, v1, lo), D.at(side, v0, lo), out)
				end
			end
		end, { deck = true })
	end
	add("grip", GRIP, M.Slate, function(s, lod)
		sheet(s, D, 0.012, false, if lod == 0 then 8 else 4, if lod == 0 then 40 else 16, 0.965)
	end, { deck = true })
	-- A cut line across the grip in the deck's own colour, so the board is yours from above too
	add("inlay", deck.base:Lerp(deck.ink, 0.15), PLASTIC, function(s, lod)
		sheet(s, D, 0.022, false, 30, if lod == 0 then 90 else 40, 0.965, function(x, z)
			return (abs(x) < 0.05 and abs(z) < 0.52) or (abs(z + 0.5 - abs(x) * 0.22) < 0.018 and abs(x) < 0.8) or (abs(z - 0.56 + abs(x) * 0.22) < 0.018 and abs(x) < 0.8)
		end)
	end, { deck = true, fine = true })
	add("ink" .. deck.pattern, deck.ink, PLASTIC, function(s, lod)
		sheet(s, D, -thick - 0.012, true, if lod == 0 then 34 else 14, if lod == 0 then 110 else 40, 0.97, INK[deck.pattern])
	end, { deck = true })

	if sticker.stick then
		local paints = { rgb(244, 242, 236), rgb(26, 28, 32), rgb(240, 186, 48) }
		local function stick(name: string, under: boolean, z: number, u: number, size: number, tall: number)
			for ink, paint in paints do
				add(`{name}{under}{z}{ink}`, paint, PLASTIC, function(s, lod)
					local n = if lod == 0 then 30 else 14
					local flip = if under then -1 else 1
					local off = if under then -thick - 0.022 else 0.03
					for i = 0, n - 1 do
						for j = 0, n - 1 do
							local x, y = (i + 0.5) / n * 2 - 1, (j + 0.5) / n * 2 - 1
							if STICKS[name](x * (if under then -1 else 1), y) == ink then
								local function at(a: number, b: number): Vector3
									local v = (z + (b / n * 2 - 1) * tall) / (L / 2)
									local wide = D.half(v * L / 2)
									return D.at(math.clamp((u + (a / n * 2 - 1) * size) / wide, -0.96, 0.96), v, off)
								end
								Shapes.patch(s, at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1), V(0, flip, 0))
							end
						end
					end
				end, { deck = true, fine = true })
			end
		end
		local kind = sticker.stick
		if kind == "number" then
			stick("number", true, -L * 0.26, 0, W * 0.3, W * 0.3)
			stick("number", false, -L * 0.36, 0, W * 0.2, W * 0.2)
		elseif kind == "peaks" then
			stick("peaks", true, L * 0.02, 0, W * 0.36, W * 0.36)
			stick("peaks", false, L * 0.37, 0, W * 0.2, W * 0.2)
		elseif kind == "hazard" then
			stick("hazard", true, L * 0.33, 0, W * 0.5, 0.2)
			stick("hazard", false, L * 0.33, 0, W * 0.5, 0.13)
		elseif kind == "nuts" then
			for k = -1, 1 do
				stick("nut", true, k * 0.62, k * W * 0.16, 0.24, 0.24)
			end
			stick("nut", false, L * 0.36, 0, 0.17, 0.17)
		else
			stick("number", true, -L * 0.27, 0.1, 0.42, 0.42)
			stick("peaks", true, L * 0.05, -0.16, 0.46, 0.46)
			stick("nut", true, L * 0.18, 0.4, 0.22, 0.22)
			stick("hazard", true, L * 0.32, 0, W * 0.5, 0.16)
			stick("peaks", false, L * 0.36, 0, W * 0.19, W * 0.19)
		end
	end

	-- Eight bolt heads through the grip
	add("bolts", rgb(206, 210, 216), METAL, function(s)
		for _, z in { -flat / 2 + 0.35, flat / 2 - 0.35 } do
			for _, dx in { -0.14, 0.14 } do
				for _, dz in { -0.2, 0.2 } do
					Shapes.ball(s, D.at(dx / (W / 2), (z + dz) / (L / 2), 0.014), V(0.036, 0.014, 0.036), 8)
				end
			end
		end
	end, { deck = true, fine = true })

	if shape.wing then
		add("wing", deck.ink, PLASTIC, function(s, lod)
			local n = if lod == 0 then 20 else 8
			local z = L / 2 - 0.55
			local y = Board.DeckHeight + 0.62
			Shapes.slab(s, CFrame.new(0, y, z) * CFrame.Angles(-0.12, 0, 0), V(W * 0.92, 0.06, 0.46), 0.028, n)
			for _, side in { -1, 1 } do
				Shapes.slab(s, CFrame.new(side * W * 0.46, y - 0.02, z), V(0.045, 0.3, 0.52), 0.02, n)
				Shapes.slab(s, CFrame.new(side * W * 0.26, y - 0.32, z + 0.03) * CFrame.Angles(0.2, 0, 0), V(0.05, 0.66, 0.2), 0.022, n)
			end
		end, { deck = true })
	end

	-- Trucks: baseplate, tapered hanger, kingpin with two bushings, axle and nuts
	local metal = trucks.color
	for k, z in { -flat / 2 + 0.35, flat / 2 - 0.35 } do
		local way = if k == 1 then 1 else -1 -- kingpins face each other
		local under = Board.DeckHeight - 0.05 - thick
		add("truck" .. k, metal, METAL, function(s, lod)
			local n = if lod == 0 then 16 else 8
			Shapes.slab(s, CFrame.new(0, under - 0.03, z), V(0.4, 0.06, 0.6), 0.022, n)
			Shapes.slab(s, CFrame.new(0, (under + r) / 2 + 0.02, z - way * 0.02) * CFrame.Angles(way * 0.32, 0, 0), V(0.26, math.max(under - r - 0.02, 0.1), 0.24), 0.06, n)
			local span = W * 0.5 - 0.17
			Shapes.cord(s, { { -span, r, z, 0.05 }, { -span * 0.7, r + 0.005, z, 0.055 }, { -0.18, r + 0.02, z, 0.09 }, { 0, r + 0.04, z, 0.11 }, { 0.18, r + 0.02, z, 0.09 }, { span * 0.7, r + 0.005, z, 0.055 }, { span, r, z, 0.05 } }, if lod == 0 then 12 else 6, 2)
		end, {})
		add("axle" .. k, rgb(150, 154, 160), METAL, function(s, lod)
			local n = if lod == 0 then 8 else 5
			local out = W * 0.5 + 0.15
			Shapes.cord(s, { { -out, r, z, 0.034 }, { out, r, z, 0.034 } }, n, 1)
			for _, side in { -1, 1 } do
				Shapes.slab(s, CFrame.new(side * (out - 0.03), r, z) * CFrame.Angles(0, 0, pi / 2), V(0.12, 0.06, 0.12), 0.015, 8)
			end
			Shapes.cord(s, { { 0, under - 0.06, z + way * 0.2, 0.04 }, { 0, r - 0.04, z + way * 0.27, 0.04 } }, n, 1)
		end, { fine = true })
		add("bush" .. k, wheels.color, RUBBER, function(s, lod)
			local n = if lod == 0 then 12 else 6
			for j, y in { under - 0.09, r + 0.05 } do
				Shapes.ball(s, V(0, y, z + way * (0.2 + 0.03 * j)), V(0.08, 0.045, 0.08), n)
			end
		end, { fine = true })
		for _, side in { -1, 1 } do
			local at = V(side * (W * 0.5 - 0.03), r, z)
			local which = `{k}{side}`
			-- Urethane with rounded lips, a cast core and a mark that shows it turning
			local wide = 0.13
			add("wheel", wheels.color, if wheels.glow then M.Neon else PLASTIC, function(s, lod)
				Shapes.lathe(s, { { -wide * 0.72, r * 0.42 }, { -wide * 0.94, r * 0.62 }, { -wide * 0.96, r * 0.84 }, { -wide * 0.78, r * 0.97 }, { -wide * 0.4, r }, { wide * 0.4, r }, { wide * 0.78, r * 0.97 }, { wide * 0.96, r * 0.84 }, { wide * 0.94, r * 0.62 }, { wide * 0.72, r * 0.42 } }, if lod == 0 then 28 else 12)
			end, { wheel = true, at = at, id = which })
			add("hub", tint(metal, 0.15), METAL, function(s, lod)
				Shapes.lathe(s, { { -wide * 0.8, 0.02 }, { -wide * 0.8, r * 0.2 }, { -wide * 0.7, r * 0.46 }, { wide * 0.7, r * 0.46 }, { wide * 0.8, r * 0.2 }, { wide * 0.8, 0.02 } }, if lod == 0 then 16 else 8)
				for j = 0, 4 do -- spokes
					local a = j / 5 * pi * 2
					for _, x in { -wide * 0.78, wide * 0.78 } do
						Shapes.slab(s, CFrame.new(x, sin(a) * r * 0.3, cos(a) * r * 0.3) * CFrame.Angles(-a, 0, 0), V(0.02, 0.05, r * 0.3), 0.008, 4)
					end
				end
			end, { wheel = true, at = at, id = which })
			add("print", shade(wheels.color, 0.5), PLASTIC, function(s)
				for _, x in { -wide * 0.965, wide * 0.965 } do
					for j = 0, 2 do
						local a = j / 3 * pi * 2
						Shapes.slab(s, CFrame.new(x, sin(a) * r * 0.72, cos(a) * r * 0.72) * CFrame.Angles(-a, 0, 0), V(0.012, r * 0.34, r * 0.1), 0.005, 4)
					end
				end
			end, { wheel = true, at = at, id = which, fine = true })
		end
	end
	return B.list
end

return Tailor
