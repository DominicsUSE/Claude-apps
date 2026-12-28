--!nonstrict
-- The mountains on the horizon. The server only says where each one stands and how big it is,
-- with four wedges to hold its place. Here each becomes a real massif, grown from its own seed
-- so no two are alike: bare rock, snow where it can lie, and woods round the foot. Where meshes
-- are not allowed the wedges stay.

local CollectionService = game:GetService("CollectionService")

local Gfx = require(script.Parent.Gfx)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)

local Peaks = {}

local SIGHT = 5200 -- further than this belongs to another place
local M = Enum.Material

-- rock, snow, woods; sharpness; snow and tree lines as shares of the height
local LOOKS: { [string]: any } = {
	Alp = { rgb = { Color3.fromRGB(80, 86, 100), Color3.fromRGB(226, 233, 242), Color3.fromRGB(58, 78, 76) }, sharp = 1, snow = 0.34, trees = 0.24 },
	Foothill = { rgb = { Color3.fromRGB(92, 97, 108), Color3.fromRGB(222, 230, 238), Color3.fromRGB(64, 86, 78) }, sharp = 0.55, snow = 0.5, trees = 0.46 },
	Valley = { rgb = { Color3.fromRGB(118, 122, 128), Color3.fromRGB(216, 225, 235), Color3.fromRGB(58, 80, 74) }, sharp = 0.3, snow = 0.3, trees = 0.55 },
	Coast = { rgb = { Color3.fromRGB(176, 152, 118), Color3.fromRGB(196, 178, 138), Color3.fromRGB(104, 126, 84) }, sharp = 0.45, snow = 9, trees = 0.95 },
}
local STUFF = { M.Rock, M.Snow, M.Grass }

type Peak = { model: Model, cf: CFrame, size: Vector3, seed: number, kind: string, parts: { BasePart }?, cells: number }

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

local function drop(peak: Peak)
	for _, p in peak.parts or {} do
		p:Destroy()
	end
	if peak.parts then
		Peaks.shown -= 1
		peak.parts = nil
	end
	wedges(peak, true)
end

local function build(peak: Peak, cells: number): boolean
	local look = LOOKS[peak.kind] or LOOKS.Alp
	local made = {}
	for k, shape in Shapes.massif(peak.seed, peak.size, look.sharp, look.snow, look.trees, cells) do
		if #shape.f < 9 then
			continue
		end
		task.wait()
		local part, offset = Shapes.bake(shape)
		if not part then
			for _, p in made do
				p:Destroy()
			end
			return false
		end
		part.Name = peak.kind
		part.Color, part.Material = look.rgb[k], STUFF[k]
		part.CastShadow = false
		part.CFrame = peak.cf * CFrame.new(offset)
		table.insert(made, part)
	end
	if not peaks[peak.model] then
		for _, p in made do
			p:Destroy()
		end
		return true
	end
	drop(peak)
	for _, p in made do
		p.Parent = folder
	end
	peak.parts, peak.cells = made, cells
	Peaks.shown += 1
	wedges(peak, false)
	return true
end

-- One mountain at a time, those that stand largest in view first, and only those of the place we are in.
local function look()
	if working or Shapes.failed then
		return
	end
	local q = Gfx.q
	local cells = if not q.meshes then 0 elseif q.far >= 640 then 54 elseif q.far >= 400 then 44 else 30
	local eye = workspace.CurrentCamera.CFrame.Position
	local best: Peak?, most = nil, 0
	local wide = math.min(cells, 30) -- hills far below need no more
	for _, peak in peaks do
		local d = (peak.cf.Position - eye).Magnitude
		if peak.parts and (d > SIGHT + 600 or cells == 0) then
			drop(peak)
		elseif d < SIGHT and peak.size.Y / (d + 200) > most and cells > 0 and (not peak.parts or peak.cells ~= (if peak.kind == "Valley" then wide else cells)) then
			best, most = peak, peak.size.Y / (d + 200)
		end
	end
	if best then
		working = true
		task.spawn(function()
			local ok, done = pcall(build, best, if best.kind == "Valley" then wide else cells)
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
		local cf, size = model:GetAttribute("At"), model:GetAttribute("Size")
		if typeof(cf) == "CFrame" and typeof(size) == "Vector3" then
			peaks[model] = { model = model :: Model, cf = cf, size = size, seed = model:GetAttribute("Seed") or 1, kind = model:GetAttribute("Kind") or "Alp", cells = 0 }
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
			for _, p in peak.parts or {} do
				p:Destroy()
			end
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
