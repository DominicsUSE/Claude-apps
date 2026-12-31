--!nonstrict
-- The mountains on the horizon. The server only says where each one stands and how big it is,
-- with a few wedges to hold its place. Here they become the real thing. The country round the
-- alpine course is made in art/alps/peaks.py and comes in tiles that join; anywhere else each
-- massif is grown from its own seed so no two are alike. Where meshes are not allowed the wedges stay.

local CollectionService = game:GetService("CollectionService")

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

-- Woods seen from across a valley: crown beside crown, dark between them. 190 studs across.
function Paint.Recipes.over_canopy(size: number, rng: Random, pause: () -> ())
	local function spires(across: number): (buffer, buffer)
		local out, shade = buffer.create(size * size * 4), buffer.create(size * size * 4)
		local cell = size / across
		for k = 0, across * across - 1 do
			local cx, cy = (k % across + rng:NextNumber(-0.4, 1.4)) * cell, (k // across + rng:NextNumber(-0.4, 1.4)) * cell
			local r, tall, tone = cell * rng:NextNumber(0.55, 1.05), rng:NextNumber(0.6, 1), rng:NextNumber()
			local arms, turn = rng:NextInteger(5, 8), rng:NextNumber(0, 6.28)
			for y = math.floor(cy - r), math.floor(cy + r) + 1 do
				for x = math.floor(cx - r), math.floor(cx + r) + 1 do
					local dx, dy = x - cx, y - cy
					-- Pointed, and ragged where boughs stick out.
					local h = (1 - math.sqrt(dx * dx + dy * dy) / r * (1 + 0.16 * math.sin(math.atan2(dy, dx) * arms + turn))) * tall
					local at = ((y % size) * size + x % size) * 4
					if h > buffer.readf32(out, at) then
						buffer.writef32(out, at, h)
						buffer.writef32(shade, at, tone)
					end
				end
			end
			if k % across == 0 then
				pause()
			end
		end
		return out, shade
	end
	local crowns, shade = spires(13)
	local small, second = spires(19)
	local boughs = pen.noise(size, 56, 56, 1, rng, pause)
	local stands = pen.noise(size, 3, 3, 4, rng, pause)
	local height = buffer.create(size * size * 4)
	local color = pen.each(size, pause, function(at)
		local a, b = buffer.readf32(crowns, at), buffer.readf32(small, at) * 0.75
		local tone = if a > b then buffer.readf32(shade, at) else buffer.readf32(second, at)
		local h = math.max(a, b)
		buffer.writef32(height, at, h + buffer.readf32(boughs, at) * 0.1)
		local v = 0.2 + h ^ 0.65 * (0.62 + tone * 0.34) + buffer.readf32(boughs, at) * 0.16 + buffer.readf32(stands, at) * 0.16
		local young = pen.smooth(0.85, 1, tone) * 0.05 -- here and there a larch or a birch
		return pen.pack(v + young, v + young * 0.7, v - young * 0.4, 1)
	end)
	return { ColorMap = color, NormalMap = pen.normals(height, size, size / 19 * 0.6, pause), RoughnessMap = pen.each(size, pause, function()
		return pen.grey(1)
	end) }
end

-- A rock face from far off: beds lying one on another, stepped and broken by upright cracks.
-- U runs along the face and V down it, 330 studs either way.
function Paint.Recipes.over_crag(size: number, rng: Random, pause: () -> ())
	local warp = pen.noise(size, 3, 3, 4, rng, pause)
	local thick, thin = pen.noise(size, 2, 8, 3, rng, pause), pen.noise(size, 4, 40, 2, rng, pause)
	local ribs, seams = pen.noise(size, 10, 2, 5, rng, pause), pen.noise(size, 26, 3, 3, rng, pause)
	local blocks = pen.noise(size, 5, 5, 5, rng, pause)
	local grain = pen.noise(size, 60, 60, 2, rng, pause)
	local height = buffer.create(size * size * 4)
	local color = pen.each(size, pause, function(at, x, y)
		local w = buffer.readf32(warp, at)
		local up = (math.floor(y + w * size * 0.09) % size * size + x) * 4
		local rib, big = buffer.readf32(ribs, at), buffer.readf32(blocks, at)
		local bed = buffer.readf32(thick, up) + buffer.readf32(thin, up) * 0.55 + big * 0.6
		local crack = pen.smooth(0.12, 0, math.abs(buffer.readf32(seams, at))) * pen.smooth(-0.15, 0.25, big - rib)
		local h = pen.smooth(-0.4, 0.4, bed)
		buffer.writef32(height, at, h * 0.45 + rib * 1.1 + big * 0.7 - crack * 0.3 + buffer.readf32(grain, at) * 0.14)
		-- Beds that stand out are pale; the ledges under them hold shade, dirt and lichen.
		local v = 0.76 + (h - 0.5) * 0.2 + rib * 0.26 + big * 0.1 - crack * 0.22 + buffer.readf32(grain, at) * 0.18
		return pen.pack(v + 0.012, v, v - 0.016, 1)
	end)
	return { ColorMap = color, NormalMap = pen.normals(height, size, size / 22, pause), RoughnessMap = pen.each(size, pause, function()
		return pen.grey(0.95)
	end) }
end

-- `cells` is how finely it is drawn: the grid of a grown massif, or the level of a tile (1 is the finest).
type Peak = { model: Model, cf: CFrame, size: Vector3, seed: number, kind: string, parts: { BasePart }?, cells: number, item: any?, kept: { [number]: { BasePart } } }

local folder: Folder = nil :: any
local peaks: { [Instance]: Peak } = {}
local working = false

local worn: { [BasePart]: SurfaceAppearance } = setmetatable({}, { __mode = "k" }) :: any
local BARE = Color3.fromRGB(189, 189, 189) -- as bright as the maps are on average

Peaks.shown = 0

local function wedges(peak: Peak, on: boolean)
	for _, p in peak.model:GetChildren() do
		if p:IsA("BasePart") then
			p.Transparency = if on then 0 else 1
		end
	end
end

-- Lays the painted maps over a tile's rock and woods once they are ready.
local function dress(parts: { BasePart })
	for _, p in parts do
		local name = p:GetAttribute("Skin")
		local skin = name and Paint.skin(name)
		if name and worn[p] ~= skin then
			local old = p:FindFirstChildWhichIsA("SurfaceAppearance")
			if old then
				old:Destroy()
			end
			if skin then
				skin:Clone().Parent = p
			end
			worn[p] = skin
			p.Color = if skin then Color3.new(1, 1, 1) else BARE
		end
	end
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
			if not add(Alps.shape(peak.item, piece), if piece.skin then BARE else Color3.fromHex(piece.color or "FFFFFF"), (M :: any)[piece.mat], piece.skin) then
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
	for _, peak in peaks do
		if peak.item and peak.parts then
			dress(peak.parts)
		end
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
			peaks[model] = { model = model :: Model, cf = cf, size = size, seed = model:GetAttribute("Seed") or 1, kind = kind, cells = 0, kept = {}, item = if LOOKS[kind] then nil else Alps.item(kind) }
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
	State.on("Graphics", look)
	task.spawn(function()
		while true do
			look()
			task.wait(0.8)
		end
	end)
end

return Peaks
