--!nonstrict
--!native
--!optimize 2
-- The mountains on the horizon. The server only says where each one stands and how big it is,
-- with a few wedges to hold its place. Here they become the real thing. The country round the
-- alpine course is made in art/alps/peaks.py and comes in tiles that join; anywhere else each
-- massif is grown from its own seed so no two are alike. Where meshes are not allowed the wedges stay.

local CollectionService = game:GetService("CollectionService")
local EncodingService = game:GetService("EncodingService")

local Alps = require(script.Parent.Alps)
local Gfx = require(script.Parent.Gfx)
local Paint = require(script.Parent.Paint)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)

local Peaks = {}

local SIGHT = 5200 -- further than this belongs to another place
local M = Enum.Material

-- rock, snow, woods; sharpness; snow and tree lines as shares of the height
local LOOKS: { [string]: any } = {
	Alp = { rgb = { Color3.fromRGB(80, 86, 100), Color3.fromRGB(226, 233, 242), Color3.fromRGB(58, 78, 76) }, sharp = 1, snow = 0.34, trees = 0.24 },
	Foothill = { rgb = { Color3.fromRGB(92, 97, 108), Color3.fromRGB(222, 230, 238), Color3.fromRGB(64, 86, 78) }, sharp = 0.55, snow = 0.5, trees = 0.46 },
	Coast = { rgb = { Color3.fromRGB(176, 152, 118), Color3.fromRGB(196, 178, 138), Color3.fromRGB(104, 126, 84) }, sharp = 0.45, snow = 9, trees = 0.95 },
}
local STUFF = { M.Rock, M.Snow, M.Grass }

local pen = Paint.blocks
local V = vector.create
local SNOW = V(0.93, 0.953, 0.97)

-- Woods from across a valley: how light each spot is and which tree it belongs to, 0 to 1. Trees
-- with a low number stand first where woods thin out. 384 studs across, at 3, 6 and 12 studs a point.
local stand: { { vector } }? = nil
local function woods(pause: () -> ()): { { vector } }
	if stand then
		return stand
	end
	local rng, size = Random.new(41), 128
	local high, own = table.create(size * size, 0), table.create(size * size, 1)
	local across = 27
	for k = 0, across * across - 1 do
		local cx, cy = (k % across + rng:NextNumber(-0.3, 1.3)) * size / across, (k // across + rng:NextNumber(-0.3, 1.3)) * size / across
		local r, tall, mark = rng:NextNumber(2.2, 3.9), rng:NextNumber(0.65, 1), rng:NextNumber()
		for y = math.floor(cy - r), math.floor(cy + r) + 1 do
			for x = math.floor(cx - r), math.floor(cx + r) + 1 do
				-- The side towards the morning sun is the light one.
				local d = Vector2.new(x - cx, y - cy).Magnitude / r
				local h, at = (1 - d) * tall, (y % size) * size + x % size + 1
				if h > high[at] then
					high[at], own[at] = h, mark
				end
			end
		end
	end
	local out = { table.create(size * size) }
	for y = 0, size - 1 do
		for x = 0, size - 1 do
			local at = y * size + x + 1
			local h, east = high[at], high[y * size + (x + 1) % size + 1]
			out[1][at] = V(math.clamp(0.72 + h * 0.62 + (h - east) * 0.9, 0.5, 1.5), own[at], 0)
		end
		pause()
	end
	for _ = 1, 2 do
		local fine, m = out[#out], size // 2
		local coarse = table.create(m * m)
		for y = 0, m - 1 do
			for x = 0, m - 1 do
				local at = y * 2 * size + x * 2 + 1
				coarse[y * m + x + 1] = (fine[at] + fine[at + 1] + fine[at + size] + fine[at + size + 1]) / 4
			end
		end
		table.insert(out, coarse)
		size = m
	end
	stand = out
	return out
end

-- One sheet of the country's maps, see `paint` in art/alps/peaks.py: what lies where and how light it
-- is comes from there, a point to six studs or more. Single trees, the beds and cracks of the rock and
-- the snow on its ledges are drawn here, as fine as the sheet allows and no finer: that would be grain.
function Peaks.sheet(map: any)
	return function(size: number, rng: Random, pause: () -> ())
		local data = EncodingService:DecompressBuffer(EncodingService:Base64Decode(buffer.fromstring(map.data)), Enum.CompressionAlgorithm.Zstd)
		local n, from = map.size, 0
		-- Each number is stored as how far it is from what the ones above and to the left suggest.
		local function plane(m: number, unit: number): { number }
			local row = table.create(m * m, 0)
			local at = 1
			for y = 1, m do
				local left, both = 0, 0
				for x = 1, m do
					local up = if y > 1 then row[at - m] else 0
					local guess = left + up - both
					if both >= math.max(left, up) then
						guess = math.min(left, up)
					elseif both <= math.min(left, up) then
						guess = math.max(left, up)
					end
					left = (guess + buffer.readu8(data, from)) % 256
					row[at], both = left, up
					at += 1
					from += 1
				end
				if y % 16 == 0 then
					pause()
				end
			end
			for k = 1, m * m do
				row[k] *= unit
			end
			return row
		end
		local function three(m: number, a: number, b: number, c: number): { vector }
			local x, y, z = plane(m, a), plane(m, b), plane(m, c)
			local out = table.create(m * m)
			for k = 1, m * m do
				out[k] = V(x[k], y[k], z[k])
			end
			return out
		end
		local lies = three(n, 1 / 40, 1 / 9, 1 / 9) -- light, snow, wood
		local ground, leaf = three(n // 2, 1 / 31, 1 / 31, 1 / 31), three(n // 4, 1 / 31, 1 / 31, 1 / 31)
		local tall = plane(n // 4, 1 / 255)
		for k, v in tall do
			tall[k] = V(v, 0, 0)
		end
		local function read(from: { vector }, m: number, x: number, y: number): vector
			x, y = math.clamp(x * m - 0.5, 0, m - 1.001), math.clamp(y * m - 0.5, 0, m - 1.001)
			local i, j = math.floor(x), math.floor(y)
			local at, u, v = j * m + i + 1, x - i, y - j
			return (from[at] * (1 - u) + from[at + 1] * u) * (1 - v) + (from[at + m] * (1 - u) + from[at + m + 1] * u) * v
		end
		local trees = woods(pause)
		local color = buffer.create(size * size * 4)
		local fine, noise = size / 256, math.noise
		for _, part in map.parts do
			local u0, v0, span, step, x0, z0, low, rise = part[1] * fine, part[2] * fine, part[3] * fine, part[4] / fine, part[5], part[6], part[7], part[8]
			local level = math.clamp(math.round(math.log(step / 3, 2)), 0, 2)
			local crowns, m = trees[level + 1], 128 // 2 ^ level
			local grid, sharp = 3 * 2 ^ level, 1 / (1 + level)
			local bed, crack = math.max(9, step * 2), math.max(7, step * 2)
			for y = 0, span - 1 do
				for x = 0, span - 1 do
					local u, v = (u0 + x + 0.5) / size, (v0 + y + 0.5) / size
					local here = read(lies, n, u, v)
					local X, Z = x0 + (x + 0.5) * step, z0 + (y + 0.5) * step
					local tree = crowns[Z // grid % m * m + X // grid % m + 1]
					local light, snow, wood = 0.25 + here.x * 1.2, here.y, here.z
					local c = read(ground, n // 2, u, v)
					-- Rock is grey, and soil is not.
					local rock = (1 - wood) * math.clamp(1.4 - (c.y - c.z) * 10, 0, 1)
					if rock > 0.05 and snow < 0.98 then
						local h = low + read(tall, n // 4, u, v).x * rise
						local broad = noise(X / 210, h / 62, Z / 210)
						local ledge = math.clamp(noise(X / 120, h / bed, Z / 120) * 2.6, -1, 1) * math.clamp(0.6 + broad * 1.7, 0.1, 1)
						local split = math.abs(noise(X / crack, h / crack / 3, Z / crack))
						c *= 1 + rock * (ledge * 0.14 + broad * 0.34 - math.max(0.12 - split, 0) * 2.4)
						snow += (ledge * 0.32 + split * 0.5 - 0.1) * rock * math.min(snow * 4, 1)
					end
					snow = math.clamp(0.5 + (snow - 0.5 + (tree.x - 1) * 0.2 * sharp) * (1.3 + 1.7 * sharp), 0, 1)
					c += (SNOW - c) * snow
					if wood > 0.02 then
						local w = math.clamp(wood + (0.5 - tree.y) * 5 * wood * (1 - wood) * sharp, 0, 1)
						c += (read(leaf, n // 4, u, v) * tree.x - c) * w
					end
					local dim = 1 - light
					buffer.writeu32(color, ((v0 + y) * size + u0 + x) * 4, pen.pack(c.x * (light - 0.08 * dim), c.y * light, c.z * (light + 0.11 * dim), 1))
				end
				pause()
			end
		end
		return { ColorMap = color, RoughnessMap = pen.each(size, pause, function()
			return pen.grey(1)
		end) }
	end
end

-- `cells` is how finely it is drawn: the grid of a grown massif, or the level of a tile (1 is the finest).
type Peak = { model: Model, cf: CFrame, size: Vector3, seed: number, kind: string, parts: { BasePart }?, cells: number, item: any?, kept: { [number]: { BasePart } } }

local folder: Folder = nil :: any
local peaks: { [Instance]: Peak } = {}
local working = false

local worn: { [BasePart]: SurfaceAppearance } = setmetatable({}, { __mode = "k" }) :: any

Peaks.shown = 0

local function wedges(peak: Peak, on: boolean)
	for _, p in peak.model:GetChildren() do
		if p:IsA("BasePart") then
			p.Transparency = if on then 0 else 1
		end
	end
end

-- Lays its sheet over a tile once that is painted; until then the tile has the plain colours of its
-- points. Says which sheet is still missing. Asks for none itself: a queue full of mountains would
-- keep the trees by the road waiting.
local ready: { [string]: boolean } = {}
local asked: string? = nil
local function dress(parts: { BasePart }): string?
	local missing
	for _, p in parts do
		local name = p:GetAttribute("Skin")
		local skin = if name and ready[name] then Paint.skin(name) else nil
		if skin and worn[p] ~= skin then
			local old = p:FindFirstChildWhichIsA("SurfaceAppearance")
			if old then
				old:Destroy()
			end
			skin:Clone().Parent = p
			worn[p] = skin
		elseif name and not skin then
			missing = name
		end
	end
	return missing
end

local function show(peak: Peak, parts: { BasePart }, cells: number)
	for _, p in peak.parts or {} do
		p.Parent = nil
	end
	if not peak.parts then
		Peaks.shown += 1
	end
	for _, p in parts do
		p.Parent = folder
	end
	peak.parts, peak.cells = parts, cells
	dress(parts)
	wedges(peak, false)
end

local function clear(peak: Peak)
	for _, parts in peak.kept do
		for _, p in parts do
			p:Destroy()
		end
	end
	table.clear(peak.kept)
	if peak.parts then
		Peaks.shown -= 1
		peak.parts = nil
	end
end

local function drop(peak: Peak)
	clear(peak)
	wedges(peak, true)
end

local function build(peak: Peak, cells: number): boolean
	local made = {}
	local function add(shape: any, color: Color3, material: Enum.Material, skin: string?): boolean
		task.wait()
		local part, offset = Shapes.bake(shape)
		if not part then
			for _, p in made do
				p:Destroy()
			end
			return false
		end
		part.Name = peak.kind
		part.Color, part.Material = color, material
		part.CastShadow = false
		part.CFrame = peak.cf * CFrame.new(offset)
		part:SetAttribute("Skin", skin)
		table.insert(made, part)
		return true
	end
	if peak.item then
		for _, piece in peak.item.variants[peak.seed][cells] do
			if not add(Alps.shape(peak.item, piece), Color3.fromHex(piece.color or "FFFFFF"), (M :: any)[piece.mat], piece.skin) then
				return false
			end
		end
	else
		local look = LOOKS[peak.kind] or LOOKS.Alp
		for k, shape in Shapes.massif(peak.seed, peak.size, look.sharp, look.snow, look.trees, cells) do
			if #shape.f >= 9 and not add(shape, look.rgb[k], STUFF[k]) then
				return false
			end
		end
	end
	if not peaks[peak.model] then
		for _, p in made do
			p:Destroy()
		end
		return true
	end
	if not peak.item then
		drop(peak)
	end
	peak.kept[cells] = made
	show(peak, made, cells)
	return true
end

-- How far the eye is from a tile, 0 inside its box.
local function reach(peak: Peak, eye: Vector3): number
	local p, half = eye - peak.cf.Position, peak.size / 2
	return Vector3.new(math.max(math.abs(p.X) - half.X, 0), math.max(math.abs(p.Y - half.Y) - half.Y, 0), math.max(math.abs(p.Z) - half.Z, 0)).Magnitude
end

-- One mountain at a time, those that stand largest in view first, and only those of the place we are in.
local function look()
	if working or Shapes.failed then
		return
	end
	local q = Gfx.q
	local cells = if not q.meshes then 0 elseif q.far >= 640 then 54 elseif q.far >= 400 then 44 else 30
	local keen = if q.far >= 640 then 1 elseif q.far >= 400 then 0.8 else 0.5
	local eye = workspace.CurrentCamera.CFrame.Position
	-- Tiles belong together: whoever stands over one of them sees all of them, others none.
	local here = false
	for _, peak in peaks do
		if peak.item and reach(peak, Vector3.new(eye.X, peak.cf.Y, eye.Z)) == 0 then
			here = true
			break
		end
	end
	local best: Peak?, most, fine = nil, 0, 0
	local bare: string?, large = nil, 0
	for _, peak in peaks do
		local d, want = (peak.cf.Position - eye).Magnitude, cells
		if peak.item then
			d = if here then reach(peak, eye) else math.huge
			local far = peak.item.reach
			want = #far
			for k, r in far do
				if d < r * keen * (if peak.parts and peak.cells == k then 1.1 else 1) then
					want = k
					break
				end
			end
		end
		local missing = if peak.item and peak.parts then dress(peak.parts) else nil
		if missing and peak.size.X / (d + 200) > large then
			bare, large = missing, peak.size.X / (d + 200)
		end
		if d > (if peak.item then 1e6 else SIGHT + 600) or cells == 0 then
			if peak.parts then
				drop(peak)
			end
		elseif (peak.item or d < SIGHT) and not (peak.parts and peak.cells == want) then
			local ready = peak.kept[want]
			if ready then
				show(peak, ready, want)
			elseif peak.size.Y / (d + 200) > most then
				best, most, fine = peak, peak.size.Y / (d + 200), want
			end
		end
	end
	if bare and not asked and q.texture > 0 then
		ready[bare] = Paint.skin(bare) ~= nil
		asked = if ready[bare] then nil else bare
	end
	if best then
		working = true
		task.spawn(function()
			local ok, done = pcall(build, best, fine)
			if not ok then
				warn("Slopeline mountains: " .. tostring(done))
			end
			working = false
			if ok and done then
				look()
			end
		end)
	end
end

function Peaks.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelinePeaks"
	folder.Parent = workspace
	local function arrived(model: Instance)
		local cf, size, kind = model:GetAttribute("At"), model:GetAttribute("Size"), model:GetAttribute("Kind") or "Alp"
		if typeof(cf) == "CFrame" and typeof(size) == "Vector3" then
			local item: any = if LOOKS[kind] then nil else Alps.item(kind)
			for name, map in if item then item.maps or {} else {} do
				Paint.Recipes[name] = Paint.Recipes[name] or Peaks.sheet(map)
			end
			peaks[model] = { model = model :: Model, cf = cf, size = size, seed = model:GetAttribute("Seed") or 1, kind = kind, cells = 0, kept = {}, item = item }
		end
	end
	for _, model in CollectionService:GetTagged("Massif") do
		arrived(model)
	end
	CollectionService:GetInstanceAddedSignal("Massif"):Connect(arrived)
	CollectionService:GetInstanceRemovedSignal("Massif"):Connect(function(model)
		local peak = peaks[model]
		peaks[model] = nil
		if peak then
			clear(peak)
		end
	end)
	State.on("Graphics", function()
		asked = nil
		look()
	end)
	State.on("Painted", function(name)
		if Paint.Recipes[name] and name == asked then
			ready[name], asked = true, nil
			look()
		end
	end)
	task.spawn(function()
		while true do
			look()
			task.wait(0.8)
		end
	end)
end

return Peaks
