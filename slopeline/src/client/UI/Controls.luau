--!nonstrict
-- Where the thumb controls sit. Drag a group to move it; the size applies to all of them.

local UserInputService = game:GetService("UserInputService")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Touch = require(Folder.Touch)

local Controls = {}
Controls.shade = 0.9

function Controls.build(body: Frame, args: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local drops = {}
	local back = args.back or function()
		nav.open("Settings", { tab = "Touch" })
	end
	-- The panels the race display puts up, so nothing gets parked on top of them.
	for _, spot in { { 34, Stage.top + 10, 210, 140, "Place and score" }, { size.X / 2 - 150, 8, 300, 74, "Clock and course" }, { size.X - 200, 62, 166, 90, "Speed" } } do
		local ghost = Kit.box(body, spot[1], spot[2], spot[3], spot[4], nil, Kit.Round, { Name = "Taken" })
		Kit.stroke(ghost, Kit.Line, 1.5)
		Kit.text(ghost, spot[5], 0, 0, spot[3], 14, { font = Kit.Body, align = Kit.C, color = Kit.Grit, h = spot[4] })
	end
	local field = Kit.make("Frame", { Name = "Field", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, body)
	for name, group in Touch.layout(field, size) do
		-- A cover over each group: it takes the drag, the buttons under it do nothing here.
		local w, h = group.Size.X.Offset, group.Size.Y.Offset
		local cover = Kit.make("TextButton", { Name = "Move" .. name, Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Size = UDim2.fromOffset(w + 12, h + 12), Position = UDim2.fromOffset(-6, -6), ZIndex = 20 }, group)
		Kit.make("UICorner", { CornerRadius = UDim.new(0, Kit.Round) }, cover)
		local line = Kit.stroke(cover, Kit.Hi, 2, 0.4)
		local held: InputObject? = nil
		local from, at = Vector2.zero, Vector2.zero
		cover.InputBegan:Connect(function(input)
			if not held and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1) then
				held, from = input, Vector2.new(input.Position.X, input.Position.Y)
				at = Vector2.new(group.Position.X.Offset, group.Position.Y.Offset)
				line.Transparency = 0
			end
		end)
		local function follow(input: InputObject): Vector2
			local d = (Vector2.new(input.Position.X, input.Position.Y) - from) / Stage.scale
			return Vector2.new(math.clamp(at.X + d.X, 4, size.X - w - 4), math.clamp(at.Y + d.Y, 4, size.Y - h - 4))
		end
		table.insert(drops, UserInputService.InputChanged:Connect(function(input)
			if held and (input == held or (held.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)) then
				local p = follow(input)
				group.Position = UDim2.fromOffset(p.X, p.Y)
			end
		end))
		table.insert(drops, UserInputService.InputEnded:Connect(function(input)
			if held and input == held then
				local p = follow(input)
				held = nil
				line.Transparency = 0.4
				State.set("at" .. name .. "X", math.clamp(math.round((State.setting("at" .. name .. "X") or 0) + p.X - at.X), -500, 500))
				State.set("at" .. name .. "Y", math.clamp(math.round((State.setting("at" .. name .. "Y") or 0) + p.Y - at.Y), -340, 340))
			end
		end))
	end

	-- Where no thumb control starts out.
	local w, h = if compact then 300 else 430, if compact then 158 else 196
	local plate = Kit.panel(body, if compact then math.max(size.X / 2 - 184, 250) else size.X / 2 - w / 2, if compact then 92 else 170, w, h, { BackgroundColor3 = Kit.Tar, BackgroundTransparency = 0, ZIndex = 5, Active = true })
	Kit.text(plate, "Move the buttons", 16, if compact then 6 else 10, w - 32, if compact then 24 else 32)
	Kit.text(plate, "Drag any group to where your thumbs reach it.", 16, if compact then 33 else 48, w - 32, if compact then 14 else 17, { font = Kit.Body, color = Kit.Grit })
	local by = if compact then 58 else 80
	local bh = if compact then 40 else 48
	local scale = State.setting("touchScale") or 1
	local function resize(step: number)
		return function()
			State.set("touchScale", math.clamp(math.round((scale + step) * 20) / 20, 0.75, 1.35))
			Router.redraw()
		end
	end
	Kit.button(plate, 16, by, bh + 14, bh, { name = "Smaller", icon = "minus", on = resize(-0.1), enabled = scale > 0.76 })
	Kit.text(plate, `Size {math.floor(scale * 100 + 0.5)}%`, bh + 34, by, w - bh * 2 - 68, if compact then 20 else 25, { align = Kit.C, h = bh })
	Kit.button(plate, w - 30 - bh, by, bh + 14, bh, { name = "Larger", icon = "plus", on = resize(0.1), enabled = scale < 1.34 })
	local y2 = by + bh + (if compact then 8 else 12)
	local half = (w - 40) / 2
	Kit.button(plate, 16, y2, half, bh, { text = "Put them back", size = if compact then 19 else 23, on = function()
		for _, name in Touch.Groups do
			State.set("at" .. name .. "X", 0)
			State.set("at" .. name .. "Y", 0)
		end
		State.set("touchScale", 1)
		Router.redraw()
	end })
	local done = Kit.button(plate, 24 + half, y2, half, bh, { kind = "primary", text = "Done", size = if compact then 22 else 27, on = back })
	return {
		focus = done.hit,
		back = back,
		closed = function()
			for _, c in drops do
				c:Disconnect()
			end
		end,
	}
end

return Controls
