--!strict
-- Builds a skateboard from catalogue ids, out of plain parts. The origin of "Root" is the
-- contact point on the road, -Z is the nose. It carries what it is in the "Look" attribute,
-- and a client that may make meshes covers it with the detailed one (see Wardrobe).

local Catalog = require(script.Parent.Catalog)

local Board = {}

Board.DeckHeight = 0.7 -- top of the grip tape above the road
Board.Pivot = 0.42 -- the deck leans on its trucks about this height

local GRIP = Color3.fromRGB(30, 31, 35)

function Board.build(equipped: { [string]: string }): Model
	local function pick(slot: string): any
		return Catalog.worn(equipped, slot)
	end
	local shape, deck, wheels, trail = pick("Board"), pick("Deck"), pick("Wheels"), pick("Trail")
	local STEEL = pick("Trucks").color

	local model = Instance.new("Model")
	model.Name = "Board"
	local look = {}
	for _, slot in { "Board", "Deck", "Sticker", "Trucks", "Wheels" } do
		table.insert(look, pick(slot).id)
	end
	model:SetAttribute("Look", table.concat(look, " "))
	model:AddTag("Board")

	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(1, 0.2, 1)
	root.Transparency = 1
	root.CanCollide, root.CanTouch, root.CanQuery, root.Massless = false, false, false, true
	root.CFrame = CFrame.identity
	root.Parent = model
	model.PrimaryPart = root

	local function add(name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, cylinder: boolean?): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = cf
		p.Color = color
		p.Material = material
		p.CanCollide, p.CanTouch, p.CanQuery, p.Massless = false, false, false, true
		p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		if cylinder then
			p.Shape = Enum.PartType.Cylinder
		end
		local weld = Instance.new("Weld")
		weld.Part0, weld.Part1 = root, p
		weld.C0 = cf
		weld.Parent = p
		p.Parent = model
		return p
	end

	local W, L = shape.width, shape.length
	local y = Board.DeckHeight - 0.12
	local flat = L * 0.6
	local wood, smooth = Enum.Material.Wood, Enum.Material.SmoothPlastic
	local thick, tape = 0.16, 0.05
	local flip = CFrame.Angles(0, 0, math.pi / 2) -- cylinder axis to vertical

	add("Deck", Vector3.new(W, thick, flat), CFrame.new(0, y, 0), deck.base, wood)
	add("Grip", Vector3.new(W - 0.08, tape, flat), CFrame.new(0, y + thick / 2 + tape / 2, 0), GRIP, Enum.Material.Slate)

	for _, e in { { dir = -1, kick = shape.nose }, { dir = 1, kick = shape.tail } } do
		local reach = (L - flat) / 2 - W / 2
		local w = if shape.pin and e.dir == 1 then W * 0.55 else W
		reach += (W - w) / 2
		local hinge = CFrame.new(0, y, e.dir * flat / 2) * CFrame.Angles(-e.dir * math.rad(e.kick), 0, 0)
		if reach > 0.05 then
			add("Deck", Vector3.new(w, thick, reach + 0.1), hinge * CFrame.new(0, 0, e.dir * reach / 2), deck.base, wood)
			add("Grip", Vector3.new(w - 0.08, tape, reach + 0.1), hinge * CFrame.new(0, thick / 2 + tape / 2, e.dir * reach / 2), GRIP, Enum.Material.Slate)
		end
		local tip = hinge * CFrame.new(0, 0, e.dir * math.max(reach, 0))
		add("Deck", Vector3.new(thick, w, w), tip * flip, deck.base, wood, true)
		add("Grip", Vector3.new(tape, w - 0.08, w - 0.08), tip * CFrame.new(0, thick / 2 + tape / 2, 0) * flip, GRIP, Enum.Material.Slate, true)
	end

	-- Graphic: seen on the underside, and as an inlay down the grip.
	local under = y - thick / 2 - 0.02
	local ink = deck.ink
	if deck.pattern == "stripe" then
		add("Ink", Vector3.new(W * 0.3, 0.04, flat), CFrame.new(0, under, 0), ink, smooth)
	elseif deck.pattern == "split" then
		add("Ink", Vector3.new(W, 0.04, flat * 0.48), CFrame.new(0, under, flat * 0.26), ink, smooth)
	elseif deck.pattern == "chevron" then
		for k = -1, 1 do
			for _, side in { -1, 1 } do
				add("Ink", Vector3.new(W * 0.62, 0.04, 0.26), CFrame.new(side * W * 0.22, under, k * 0.85) * CFrame.Angles(0, side * -0.7, 0), ink, smooth)
			end
		end
	elseif deck.pattern == "dots" then
		for k = -2, 2 do
			add("Ink", Vector3.new(0.04, 0.62, 0.62), CFrame.new((k % 2 - 0.5) * W * 0.45, under, k * flat * 0.18) * flip, ink, smooth, true)
		end
	elseif deck.pattern == "checker" then
		for a = 0, 3 do
			add("Ink", Vector3.new(W / 2, 0.04, flat / 4), CFrame.new((a % 2 - 0.5) * W / 2, under, (a - 1.5) * flat / 4), ink, smooth)
		end
	else -- the drawn graphics need meshes; here they are a band and two bars
		add("Ink", Vector3.new(W, 0.04, 0.5), CFrame.new(0, under, 0.3), ink, smooth)
		add("Ink", Vector3.new(W, 0.04, 0.14), CFrame.new(0, under, -0.2), ink, smooth)
	end
	add("Ink", Vector3.new(0.14, 0.03, flat * 0.7), CFrame.new(0, y + thick / 2 + tape + 0.005, 0), deck.base:Lerp(ink, 0.15), smooth)

	if shape.wing then
		add("Wing", Vector3.new(W * 0.9, 0.08, 0.5), CFrame.new(0, y + 0.75, L / 2 - 0.5), ink, Enum.Material.Metal)
		for _, side in { -1, 1 } do
			add("Wing", Vector3.new(0.08, 0.7, 0.3), CFrame.new(side * W * 0.32, y + 0.42, L / 2 - 0.5), ink, Enum.Material.Metal)
		end
	end

	local r = shape.wheel
	for _, z in { -flat / 2 + 0.35, flat / 2 - 0.35 } do
		add("Truck", Vector3.new(W * 0.82, 0.16, 0.24), CFrame.new(0, r, z), STEEL, Enum.Material.Metal)
		add("Truck", Vector3.new(0.4, math.max(y - r, 0.1), 0.4), CFrame.new(0, (y + r) / 2, z), STEEL, Enum.Material.Metal)
		for _, side in { -1, 1 } do
			local at = CFrame.new(side * (W * 0.5 - 0.08), r, z)
			local wheel = add("Wheel", Vector3.new(0.36, r * 2, r * 2), at, wheels.color, if wheels.glow then Enum.Material.Neon else smooth, true)
			wheel:SetAttribute("Radius", r)
			-- A bar across the hub so you can see the wheel turning.
			add("Hub", Vector3.new(0.4, 0.12, r * 1.3), at, STEEL, Enum.Material.Metal)
		end
	end

	if pick("Sticker").stick then
		add("Sticker", Vector3.new(0.05, W * 0.5, W * 0.5), CFrame.new(0, under - 0.02, -flat * 0.3) * flip, Color3.fromRGB(244, 242, 236), smooth, true)
	end

	if trail.from then
		local a, b = Instance.new("Attachment"), Instance.new("Attachment")
		a.Position, b.Position = Vector3.new(-W * 0.45, 0.35, L / 2), Vector3.new(W * 0.45, 0.35, L / 2)
		a.Name, b.Name = "TrailA", "TrailB"
		a.Parent, b.Parent = root, root
		local t = Instance.new("Trail")
		t.Attachment0, t.Attachment1 = a, b
		t.Color = ColorSequence.new(trail.from, trail.to)
		t.Transparency = NumberSequence.new(0.25, 1)
		t.Lifetime = 0.9
		t.LightEmission = 0.4
		t.FaceCamera = false
		t.WidthScale = NumberSequence.new(1, 0.2)
		t.Enabled = false
		t.Parent = root
	end
	return model
end

return Board
