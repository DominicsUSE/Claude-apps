--!strict
-- Small vocabulary of parts the course and hub builders share.

local Kit = {}

local rgb = Color3.fromRGB
local M = Enum.Material
Kit.Hi = rgb(214, 242, 30) -- the hi-vis yellow-green of the whole game
Kit.Ink = rgb(23, 25, 28)
Kit.Chalk = rgb(243, 241, 234)

export type Options = {
	shape: string?, -- "Wedge" | "Corner" | "Cylinder" | "Ball"
	collide: boolean?,
	query: boolean?,
	shadow: boolean?,
	alpha: number?,
	reflect: number?,
	name: string?,
	tag: string?, -- how the client finds it: "Wall" gets weathered, "Lamp" gives light
}

function Kit.part(parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, o: Options?): BasePart
	local options = o or {} :: Options
	local p: any
	if options.shape == "Wedge" then
		p = Instance.new("WedgePart")
	elseif options.shape == "Corner" then
		p = Instance.new("CornerWedgePart")
	else
		p = Instance.new("Part")
		if options.shape == "Cylinder" then
			p.Shape = Enum.PartType.Cylinder
		elseif options.shape == "Ball" then
			p.Shape = Enum.PartType.Ball
		end
	end
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or M.SmoothPlastic
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	p.CanCollide = options.collide == true
	p.CanTouch = false
	p.CanQuery = options.query == true or options.collide == true
	p.CastShadow = options.shadow ~= false
	if options.alpha then
		p.Transparency = options.alpha
	end
	if options.reflect then
		p.Reflectance = options.reflect
	end
	if options.name then
		p.Name = options.name
	end
	if options.tag then
		p:AddTag(options.tag)
	end
	p.Parent = parent
	return p
end
local part = Kit.part

-- A square pyramid from four corner wedges, base centred on `cf`.
function Kit.pyramid(parent: Instance, width: number, height: number, cf: CFrame, color: Color3, material: Enum.Material?, o: Options?)
	local options: Options = o and table.clone(o) or {}
	options.shape = "Corner"
	local h = width / 2
	for k = 0, 3 do
		-- The wedge's peak is its (+X, +Y, -Z) corner: put that corner on the axis.
		part(parent, Vector3.new(h, height, h), cf * CFrame.Angles(0, k * math.pi / 2, 0) * CFrame.new(-h / 2, height / 2, h / 2), color, material, options)
	end
end

-- Something the client may replace with a detailed mesh when it is close enough to matter.
-- `cf` is where it stands. What the server builds stays as its far-off version.
local function grown(parent: Instance, kind: string, cf: CFrame, scale: number, snow: number?): Model
	local m = Instance.new("Model")
	m.Name = kind
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	m:SetAttribute("At", cf)
	m:SetAttribute("Scale", scale)
	m:SetAttribute("Snow", snow or 0)
	m:AddTag("Grown")
	m.Parent = parent
	return m
end

function Kit.pine(parent: Instance, at: Vector3, scale: number, rng: Random, snow: number)
	local cf = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
	local green = rgb(34, 74, 58):Lerp(rgb(58, 104, 66), rng:NextNumber())
	local tip = green:Lerp(rgb(236, 242, 247), snow)
	parent = grown(parent, "Pine", cf, scale, snow)
	part(parent, Vector3.new(1.5, 6, 1.5) * scale, cf * CFrame.new(0, 2 * scale, 0), rgb(84, 62, 46), M.Wood)
	Kit.pyramid(parent, 12 * scale, 12 * scale, cf * CFrame.new(0, 4 * scale, 0), green, M.Grass)
	Kit.pyramid(parent, 9 * scale, 11 * scale, cf * CFrame.new(0, 10.5 * scale, 0) * CFrame.Angles(0, 0.7, 0), tip, if snow > 0.4 then M.Snow else M.Grass)
end

function Kit.palm(parent: Instance, at: Vector3, scale: number, rng: Random)
	local cf = CFrame.new(at - Vector3.yAxis * 2) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
	parent = grown(parent, "Palm", cf * CFrame.new(0, 2, 0), scale)
	for _ = 0, 2 do
		cf *= CFrame.Angles(math.rad(-5), 0, 0)
		part(parent, Vector3.new(8.8 * scale, 1.6 * scale, 1.6 * scale), cf * CFrame.new(0, 4 * scale, 0) * CFrame.Angles(0, 0, math.pi / 2), rgb(150, 116, 82), M.Wood, { shape = "Cylinder" })
		cf *= CFrame.new(0, 8.1 * scale, 0)
	end
	for k = 0, 4 do
		local leaf = cf * CFrame.Angles(0, k * math.pi * 2 / 5, 0) * CFrame.Angles(math.rad(12), 0, 0)
		local green = rgb(66, 134, 74):Lerp(rgb(126, 168, 72), rng:NextNumber())
		part(parent, Vector3.new(2.8, 0.3, 6) * scale, leaf * CFrame.new(0, 0.4 * scale, -3 * scale), green, M.Grass)
		part(parent, Vector3.new(2, 0.3, 6) * scale, leaf * CFrame.new(0, 0.2 * scale, -5.8 * scale) * CFrame.Angles(math.rad(-42), 0, 0) * CFrame.new(0, 0, -2.6 * scale), green, M.Grass)
	end
end

function Kit.rock(parent: Instance, at: Vector3, scale: number, rng: Random, color: Color3, material: Enum.Material)
	local cf = CFrame.new(at) * CFrame.Angles(rng:NextNumber(-0.4, 0.4), rng:NextNumber(0, 6.28), rng:NextNumber(-0.4, 0.4))
	parent = grown(parent, "Rock", cf, scale)
	part(parent, Vector3.new(6, 5, 7) * scale, cf, color, material)
	part(parent, Vector3.new(5, 4, 5) * scale, cf * CFrame.new(2 * scale, -scale, 2 * scale) * CFrame.Angles(0.5, 0.7, 0.3), color:Lerp(Color3.new(), 0.12), material)
end

-- A box with a pitched roof, windows and a door on its -Z face.
function Kit.house(parent: Instance, cf: CFrame, w: number, h: number, d: number, wall: Color3, wallMaterial: Enum.Material, roof: Color3, roofMaterial: Enum.Material, light: Color3)
	part(parent, Vector3.new(w, h + 14, d), cf * CFrame.new(0, h / 2 - 7, 0), wall, wallMaterial, { query = true, tag = "Wall" })
	local pitch = d * 0.42
	for _, side in { 0, math.pi } do
		part(parent, Vector3.new(w + 3, pitch, d / 2 + 2), cf * CFrame.Angles(0, side, 0) * CFrame.new(0, h + pitch / 2, -(d / 4 + 1)), roof, roofMaterial, { shape = "Wedge" })
	end
	local columns = math.max(math.floor(w / 7), 1)
	for floor = 0, math.max(math.floor(h / 9) - 1, 0) do
		for c = 1, columns do
			local x = (c - (columns + 1) / 2) * w / columns
			if floor == 0 and c == math.ceil(columns / 2) then
				part(parent, Vector3.new(3.4, 6.4, 0.5), cf * CFrame.new(x, 3.2, -d / 2), rgb(74, 54, 42), M.Wood, { shadow = false })
			else
				part(parent, Vector3.new(3, 3.6, 0.4), cf * CFrame.new(x, 5 + floor * 9, -d / 2), light, M.Neon, { shadow = false })
				part(parent, Vector3.new(3.8, 0.5, 0.9), cf * CFrame.new(x, 3 + floor * 9, -d / 2 - 0.2), roof, M.Wood, { shadow = false })
			end
		end
	end
end

-- Text on the face of a thin plate. Returns the label so it can be updated.
function Kit.text(target: BasePart, face: Enum.NormalId, text: string, color: Color3, ratio: number?, font: Enum.Font?): TextLabel
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0.6
	gui.MaxDistance = 700
	gui.Parent = target
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Size = UDim2.fromScale(0.92, ratio or 0.72)
	label.Font = font or Enum.Font.Highway
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	label.Parent = gui
	return label
end

-- A road sign: plate, inset keyline, posts. `cf` is the plate centre, facing -Z.
function Kit.sign(parent: Instance, cf: CFrame, w: number, h: number, text: string, plate: Color3, ink: Color3, legs: number?): TextLabel
	part(parent, Vector3.new(w, h, 0.4), cf, ink, M.SmoothPlastic)
	local face = part(parent, Vector3.new(w - 0.5, h - 0.5, 0.1), cf * CFrame.new(0, 0, -0.22), plate, M.SmoothPlastic, { shadow = false })
	if legs then
		for _, x in if w > 8 then { -w * 0.36, w * 0.36 } else { 0 } do
			part(parent, Vector3.new(0.6, legs, 0.6), cf * CFrame.new(x, -h / 2 - legs / 2, 0.3), rgb(120, 126, 134), M.Metal)
		end
	end
	return Kit.text(face, Enum.NormalId.Front, text, ink)
end

-- Simple cheering crowd figure.
function Kit.fan(parent: Instance, cf: CFrame, rng: Random)
	local shirts = { rgb(214, 242, 30), rgb(255, 107, 74), rgb(92, 200, 242), rgb(243, 241, 234), rgb(250, 190, 60), rgb(110, 90, 200) }
	local skin = rgb(120, 82, 58):Lerp(rgb(244, 208, 176), rng:NextNumber())
	local shirt = shirts[rng:NextInteger(1, #shirts)]
	part(parent, Vector3.new(1.8, 2.2, 1), cf * CFrame.new(0, 1.1, 0), rgb(48, 54, 74):Lerp(rgb(90, 80, 70), rng:NextNumber()), M.Fabric, { shadow = false })
	part(parent, Vector3.new(2, 2.2, 1.1), cf * CFrame.new(0, 3.3, 0), shirt, M.Fabric)
	part(parent, Vector3.new(1.3, 1.3, 1.3), cf * CFrame.new(0, 5.1, 0), skin, M.SmoothPlastic, { shape = "Ball", shadow = false })
	local up = rng:NextNumber(0.2, 0.7)
	for _, side in { -1, 1 } do
		part(parent, Vector3.new(0.6, 2.4, 0.6), cf * CFrame.new(side * 1.4, 4.4, 0) * CFrame.Angles(0, 0, -side * up) * CFrame.new(0, 0.8, 0), shirt, M.Fabric, { shadow = false })
	end
end

function Kit.model(parent: Instance, name: string, persistent: boolean?): Model
	local m = Instance.new("Model")
	m.Name = name
	if persistent then
		m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end
	m.Parent = parent
	return m
end

return Kit
