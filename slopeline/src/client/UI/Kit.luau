--!nonstrict
-- Slopeline's look: mountain road signs. Highway Gothic on enamel plates with
-- an inset keyline, one hi-vis colour for "do this", and the course's real
-- elevation profile wherever another game would use a picture.

local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local State = require(script.Parent.Parent.State)
local Audio = require(script.Parent.Parent.Audio)

local Kit = {}
local rgb = Color3.fromRGB

Kit.Asphalt = rgb(23, 25, 28)
Kit.Tar = rgb(34, 38, 43)
Kit.Kerb = rgb(49, 55, 63)
Kit.Line = rgb(70, 78, 88)
Kit.Chalk = rgb(243, 241, 234)
Kit.Grit = rgb(166, 175, 186)
Kit.Hi = rgb(214, 242, 30)
Kit.HiDark = rgb(132, 152, 14)
Kit.Glacier = rgb(92, 200, 242)
Kit.Coral = rgb(255, 107, 74)
Kit.Course = { Alpine = rgb(92, 200, 242), Coastal = rgb(255, 128, 92), Neon = rgb(196, 110, 255) } :: { [string]: Color3 }

Kit.Sign = Enum.Font.Highway
Kit.Body = Enum.Font.BuilderSansMedium
Kit.Strong = Enum.Font.BuilderSansBold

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
	if corner then
		make("UICorner", { CornerRadius = UDim.new(0, corner) }, f)
	end
	f.Parent = parent
	return f
end
local box = Kit.box

-- opts: color, align, font, wrap, props
function Kit.text(parent: Instance, text: string, x: number, y: number, w: number, size: number, opts: any?): TextLabel
	local o = opts or {}
	local t = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, o.h or math.ceil(size * 1.22)),
		Font = o.font or Kit.Sign,
		Text = text,
		TextSize = size,
		TextColor3 = o.color or Kit.Chalk,
		TextXAlignment = o.align or L,
		TextYAlignment = if o.wrap then Enum.TextYAlignment.Top else Enum.TextYAlignment.Center,
		TextWrapped = o.wrap == true,
		TextTruncate = if o.wrap then Enum.TextTruncate.None else Enum.TextTruncate.AtEnd,
	})
	if size > 100 then
		-- Roblox stops TextSize at 100. Lay it out at 100 and enlarge the label.
		local k = size / 100
		t.TextSize = 100
		t.Size = UDim2.fromOffset(w / k, (o.h or math.ceil(size * 1.22)) / k)
		make("UIScale", { Scale = k }, t)
	end
	for k, v in o.props or {} do
		t[k] = v
	end
	t.Parent = parent
	return t
end

function Kit.width(text: string, size: number, font: Enum.Font?): number
	return TextService:GetTextSize(text, size, font or Kit.Sign, Vector2.new(4000, 4000)).X
end

function Kit.stroke(target: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	return make("UIStroke", { Color = color, Thickness = thickness, Transparency = transparency or 0, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, target)
end

-- The enamel edge of a road sign.
function Kit.keyline(plate: Frame, color: Color3, inset: number, corner: number): Frame
	local f = make("Frame", {
		Name = "Keyline",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(inset, inset),
		Size = UDim2.new(1, -inset * 2, 1, -inset * 2),
	}, plate)
	make("UICorner", { CornerRadius = UDim.new(0, corner) }, f)
	Kit.stroke(f, color, 2)
	return f
end

function Kit.tween(target: Instance, seconds: number, goals: { [string]: any }, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	if State.setting("reducedMotion") then
		seconds = math.min(seconds, 0.05)
	end
	local tween = TweenService:Create(target, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goals)
	tween:Play()
	return tween
end

---------------------------------------------------------------- buttons

local halo: Frame? = nil
local function selection(): Frame
	if not halo then
		local f = make("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(-7, -7), Size = UDim2.new(1, 14, 1, 14) })
		make("UICorner", { CornerRadius = UDim.new(0, 14) }, f)
		Kit.stroke(f, Kit.Glacier, 4)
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
	primary = { rest = Kit.Hi, over = rgb(230, 252, 86), ink = Kit.Asphalt, shade = Kit.HiDark, line = Kit.Asphalt, sub = rgb(70, 80, 12) },
	plain = { rest = Kit.Tar, over = Kit.Kerb, ink = Kit.Chalk, shade = Kit.Asphalt, line = Kit.Line, sub = Kit.Grit },
	marked = { rest = Kit.Chalk, over = rgb(255, 255, 255), ink = Kit.Asphalt, shade = rgb(150, 150, 144), line = Kit.Asphalt, sub = rgb(90, 94, 98) },
	danger = { rest = Kit.Tar, over = Kit.Coral, ink = Kit.Coral, inkOver = Kit.Asphalt, shade = Kit.Asphalt, line = Kit.Coral, sub = Kit.Grit },
}

-- opts: kind, text, size (label px), sub, align, corner, on, sound
function Kit.button(parent: Instance, x: number, y: number, w: number, h: number, opts: any): Button
	local look = LOOK[opts.kind or "plain"]
	local corner = opts.corner or math.min(10, h * 0.2)
	local depth = math.clamp(math.floor(h * 0.08), 3, 6)
	local hit = make("TextButton", {
		Name = opts.name or opts.text or "Button",
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		SelectionImageObject = selection(),
	})
	local shade = box(hit, 0, 0, 0, 0, look.shade, corner, { Position = UDim2.fromOffset(0, depth), Size = UDim2.fromScale(1, 1), Name = "Shade" })
	local plate = box(hit, 0, 0, 0, 0, look.rest, corner, { Size = UDim2.fromScale(1, 1), Name = "Plate" })
	local inset = if h >= 70 then 6 else 4
	local line = Kit.keyline(plate, look.line, inset, math.max(corner - inset * 0.6, 3))
	local size = opts.size or math.floor(h * 0.46)
	local pad = math.floor(h * 0.3) + inset
	local label = Kit.text(plate, opts.text or "", pad, 0, 0, size, {
		color = look.ink,
		align = opts.align or (if opts.sub then L else C),
		props = { Size = UDim2.new(1, -pad * 2, 1, 0), Name = "Label" },
	})
	local sub: TextLabel? = nil
	if opts.sub then
		sub = Kit.text(plate, opts.sub, pad, 0, 0, opts.subSize or math.max(math.floor(size * 0.56), 14), {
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
		local fill = if not self.enabled then Kit.Tar elseif lit then now.over else now.rest
		local ink = if not self.enabled then Kit.Line elseif lit and now.inkOver then now.inkOver else now.ink
		local drop = if held and self.enabled then depth - 1 elseif lit then -1 else 0
		shade.Visible = self.enabled
		shade.BackgroundColor3 = now.shade
		label.TextColor3 = ink
		if sub then
			sub.TextColor3 = if self.enabled then now.sub else Kit.Line
		end
		local stroke = line:FindFirstChildOfClass("UIStroke") :: UIStroke
		stroke.Color = if self.enabled then (if lit and now.inkOver then Kit.Asphalt else now.line) else Kit.Kerb
		Kit.tween(plate, if quick then 0 else 0.09, { BackgroundColor3 = fill, Position = UDim2.fromOffset(0, drop) })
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

-- A row of choices where exactly one is on.
function Kit.segment(parent: Instance, x: number, y: number, w: number, h: number, options: { { id: string, text: string } }, current: string, pick: (string) -> (), size: number?): { set: (string) -> (), buttons: { [string]: Button } }
	local rail = box(parent, x, y, w, h, Kit.Asphalt, 10, { BackgroundTransparency = 0.1 })
	local gap = 5
	local each = (w - gap * (#options + 1)) / #options
	local buttons: { [string]: Button } = {}
	local self
	self = {
		buttons = buttons,
		set = function(id: string)
			for key, b in buttons do
				b.mark(key == id)
			end
		end,
	}
	for k, option in options do
		buttons[option.id] = Kit.button(rail, gap + (k - 1) * (each + gap), gap, each, h - gap * 2, {
			text = option.text,
			size = size or math.floor(h * 0.4),
			align = C,
			on = function()
				self.set(option.id)
				pick(option.id)
			end,
		})
	end
	self.set(current)
	return self
end

function Kit.focus(target: GuiObject?)
	GuiService.SelectedObject = if State.device == "gamepad" then target else nil
end

---------------------------------------------------------------- glyphs

-- Steep-grade warning sign: the game's mark, and the frame for the countdown.
function Kit.diamond(parent: Instance, cx: number, cy: number, size: number, color: Color3?): Frame
	local holder = make("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(cx, cy), Size = UDim2.fromOffset(size, size), Name = "Diamond" }, parent)
	local side = size * 0.72
	local plate = make("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(side, side), Rotation = 45, BackgroundColor3 = color or Kit.Hi, Name = "Plate" }, holder)
	make("UICorner", { CornerRadius = UDim.new(0, side * 0.12) }, plate)
	Kit.keyline(plate, Kit.Asphalt, math.max(side * 0.055, 2), side * 0.08)
	return holder
end

-- Slope and board, drawn with the same bars as the course profiles.
function Kit.mark(parent: Instance, cx: number, cy: number, size: number)
	local d = Kit.diamond(parent, cx, cy, size)
	local n, bar = 9, size * 0.052
	local left, floor = size * 0.5 - n * bar / 2, size * 0.7
	for k = 0, n - 1 do
		local h = size * (0.31 - 0.032 * k)
		box(d, left + k * bar, floor - h, bar + 0.6, h, Kit.Asphalt)
	end
	local tilt = math.deg(math.atan2(0.032, 0.052))
	local deck = box(d, 0, 0, size * 0.27, size * 0.034, Kit.Asphalt, 3, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(size * 0.545, size * 0.4), Rotation = tilt })
	for _, side in { 0.2, 0.8 } do
		box(deck, 0, 0, size * 0.052, size * 0.052, Kit.Asphalt, 20, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(side, 0, 0.6, 0) })
	end
end

-- Hex nut: the currency.
function Kit.nut(parent: Instance, cx: number, cy: number, size: number, color: Color3?): Frame
	local f = make("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(cx, cy), Size = UDim2.fromOffset(size, size), Name = "Nut" }, parent)
	for k = 0, 2 do
		make("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.52, 0.9), Rotation = k * 60, BackgroundColor3 = color or Kit.Hi }, f)
	end
	local hole = make("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.42, 0.42), BackgroundColor3 = Kit.Asphalt }, f)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, hole)
	return f
end

-- Level as a route marker.
function Kit.shield(parent: Instance, x: number, y: number, size: number, level: number): TextLabel
	local plate = box(parent, x, y, size, size, Kit.Chalk, size * 0.24, { Name = "Shield" })
	Kit.keyline(plate, Kit.Asphalt, math.max(size * 0.07, 2), size * 0.18)
	return Kit.text(plate, tostring(level), 0, 0, 0, math.floor(size * 0.52), { color = Kit.Asphalt, align = C, props = { Size = UDim2.fromScale(1, 1) } })
end

---------------------------------------------------------------- data

-- Elevation bars, start on the left, finish on the right.
function Kit.profile(parent: Instance, x: number, y: number, w: number, h: number, heights: { number }, color: Color3, floor: number?): { Frame }
	local holder = box(parent, x, y, w, h, nil, nil, { Name = "Profile" })
	local n = #heights
	local step = w / n
	local bars = {}
	local low = floor or 0.12
	for k, v in heights do
		local tall = h * (low + (1 - low) * math.clamp(v, 0, 1))
		bars[k] = box(holder, (k - 1) * step, h - tall, step * 0.78, tall, color)
	end
	return bars
end

-- Fixed-width characters, so running clocks do not jitter.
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
		pts[k] = Vector2.new(u, v)
		lowX, highX = math.min(lowX, u), math.max(highX, u)
		lowY, highY = math.min(lowY, v), math.max(highY, v)
	end
	local fit = math.min(w / math.max(highX - lowX, 1), h / math.max(highY - lowY, 1))
	local left, top = (w - (highX - lowX) * fit) / 2, (h - (highY - lowY) * fit) / 2
	for k = 0, count do
		pts[k] = Vector2.new(left + (pts[k].X - lowX) * fit, top + (pts[k].Y - lowY) * fit)
	end
	for k = 1, count do
		local from, to = pts[k - 1], pts[k]
		local d = to - from
		-- Slightly long, with round ends, so the joints close up.
		box(holder, 0, 0, d.Magnitude + weight, weight, color, weight, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset((from.X + to.X) / 2, (from.Y + to.Y) / 2),
			Rotation = math.deg(math.atan2(d.Y, d.X)),
		})
	end
	for _, k in { 0, count } do
		local dot = box(holder, 0, 0, weight * 3, weight * 3, if k == 0 then color else Kit.Hi, weight * 3, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(pts[k].X, pts[k].Y), ZIndex = 2 })
		Kit.stroke(dot, Kit.Asphalt, 2)
	end
end

function Kit.digits(parent: Instance, x: number, y: number, count: number, size: number, color: Color3?, align: string?): (string) -> ()
	local cell = Kit.width("0", size) * 1.05
	local holder = box(parent, x, y, cell * count, math.ceil(size * 1.1), nil, nil, { Name = "Digits" })
	local cells = {}
	for k = 1, count do
		cells[k] = make("TextLabel", { BackgroundTransparency = 1, Font = Kit.Sign, TextSize = size, TextColor3 = color or Kit.Chalk, Text = "", Size = UDim2.new(0, cell, 1, 0) }, holder)
	end
	local last = ""
	return function(text: string)
		if text == last then
			return
		end
		last = text
		local n = #text
		-- Punctuation takes less room than a numeral.
		local at = 0
		local widths = {}
		local total = 0
		for k = 1, count do
			local ch = if k <= n then text:sub(k, k) else ""
			local cw = if ch == ":" or ch == "." then cell * 0.6 elseif ch == "" then 0 else cell
			widths[k] = cw
			total += cw
		end
		if align == "right" then
			at = cell * count - total
		elseif align == "center" then
			at = (cell * count - total) / 2
		end
		for k = 1, count do
			local ch = if k <= n then text:sub(k, k) else ""
			local c = cells[k]
			if c.Text ~= ch then
				c.Text = ch
			end
			c.Position = UDim2.fromOffset(at, 0)
			c.Size = UDim2.new(0, widths[k], 1, 0)
			at += widths[k]
		end
	end
end

function Kit.meter(parent: Instance, x: number, y: number, w: number, h: number, value: number, color: Color3?): Frame
	local rail = box(parent, x, y, w, h, Kit.Kerb, h / 2)
	local fill = box(rail, 0, 0, 0, 0, color or Kit.Hi, h / 2, { Size = UDim2.fromScale(math.clamp(value, 0, 1), 1), Name = "Fill" })
	return fill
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
		ScrollBarThickness = if content > h then 6 else 0,
		ScrollBarImageColor3 = Kit.Grit,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Selectable = false,
	}, parent)
end

return Kit
