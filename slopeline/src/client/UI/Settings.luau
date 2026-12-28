--!nonstrict
-- Every setting takes effect as you change it.

local UserInputService = game:GetService("UserInputService")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Gfx = require(Folder.Parent.Gfx)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Touch = require(Folder.Touch)

local Settings = {}
Settings.shade = 0.92

local DEFAULTS: { [string]: any } = { ambience = 0.7, effects = 0.8, hudScale = 1, graphics = 0, sensitivity = 1, speedFov = true, shake = true, reducedMotion = false, mph = false, invert = false, ghost = true, scenery = true, hints = true, camera = 0, topMark = true, steering = "Slide", touchScale = 1 }
for _, name in Touch.Groups do
	DEFAULTS["at" .. name .. "X"], DEFAULTS["at" .. name .. "Y"] = 0, 0
end

-- `low` makes a slider, `steps` the graphics presets, `pick` a set of choices, `go` a button;
-- anything else is a switch.
local PAGES: { any } = {
	{ id = "Sound", rows = {
		{ id = "ambience", text = "Wind and wheels", low = 0, high = 1 },
		{ id = "effects", text = "Effects", low = 0, high = 1 },
	} },
	{ id = "Graphics", rows = {
		{ id = "graphics", text = "Quality", steps = true },
		{ id = "scenery", text = "Roadside detail" },
	} },
	{ id = "Camera", rows = {
		{ id = "camera", text = "Distance", pick = { { 0, "Chase" }, { 1, "Close" }, { 2, "Wide" } } },
		{ id = "speedFov", text = "Widen the view at speed" },
		{ id = "shake", text = "Camera shake" },
		{ id = "reducedMotion", text = "Reduce motion" },
	} },
	{ id = "Riding", rows = {
		{ id = "sensitivity", text = "Steering strength", low = 0.5, high = 1.6 },
		{ id = "invert", text = "Swap left and right" },
		{ id = "ghost", text = "Ghost in time trials" },
		{ id = "hints", text = "Riding tips" },
	} },
	{ id = "Display", rows = {
		{ id = "mph", text = "Speed in", pick = { { false, "km/h" }, { true, "mph" } } },
		{ id = "topMark", text = "Mark my top speed" },
		{ id = "hudScale", text = "Race display size", low = 0.8, high = 1.3 },
	} },
	{ id = "Touch", rows = {
		{ id = "steering", text = "Steer with", pick = { { "Slide", "Slider" }, { "Buttons", "Buttons" } } },
		{ id = "touchScale", text = "Button size", low = 0.75, high = 1.35 },
		{ id = "layout", text = "Where the buttons sit", go = "Move them" },
	} },
}

local page = "Sound"

local function toggle(parent: Frame, x: number, y: number, w: number, h: number, id: string): GuiButton
	local hit = Kit.make("TextButton", { Name = id, Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BackgroundTransparency = 1 }, parent)
	local rail = Kit.box(hit, 0, 0, w, h, Kit.Kerb, Kit.Round)
	local half = w / 2
	local knob = Kit.box(rail, 0, 0, half, h, Kit.Hi, Kit.Round)
	local words = {}
	for n, word in { "Off", "On" } do
		words[n] = Kit.text(rail, word, (n - 1) * half, 0, half, h * 0.48, { align = Kit.C, h = h, props = { ZIndex = 3 } })
	end
	local function paint(quick: boolean?)
		local on = State.setting(id)
		Kit.tween(knob, if quick then 0 else 0.12, { Position = UDim2.fromOffset(if on then half else 0, 0), BackgroundColor3 = if on then Kit.Hi else Kit.Grit })
		words[1].TextColor3 = if on then Kit.Grit else Kit.Asphalt
		words[2].TextColor3 = if on then Kit.Asphalt else Kit.Grit
	end
	hit.Activated:Connect(function()
		State.set(id, not State.setting(id))
		Audio.play("click")
		paint()
	end)
	paint(true)
	return hit
end

local function slider(parent: Frame, x: number, y: number, w: number, h: number, row: any, drops: { RBXScriptConnection }): GuiButton
	local hit = Kit.make("TextButton", { Name = row.id, Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BackgroundTransparency = 1 }, parent)
	local label = Kit.text(hit, "", w - 70, 0, 70, h * 0.52, { align = Kit.R, h = h })
	local rw = w - 90
	local rail = Kit.box(hit, 0, h / 2 - 3, rw, 6, Kit.Line)
	local fill = Kit.box(rail, 0, 0, 0, 6, Kit.Hi)
	local knob = Kit.box(rail, 0, 0, 14, h * 0.72, Kit.Chalk, 2, { AnchorPoint = Vector2.new(0.5, 0.5), ZIndex = 2 })
	local function paint()
		local value = State.setting(row.id) or DEFAULTS[row.id]
		local u = math.clamp((value - row.low) / (row.high - row.low), 0, 1)
		fill.Size = UDim2.new(u, 0, 1, 0)
		knob.Position = UDim2.fromScale(u, 0.5)
		label.Text = math.floor(value * 100 + 0.5) .. "%"
	end
	local function put(px: number)
		local u = math.clamp((px - rail.AbsolutePosition.X) / math.max(rail.AbsoluteSize.X, 1), 0, 1)
		State.set(row.id, math.round((row.low + (row.high - row.low) * u) * 20) / 20)
		paint()
	end
	local dragging = false
	hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			put(input.Position.X)
		elseif input.KeyCode == Enum.KeyCode.DPadLeft or input.KeyCode == Enum.KeyCode.DPadRight then
			State.set(row.id, math.clamp(State.setting(row.id) + (if input.KeyCode == Enum.KeyCode.DPadLeft then -0.05 else 0.05), row.low, row.high))
			paint()
		end
	end)
	table.insert(drops, UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			put(input.Position.X)
		end
	end))
	table.insert(drops, UserInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			Audio.play("click")
		end
	end))
	paint()
	return hit
end

-- The graphics preset: less, more, and what is on now.
local function chooser(parent: Frame, x: number, y: number, w: number, h: number, undo: { () -> () }): GuiButton
	local word = Kit.text(parent, "", x + h, y, w - h * 2, h * 0.52, { align = Kit.C, h = h })
	local ends = {}
	local function paint()
		local pick = State.setting("graphics")
		word.Text = if pick == 0 then `Auto ({Gfx.Names[Gfx.level]})` else Gfx.Names[pick]
		for step, b in ends do
			b.enable(pick + step >= 0 and pick + step <= #Gfx.Names)
		end
	end
	for _, step in { -1, 1 } do
		ends[step] = Kit.button(parent, if step < 0 then x else x + w - h, y, h, h, {
			name = if step < 0 then "Less" else "More",
			icon = if step < 0 then "minus" else "plus",
			on = function()
				State.set("graphics", math.clamp(State.setting("graphics") + step, 0, #Gfx.Names))
			end,
		})
	end
	table.insert(undo, State.on("Graphics", paint))
	table.insert(undo, State.on("Setting", function(name)
		if name == "graphics" then
			paint()
		end
	end))
	paint()
	return ends[1].hit
end

function Settings.build(body: Frame, args: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local leave = args.back or nav.home
	if args.tab then
		page, args.tab = args.tab, nil
	end
	local x, y = Router.header(body, "Settings", leave)
	local drops: { RBXScriptConnection } = {}
	local undo: { () -> () } = {}
	local lw = if compact then 168 else 232
	local step = if compact then 45 else 58
	local buttons = {}
	local first: GuiObject? = nil
	local px = x + lw + (if compact then 14 else 26)
	local pw = math.min(size.X - px - x, 760)
	local foot = if compact then 56 else 100
	local ph = size.Y - y - foot - (if compact then 8 else 18)
	local panel = Kit.box(body, px, y, pw, ph, Kit.Tar, Kit.Round, { Name = "Panel" })

	local function show(id: string)
		page = id
		for _, c in drops do
			c:Disconnect()
		end
		for _, off in undo do
			off()
		end
		table.clear(drops)
		table.clear(undo)
		panel:ClearAllChildren()
		Kit.make("UICorner", { CornerRadius = UDim.new(0, Kit.Round) }, panel)
		first = nil
		local spec = PAGES[1]
		for _, p in PAGES do
			buttons[p.id].label.TextColor3 = if p.id == id then Kit.Chalk else Kit.Grit
			Kit.tween(buttons[p.id].bar, 0.14, { Size = UDim2.fromOffset(4, if p.id == id then step - 6 else 0) })
			if p.id == id then
				spec = p
			end
		end
		local rowH = math.min(if compact then 62 else 88, ph / #spec.rows)
		local pad = if compact then 18 else 28
		local cw, ch = math.min(pw * 0.52, 400), if compact then 38 else 46
		for k, row in spec.rows do
			local ry = (k - 1) * rowH + (if compact then 2 else 6)
			if k > 1 then
				Kit.box(panel, pad, ry, pw - pad * 2, 1, Kit.Kerb)
			end
			Kit.text(panel, row.text, pad, ry, pw - cw - pad * 2 - 10, if compact then 19 else 24, { font = Kit.Strong, h = rowH })
			local cx, cy = pw - pad - cw, ry + (rowH - ch) / 2
			local made: GuiObject
			if row.steps then
				made = chooser(panel, cx, cy, cw, ch, undo)
			elseif row.low then
				made = slider(panel, cx, cy, cw, ch, row, drops)
			elseif row.go then
				local b = Kit.button(panel, pw - pad - 200, cy, 200, ch, { text = row.go, size = if compact then 20 else 24, on = function()
					nav.open("Controls", { back = function()
						nav.open("Settings", { tab = "Touch", back = args.back })
					end })
				end })
				made = b.hit
			elseif row.pick then
				local options, current = {}, ""
				for n, choice in row.pick do
					options[n] = { id = tostring(n), text = choice[2] }
					if (State.setting(row.id) == nil and DEFAULTS[row.id] or State.setting(row.id)) == choice[1] then
						current = tostring(n)
					end
				end
				local sw = math.min(cw, #options * 120)
				local s = Kit.segment(panel, pw - pad - sw, cy, sw, ch, options, current, function(n)
					State.set(row.id, row.pick[tonumber(n) :: number][1])
				end, if compact then 19 else 23)
				made = s.buttons["1"].hit
			else
				made = toggle(panel, pw - pad - 132, cy, 132, ch, row.id)
			end
			first = first or made
		end
	end

	for k, p in PAGES do
		local b: any = Kit.button(body, x, y + (k - 1) * step, lw, step - 6, {
			kind = "ghost",
			text = p.id,
			align = Kit.L,
			size = if compact then 22 else 29,
			on = function()
				show(p.id)
			end,
		})
		b.bar = Kit.box(b.hit, 0, 0, 4, 0, Kit.Hi, 0, { ZIndex = 3 })
		b.hit.MouseLeave:Connect(function()
			b.label.TextColor3 = if page == p.id then Kit.Chalk else Kit.Grit
		end)
		buttons[p.id] = b
	end
	show(page)

	local bh = if compact then 42 else 52
	local by = size.Y - bh - (if compact then 12 else 42)
	local bw = if compact then 210 else 270
	Kit.sure(body, px, by, bw, bh, {
		text = "Reset to defaults",
		ask = "Reset them all?",
		size = if compact then 19 else 24,
		on = function()
			for id, value in DEFAULTS do
				State.set(id, value)
			end
			State.fire("Toast", "Settings are back to defaults.", "good")
			Router.redraw()
		end,
	})
	Kit.button(body, px + bw + 12, by, bw, bh, {
		text = "Show riding tips again",
		size = if compact then 19 else 24,
		on = function()
			State.set("hints", true)
			State.profile.tutorialDone = false
			task.spawn(State.ask, "Tutorial", { done = false })
			State.fire("Toast", "Tips will show on your next run.", "good")
			Router.redraw()
		end,
	})
	return {
		focus = buttons[page].hit,
		back = leave,
		closed = function()
			for _, c in drops do
				c:Disconnect()
			end
			for _, off in undo do
				off()
			end
		end,
	}
end

return Settings
