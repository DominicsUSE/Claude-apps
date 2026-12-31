--!strict
-- Real light from the lamps nearest the camera. There are hundreds on a course and Roblox can
-- only light so many well, so a few lights move from lamp to lamp, dark while they travel.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Gfx = require(script.Parent.Gfx)
local Mood = require(script.Parent.Mood)

local Lamps = {}
Lamps.lit = 0

type Lamp = { holder: Part, light: SpotLight, on: BasePart?, next: BasePart?, glow: number, bright: number, kind: { range: number, full: number }? }
local pool: { Lamp } = {}
local nextLook = 0
local REACH, FULL = 230, 4.5
local SEEN = 700 -- studs from which a lamp that is on or off looks any different
-- By day on the mountain only the lamps under a roof burn, and those outside come on when the
-- weather or the evening takes the light away.
local INSIDE, OUTSIDE = { range = 44, full = 2.6 }, { range = 28, full = 2.2 }
local OFF = Color3.fromRGB(196, 192, 182)
local under: { [BasePart]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local out: { [BasePart]: Color3 } = {} -- lamps switched off, and the colour they burn in

-- Asked again until the lamp is near, because its roof may not have streamed in yet.
local function roofed(lamp: BasePart, d: number): boolean
	local known = under[lamp]
	if known == nil then
		local hit = workspace:Raycast(lamp.Position, Vector3.yAxis * 12)
		known = hit ~= nil and hit.Instance:HasTag("Wall")
		if known or d < REACH then
			under[lamp] = known
		end
	end
	return known
end

-- A lamp that is off is a pale glass, not a glowing one.
local function switch(lamp: BasePart, on: boolean)
	if on and out[lamp] then
		lamp.Material, lamp.Color = Enum.Material.Neon, out[lamp]
		out[lamp] = nil
	elseif not on and not out[lamp] then
		out[lamp] = lamp.Color
		lamp.Material, lamp.Color = Enum.Material.SmoothPlastic, OFF
	end
end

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
		table.insert(pool, { holder = holder, light = light, on = nil, next = nil, glow = 0, bright = -1, kind = nil })
	end
	local wanted = Mood.gloom > 0.5
	for lamp in out do
		if wanted or not lamp:IsDescendantOf(workspace) then
			switch(lamp, true)
		end
	end
	if #pool == 0 and wanted then
		return
	end
	local eye = workspace.CurrentCamera.CFrame
	local found: { { any } } = {}
	for _, lamp in CollectionService:GetTagged("Lamp") do
		local to = (lamp :: BasePart).Position - eye.Position
		local d = to.Magnitude
		if not wanted and d < SEEN then
			switch(lamp :: BasePart, roofed(lamp :: BasePart, d))
		end
		if d < REACH and not out[lamp :: BasePart] then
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
						l.kind = if not Mood.high then nil elseif roofed(lamp, 0) then INSIDE else OUTSIDE
						l.light.Range = if l.kind then l.kind.range else 48
					end
				end
			elseif l.on then
				l.glow = math.min(l.glow + dt * 3, 1)
			end
			local bright = l.glow * (if l.kind == INSIDE then INSIDE.full * Mood.deep elseif l.kind then l.kind.full else FULL)
			if bright ~= l.bright then -- most burn steadily or stand by, and a write costs even so
				l.bright = bright
				l.light.Brightness = bright
				l.light.Enabled = l.glow > 0
			end
			lit += if l.glow > 0 then 1 else 0
		end
		Lamps.lit = lit
	end)
end

return Lamps
