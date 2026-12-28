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

local Settings = {}
Settings.shade = 0.84

local DEFAULTS = { ambience = 0.7, effects = 0.8, hudScale = 1, graphics = 0, sensitivity = 1, speedFov = true, shake = true, reducedMotion = false, mph = false, invert = false, ghost = true, scenery = true, hints = true }

-- Each group starts a column unless it says it goes under the one before.
local GROUPS: { { any } } = {
	{
		"Sound",
		{ id = "ambience", text = "Wind and wheels", low = 0, high = 1 },
		{ id = "effects", text = "Effects", low = 0, high = 1 },
	},
	{
		"Graphics",
		{ id = "graphics", text = "Quality", steps = true },
		{ id = "scenery", text = "Roadside detail" },
		under = true,
	},
	{
		"Riding",
		{ id = "sensitivity", text = "Steering strength", low = 0.5, high = 1.6 },
		{ id = "invert", text = "Swap left and right" },
		{ id = "ghost", text = "Ghost in time trials" },
		{ id = "hints", text = "Riding tips" },
		{ id = "mph", text = "Speed in mph" },
	},
	{
		"Picture",
		{ id = "speedFov", text = "Widen view at speed" },
		{ id = "shake", text = "Camera shake" },
		{ id = "reducedMotion", text = "Reduce motion" },
		{ id = "hudScale", text = "Race display size", low = 0.8, high = 1.3 },
	},
}

local function toggle(parent: Frame, x: number, y: number, id: string): GuiButton
	local hit = Kit.make("TextButton", { Name = id, Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(92, 38), BackgroundTransparency = 1 }, parent)
	local rail = Kit.box(hit, 0, 0, 92, 38, Kit.Kerb, 8)
	local knob = Kit.box(rail, 4, 4, 42, 30, Kit.Grit, 6)
	local word = Kit.text(knob, "", 0, 0, 0, 19, { align = Kit.C, props = { Size = UDim2.fromScale(1, 1) } })
	local function paint()
		local on = State.setting(id)
		rail.BackgroundColor3 = if on then Kit.HiDark else Kit.Kerb
		knob.BackgroundColor3 = if on then Kit.Hi else Kit.Grit
		word.Text, word.TextColor3 = if on then "On" else "Off", Kit.Asphalt
		Kit.tween(knob, 0.12, { Position = UDim2.fromOffset(if on then 46 else 4, 4) })
	end
	hit.Activated:Connect(function()
		State.set(id, not State.setting(id))
		Audio.play("click")
		paint()
	end)
	paint()
	return hit
end

local function slider(parent: Frame, x: number, y: number, w: number, row: any, drops: { RBXScriptConnection })
	local hit = Kit.make("TextButton", { Name = row.id, Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, 38), BackgroundTransparency = 1 }, parent)
	local label = Kit.text(hit, "", w - 56, 0, 56, 20, { align = Kit.R, h = 38 })
	local rw = w - 74
	local rail = Kit.box(hit, 0, 15, rw, 8, Kit.Kerb, 4)
	local fill = Kit.box(rail, 0, 0, 0, 8, Kit.Hi, 4)
	local knob = Kit.box(rail, 0, 0, 16, 30, Kit.Chalk, 5, { AnchorPoint = Vector2.new(0.5, 0.5) })
	local function paint()
		local u = math.clamp((State.setting(row.id) - row.low) / (row.high - row.low), 0, 1)
		fill.Size = UDim2.new(u, 0, 1, 0)
		knob.Position = UDim2.fromScale(u, 0.5)
		label.Text = math.floor(State.setting(row.id) * 100 + 0.5) .. "%"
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
			local step = if input.KeyCode == Enum.KeyCode.DPadLeft then -0.05 else 0.05
			State.set(row.id, math.clamp(State.setting(row.id) + step * (if row.high - row.low > 1 then 2 else 1), row.low, row.high))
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
end

-- The graphics preset: less, more, and what is on now.
local function chooser(parent: Frame, x: number, y: number, w: number, drops: { () -> () }): GuiButton
	local rail = Kit.box(parent, x, y, w, 38, Kit.Kerb, 8)
	local word = Kit.text(rail, "", 0, 0, 0, 20, { align = Kit.C, props = { Size = UDim2.fromScale(1, 1) } })
	local ends = {}
	local function paint()
		local pick = State.setting("graphics")
		word.Text = if pick == 0 then `Auto ({Gfx.Names[Gfx.level]})` else Gfx.Names[pick]
		for step, b in ends do
			b.BackgroundColor3 = if pick + step < 0 or pick + step > #Gfx.Names then Kit.Kerb else Kit.Grit
		end
	end
	for _, step in { -1, 1 } do
		local b = Kit.make("TextButton", { Name = if step < 0 then "Less" else "More", Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(if step < 0 then 4 else w - 46, 4), Size = UDim2.fromOffset(42, 30), BackgroundColor3 = Kit.Grit }, rail)
		Kit.make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
		Kit.text(b, if step < 0 then "-" else "+", 0, 0, 0, 24, { align = Kit.C, color = Kit.Asphalt, props = { Size = UDim2.fromScale(1, 1) } })
		b.Activated:Connect(function()
			State.set("graphics", math.clamp(State.setting("graphics") + step, 0, #Gfx.Names))
			Audio.play("click")
		end)
		ends[step] = b
	end
	table.insert(drops, State.on("Graphics", paint))
	table.insert(drops, State.on("Setting", function(name)
		if name == "graphics" then
			paint()
		end
	end))
	paint()
	return ends[1]
end

function Settings.build(body: Frame, args: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local leave = args.back or nav.home
	local x, y = Router.header(body, "Settings", leave)
	local drops: { RBXScriptConnection } = {}
	local undo: { () -> () } = {}
	local gap = if compact then 14 else 24
	local cols = 3
	local w = (size.X - x * 2 - gap * (cols - 1)) / cols
	local rowH = if compact then 62 else 78
	local h = size.Y - y - (if compact then 76 else 128)
	local scroll = Kit.scroll(body, x, y, size.X - x * 2 + 10, h, 40 + rowH * 5 + 30)
	local first: GuiObject? = nil
	local c, top, bottom = 0, 0, 0
	for _, group in GROUPS do
		if group.under then
			top = bottom + 14
		else
			c, top = c + 1, 0
		end
		bottom = top + 44 + rowH * (#group - 1) + 12
		local col = Kit.box(scroll, (c - 1) * (w + gap), top, w, bottom - top, Kit.Tar, 14)
		Kit.text(col, group[1], 20, 12, w, if compact then 23 else 27)
		for k = 2, #group do
			local row = group[k]
			local ry = 46 + (k - 2) * rowH
			if row.steps then
				Kit.text(col, row.text, 20, ry, w - 40, if compact then 16 else 18, { font = Kit.Body })
				chooser(col, 20, ry + (if compact then 20 else 26), w - 40, undo)
			elseif row.low then
				Kit.text(col, row.text, 20, ry, w - 40, if compact then 16 else 18, { font = Kit.Body })
				slider(col, 20, ry + (if compact then 20 else 26), w - 40, row, drops)
			else
				Kit.text(col, row.text, 20, ry + (rowH - 40) / 2 - 2, w - 132, if compact then 16 else 18, { font = Kit.Body, h = 40 })
				local t = toggle(col, w - 112, ry + (rowH - 40) / 2 - 1, row.id)
				first = first or t
			end
		end
	end
	local by = size.Y - (if compact then 62 else 104)
	Kit.button(body, x, by, if compact then 220 else 260, if compact then 46 else 54, {
		text = "Reset to defaults",
		size = if compact then 20 else 23,
		on = function()
			for id, value in DEFAULTS do
				State.set(id, value)
			end
			State.fire("Toast", "Settings are back to defaults.", "good")
			Router.redraw()
		end,
	})
	Kit.button(body, x + (if compact then 234 else 280), by, if compact then 220 else 260, if compact then 46 else 54, {
		text = "Show riding tips again",
		size = if compact then 20 else 23,
		on = function()
			State.set("hints", true)
			State.profile.tutorialDone = false
			task.spawn(State.ask, "Tutorial", { done = false })
			State.fire("Toast", "Tips will show on your next run.", "good")
			Router.redraw()
		end,
	})
	return {
		focus = first,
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
