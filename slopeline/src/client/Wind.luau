--!strict
-- One wind for everything that bends. Gusts travel across the land, so a gust reaches the
-- near grass before the far trees and no two plants move in step. Only the plants nearest
-- the camera move, as many as the preset allows, and all of them in one call.

local RunService = game:GetService("RunService")

local Gfx = require(script.Parent.Gfx)

local Wind = {}

Wind.vector = Vector3.zero -- studs a second, set by Mood
Wind.moving = 0

type Plant = { part: BasePart, root: CFrame, offset: CFrame, flex: number, rate: number, d: number }
local plants: { [BasePart]: Plant } = {}
local near: { Plant } = {}
local parts: { BasePart }, places: { CFrame } = {}, {}
local nextLook = 0
local REACH = 170

-- `root` is where it meets the ground and `offset` where the part sits from there. `flex` is
-- how far it gives in a strong wind, in radians; `rate` how quickly it springs.
function Wind.add(part: BasePart, root: CFrame, offset: CFrame, flex: number, rate: number)
	plants[part] = { part = part, root = root, offset = offset, flex = flex, rate = rate, d = 0 }
end

function Wind.drop(part: BasePart)
	local plant = plants[part]
	if plant then
		plants[part] = nil
		local k = table.find(near, plant)
		if k then
			table.remove(near, k)
		end
	end
end

function Wind.lean(at: Vector3, now: number, flex: number, rate: number): CFrame
	local wind = Wind.vector
	local speed = wind.Magnitude
	if speed < 0.1 then
		return CFrame.identity
	end
	local dir = wind / speed
	local along = at:Dot(dir)
	local across = at.X * dir.Z - at.Z * dir.X
	local gust = 0.5 + math.noise(along / 70 - now * speed / 70, across / 110, 7.7)
	local force = math.min(speed / 22, 1.2)
	local spring = math.sin(now * rate + along * 0.13 + across * 0.31)
	local bend = flex * force * (0.35 + gust + spring * 0.35)
	return CFrame.fromAxisAngle(Vector3.yAxis:Cross(dir), bend) * CFrame.fromAxisAngle(dir, spring * flex * force * 0.18)
end

local function choose()
	table.clear(near)
	local eye = workspace.CurrentCamera.CFrame.Position
	for _, plant in plants do
		-- Tall things show it from further, but whole woods of them must leave some wind for the grass.
		plant.d = (plant.root.Position - eye).Magnitude / (1 + math.min(plant.offset.Position.Y / 8, 2))
		if plant.d < REACH then
			table.insert(near, plant)
		end
	end
	local most = Gfx.q.sway
	if #near > most then
		table.sort(near, function(a: Plant, b: Plant)
			return a.d < b.d
		end)
		for k = #near, most + 1, -1 do
			near[k] = nil
		end
	end
end

function Wind.init()
	RunService.PreRender:Connect(function()
		local now = os.clock()
		if now > nextLook then
			nextLook = now + 0.4
			choose()
		end
		Wind.moving = #near
		if #near == 0 then
			return
		end
		table.clear(parts)
		table.clear(places)
		for k, plant in near do
			local root = plant.root
			parts[k] = plant.part
			places[k] = CFrame.new(root.Position) * Wind.lean(root.Position, now, plant.flex, plant.rate) * root.Rotation * plant.offset
		end
		workspace:BulkMoveTo(parts, places, Enum.BulkMoveMode.FireCFrameChanged)
	end)
end

return Wind
