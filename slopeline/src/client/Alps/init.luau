--!nonstrict
--!optimize 2
-- Models of the mountain world: trees, rocks, houses, peaks. Each module under `Alps` is one,
-- made in art/alps and packed small. This unpacks them and hands out shapes for `Shapes.bake`.

local EncodingService = game:GetService("EncodingService")
local HttpService = game:GetService("HttpService")

local Alps = {}

local V, V2 = Vector3.new, Vector2.new
local readu8 = buffer.readu8

-- One mesh of one level: how it is drawn, and where its data starts.
export type Piece = {
	color: string?, mat: string?, skin: string?, snowy: string?, role: string?, flex: number?, rate: number?, alpha: number?,
	points: number, faces: number, tones: number, low: { number }, unit: number, uv: { number }?, at: number,
}
-- `left`: how many of its pieces have not been asked for since the data was unpacked.
export type Item = { variants: { { { Piece } } }, reach: { number }, name: string, data: buffer?, count: number, left: number }

-- How often a Roblox material repeats in a stud of a model.
local WEAVE = { Rock = 0.05, Slate = 0.07, Basalt = 0.06, Granite = 0.06, Limestone = 0.06, Snow = 0.06, Ice = 0.05, Glacier = 0.04, Grass = 0.08, LeafyGrass = 0.08, Ground = 0.07, Mud = 0.07, Wood = 0.14, WoodPlanks = 0.11, Cobblestone = 0.1, Brick = 0.12, RoofShingles = 0.12, ClayRoofTiles = 0.1, Concrete = 0.07, Plaster = 0.06 }

local open: { [string]: any } = {}

local function room(p: Piece): number
	return p.points * (8 + p.tones + (if p.uv then 4 else 0)) + p.faces * 6
end

function Alps.has(name: string): boolean
	return script:FindFirstChild(name) ~= nil
end

local function unpack(name: string): buffer
	return EncodingService:DecompressBuffer(EncodingService:Base64Decode(buffer.fromstring(require(script:FindFirstChild(name)) :: any)), Enum.CompressionAlgorithm.Zstd)
end

function Alps.item(name: string): Item?
	local got = open[name]
	if got ~= nil then
		return got or nil
	end
	if not Alps.has(name) then
		open[name] = false
		return nil
	end
	local data = unpack(name)
	local head = buffer.readu32(data, 0)
	local item = HttpService:JSONDecode(buffer.readstring(data, 4, head))
	local at, count = 4 + head, 0
	for _, levels in item.variants do
		for _, level in levels do
			for _, piece in level do
				piece.at = at
				at += room(piece)
				count += 1
			end
		end
	end
	assert(at == buffer.len(data), name)
	item.name, item.data, item.count, item.left = name, data, count, count
	open[name] = item
	return item
end

type Pause = () -> ()
local function straight() end

-- Undoes art/make.py `planes`: differences from the number before, zigzagged, low bytes then high.
local function wide(data: buffer, at: number, count: number, planes: number, pause: Pause): { { number } }
	local out = {}
	for k = 0, planes - 1 do
		local row, last = table.create(count, 0), 0
		local low, high = at + k * count, at + (planes + k) * count
		for i = 0, count - 1 do
			local z = readu8(data, low + i) + readu8(data, high + i) * 256
			last += if z % 2 == 0 then z // 2 else -(z + 1) // 2
			row[i + 1] = last
			if i % 1024 == 1023 then
				pause()
			end
		end
		out[k + 1] = row
	end
	return out
end

local function bytes(data: buffer, at: number, count: number): { number }
	local row, last = table.create(count, 0), 0
	for i = 0, count - 1 do
		last = (last + readu8(data, at + i)) % 256
		row[i + 1] = last
	end
	return row
end

-- Lets go of all unpacked data; what is asked for again is unpacked again.
function Alps.rest()
	for _, item in open do
		if item then
			item.data = nil
		end
	end
end

-- The shape of a piece, ready for `Shapes.bake`. The largest take a whole frame to unpack, so `pause`
-- is called now and then.
function Alps.shape(item: Item, piece: Piece, pause: Pause?): any
	pause = pause or straight
	if not item.data then
		item.data, item.left = unpack(item.name), item.count
	end
	local data: buffer, at, count = item.data :: buffer, piece.at, piece.points
	item.left -= 1
	if item.left == 0 then -- each becomes a mesh once, so that was all
		item.data = nil
	end
	local low, unit = piece.low, piece.unit
	local q = wide(data, at, count, 3, pause)
	at += count * 6
	local a, b = bytes(data, at, count), bytes(data, at + count, count)
	at += count * 2
	local tone = {}
	for k = 1, piece.tones do
		tone[k] = bytes(data, at, count)
		at += count
	end
	local s = { p = table.create(count), n = table.create(count), t = table.create(count), f = table.create(piece.faces * 3) }
	for i = 1, count do
		s.p[i] = V(low[1] + q[1][i] * unit, low[2] + q[2][i] * unit, low[3] + q[3][i] * unit)
		local x, y = (a[i] - 127) / 127, (b[i] - 127) / 127
		local z = 1 - math.abs(x) - math.abs(y)
		if z < 0 then
			x, y = (1 - math.abs(y)) * (if x >= 0 then 1 else -1), (1 - math.abs(x)) * (if y >= 0 then 1 else -1)
		end
		s.n[i] = V(x, y, z).Unit
		if i % 256 == 0 then
			pause()
		end
	end
	local uv = piece.uv
	if uv then
		local t = wide(data, at, count, 2, pause)
		at += count * 4
		for i = 1, count do
			s.t[i] = V2(uv[1] + t[1][i] * uv[3], uv[2] + t[2][i] * uv[3])
		end
	else
		s.t, s.weave = nil, WEAVE[piece.mat or ""] or 0.1
	end
	s.c = table.create(count)
	for i = 1, count do
		local r = tone[1][i]
		s.c[i] = r * 65536 + (if tone[2] then tone[2][i] else r) * 256 + (if tone[3] then tone[3][i] else r)
	end
	local n, newest = piece.faces * 3, 0
	for i = 0, n - 1 do
		local id = newest - (readu8(data, at + i) + readu8(data, at + n + i) * 256)
		s.f[i + 1] = id + 1
		newest = math.max(newest, id + 1)
		if i % 1024 == 1023 then
			pause()
		end
	end
	return s
end

-- A painted skin hides the colours of its mesh, so what they come to on average tints the skin instead.
function Alps.tint(shape: any): Color3?
	local r, g, b = 0, 0, 0
	for _, c in shape.c do
		r, g, b = r + c // 65536, g + c // 256 % 256, b + c % 256
	end
	local whole = #shape.c * 200
	return if whole > 0 then Color3.new(math.min(r / whole, 1), math.min(g / whole, 1), math.min(b / whole, 1)) else nil
end

return Alps
