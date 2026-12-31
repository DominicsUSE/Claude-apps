--!nonstrict
--!optimize 2
-- Given what somebody wears, lists every piece of them and of their board. A piece is a shape, a
-- colour and the limb it moves with. `Wardrobe` turns pieces into things you can see.
--
-- Riders come out of `Stock`, sculpted in art/. Boards are drawn here, in the board's own space.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Board = require(Shared.Board)
local Body = require(Shared.Body)
local Catalog = require(Shared.Catalog)
local Shapes = require(script.Parent.Shapes)
local Stock = require(script.Parent.Stock)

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
	shut: number?, -- an eyelid: the angle that closes it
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
local RUBBER, PLASTIC, METAL = M.Rubber, M.SmoothPlastic, M.Metal

---------------------------------------------------------------- the whole rider

local BARE = { BareHead = true, BareEyes = true, NoPads = true, NoBag = true, BareHands = true, NoBeard = true, Shaved = true }

-- Every piece of a rider wearing `equipped`, dyed with `dyes` (see Catalog.pack).
function Tailor.rider(equipped: { [string]: string }, dyes: { [string]: { number } }?): { Piece }
	local function worn(slot: string): any
		return Catalog.worn(equipped, slot)
	end
	local list: { any } = {}
	local top, bottom, hat, hands, eyes = worn("Top"), worn("Bottom"), worn("Headwear"), worn("Hands"), worn("Eyewear")
	local face, build = worn("Face"), worn("Build").shape
	local skin = worn("Skin").color
	local hair = Catalog.colors(worn("Hair"), dyes)
	local covered, masked = not BARE[hat.id], hat.mask == true

	-- What shows and how it is worn. Parts of an item that name one of these need it to be true.
	local when = {
		bare = not covered, helmet = covered, -- a goggle strap
		short = bottom.short == true, ankle = not bottom.short,
		arms = top.short == true, legs = bottom.short == true, hands = BARE[hands.id] == true,
	}
	-- Hair was cut once for a bare head and once for every kind of hat, which are in a second item. A
	-- style that was not cut for this kind has the plain one, that fits under anything.
	local locks = worn("Hair")
	local cut = (locks.stock or locks.id) .. (if covered then "Under" else "")
	local way = if covered then hat.fit or "hat" else "open"
	if covered and not BARE[locks.id] and not Stock.ways(cut)[way] then
		way = "hat"
	end
	when[way] = true
	when.nape = way == "lid" and hat.id ~= "FullFace" -- a knot under a helmet: that one shuts at the neck
	local base = { skin = skin, hair = hair, iris = (Catalog.colors(face, dyes)) }

	local function take(item: any, own: { [string]: Color3 }?)
		if BARE[item.id] then
			return
		end
		local colors = table.clone(base) :: { [string]: Color3 }
		if own then
			for role, color in own do
				colors[role] = color
			end
		elseif Catalog.Dyes[item.slot] and item.slot ~= "Face" and item.slot ~= "Hair" then
			colors.main, colors.second = Catalog.colors(item, dyes)
			colors.third = item.third or colors.second
		end
		-- What gives way to something worn over it
		local fit, fitted = nil :: any, nil
		local over, bag = worn("Pads").over, worn("Back")
		if (item.slot == "Bottom" or item.slot == "Top") and (over or item.slot == "Top" and not BARE[bag.id]) then
			fit = { pads = over, bag = if item.slot == "Top" and not BARE[bag.id] then bag.stock or bag.id else nil }
			fitted = (if over then table.concat(over) else "") .. (fit.bag or "")
		elseif item.slot == "Shoes" and not bottom.short then
			fit, fitted = { boots = true }, "Long"
		elseif item.slot == "Pads" and (bottom.short or top.short) then
			local bare = {}
			if bottom.short then
				table.insert(bare, "Knee")
			end
			if top.short then
				table.insert(bare, "Elbow")
			end
			fit, fitted = { bare = bare }, "Bare" .. table.concat(bare)
		end
		Stock.take(if item == locks then cut else item.stock or item.id, { dyes = colors, when = when, build = build, face = face.stock or face.id, fit = fit, fitted = fitted, slim = if item.slot == "Hair" then face.stock or face.id else nil, roof = way == "hat" and covered, bag = not BARE[bag.id], trunk = build, hood = top.id == "Hoodie", ears = if item == face and not BARE[locks.id] and Stock.covers(cut, way) then face.stock or face.id else nil }, list)
	end

	take({ id = "Skin", slot = "Skin" })
	take(face)
	take(worn("Beard"))
	take(worn("Hair"))
	take(top)
	take(bottom)
	take(worn("Shoes"), nil)
	take(hands)
	take(worn("Pads"))
	take(worn("Back"))
	take(hat)
	if not masked then
		take(eyes)
	end
	return list
end

---------------------------------------------------------------- the board

local function seven(u: number, v: number): boolean
	return (v > 0.76 and v < 0.95 and u > 0.14 and u < 0.86) or (v <= 0.78 and v > 0.05 and abs(u - (0.3 + v * 0.5)) < 0.13)
end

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
