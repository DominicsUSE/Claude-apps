--!nonstrict
-- Slopeline's look: the graphics of a live race broadcast. Flat charcoal plates, off-white
-- type, one electric lime for "you" and "do this", and the course's real elevation line
-- wherever another game would put decoration. No gradients, no glow, corners barely eased.

local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local State = require(script.Parent.Parent.State)
local Audio = require(script.Parent.Parent.Audio)

local Kit = {}
local rgb = Color3.fromRGB
local V2 = Vector2.new

Kit.Asphalt = rgb(20, 22, 24) -- plates
Kit.Tar = rgb(37, 41, 45) -- plates on plates
Kit.Kerb = rgb(56, 61, 67) -- controls
Kit.Line = rgb(78, 84, 91) -- hairlines, empty meters
Kit.Chalk = rgb(243, 244, 240)
Kit.Grit = rgb(168, 175, 182)
Kit.Hi = rgb(200, 245, 40)
Kit.HiDark = rgb(74, 92, 8)
Kit.Glacier = rgb(134, 178, 204)
Kit.Coral = rgb(255, 98, 72)
Kit.Medal = { rgb(236, 196, 92), rgb(200, 207, 214), rgb(205, 146, 100) }
Kit.Course = { Alpine = rgb(134, 178, 204), Coastal = rgb(226, 160, 112), Neon = rgb(170, 146, 214) } :: { [string]: Color3 }
Kit.Round = 4

local TITILLIUM = "rbxasset://fonts/families/TitilliumWeb.json"
-- Display carries positions, speed, times and titles. Sign is the same face a step lighter.
Kit.Display = Font.new(TITILLIUM, Enum.FontWeight.Heavy)
Kit.Sign = Font.new(TITILLIUM, Enum.FontWeight.Bold)
Kit.Body = Enum.Font.BuilderSansMedium
Kit.Strong = Enum.Font.BuilderSansBold

-- Advance widths per 1000 of TextSize, ASCII 32 to 126, so text can be laid out without a
-- call that yields.
local WIDE = {
	[Kit.Sign] = { 145, 184, 270, 368, 368, 368, 461, 157, 202, 202, 279, 368, 173, 268, 168, 306, 368, 368, 368, 368, 368, 368, 368, 368, 368, 368, 168, 183, 368, 368, 368, 287, 640, 396, 400, 357, 419, 364, 349, 402, 445, 188, 199, 390, 310, 564, 456, 429, 387, 429, 408, 358, 346, 430, 396, 611, 374, 366, 350, 233, 327, 233, 368, 408, 176, 336, 358, 293, 361, 335, 235, 351, 364, 170, 170, 339, 178, 552, 364, 350, 358, 357, 245, 310, 239, 364, 327, 508, 312, 329, 298, 237, 176, 237, 368 },
	[Kit.Display] = { 141, 191, 358, 362, 362, 438, 462, 175, 214, 214, 273, 362, 190, 234, 185, 362, 362, 362, 362, 362, 362, 362, 362, 362, 362, 362, 189, 193, 362, 362, 362, 311, 675, 420, 399, 350, 430, 361, 343, 407, 431, 192, 211, 400, 321, 562, 452, 440, 402, 439, 406, 380, 341, 421, 393, 602, 383, 388, 374, 224, 362, 223, 416, 394, 278, 366, 374, 306, 375, 363, 235, 369, 380, 184, 184, 364, 184, 566, 380, 371, 375, 375, 242, 321, 244, 379, 360, 521, 354, 359, 329, 237, 188, 236, 362 },
}

local L, C, R = Enum.TextXAlignment.Left, Enum.TextXAlignment.Center, Enum.TextXAlignment.Right
Kit.L, Kit.C, Kit.R = L, C, R

function Kit.make(class: string, props: { [string]: any }, parent: Instance?): any
	local item = Instance.new(class :: any) :: any
	for k, v in props do
		item[k] = v
	end
	if item:IsA("GuiObject") and props.BorderSizePixel == nil then
		item.BorderSizePixel = 0
	end
	if parent then
		item.Parent = parent
	end
	return item
end
local make = Kit.make

function Kit.box(parent: Instance, x: number, y: number, w: number, h: number, color: Color3?, corner: number?, props: { [string]: any }?): Frame
	local f = make("Frame", {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundColor3 = color or Kit.Asphalt,
		BackgroundTransparency = if color then 0 else 1,
	})
	for k, v in props or {} do
		f[k] = v
	end
	if corner and corner > 0 then
		make("UICorner", { CornerRadius = UDim.new(0, corner) }, f)
	end
	f.Parent = parent
	return f
end
local box = Kit.box

-- A plate for text to sit on, over the 3D view.
function Kit.panel(parent: Instance, x: number, y: number, w: number, h: number, props: { [string]: any }?): Frame
	local f = box(parent, x, y, w, h, Kit.Asphalt, Kit.Round, { BackgroundTransparency = 0.08 })
	for k, v in props or {} do
		f[k] = v
	end
	return f
end

-- A full-height plate against one side of the screen. It runs on past the edge, so the page
-- can slide in without uncovering a gap.
function Kit.slab(parent: Frame, side: string, w: number, size: Vector2): Frame
	return box(parent, if side == "left" then -120 else size.X - w, -60, w + 120, size.Y + 120, Kit.Asphalt, 0, { Active = true, Name = "Slab", ZIndex = 0 })
end

local function face(item: any, font: any)
	if typeof(font) == "Font" then
		item.FontFace = font
	else
		item.Font = font
	end
end

-- opts: color, align, font, wrap, h, props
function Kit.text(parent: Instance, text: string, x: number, y: number, w: number, size: number, opts: any?): TextLabel
	local o = opts or {}
	local t = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, o.h or math.ceil(size * 1.1)),
		Text = text,
		TextSize = size,
		TextColor3 = o.color or Kit.Chalk,
		TextXAlignment = o.align or L,
		TextYAlignment = if o.wrap then Enum.TextYAlignment.Top else Enum.TextYAlignment.Center,
		TextWrapped = o.wrap == true,
		TextTruncate = if o.wrap then Enum.TextTruncate.None else Enum.TextTruncate.AtEnd,
	})
	face(t, o.font or Kit.Sign)
	if size > 100 then
		-- Roblox stops TextSize at 100. Lay it out at 100 and enlarge the label.
		local k = size / 100
		t.TextSize = 100
		t.Size = UDim2.fromOffset(w / k, (o.h or math.ceil(size * 1.1)) / k)
		make("UIScale", { Scale = k }, t)
	end
	for k, v in o.props or {} do
		t[k] = v
	end
	t.Parent = parent
	return t
end

function Kit.width(text: string, size: number, font: any?): number
	local wide = WIDE[font or Kit.Sign]
	if not wide then
		return TextService:GetTextSize(text, size, font, V2(4000, 4000)).X
	end
	local n = 0
	for _, code in utf8.codes(text) do
		n += wide[code - 31] or 380
	end
	return n * size / 1000
end

function Kit.stroke(target: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	return make("UIStroke", { Color = color, Thickness = thickness, Transparency = transparency or 0, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, target)
end

function Kit.tween(target: Instance, seconds: number, goals: { [string]: any }, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	if State.setting("reducedMotion") then
		seconds = math.min(seconds, 0.05)
	end
	local tween = TweenService:Create(target, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goals)
	tween:Play()
	return tween
end

---------------------------------------------------------------- drawing

-- One straight stroke with round ends.
function Kit.stick(parent: Instance, a: Vector2, b: Vector2, weight: number, color: Color3, z: number?): Frame
	local d = b - a
	return box(parent, 0, 0, d.Magnitude + weight, weight, color, weight, {
		AnchorPoint = V2(0.5, 0.5),
		Position = UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2),
		Rotation = math.deg(math.atan2(d.Y, d.X)),
		ZIndex = z or 1,
	})
end

-- Icons are strokes on a 24 unit grid: numbers are x,y pairs of one line; { cx, cy, r } with
-- `o` is a ring and with `dot` a filled circle.
local ICONS: { [string]: { any } } = {
	back = { { 14, 5, 7, 12, 14, 19 } },
	left = { { 15, 4, 7, 12, 15, 20 } },
	right = { { 9, 4, 17, 12, 9, 20 } },
	pause = { { 8.5, 5, 8.5, 19 }, { 15.5, 5, 15.5, 19 } },
	play = { { 7, 4.5, 18.5, 12, 7, 19.5, 7, 4.5 } },
	jump = { { 6, 9, 12, 3.5, 18, 9 }, { 12, 4, 12, 13.5 }, { 2.5, 17, 5, 19, 19, 19, 21.5, 17 } },
	brake = { { 12, 6.5, 12, 13 }, { o = true, 12, 12, 7.5 }, { dot = true, 12, 16.4, 1.2 }, { 3.6, 5.5, 1.5, 9, 1, 12, 1.5, 15, 3.6, 18.5 }, { 20.4, 5.5, 22.5, 9, 23, 12, 22.5, 15, 20.4, 18.5 } },
	tuck = { { dot = true, 18, 6.6, 2.5 }, { 14.5, 9, 6, 10.6, 12.5, 14, 9, 18 }, { 13.5, 10, 9.5, 12.4 }, { 3.5, 19, 5.5, 20.5, 18.5, 20.5, 20.5, 19 } },
	flip = { { 4, 9, 20, 9 }, { 4, 15, 20, 15 }, { 9, 5, 12, 2.5, 15, 5 }, { 9, 19, 12, 21.5, 15, 19 } },
	shove = { { 3, 12, 21, 12 }, { 17, 8, 21, 12, 17, 16 }, { 7, 8, 3, 12, 7, 16 } },
	spin = { { 19.5, 9, 16.5, 5.4, 12, 4, 7.4, 5.4, 4.4, 9.4, 4.2, 14, 7, 18.2, 12, 20, 16.6, 18.6 }, { 20.5, 4, 19.8, 9.4, 14.6, 8.8 } },
	grab = { { 3, 18, 5, 20, 19, 20, 21, 18 }, { 12, 3, 12, 15 }, { 8, 11.5, 12, 15.5, 16, 11.5 } },
	camera = { { 3, 7.5, 8, 7.5, 9.5, 5, 14.5, 5, 16, 7.5, 21, 7.5, 21, 19, 3, 19, 3, 7.5 }, { o = true, 12, 13, 3.6 } },
	gear = { { o = true, 12, 12, 4 }, { 12, 2.5, 12, 5 }, { 12, 19, 12, 21.5 }, { 2.5, 12, 5, 12 }, { 19, 12, 21.5, 12 }, { 5.3, 5.3, 7, 7 }, { 17, 17, 18.7, 18.7 }, { 18.7, 5.3, 17, 7 }, { 7, 17, 5.3, 18.7 } },
	person = { { o = true, 12, 7.5, 3.8 }, { 4, 20.5, 5.4, 16.5, 9, 14.8, 15, 14.8, 18.6, 16.5, 20, 20.5 } },
	board = { { 1.5, 8.5, 4.5, 11, 19.5, 11, 22.5, 8.5 }, { o = true, 7, 15.5, 2 }, { o = true, 17, 15.5, 2 } },
	hill = { { 2, 19.5, 8.5, 7, 12.5, 13, 15.5, 9.5, 22, 19.5, 2, 19.5 } },
	shop = { { 4, 8, 20, 8, 19, 20.5, 5, 20.5, 4, 8 }, { 8.5, 10.5, 8.5, 6, 10, 3.8, 14, 3.8, 15.5, 6, 15.5, 10.5 } },
	clock = { { o = true, 12, 12, 8.5 }, { 12, 7, 12, 12, 15.5, 14 } },
	goal = { { 5, 21.5, 5, 3, 19, 3, 15.5, 7.8, 19, 12.5, 5, 12.5 } },
	restart = { { 4.5, 9, 7.5, 5.4, 12, 4, 16.6, 5.4, 19.6, 9.4, 19.8, 14, 17, 18.2, 12, 20, 7.4, 18.6 }, { 3.5, 4, 4.2, 9.4, 9.4, 8.8 } },
	home = { { 3, 11.5, 12, 3.5, 21, 11.5 }, { 5.5, 10, 5.5, 20.5, 18.5, 20.5, 18.5, 10 } },
	check = { { 4.5, 12.5, 10, 18, 20, 6.5 } },
	lock = { { 5.5, 11, 18.5, 11, 18.5, 20.5, 5.5, 20.5, 5.5, 11 }, { 8, 11, 8, 7, 10, 4, 14, 4, 16, 7, 16, 11 } },
	plus = { { 12, 5, 12, 19 }, { 5, 12, 19, 12 } },
	minus = { { 5, 12, 19, 12 } },
	turn = { { 3, 12, 6, 8.5, 12, 7, 18, 8.5, 21, 12 }, { 17.5, 12.5, 21, 12, 20.8, 8 }, { 3, 12, 6, 15.5, 12, 17 } },
	walk = { { dot = true, 13, 4, 2.2 }, { 12.5, 8, 11, 14, 14, 17, 14.5, 21 }, { 11, 14, 8.5, 17, 7, 21 }, { 7.5, 12, 9, 9, 12.5, 8, 15, 11, 18, 12 } },
	Live = { { o = true, 12, 12, 8.5 }, { 12, 7, 12, 12, 15.5, 14 } },
	Clear = { { o = true, 12, 12, 4 }, { 12, 2.5, 12, 5 }, { 12, 19, 12, 21.5 }, { 2.5, 12, 5, 12 }, { 19, 12, 21.5, 12 }, { 5.3, 5.3, 7, 7 }, { 17, 17, 18.7, 18.7 }, { 18.7, 5.3, 17, 7 }, { 7, 17, 5.3, 18.7 } },
	Overcast = { { 6, 18, 3.5, 15.5, 3.8, 12.5, 6.8, 11, 8, 7.6, 11.5, 6, 15.2, 7.4, 16.6, 10.6, 19.8, 11.6, 20.8, 14.6, 18.6, 18, 6, 18 } },
	LightSnow = { { 6, 13, 3.5, 11, 4, 8, 7, 7, 9, 4, 13, 3.4, 16, 6.4, 19.4, 7.4, 20, 11, 18, 13, 6, 13 }, { dot = true, 8, 18, 1.3 }, { dot = true, 16, 18, 1.3 } },
	HeavySnow = { { 6, 12, 3.5, 10, 4, 7, 7, 6, 9, 3, 13, 2.4, 16, 5.4, 19.4, 6.4, 20, 10, 18, 12, 6, 12 }, { dot = true, 7, 16, 1.3 }, { dot = true, 12, 17, 1.3 }, { dot = true, 17, 16, 1.3 }, { dot = true, 9.5, 21, 1.3 }, { dot = true, 14.5, 21, 1.3 } },
	Fog = { { 4, 7, 17, 7 }, { 7, 12, 20.5, 12 }, { 3.5, 17, 15, 17 } },
	Sunset = { { 2.5, 18, 21.5, 18 }, { 6.5, 18, 7, 14.5, 9.4, 12, 12, 11.4, 14.6, 12, 17, 14.5, 17.5, 18 }, { 12, 4, 12, 7.5 }, { 4, 8.5, 6.2, 10.5 }, { 20, 8.5, 17.8, 10.5 } },
}

function Kit.icon(parent: Instance, name: string, cx: number, cy: number, size: number, color: Color3?, weight: number?): Frame
	local k = size / 24
	local thick = weight or math.max(size * 0.095, 1.6)
	local tone = color or Kit.Chalk
	local f = make("Frame", { Name = "Icon", BackgroundTransparency = 1, AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromOffset(cx, cy), Size = UDim2.fromOffset(size, size) }, parent)
	for _, line in ICONS[name] or ICONS.goal do
		if line.o or line.dot then
			local r = line[3] * k
			local ring = box(f, line[1] * k - r, line[2] * k - r, r * 2, r * 2, tone, r, { BackgroundTransparency = if line.dot then 0 else 1 })
			if line.o then
				Kit.stroke(ring, tone, thick)
			end
		else
			for n = 1, #line - 3, 2 do
				Kit.stick(f, V2(line[n], line[n + 1]) * k, V2(line[n + 2], line[n + 3]) * k, thick, tone)
			end
		end
	end
	return f
end

function Kit.tint(icon: Instance, color: Color3)
	for _, d in icon:GetDescendants() do
		if d:IsA("Frame") then
			d.BackgroundColor3 = color
		elseif d:IsA("UIStroke") then
			d.Color = color
		end
	end
end

---------------------------------------------------------------- buttons

local halo: Frame? = nil
local function selection(): Frame
	if not halo then
		local f = make("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(-5, -5), Size = UDim2.new(1, 10, 1, 10) })
		make("UICorner", { CornerRadius = UDim.new(0, Kit.Round + 4) }, f)
		Kit.stroke(f, Kit.Chalk, 3)
		halo = f
	end
	return halo :: Frame
end

export type Button = {
	hit: TextButton,
	plate: Frame,
	label: TextLabel,
	sub: TextLabel?,
	set: (string) -> (),
	note: (string) -> (),
	enable: (boolean) -> (),
	enabled: boolean,
	mark: (boolean) -> (),
}

local LOOK = {
	primary = { rest = Kit.Hi, over = rgb(218, 255, 92), ink = Kit.Asphalt, sub = Kit.HiDark, bar = Kit.Asphalt },
	plain = { rest = Kit.Kerb, over = rgb(64, 69, 75), ink = Kit.Chalk, sub = Kit.Grit, bar = Kit.Hi },
	ghost = { rest = Kit.Asphalt, over = Kit.Kerb, ink = Kit.Chalk, sub = Kit.Grit, bar = Kit.Hi, clear = 1, clearOver = 0 },
	danger = { rest = Kit.Kerb, over = Kit.Coral, ink = Kit.Coral, inkOver = Kit.Asphalt, sub = Kit.Grit, bar = Kit.Coral },
	marked = { rest = Kit.Chalk, over = Kit.Chalk, ink = Kit.Asphalt, sub = Kit.HiDark, bar = Kit.Hi },
}

-- opts: kind, text, size (label px), sub, align, icon, font, on, sound, enabled, name
function Kit.button(parent: Instance, x: number, y: number, w: number, h: number, opts: any): Button
	local look = LOOK[opts.kind or "plain"]
	local hit = make("TextButton", {
		Name = opts.name or opts.text or "Button",
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		SelectionImageObject = selection(),
	})
	local plate = box(hit, 0, 0, 0, 0, look.rest, Kit.Round, { Size = UDim2.fromScale(1, 1), AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Name = "Plate", BackgroundTransparency = look.clear or 0, ClipsDescendants = true })
	local press = make("UIScale", { Scale = 1 }, plate)
	-- Slides out of the edge when you point at it.
	local bar = box(plate, 0, 0, 0, 0, look.bar, 0, { Size = UDim2.new(0, 0, 1, 0), Name = "Bar" })
	local size = opts.size or math.floor(h * 0.5)
	local pad = math.floor(math.clamp(h * 0.34, 10, 24))
	local left = pad
	local icon: Frame? = nil
	if opts.icon then
		local s = opts.iconSize or math.floor(size * 0.86)
		icon = Kit.icon(plate, opts.icon, if opts.text then pad + s / 2 else w / 2, h / 2, s, look.ink)
		left = pad + s + math.floor(pad * 0.7)
	end
	local label = Kit.text(plate, opts.text or "", left, 0, 0, size, {
		color = look.ink,
		align = opts.align or (if opts.sub or opts.icon then L else C),
		font = opts.font or (if opts.kind == "primary" then Kit.Display else Kit.Sign),
		props = { Size = UDim2.new(1, -left - pad, 1, 0), Name = "Label" },
	})
	local sub: TextLabel? = nil
	if opts.sub then
		sub = Kit.text(plate, opts.sub, pad, 0, 0, opts.subSize or math.max(math.floor(size * 0.6), 14), {
			color = look.sub,
			align = R,
			font = Kit.Strong,
			props = { Size = UDim2.new(1, -pad * 2, 1, 0), Name = "Sub" },
		})
	end

	local self: Button
	local over, held, marked = false, false, false
	local function paint(quick: boolean?)
		local now = if marked then LOOK.marked else look
		local lit = over and self.enabled
		local ink = if not self.enabled then Kit.Line elseif lit and now.inkOver then now.inkOver else now.ink
		label.TextColor3 = ink
		if icon then
			Kit.tint(icon, ink)
		end
		if sub then
			sub.TextColor3 = if self.enabled then now.sub else Kit.Line
		end
		bar.BackgroundColor3 = now.bar
		Kit.tween(plate, if quick then 0 else 0.1, {
			BackgroundColor3 = if not self.enabled then Kit.Tar elseif lit then now.over else now.rest,
			BackgroundTransparency = if not self.enabled and now.clear then now.clear elseif lit then now.clearOver or 0 else now.clear or 0,
		})
		Kit.tween(bar, if quick then 0 else 0.12, { Size = UDim2.new(0, if lit and not marked then 5 else 0, 1, 0) })
		Kit.tween(press, 0.07, { Scale = if held and self.enabled then 0.965 else 1 })
	end
	self = {
		hit = hit,
		plate = plate,
		label = label,
		sub = sub,
		enabled = opts.enabled ~= false,
		set = function(text)
			label.Text = text
		end,
		note = function(text)
			if sub then
				sub.Text = text
			end
		end,
		enable = function(on)
			self.enabled = on
			hit.Selectable = on
			paint()
		end,
		mark = function(on)
			marked = on
			paint()
		end,
	}
	hit.MouseEnter:Connect(function()
		over = true
		if self.enabled then
			Audio.play("hover")
		end
		paint()
	end)
	hit.MouseLeave:Connect(function()
		over, held = false, false
		paint()
	end)
	hit.SelectionGained:Connect(function()
		over = true
		paint()
	end)
	hit.SelectionLost:Connect(function()
		over, held = false, false
		paint()
	end)
	hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch or input.KeyCode == Enum.KeyCode.ButtonA then
			held = true
			paint()
		end
	end)
	hit.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			over = false
		end
		held = false
		paint()
	end)
	hit.Activated:Connect(function()
		if not self.enabled then
			Audio.play("deny")
			return
		end
		Audio.play(opts.sound or "click")
		if opts.on then
			opts.on()
		end
	end)
	paint(true)
	hit.Parent = parent
	return self
end

-- For things you would not want to press by accident: the first press arms it, the second,
-- within a few seconds, does it.
function Kit.sure(parent: Instance, x: number, y: number, w: number, h: number, opts: any): Button
	local armed, first = 0, 0
	local on, text = opts.on, opts.text
	local b: Button
	opts.on = function()
		local t = os.clock()
		if t < armed then
			if t - first < 0.25 then
				return -- the second half of a double click
			end
			armed = 0
			b.set(text)
			on()
			return
		end
		local mine = t + 2.6
		first = t
		armed = mine
		b.set(opts.ask or "Press again")
		task.delay(2.6, function()
			if armed == mine and b.hit.Parent then
				armed = 0
				b.set(text)
			end
		end)
	end
	b = Kit.button(parent, x, y, w, h, opts)
	return b
end

-- A plate you can pick out of a set. Put anything on `plate`; `set(true)` marks it as picked.
function Kit.choice(parent: Instance, x: number, y: number, w: number, h: number, name: string, on: () -> ()): any
	local hit = make("TextButton", { Name = name, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BackgroundTransparency = 1, Text = "", AutoButtonColor = false, SelectionImageObject = selection() })
	local plate = box(hit, 0, 0, w, h, Kit.Tar, Kit.Round, { ClipsDescendants = true, Name = "Plate", BackgroundTransparency = 0.04 })
	local bar = box(plate, 0, h - 4, 0, 4, Kit.Hi, 0, { ZIndex = 4, Name = "Bar" })
	local over, picked = false, false
	local function paint(quick: boolean?)
		Kit.tween(plate, if quick then 0 else 0.1, { BackgroundColor3 = if picked then Kit.Kerb elseif over then rgb(46, 51, 56) else Kit.Tar })
		Kit.tween(bar, if quick then 0 else 0.16, { Size = UDim2.fromOffset(if picked then w elseif over then w * 0.12 else 0, 4) }, Enum.EasingStyle.Cubic)
	end
	local function hover(now: boolean)
		return function()
			over = now
			if now and not picked then
				Audio.play("hover")
			end
			paint()
		end
	end
	hit.MouseEnter:Connect(hover(true))
	hit.MouseLeave:Connect(hover(false))
	hit.SelectionGained:Connect(hover(true))
	hit.SelectionLost:Connect(hover(false))
	hit.Activated:Connect(function()
		Audio.play("click")
		on()
	end)
	hit.Parent = parent
	return {
		hit = hit,
		plate = plate,
		set = function(yes: boolean, quick: boolean?)
			picked = yes
			paint(quick)
		end,
	}
end

-- A row of choices where exactly one is on.
function Kit.segment(parent: Instance, x: number, y: number, w: number, h: number, options: { { id: string, text: string } }, current: string, pick: (string) -> (), size: number?): { set: (string) -> (), buttons: { [string]: Button } }
	local rail = box(parent, x, y, w, h, Kit.Asphalt, Kit.Round, { BackgroundTransparency = 0.08 })
	local each = w / #options
	local buttons: { [string]: Button } = {}
	local under = box(rail, 0, h - 3, each, 3, Kit.Hi, 0, { ZIndex = 3 })
	local at = {}
	local self
	self = {
		buttons = buttons,
		set = function(id: string)
			for key, b in buttons do
				b.label.TextColor3 = if key == id then Kit.Chalk else Kit.Grit
			end
			Kit.tween(under, 0.16, { Position = UDim2.fromOffset(at[id] or 0, h - 3) }, Enum.EasingStyle.Cubic)
		end,
	}
	for k, option in options do
		at[option.id] = (k - 1) * each
		buttons[option.id] = Kit.button(rail, (k - 1) * each, 0, each, h, {
			kind = "ghost",
			text = option.text,
			size = size or math.floor(h * 0.44),
			align = C,
			on = function()
				self.set(option.id)
				pick(option.id)
			end,
		})
		buttons[option.id].hit.MouseLeave:Connect(function()
			self.set(self.now or current)
		end)
	end
	local set = self.set
	self.set = function(id: string)
		self.now = id
		set(id)
	end
	self.set(current)
	return self
end

function Kit.focus(target: GuiObject?)
	GuiService.SelectedObject = if State.device == "gamepad" then target else nil
end

---------------------------------------------------------------- marks

-- Hex nut: the currency.
function Kit.nut(parent: Instance, cx: number, cy: number, size: number, color: Color3?, hole: Color3?): Frame
	local f = make("Frame", { BackgroundTransparency = 1, AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromOffset(cx, cy), Size = UDim2.fromOffset(size, size), Name = "Nut" }, parent)
	for k = 0, 2 do
		make("Frame", { AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.52, 0.9), Rotation = k * 60, BackgroundColor3 = color or Kit.Hi }, f)
	end
	local inner = make("Frame", { AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.42, 0.42), BackgroundColor3 = hole or Kit.Asphalt }, f)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, inner)
	return f
end

-- A chequered strip for the finish.
function Kit.chequer(parent: Instance, x: number, y: number, cell: number, cols: number, rows: number, z: number?)
	for c = 0, cols - 1 do
		for r = 0, rows - 1 do
			box(parent, x + c * cell, y + r * cell, cell, cell, if (c + r) % 2 == 0 then Kit.Chalk else Kit.Asphalt, 0, { ZIndex = z or 2 })
		end
	end
end

-- The name, over the line of a real descent.
function Kit.wordmark(parent: Instance, x: number, y: number, size: number)
	Kit.text(parent, "SLOPELINE", x, y, size * 5, size, { font = Kit.Display })
	local w = Kit.width("SLOPELINE", size, Kit.Display)
	local top = y + size * 0.86
	local at = { V2(x, top), V2(x + w * 0.3, top + size * 0.05), V2(x + w * 0.44, top + size * 0.17), V2(x + w * 0.72, top + size * 0.21), V2(x + w, top + size * 0.36) }
	for k = 2, #at do
		Kit.stick(parent, at[k - 1], at[k], math.max(size * 0.05, 3), Kit.Hi)
	end
end

---------------------------------------------------------------- data

-- A line through `values` (0 to 1, any count), with a quiet area below it if `area` is given.
-- Returns where a share of the way along sits, so labels can be hung on it.
function Kit.trace(parent: Instance, x: number, y: number, w: number, h: number, values: { number }, color: Color3, weight: number, area: Color3?): (Frame, (number) -> Vector2)
	local holder = box(parent, x, y, w, h, nil, nil, { Name = "Trace" })
	local n = #values
	local function at(u: number): Vector2
		local k = math.clamp(u, 0, 1) * (n - 1) + 1
		local a = math.min(math.floor(k), n - 1)
		local v = values[a] + (values[a + 1] - values[a]) * (k - a)
		return V2(w * math.clamp(u, 0, 1), h * (1 - math.clamp(v, 0, 1)))
	end
	if area then
		-- Columns run on past the bottom and are cut off there, which leaves one clean edge.
		local under = box(holder, 0, 0, w, h, nil, nil, { ClipsDescendants = true })
		local cols = math.min(math.floor(w / 3), 120)
		for k = 0, cols - 1 do
			local top = at((k + 0.5) / cols).Y
			box(under, w * k / cols, top, w / cols + 1, h - top + 3, area)
		end
	end
	if weight > 0 then
		for k = 1, n - 1 do
			Kit.stick(holder, at((k - 1) / (n - 1)), at(k / (n - 1)), weight, color, 2)
		end
	end
	return holder, at
end

-- The road seen from above, start on the left, drawn as one line.
function Kit.route(parent: Instance, x: number, y: number, w: number, h: number, course: any, color: Color3, weight: number)
	local holder = box(parent, x, y, w, h, nil, nil, { Name = "Route" })
	local P = course.main.P
	local first, last = course.startS / 4 + 1, course.finishS / 4 + 1
	local count = 46
	local a, b = P[math.floor(first)], P[math.floor(last)]
	local along = Vector3.new(b.X - a.X, 0, b.Z - a.Z).Unit
	local across = Vector3.new(-along.Z, 0, along.X)
	local pts = {}
	local lowX, highX, lowY, highY = math.huge, -math.huge, math.huge, -math.huge
	for k = 0, count do
		local p = P[math.floor(first + (last - first) * k / count)] - a
		local u, v = p:Dot(along), p:Dot(across)
		pts[k] = V2(u, v)
		lowX, highX = math.min(lowX, u), math.max(highX, u)
		lowY, highY = math.min(lowY, v), math.max(highY, v)
	end
	local fit = math.min(w / math.max(highX - lowX, 1), h / math.max(highY - lowY, 1))
	local left, top = (w - (highX - lowX) * fit) / 2, (h - (highY - lowY) * fit) / 2
	for k = 0, count do
		pts[k] = V2(left + (pts[k].X - lowX) * fit, top + (pts[k].Y - lowY) * fit)
	end
	for k = 1, count do
		Kit.stick(holder, pts[k - 1], pts[k], weight, color)
	end
	for _, k in { 0, count } do
		box(holder, 0, 0, weight * 2.6, weight * 2.6, if k == 0 then Kit.Chalk else Kit.Hi, weight * 3, { AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromOffset(pts[k].X, pts[k].Y), ZIndex = 2 })
	end
end

-- Fixed-width characters, so running clocks do not jitter. Returns a setter and the labels.
function Kit.digits(parent: Instance, x: number, y: number, count: number, size: number, color: Color3?, align: string?): ((string) -> (), { TextLabel }, Frame)
	local cell = Kit.width("0", size, Kit.Display)
	local holder = box(parent, x, y, cell * count, math.ceil(size * 1.1), nil, nil, { Name = "Digits" })
	local cells = {}
	local big = math.max(size / 100, 1)
	for k = 1, count do
		local t = make("TextLabel", { BackgroundTransparency = 1, FontFace = Kit.Display, TextSize = math.min(size, 100), TextColor3 = color or Kit.Chalk, Text = "", Size = UDim2.new(0, cell / big, 1 / big, 0), TextXAlignment = C, TextYAlignment = Enum.TextYAlignment.Center }, holder)
		if big > 1 then
			make("UIScale", { Scale = big }, t)
		end
		cells[k] = t
	end
	local last = ""
	return function(text: string)
		if text == last then
			return
		end
		last = text
		local widths = {}
		local total = 0
		for k = 1, count do
			local ch = text:sub(k, k)
			local cw = if ch == ":" or ch == "." then cell * 0.52 elseif ch == "" then 0 else cell
			widths[k] = cw
			total += cw
		end
		local at = if align == "right" then cell * count - total elseif align == "centre" then (cell * count - total) / 2 else 0
		for k, t in cells do
			local ch = text:sub(k, k)
			if t.Text ~= ch then
				t.Text = ch
			end
			t.Position = UDim2.fromOffset(at, 0)
			t.Size = UDim2.new(0, math.max(widths[k], 1) / big, 1 / big, 0)
			at += widths[k]
		end
	end, cells, holder
end

-- Slides the old text out and the new in: up when things got better, down when worse.
function Kit.roll(label: TextLabel, text: string, up: boolean)
	if label.Text == text then
		return
	end
	if State.setting("reducedMotion") or label.Text == "" then
		label.Text = text
		return
	end
	local home = label:GetAttribute("Home") or label.Position
	label:SetAttribute("Home", home)
	local reach = label.Size.Y.Offset * 0.5 * (if up then -1 else 1)
	local old = label:Clone()
	old.Name = "Old"
	old.Parent = label.Parent
	Kit.tween(old, 0.18, { Position = home + UDim2.fromOffset(0, reach), TextTransparency = 1 })
	task.delay(0.2, old.Destroy, old)
	label.Text = text
	label.Position = home - UDim2.fromOffset(0, reach)
	label.TextTransparency = 1
	Kit.tween(label, 0.22, { Position = home, TextTransparency = 0 }, Enum.EasingStyle.Cubic)
end

function Kit.meter(parent: Instance, x: number, y: number, w: number, h: number, value: number, color: Color3?): Frame
	local rail = box(parent, x, y, w, h, Kit.Line)
	return box(rail, 0, 0, 0, 0, color or Kit.Hi, 0, { Size = UDim2.fromScale(math.clamp(value, 0, 1), 1), Name = "Fill" })
end

-- Counts a number up; lands exactly on `to`.
function Kit.countUp(label: TextLabel, from: number, to: number, seconds: number, format: (number) -> string)
	if State.setting("reducedMotion") or from == to then
		label.Text = format(to)
		return
	end
	task.spawn(function()
		local started = os.clock()
		while label.Parent do
			local x = math.min((os.clock() - started) / seconds, 1)
			label.Text = format(math.floor(from + (to - from) * (1 - (1 - x) ^ 3) + 0.5))
			if x >= 1 then
				break
			end
			task.wait()
		end
	end)
end

function Kit.scroll(parent: Instance, x: number, y: number, w: number, h: number, content: number): ScrollingFrame
	return make("ScrollingFrame", {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		CanvasSize = UDim2.fromOffset(0, content),
		BackgroundTransparency = 1,
		ScrollBarThickness = if content > h then 5 else 0,
		ScrollBarImageColor3 = Kit.Grit,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Selectable = false,
	}, parent)
end

-- A player's picture, over their initial until it has loaded.
function Kit.avatar(parent: Instance, x: number, y: number, size: number, id: number, name: string): Frame
	local f = box(parent, x, y, size, size, Kit.Line, Kit.Round, { ClipsDescendants = true })
	Kit.text(f, name:sub(1, 1):upper(), 0, 0, size, size * 0.72, { align = C, h = size, color = Kit.Chalk })
	if id > 0 then
		make("ImageLabel", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Image = `rbxthumb://type=AvatarHeadShot&id={id}&w=100&h=100`, ZIndex = 2 }, f)
	end
	return f
end

return Kit
