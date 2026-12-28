--!strict
-- Real light from the lamps nearest the camera. There are hundreds on a course and Roblox can
-- only light so many well, so a few lights move from lamp to lamp, dark while they travel.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Gfx = require(script.Parent.Gfx)

local Lamps = {}
Lamps.lit = 0

type Lamp = { holder: Part, light: SpotLight, on: BasePart?, next: BasePart?, glow: number }
local pool: { Lamp } = {}
local nextLook = 0
local REACH, FULL = 230, 4.5

local function look()
	local q = Gfx.q
	while #pool > q.lights do
		(table.remove(pool) :: Lamp).holder:Destroy()
	end
	while #pool < q.lights do
		local holder = Instance.new("Part")
		holder.Name = "Lamplight"
		holder.Size = Vector3.one
		holder.Transparency = 1
		holder.Anchored = true
		holder.CanCollide, holder.CanQuery, holder.CanTouch, holder.CastShadow = false, false, false, false
		local light = Instance.new("SpotLight")
		light.Face = Enum.NormalId.Bottom
		light.Angle, light.Range, light.Brightness = 130, 48, 0
		light.Parent = holder
		holder.Parent = workspace
		table.insert(pool, { holder = holder, light = light, on = nil, next = nil, glow = 0 })
	end
	if #pool == 0 then
		return
	end
	local eye = workspace.CurrentCamera.CFrame
	local found: { { any } } = {}
	for _, lamp in CollectionService:GetTagged("Lamp") do
		local to = (lamp :: BasePart).Position - eye.Position
		local d = to.Magnitude
		if d < REACH then
			-- One just ahead matters more than one just behind.
			table.insert(found, { lamp, if to:Dot(eye.LookVector) < -20 then d * 2.5 else d })
		end
	end
	table.sort(found, function(a: { any }, b: { any })
		return a[2] < b[2]
	end)
	local want: { [BasePart]: number } = {}
	for k = 1, math.min(#pool, #found) do
		want[found[k][1]] = k
	end
	local idle: { Lamp } = {}
	for _, l in pool do
		local rank = l.on and want[l.on :: BasePart]
		if rank then
			want[l.on :: BasePart] = nil
			l.next = l.on
			l.light.Shadows = rank <= q.lightShadows
		else
			l.next = nil
			l.light.Shadows = false
			table.insert(idle, l)
		end
	end
	for lamp, rank in want do
		local l = table.remove(idle)
		if l then
			l.next = lamp
			l.light.Shadows = rank <= q.lightShadows
		end
	end
end

function Lamps.init()
	RunService.PreRender:Connect(function(dt)
		local now = os.clock()
		if now > nextLook then
			nextLook = now + 0.2
			look()
		end
		local lit = 0
		for _, l in pool do
			if l.on ~= l.next then
				l.glow = math.max(l.glow - dt * 5, 0)
				if l.glow == 0 then
					l.on = l.next
					local lamp = l.next
					if lamp then
						l.holder.CFrame = CFrame.new(lamp.Position - Vector3.yAxis * 0.8)
						l.light.Color = lamp.Color
					end
				end
			elseif l.on then
				l.glow = math.min(l.glow + dt * 3, 1)
			end
			l.light.Brightness = l.glow * FULL
			l.light.Enabled = l.glow > 0
			lit += if l.glow > 0 then 1 else 0
		end
		Lamps.lit = lit
	end)
end

return Lamps
