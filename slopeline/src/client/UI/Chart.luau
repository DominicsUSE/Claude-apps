--!nonstrict
--!native
--!optimize 2
-- The drawn map of the Alpine country: the same land you ride through, inked on old paper.
-- The picture is painted from the real heights the first time it is opened and kept. Names,
-- sails, clouds and the changing light lie over it as ordinary interface.

local AssetService = game:GetService("AssetService")
local RunService = game:GetService("RunService")

local Folder = script.Parent
local Shared = game:GetService("ReplicatedStorage").Shared
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Courses = require(Shared.Courses)
local Realm = require(Shared.Realm)
local Lore = require(Shared.Realm.Lore)

local Chart = {}
Chart.shade = 0.96

local rgb = Color3.fromRGB
local V2 = Vector2.new
local W, H = 1024, 576
local LEFT, TOP = 5700, -9500 -- the world's z at the left edge and x at the top
local SCALE = 13 -- studs to a pixel; the road runs from left to right
local INK, GOLD = rgb(66, 44, 28), rgb(196, 152, 66)

local kept: any = nil -- the finished picture
local painting = false

local function spot(x: number, z: number): (number, number)
	return (LEFT - z) / SCALE, (x - TOP) / SCALE
end

---------------------------------------------------------------- brushes

local px: buffer = nil :: any

local function dot(x: number, y: number, r: number, cr: number, cg: number, cb: number, a: number)
	for yy = math.max(math.floor(y - r - 1), 0), math.min(math.ceil(y + r + 1), H - 1) do
		for xx = math.max(math.floor(x - r - 1), 0), math.min(math.ceil(x + r + 1), W - 1) do
			local d = math.sqrt((xx + 0.5 - x) ^ 2 + (yy + 0.5 - y) ^ 2)
			local k = math.clamp(r + 0.5 - d, 0, 1) * a
			if k > 0 then
				local at = (yy * W + xx) * 4
				local v = buffer.readu32(px, at)
				local r0, g0, b0 = v % 256, v // 256 % 256, v // 65536 % 256
				buffer.writeu32(px, at, 0xFF000000 + (r0 + (cr - r0) * k) // 1 + (g0 + (cg - g0) * k) // 1 * 256 + (b0 + (cb - b0) * k) // 1 * 65536)
			end
		end
	end
end

local function stroke(x1: number, y1: number, x2: number, y2: number, r: number, cr: number, cg: number, cb: number, a: number)
	local n = math.max(1, math.ceil(math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2) / math.max(r * 0.7, 0.5)))
	for k = 0, n do
		dot(x1 + (x2 - x1) * k / n, y1 + (y2 - y1) * k / n, r, cr, cg, cb, a)
	end
end

local function wedge(ax: number, ay: number, bx: number, by: number, cx: number, cy: number, cr: number, cg: number, cb: number)
	for t = 0, 1, 1 / math.max(math.sqrt((bx - cx) ^ 2 + (by - cy) ^ 2) * 1.6, 2) do
		stroke(ax, ay, bx + (cx - bx) * t, by + (cy - by) * t, 0.7, cr, cg, cb, 1)
	end
end

-- Little drawings: # ink, o paper, r red, g gold, b blue
local STAMPS: { [string]: { string } } = {
	town = { "......#......#......", "......#.....###.....", ".....###....#r#.....", ".....#r#...#rrr#....", "....#rrr#..#ooo#....", "....#ooo#..#o#o#....", ".#..#o#o#..#ooo#..#.", "###.#ooo####ooo#.###", "#r#.#o#o#r##o#o#.#r#", "#o###ooo#rr#ooo###o#", "#oo#o###o##o##o#ooo#", "#oooooooo###ooooooo#", "#o#oo#oo##o##oo#oo##", "#ooooooo#ooo#oooooo#", "####################" },
	village = { "......#......", "......#......", ".....###.....", ".....#o#.....", "..#..#o#..#..", ".#r#.#o#.#r#.", "#rrr##o##rrr#", "#ooo#ooo#ooo#", "#o#o#o#o#o#o#", "#############" },
	castle = { "#.#.#....#.#.#", "#####....#.###", "#ooo#....#ooo#", "#o#o#.#..#ooo#", "#ooo######o#o#", "#ooooooooo#oo#", "#oo#oo##ooooo#", "#ooooo##ooooo#", "##############" },
	church = { "....#....", "...###...", "....#....", "...###...", "..#bbb#..", "..#ooo#..", ".##o#o##.", "#oo###oo#", "#oo###oo#", "#########" },
	temple = { "......#......", "....##g##....", "..##ggggg##..", "#############", ".#o#.#o#.#o#.", ".#o#.#o#...#.", ".#o#.#o#.#o#.", ".#o#...#.#o#.", "#############", "#ooooooooooo#", "#############" },
	tower = { "..g..", ".grg.", "#####", ".#o#.", ".#o#.", ".#o#.", ".#o#.", "#####" },
	light = { ".ggg.", "g#g#g", ".###.", ".#r#.", ".#o#.", ".#r#.", ".#o#.", "#####" },
	falls = { "##...##", "#bo.ob#", "#bobob#", "#bobob#", ".obobo.", "bobobob", ".b.b.b." },
	ship = { "......#......", "......#oo....", "...oo.#ooo...", "..ooo.#oooo..", ".oooo.#oooo..", ".oooo.#ooooo.", "......#......", "#############", ".#rrrrrrrrr#.", "..#########.." },
	stag = { "#.#...#.#", ".###.###.", "...#.#...", "....##...", "...####..", "#######..", "#######..", "#..#..#..", "#..#..#.." },
}
local PENS = { ["#"] = { 62, 40, 26 }, o = { 244, 232, 204 }, r = { 158, 64, 44 }, g = { 214, 164, 66 }, b = { 84, 128, 150 } }

local function stamp(name: string, x: number, y: number, size: number)
	local rows = STAMPS[name]
	local w, h = #rows[1], #rows
	for j, row in rows do
		for i = 1, w do
			local pen = PENS[row:sub(i, i)]
			if pen then
				dot(x + (i - 0.5 - w / 2) * size, y + (j - h) * size, size * 0.62, pen[1], pen[2], pen[3], 1)
			end
		end
	end
end

-- The wyrm of Merrowmere: three coils above the water and a head that looks back.
local function wyrm(x: number, y: number)
	for k, r in { 13, 17, 14, 9 } do
		local cx = x + ({ 0, 31, 63, 88 })[k]
		for t = 0, 1, 0.03 do
			local a = math.pi * (1 + t)
			local ex, ey = cx + math.cos(a) * r, y + math.sin(a) * r * 1.05
			dot(ex, ey, 4.4 - k * 0.55, 58, 40, 30, 1)
			dot(ex, ey, 3.1 - k * 0.5, 104, 138, 116, 1)
			if t * 33 // 1 % 3 == 0 then
				dot(cx + math.cos(a) * (r + 5), y + math.sin(a) * (r + 5) * 1.05, 1, 158, 70, 48, 1)
			end
		end
		stroke(cx - r - 7, y + 2, cx + r + 7, y + 2, 0.6, 70, 100, 110, 0.8)
	end
	stroke(x - 13, y, x - 22, y - 24, 3.6, 58, 40, 30, 1)
	stroke(x - 13, y, x - 22, y - 24, 2.5, 104, 138, 116, 1)
	wedge(x - 38, y - 23, x - 22, y - 31, x - 20, y - 19, 58, 40, 30)
	wedge(x - 35, y - 23.5, x - 23, y - 29, x - 21.5, y - 21, 104, 138, 116)
	dot(x - 26, y - 26, 1.2, 214, 164, 66, 1)
	stroke(x - 21, y - 29, x - 13, y - 37, 1, 58, 40, 30, 1)
	stroke(x - 38, y - 22, x - 45, y - 19, 0.7, 158, 64, 44, 1)
end

local function rose(x: number, y: number, r: number)
	for k = 0, 71 do
		local a = k / 72 * math.pi * 2
		dot(x + math.cos(a) * r, y + math.sin(a) * r, 1, 150, 108, 44, 1)
		dot(x + math.cos(a) * r * 0.62, y + math.sin(a) * r * 0.62, 0.7, 150, 108, 44, 1)
	end
	for _, set in { { 0.52, 0.16, 8, math.pi / 8 }, { 0.8, 0.2, 4, math.pi / 4 }, { 1.24, 0.24, 4, 0 } } do
		for k = 1, set[3] do
			local a = k / set[3] * math.pi * 2 + set[4]
			local tx, ty = x + math.cos(a) * r * set[1], y + math.sin(a) * r * set[1]
			for _, side in { -1, 1 } do
				local b = a + side * math.pi / 4
				local light = side > 0
				wedge(tx, ty, x, y, x + math.cos(b) * r * set[2], y + math.sin(b) * r * set[2], if light then 222 else 120, if light then 176 else 78, if light then 82 else 34)
			end
		end
	end
	dot(x, y, 3.4, 62, 40, 26, 1)
	dot(x, y, 2, 226, 184, 92, 1)
end

---------------------------------------------------------------- the picture

local function paint(): any?
	Realm.load()
	px = buffer.create(W * H * 4)
	local since = os.clock()
	local grid, waters, woods = Realm.grids()
	local A = Realm.atlas
	local function cell(x: number, z: number): number
		return math.clamp((z - A.z0) // A.grid, 0, A.nz - 1) * A.nx + math.clamp((x - A.x0) // A.grid, 0, A.nx - 1)
	end
	-- the lie of the land under each pixel, once
	local lie = buffer.create(W * H * 4)
	for y = 0, H - 1 do
		for x = 0, W - 1 do
			buffer.writef32(lie, (y * W + x) * 4, Realm.height(TOP + (y + 0.5) * SCALE, LEFT - (x + 0.5) * SCALE))
		end
		if os.clock() - since > 0.008 then
			task.wait()
			since = os.clock()
		end
	end
	local function high(x: number, y: number): number
		return buffer.readf32(lie, (math.clamp(y, 0, H - 1) * W + math.clamp(x, 0, W - 1)) * 4)
	end
	for y = 0, H - 1 do
		for x = 0, W - 1 do
			local wx, wz = TOP + (y + 0.5) * SCALE, LEFT - (x + 0.5) * SCALE
			local at = cell(wx, wz)
			local h = high(x, y)
			local up, left, down, right = high(x, y - 1), high(x - 1, y), high(x, y + 1), high(x + 1, y)
			local grain = math.noise(x / 2.3, y / 2.3, 1.7) * 5 + math.noise(x / 60, y / 60, 4.1) * 12
			local r, g, b = 232 + grain, 213 + grain, 174 + grain
			local id = buffer.readu8(waters, at)
			local lake = id > 0 and h < A.levels[id] + 0.5
			if lake then
				local n = 0
				for _, d in { 45, 90, 135 } do -- lines that follow the shore
					for _, s in { cell(wx + d, wz), cell(wx - d, wz), cell(wx, wz + d), cell(wx, wz - d) } do
						if buffer.readu8(waters, s) == 0 then
							n = math.max(n, d)
						end
					end
				end
				local wave = math.sin(y * 1.1 + math.sin(x / 7) * 1.6 + math.noise(x / 30, y / 30) * 6)
				r, g, b = 138 + grain * 0.6 + n * 0.16, 166 + grain * 0.6 + n * 0.12, 164 + grain * 0.6 + n * 0.06
				if wave > 0.86 then
					r, g, b = r - 20, g - 14, b - 10
				end
			else
				local slope = math.sqrt((down - up) ^ 2 + (right - left) ^ 2) / (SCALE * 2)
				local light = math.clamp(((down - up) + (right - left)) / (SCALE * 2) / math.sqrt(1 + slope * slope), -1, 1)
				local wood = buffer.readu8(woods, at) % 16 / 15
				local snow = math.clamp((h - Realm.snowline(wx, wz)) / 160, 0, 1) * math.clamp(1.5 - slope, 0, 1)
				local green = math.clamp((900 - h) / 420, 0, 1)
				r += (190 - r) * green * 0.55
				g += (190 - g) * green * 0.4
				b += (124 - b) * green * 0.55
				r += (112 - r) * wood * 0.42
				g += (134 - g) * wood * 0.42
				b += (92 - b) * wood * 0.42
				r += (250 - r) * snow * 0.75
				g += (246 - g) * snow * 0.75
				b += (236 - b) * snow * 0.75
				local dark = if light < 0 then 1 + light * 0.52 else 1 + light * 0.08
				r, g, b = r * dark, g * (dark * 0.985), b * (dark * 0.95)
				if light < -0.5 and (x + y * 2 + math.noise(x / 9, y / 9) * 6) % 4 < 1.1 then -- pen strokes in the shade
					r, g, b = r * 0.8, g * 0.76, b * 0.72
				end
			end
			-- the paper is browned toward its edges
			local rim = math.min(x, y, W - 1 - x, H - 1 - y)
			local burn = math.clamp(1 - rim / 90 + math.noise(x / 40, y / 40, 9) * 0.3, 0, 1) ^ 2 * 0.4
			r, g, b = r * (1 - burn * 0.55), g * (1 - burn * 0.72), b * (1 - burn * 0.9)
			buffer.writeu32(px, (y * W + x) * 4, 0xFF000000 + math.clamp(r, 0, 255) // 1 + math.clamp(g, 0, 255) // 1 * 256 + math.clamp(b, 0, 255) // 1 * 65536)
		end
		if os.clock() - since > 0.008 then
			task.wait()
			since = os.clock()
		end
	end
	-- shorelines
	for y = 1, H - 2 do
		for x = 1, W - 2 do
			local wx, wz = TOP + (y + 0.5) * SCALE, LEFT - (x + 0.5) * SCALE
			local a = cell(wx, wz)
			local function wet(at: number): boolean
				local id = buffer.readu8(waters, at)
				return id > 0 and buffer.readf32(grid, at * 4) < A.levels[id] + 0.5
			end
			local w = wet(a)
			if w ~= wet(cell(wx + SCALE, wz)) or w ~= wet(cell(wx, wz - SCALE)) then
				dot(x + 0.5, y + 0.5, 0.7, 70, 58, 48, 0.8)
			end
		end
		if y % 24 == 0 then
			task.wait()
		end
	end
	for _, run in A.rivers do
		for k = 1, #run - 7, 4 do
			local x1, y1 = spot(run[k], run[k + 1])
			local x2, y2 = spot(run[k + 4], run[k + 5])
			stroke(x1, y1, x2, y2, math.clamp(run[k + 3] / 13, 0.45, 1.3), 86, 118, 130, 0.9)
		end
	end
	task.wait()
	-- trees where the woods are thick, one by one
	local rng = Random.new(8)
	for _ = 1, 5200 do
		local x, y = rng:NextNumber(24, W - 24), rng:NextNumber(24, H - 24)
		local wx, wz = TOP + y * SCALE, LEFT - x * SCALE
		local at = cell(wx, wz)
		if buffer.readu8(woods, at) % 16 / 15 > 0.42 + rng:NextNumber(0, 0.3) then
			local h = buffer.readf32(grid, at * 4)
			if h < 560 then
				dot(x, y - 2.4, 2.1, 70, 60, 36, 0.9)
				local leaf = ({ { 142, 150, 88 }, { 186, 128, 62 }, { 164, 92, 56 } })[rng:NextInteger(1, 3)]
				dot(x - 0.3, y - 2.7, 1.4, leaf[1], leaf[2], leaf[3], 1)
			else
				wedge(x, y - 6, x - 1.9, y, x + 1.9, y, 62, 70, 48)
				if h < 960 and rng:NextNumber() < 0.3 then
					stroke(x - 0.4, y - 3.4, x - 0.8, y - 0.8, 0.5, 200, 150, 66, 1)
				end
			end
		end
	end
	task.wait()
	-- the road itself
	local course = Courses.get("Alpine")
	for pass = 1, 2 do
		local last: { number }? = nil
		for i = 1, course.n, 6 do
			local p = course.main.P[i]
			local x, y = spot(p.X, p.Z)
			if last then
				if pass == 1 then
					stroke(last[1], last[2], x, y, 2.6, 62, 40, 26, 1)
				else
					stroke(last[1], last[2], x, y, 1.5, 206, 74, 46, 1)
				end
			end
			last = { x, y }
		end
	end
	for _, s in course.checkpoints do
		local p = course.main.P[math.clamp(math.floor(s / 4), 1, course.n)]
		local x, y = spot(p.X, p.Z)
		dot(x, y, 3, 62, 40, 26, 1)
		dot(x, y, 1.8, 244, 232, 204, 1)
	end
	for _, place in Lore do
		if STAMPS[place.kind] then
			local x, y = spot(place.at[1], place.at[2])
			stamp(place.kind, x, y + 4, if place.kind == "town" then 1.7 else 1.25)
		end
	end
	-- the margin
	wyrm(908, 354)
	stamp("ship", 946, 236, 1.5)
	stamp("ship", 872, 262, 1.1)
	stamp("stag", 338, 96, 1.4)
	stamp("stag", 356, 104, 1.1)
	rose(936, 478, 34)
	-- a gilded frame with a wyrm wound along it
	for k = 0, 11 do
		local shine = 0.72 + 0.34 * math.sin(k / 11 * math.pi)
		for x = k, W - 1 - k do
			dot(x + 0.5, k + 0.5, 0.5, 206 * shine, 158 * shine, 70 * shine, 1)
			dot(x + 0.5, H - k - 0.5, 0.5, 206 * shine, 158 * shine, 70 * shine, 1)
		end
		for y = k, H - 1 - k do
			dot(k + 0.5, y + 0.5, 0.5, 206 * shine, 158 * shine, 70 * shine, 1)
			dot(W - k - 0.5, y + 0.5, 0.5, 206 * shine, 158 * shine, 70 * shine, 1)
		end
	end
	for x = 26, W - 26, 0.7 do
		local s = math.sin(x / 7) * 2.6
		dot(x, 6 + s, 1.1, 92, 56, 24, 0.9)
		dot(x, H - 6 + s, 1.1, 92, 56, 24, 0.9)
	end
	for y = 26, H - 26, 0.7 do
		local s = math.sin(y / 7) * 2.6
		dot(6 + s, y, 1.1, 92, 56, 24, 0.9)
		dot(W - 6 + s, y, 1.1, 92, 56, 24, 0.9)
	end
	for _, e in { { 14, 14, 1, 1 }, { W - 14, 14, -1, 1 }, { 14, H - 14, 1, -1 }, { W - 14, H - 14, -1, -1 } } do -- heads at the corners
		dot(e[1], e[2], 13, 62, 40, 26, 1)
		dot(e[1], e[2], 11.4, 214, 168, 78, 1)
		wedge(e[1] + e[3] * 8, e[2] + e[4] * 6, e[1] - e[3] * 6, e[2] - e[4] * 1, e[1] - e[3] * 1, e[2] + e[4] * 7, 92, 48, 26)
		stroke(e[1] - e[3] * 3, e[2] - e[4] * 1, e[1] - e[3] * 7, e[2] - e[4] * 7, 1.1, 92, 48, 26, 1)
		stroke(e[1], e[2] + e[4], e[1] - e[3] * 1, e[2] - e[4] * 7, 1.1, 92, 48, 26, 1)
		dot(e[1] - e[3] * 0.5, e[2] + e[4] * 2, 1.3, 250, 226, 150, 1)
	end
	local image = AssetService:CreateEditableImage({ Size = V2(W, H) })
	if not image then
		return nil
	end
	image:WritePixelsBuffer(Vector2.zero, V2(W, H), px)
	px = nil :: any
	local live = Content.fromObject(image)
	local ok, result, fixed = pcall(AssetService.CreateDataModelContentAsync, AssetService, live)
	if ok and result == Enum.CreateContentResult.Success then
		image:Destroy()
		return fixed
	end
	return live
end

---------------------------------------------------------------- the page

local FONTS = { land = Enum.Font.Fondamento, range = Enum.Font.Fondamento, water = Enum.Font.Garamond, river = Enum.Font.Garamond }

function Chart.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local function back()
		nav.open("Courses", { course = "Alpine" })
	end
	local x, y = Router.header(body, "The high country", back)
	local foot = if compact then 40 else 74
	local h = size.Y - y - foot - (if compact then 6 else 20)
	local w = math.min(size.X - x * 2, h * W / H)
	h = w * H / W
	local left = (size.X - w) / 2
	local sheet = Kit.box(body, left, y, w, h, rgb(214, 194, 152), 4, { ClipsDescendants = true, Name = "Sheet" })
	local tale = Kit.text(body, "Unrolling the map", left, y + h + (if compact then 6 else 14), w, if compact then 17 else 24, { font = Kit.Body })
	local open = true
	local pulse: RBXScriptConnection? = nil

	local function dress(content: any)
		Kit.make("ImageLabel", { Name = "Picture", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ImageContent = content }, sheet)
		-- light that wanders from dawn to gold and back
		local glow = Kit.make("Frame", { Name = "Light", Size = UDim2.fromScale(1, 1), BackgroundColor3 = rgb(255, 214, 140), BackgroundTransparency = 0, ZIndex = 4 }, sheet)
		local sweep = Kit.make("UIGradient", {
			Rotation = 20,
			Color = ColorSequence.new(rgb(255, 196, 128), rgb(150, 160, 214)),
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.72), NumberSequenceKeypoint.new(0.45, 1), NumberSequenceKeypoint.new(1, 0.8) }),
		}, glow)
		local clouds = {}
		for k = 1, 7 do
			local cw = w * (0.16 + k % 3 * 0.05)
			clouds[k] = Kit.make("ImageLabel", {
				Name = "Cloud", Size = UDim2.fromOffset(cw, cw * 0.5), BackgroundTransparency = 1, ZIndex = 3,
				Image = "rbxasset://textures/particles/smoke_main.dds", ImageColor3 = if k % 2 == 0 then rgb(255, 252, 240) else rgb(60, 48, 40), ImageTransparency = if k % 2 == 0 then 0.55 else 0.82,
			}, sheet)
		end
		local sparks = {}
		local rng = Random.new(5)
		for k = 1, 34 do
			local sx, sy = spot(rng:NextNumber(-7000, -4600), rng:NextNumber(-7500, -5900))
			sparks[k] = { Kit.make("Frame", { Size = UDim2.fromOffset(if k % 3 == 0 then 9 else 6, 1.4), Position = UDim2.fromScale(sx / W, sy / H), BackgroundColor3 = rgb(255, 255, 246), BorderSizePixel = 0, BackgroundTransparency = 1, ZIndex = 2 }, sheet), rng:NextNumber(0, 6.28) }
		end
		pulse = RunService.Heartbeat:Connect(function()
			local now = os.clock()
			sweep.Rotation = 20 + math.sin(now * 0.12) * 60
			sweep.Offset = V2(math.sin(now * 0.09) * 0.35, 0)
			for k, c in clouds do
				local t = (now * (0.006 + k * 0.0012) + k * 0.17) % 1.4 - 0.25
				c.Position = UDim2.fromScale(t, 0.02 + (k * 0.137) % 0.8)
			end
			for _, s in sparks do
				s[1].BackgroundTransparency = 1 - math.max(math.sin(now * 1.4 + s[2]), 0) ^ 3 * 0.85
			end
		end)
		tale.Text = "Point at a name to hear what is told about it."
		local unit = w / W
		for _, place in Lore do
			local sx, sy = spot(place.at[1], place.at[2])
			local big = ({ 15, 25, 35 })[place.size]
			local free = place.kind == "land" or place.kind == "range" or place.kind == "water" or place.kind == "river"
			local label = Kit.make("TextButton", {
				Name = place.name, AutoButtonColor = false, BackgroundTransparency = 1, ZIndex = 5,
				AnchorPoint = V2(0.5, if free then 0.5 elseif place.above then 1 else 0), Position = UDim2.fromScale(sx / W, (sy + (if free then 0 elseif place.above then -8 else 5)) / H),
				Size = UDim2.fromOffset(big * unit * #place.name * 0.62 + 16, big * unit * 1.35),
				FontFace = Font.fromEnum(FONTS[place.kind] or Enum.Font.Garamond), Text = place.name, TextSize = math.max(big * unit, 9),
				TextColor3 = if place.kind == "water" or place.kind == "river" then rgb(34, 66, 84) else INK, Rotation = place.turn or 0,
			}, sheet)
			Kit.make("UIStroke", { Color = rgb(244, 230, 196), Thickness = if place.size > 1 then 1.6 else 1.1, Transparency = 0.35 }, label)
			local function tell()
				tale.Text = `{place.name}. {place.tale}`
			end
			label.MouseEnter:Connect(tell)
			label.Activated:Connect(tell)
			label.SelectionGained:Connect(tell)
		end
		Kit.make("UIStroke", { Color = GOLD, Thickness = 1 }, sheet)
	end

	task.spawn(function()
		while painting do
			task.wait(0.1)
		end
		if not kept then
			painting = true
			local ok, picture = pcall(paint)
			painting = false
			if ok then
				kept = picture
			else
				warn("Slopeline map: " .. tostring(picture))
			end
		end
		if open then
			if kept then
				dress(kept)
			else
				tale.Text = "The map cannot be drawn on this device."
			end
		end
	end)
	return {
		back = back,
		closed = function()
			open = false
			if pulse then
				pulse:Disconnect()
			end
		end,
	}
end

return Chart
