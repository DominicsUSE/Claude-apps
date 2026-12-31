--!nonstrict
-- The islands and headlands on the coast's horizon. The server only says where each one stands and
-- how big it is, with a few wedges to hold its place. Here each is grown from its own seed so that no
-- two are alike. Where meshes are not allowed the wedges stay. The mountains are made in Country.

local CollectionService = game:GetService("CollectionService")

local Gfx = require(script.Parent.Gfx)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)

local Peaks = {}

local SIGHT = 5200 -- further than this belongs to another place
local M = Enum.Material

-- Rock, bare ground and scrub; how sharp; no snow, and where the scrub ends as a share of the height.
local LOOK = { rgb = { Color3.fromRGB(176, 152, 118), Color3.fromRGB(196, 178, 138), Color3.fromRGB(104, 126, 84) }, sharp = 0.45, snow = 9, trees = 0.95 }
local STUFF = { M.Rock, M.Snow, M.Grass }

type Peak = { model: Model, cf: CFrame, size: Vector3, seed: number, parts: { BasePart }?, cells: number } -- `cells`: how fine

local folder: Folder = nil :: any
local peaks: { [Instance]: Peak } = {}
local working = false

Peaks.shown = 0

local function wedges(peak: Peak, on: boolean)
	for _, p in peak.model:GetChildren() do
		if p:IsA("BasePart") then
			p.Transparency = if on then 0 else 1
		end
	end
end

local function clear(peak: Peak)
	if peak.parts then
		for _, p in peak.parts do
			p:Destroy()
		end
		Peaks.shown -= 1
		peak.parts = nil
	end
end

local function build(peak: Peak, cells: number): boolean
	local made = {}
	local function throw()
		for _, p in made do
			p:Destroy()
		end
	end
	for k, shape in Shapes.massif(peak.seed, peak.size, LOOK.sharp, LOOK.snow, LOOK.trees, cells) do
		if #shape.f >= 9 then
			task.wait()
			local part, offset = Shapes.bake(shape)
			if not part then
				throw()
				return false
			end
			part.Name = "Coast"
			part.Color, part.Material = LOOK.rgb[k], STUFF[k]
			part.CastShadow = false
			part.CFrame = peak.cf * CFrame.new(offset)
			table.insert(made, part)
		end
	end
	if not peaks[peak.model] then
		throw()
		return true
	end
	clear(peak)
	for _, p in made do
		p.Parent = folder
	end
	peak.parts, peak.cells = made, cells
	Peaks.shown += 1
	wedges(peak, false)
	return true
end

-- One at a time, those that stand largest in view first, and only those of the place we are in.
local function look()
	if working or Shapes.failed then
		return
	end
	local q = Gfx.q
	local cells = if not q.meshes then 0 elseif q.far >= 640 then 54 elseif q.far >= 400 then 44 else 30
	local eye = workspace.CurrentCamera.CFrame.Position
	local best: Peak?, most = nil, 0
	for _, peak in peaks do
		local d = (peak.cf.Position - eye).Magnitude
		if d > SIGHT + 600 or cells == 0 then
			if peak.parts then
				clear(peak)
				wedges(peak, true)
			end
		elseif d < SIGHT and not (peak.parts and peak.cells == cells) and peak.size.Y / (d + 200) > most then
			best, most = peak, peak.size.Y / (d + 200)
		end
	end
	if best then
		working = true
		task.spawn(function()
			local ok, done = pcall(build, best, cells)
			if not ok then
				warn("Slopeline horizon: " .. tostring(done))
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
		local cf, size = model:GetAttribute("At"), model:GetAttribute("Size")
		if typeof(cf) == "CFrame" and typeof(size) == "Vector3" then
			peaks[model] = { model = model :: Model, cf = cf, size = size, seed = model:GetAttribute("Seed") or 1, cells = 0 }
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
