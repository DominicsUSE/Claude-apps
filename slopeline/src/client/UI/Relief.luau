--!nonstrict
-- A model of a course you can turn round: the hillside cut out as a block, with the road laid
-- on it from the start flag to the finish. Everything comes from the course's own road data.
-- Where meshes are not allowed the road stands on a row of slats instead.

local RunService = game:GetService("RunService")

local Folder = script.Parent
local Shared = game:GetService("ReplicatedStorage").Shared
local State = require(Folder.Parent.State)
local Shapes = require(Folder.Parent.Shapes)
local Kit = require(Folder.Kit)
local Courses = require(Shared.Courses)
local Track = require(Shared.Track)

local Relief = {}

local V = Vector3.new
local rgb = Color3.fromRGB
local M = Enum.Material
local LONG = 24 -- the model's length in studs
local TALL = 1.7 -- heights are drawn this much taller than life

-- lying ground, steep ground, the cut sides, and what it is made of; `sea` floods the low side
local LOOKS: { [string]: any } = {
	Alpine = { flat = rgb(226, 232, 238), steep = rgb(112, 118, 130), cut = rgb(58, 62, 70), trees = rgb(38, 74, 58), M.Snow },
	Coastal = { flat = rgb(196, 176, 134), steep = rgb(164, 128, 92), cut = rgb(74, 66, 58), sea = rgb(52, 122, 150), trees = rgb(78, 112, 52), M.Sand },
	Neon = { flat = rgb(66, 68, 82), steep = rgb(50, 50, 64), cut = rgb(34, 35, 44), blocks = true, M.Concrete },
}

local made: { [string]: any } = {} -- kept for the visit; building one is the slow part

local function strip(parent: Instance, a: Vector3, b: Vector3, w: number, h: number, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Anchored, p.CanCollide, p.CastShadow = true, false, false
	p.Size = V(w, h, (b - a).Magnitude + w * 0.5)
	p.CFrame = CFrame.lookAt((a + b) / 2, b)
	p.Color, p.Material = color, material or M.SmoothPlastic
	p.Parent = parent
	return p
end

local function build(id: string): any
	local course = Courses.get(id)
	local look = LOOKS[id] or LOOKS.Alpine
	local path = course.main
	local first, last = math.floor(course.startS / Track.DS) + 1, math.floor(course.finishS / Track.DS) + 1
	-- Turn the course so that it runs left to right, then shrink it.
	local a, b = path.P[first], path.P[last]
	local along = V(b.X - a.X, 0, b.Z - a.Z).Unit
	local across = V(-along.Z, 0, along.X)
	local COUNT = 110
	local raw = {}
	local lo, hi = V(math.huge, math.huge, math.huge), V(-math.huge, -math.huge, -math.huge)
	for k = 0, COUNT do
		local p = path.P[math.floor(first + (last - first) * k / COUNT)]
		local q = V(p:Dot(along), p.Y, p:Dot(across))
		raw[k] = q
		lo, hi = lo:Min(q), hi:Max(q)
	end
	local long, wide = hi.X - lo.X, math.max(hi.Z - lo.Z, (hi.X - lo.X) * 0.3)
	local scale = LONG / math.max(long * 1.1, wide * 1.7)
	local mid = (lo + hi) / 2
	local road = {}
	for k = 0, COUNT do
		local q = raw[k] - mid
		road[k] = V(q.X * scale, (raw[k].Y - lo.Y) * scale * TALL, q.Z * scale)
	end
	local X, Z = long * scale * 0.5 + 1.3, wide * scale * 0.5 + 1.8
	local floor = -1.3
	local model = Instance.new("Model")
	model.Name = "Relief" .. id

	local NX, NZ = 46, math.clamp(math.floor(46 * Z / X), 14, 34)
	local ground: { { Vector3 } } = {}
	local up: { { Vector3 } } = {}
	local function height(x: number, z: number): number
		local best, at, sum, total = math.huge, road[0], 0, 0
		for k = 0, COUNT, 2 do
			local p = road[k]
			local d = (p.X - x) ^ 2 + (p.Z - z) ^ 2
			if d < best then
				best, at = d, p
			end
			local weight = 1 / (d + 0.05) ^ 2
			sum += p.Y * weight
			total += weight
		end
		local off = math.max(math.sqrt(best) - 0.28, 0)
		local h = sum / total
		-- Up on one side, down on the other, and rougher the further out.
		local side = math.clamp((z - at.Z) / 1.2, -1, 1)
		local rough = math.noise(x * 0.42, z * 0.42, #id) * 1.5 + math.noise(x * 1.1, z * 1.1, 7) * 0.5
		h += Track.smooth(off / 2.2) * (rough * 0.95 - side * 0.7 + 0.15) - 0.05
		return math.max(h, floor + 0.35)
	end

	local mesh = false
	if not Shapes.failed then
		local land, cut, sea = Shapes.new(), Shapes.new(), Shapes.new()
		local ink: { number } = {}
		land.c = ink
		for i = 0, NX do
			ground[i] = {}
			for j = 0, NZ do
				local x, z = -X + 2 * X * i / NX, -Z + 2 * Z * j / NZ
				ground[i][j] = V(x, height(x, z), z)
			end
		end
		-- Which way the ground faces at each point, so slopes shade smoothly.
		local shade: { { number } } = {} -- and its colour there, bare rock where it is steep
		for i = 0, NX do
			up[i], shade[i] = {}, {}
			for j = 0, NZ do
				local e, w = ground[math.min(i + 1, NX)][j], ground[math.max(i - 1, 0)][j]
				local s, n = ground[i][math.min(j + 1, NZ)], ground[i][math.max(j - 1, 0)]
				local n_ = (s - n):Cross(e - w).Unit
				local spot = ground[i][j]
				local c = look.steep:Lerp(look.flat, Track.smooth((n_.Y + math.noise(spot.X * 1.3, spot.Z * 1.3, 3) * 0.12 - 0.66) / 0.18))
				up[i][j] = n_
				shade[i][j] = math.floor(c.R * 200) * 65536 + math.floor(c.G * 200) * 256 + math.floor(c.B * 200)
			end
		end
		local level = if look.sea then 0.25 else -math.huge
		for i = 0, NX - 1 do
			for j = 0, NZ - 1 do
				local p, q, r, s = ground[i][j], ground[i][j + 1], ground[i + 1][j + 1], ground[i + 1][j]
				local lean = { up[i][j], up[i][j + 1], up[i + 1][j + 1], up[i + 1][j] }
				Shapes.patch(land, p, q, r, s, nil, lean)
				table.insert(ink, shade[i][j])
				table.insert(ink, shade[i][j + 1])
				table.insert(ink, shade[i + 1][j + 1])
				table.insert(ink, shade[i + 1][j])
				if math.min(p.Y, q.Y, r.Y, s.Y) < level then
					Shapes.patch(sea, V(p.X, level, p.Z), V(q.X, level, q.Z), V(r.X, level, r.Z), V(s.X, level, s.Z), Vector3.yAxis)
				end
			end
		end
		local function side(p: Vector3, q: Vector3, out: Vector3)
			local top1, top2 = math.max(p.Y, level), math.max(q.Y, level)
			Shapes.patch(cut, V(p.X, top1, p.Z), V(p.X, floor, p.Z), V(q.X, floor, q.Z), V(q.X, top2, q.Z), out)
		end
		for i = 0, NX - 1 do
			side(ground[i + 1][0], ground[i][0], -Vector3.zAxis)
			side(ground[i][NZ], ground[i + 1][NZ], Vector3.zAxis)
		end
		for j = 0, NZ - 1 do
			side(ground[0][j], ground[0][j + 1], -Vector3.xAxis)
			side(ground[NX][j + 1], ground[NX][j], Vector3.xAxis)
		end
		local parts = {}
		for _, spec in { { land, Color3.new(1, 1, 1), look[1] }, { cut, look.cut, M.Slate }, { sea, look.sea or look.flat, M.SmoothPlastic } } do
			if #spec[1].f >= 3 then
				local part, offset = Shapes.bake(spec[1])
				if not part then
					parts = {}
					break
				end
				part.Color, part.Material = spec[2], spec[3]
				part.CFrame = CFrame.new(offset)
				table.insert(parts, part)
			end
		end
		for _, part in parts do
			part.Parent = model
			mesh = true
		end
	end
	if not mesh then
		for k = 0, COUNT - 1 do
			local p, q = road[k], road[k + 1]
			local tall = (p.Y + q.Y) / 2 - floor
			local slat = strip(model, V(p.X, floor + tall / 2, p.Z), V(q.X, floor + tall / 2, q.Z), 0.42, tall, Kit.Course[id]:Lerp(Kit.Asphalt, 0.25 + 0.5 * (k % 2)))
			slat.Size = V(0.42, tall, slat.Size.Z)
		end
		local plate = Instance.new("Part")
		plate.Anchored = true
		plate.Size, plate.CFrame = V(X * 2, 0.3, Z * 2), CFrame.new(0, floor - 0.15, 0)
		plate.Color, plate.Material = look.cut, M.SmoothPlastic
		plate.Parent = model
	else
		-- Trees, or towers downtown, wherever the road is not
		local rng = Random.new(11)
		local tree: BasePart? = if look.trees then (Shapes.bake(Shapes.pineCrown(1, 1))) else nil
		for _ = 1, if look.blocks then 110 elseif tree then 90 else 0 do
			local i, j = rng:NextInteger(1, NX - 1), rng:NextInteger(1, NZ - 1)
			local at = ground[i][j]
			local clear = true
			for k = 0, COUNT, 2 do
				if (V(road[k].X, 0, road[k].Z) - V(at.X, 0, at.Z)).Magnitude < 0.95 then
					clear = false
					break
				end
			end
			if clear and tree then
				if up[i][j].Y > 0.8 and at.Y > (if look.sea then 0.4 else floor) then
					local t = tree:Clone()
					local tall = rng:NextNumber(0.5, 0.95)
					t.Size *= tall / t.Size.Y
					t.CFrame = CFrame.new(at + V(0, tall * 0.42, 0)) * CFrame.Angles(0, rng:NextNumber(0, 6), 0)
					t.Color, t.Material, t.CastShadow = look.trees, M.Grass, false
					t.Parent = model
				end
			elseif clear then
				local w, tall = rng:NextNumber(0.35, 0.75), rng:NextNumber(0.5, 2.6)
				local tower = strip(model, at + V(-w / 2, tall / 2 - 0.2, 0), at + V(w / 2, tall / 2 - 0.2, 0), w * 0.7, tall, if rng:NextNumber() < 0.2 then rgb(150, 116, 214) elseif rng:NextNumber() < 0.2 then rgb(74, 170, 190) else rgb(88, 90, 108))
				tower.Size = V(w * 0.7, tall, w)
			end
		end
	end
	local lift = V(0, 0.09, 0)
	for k = 0, COUNT - 1 do
		strip(model, road[k] + lift, road[k + 1] + lift, 0.4, 0.09, Kit.Asphalt)
		strip(model, road[k] + lift * 1.8, road[k + 1] + lift * 1.8, 0.2, 0.09, Kit.Hi, M.Neon)
	end
	local flags = {}
	for _, end_ in { { "Start", road[0] }, { "Finish", road[COUNT] } } do
		local pole = strip(model, end_[2], end_[2] + V(0, 1.7, 0), 0.1, 0.1, Kit.Chalk)
		pole.CFrame = CFrame.new(end_[2] + V(0, 0.85, 0)) * CFrame.Angles(math.pi / 2, 0, 0)
		table.insert(flags, { text = end_[1], at = end_[2] + V(0, 2, 0) })
	end
	local drop = (hi.Y - lo.Y) * scale * TALL
	local half = (drop + 1.4 - floor) / 2
	local box = {}
	for k = 0, 7 do
		-- The end the road leaves from is higher by the whole drop.
		local right = k % 2 == 0
		local low = right == (road[COUNT].X > road[0].X)
		box[k + 1] = V(if right then X else -X, if k // 2 % 2 == 1 then -half elseif low then half - drop else half, if k // 4 == 0 then Z else -Z)
	end
	return { model = model, flags = flags, box = box, middle = V(0, floor + half, 0) }
end

-- Draws a course into a view you can drag round, below the `head` rows kept for a title. Returns what to call when it goes away.
function Relief.show(parent: Frame, x: number, y: number, w: number, h: number, id: string, head: number?): () -> ()
	local view = Kit.make("ViewportFrame", {
		Name = "Relief",
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundTransparency = 1,
		Ambient = rgb(140, 146, 158),
		LightColor = rgb(255, 246, 232),
		LightDirection = V(-0.7, -1, -0.45),
		Active = true,
		ClipsDescendants = true,
	}, parent)
	local lens = Kit.make("Camera", { FieldOfView = 26 }, view)
	view.CurrentCamera = lens
	local m: any = nil
	local labels = {}
	local yaw, pitch, far = 0.2, 0.46, 1
	local back = 0 -- how far away the camera is
	local dragging: Vector3? = nil
	local gone = false
	task.spawn(function()
		if not made[id] then
			task.wait() -- the page first, then the model
			made[id] = made[id] or build(id)
		end
		if gone then
			return
		end
		m = made[id]
		m.model.Parent = view
		for _, flag in m.flags do
			local tw = Kit.width(flag.text, 18) + 16
			local tag = Kit.panel(view, 0, 0, tw, 22, { AnchorPoint = Vector2.new(0.5, 1), ZIndex = 3 })
			Kit.text(tag, flag.text, 0, 0, tw, 18, { align = Kit.C, h = 22 })
			table.insert(labels, { tag, flag.at })
		end
	end)
	view.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = input.Position
		end
	end)
	view.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = nil
		end
	end)
	view.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d = input.Position - dragging
			dragging = input.Position
			yaw -= d.X * 0.01
			pitch = math.clamp(pitch + d.Y * 0.006, 0.12, 1.3)
		elseif input.UserInputType == Enum.UserInputType.MouseWheel then
			far = math.clamp(far - input.Position.Z * 0.08, 0.6, 1.3)
		end
	end)
	local turning = RunService.PreRender:Connect(function(dt)
		if not m then
			return
		end
		if not dragging and not State.setting("reducedMotion") then
			yaw += dt * 0.12
		end
		-- As close as the whole block allows, the way it is turned now.
		local tan = math.tan(math.rad(13))
		local up = (head or 0) / h
		local turned = CFrame.Angles(0, yaw, 0) * CFrame.Angles(-pitch, 0, 0)
		local need = 0
		for _, corner in m.box do
			local p = turned:VectorToObjectSpace(corner)
			need = math.max(need, p.Z + math.abs(p.X) / (tan * w / h * 0.92), p.Z + math.abs(p.Y) / (tan * (1 - up) * 0.9))
		end
		back = if back == 0 or dragging then need else back + (need - back) * math.min(dt * 4, 1)
		local d = back * far
		lens.CFrame = CFrame.new(m.middle) * turned * CFrame.new(0, tan * d * up, d)
		for _, l in labels do
			local p = lens.CFrame:PointToObjectSpace(l[2])
			l[1].Position = UDim2.fromOffset(w / 2 + p.X / (-p.Z * tan) * h / 2, h / 2 - p.Y / (-p.Z * tan) * h / 2)
		end
	end)
	return function()
		gone = true
		turning:Disconnect()
		if m then
			m.model.Parent = nil -- the page is about to be destroyed; the model stays for next time
		end
		view:Destroy()
	end
end

return Relief
