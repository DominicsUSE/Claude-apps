--!nonstrict
-- Look at your board, swap parts, buy new ones with bolts.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local Shared = ReplicatedStorage.Shared
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Board = require(Shared.Board)
local Catalog = require(Shared.Catalog)
local Rules = require(Shared.Rules)

local Garage = {}
Garage.shade = 0.8

local slot = "Board"
local chosen: string? = nil

local SLOTS = {
	{ id = "Board", text = "Boards" },
	{ id = "Deck", text = "Paint" },
	{ id = "Wheels", text = "Wheels" },
	{ id = "Trail", text = "Trails" },
}

-- A small drawing of the item itself, made from its own colours and sizes.
local function swatch(parent: Frame, item: any, w: number, h: number)
	local cx, cy = w / 2, h / 2
	if item.slot == "Board" then
		local long = math.min(item.length * 15, w - 22) * (h / 60) ^ 0.35
		local tall = item.width * 13 * (h / 60) ^ 0.5
		Kit.box(parent, cx - long / 2, cy - tall / 2, long, tall, Kit.Chalk, if item.pin then tall * 0.3 else tall * 0.48)
		for _, s in { -1, 1 } do
			Kit.box(parent, cx + s * long * 0.27 - 3, cy - tall * 0.62, 6, tall * 1.24, Kit.Line, 2)
		end
		if item.wing then
			Kit.box(parent, cx + long / 2 - 4, cy - tall * 0.6, 7, tall * 1.2, Kit.Hi, 2)
		end
	elseif item.slot == "Deck" then
		local plate = Kit.box(parent, 14, 10, w - 28, h - 20, item.base, 9)
		if item.pattern == "stripe" then
			Kit.box(plate, 0, (h - 20) * 0.36, w - 28, (h - 20) * 0.28, item.ink)
		elseif item.pattern == "split" then
			Kit.box(plate, (w - 28) * 0.5, 0, (w - 28) * 0.5, h - 20, item.ink, 9)
		elseif item.pattern == "chevron" then
			for k = 0, 2 do
				for _, s in { -1, 1 } do
					Kit.box(plate, 0, 0, 6, (h - 20) * 0.46, item.ink, 0, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.3 + k * 0.2, 0, 0.5, s * (h - 20) * 0.16), Rotation = s * 45 })
				end
			end
		elseif item.pattern == "dots" then
			for k = 0, 4 do
				Kit.box(plate, 0, 0, h * 0.18, h * 0.18, item.ink, 20, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.14 + k * 0.18, if k % 2 == 0 then 0.32 else 0.68) })
			end
		else
			for k = 0, 5 do
				Kit.box(plate, 0, 0, 0, 0, item.ink, 0, { Position = UDim2.fromScale(k / 6, (k % 2) * 0.5), Size = UDim2.fromScale(1 / 6, 0.5) })
			end
		end
	elseif item.slot == "Wheels" then
		local d = h * 0.72
		local wheel = Kit.box(parent, cx - d / 2, cy - d / 2, d, d, item.color, d)
		Kit.box(wheel, d * 0.3, d * 0.3, d * 0.4, d * 0.4, Kit.Tar, d)
		Kit.box(wheel, d * 0.42, d * 0.42, d * 0.16, d * 0.16, Kit.Grit, d)
	elseif item.from then
		local line = Kit.box(parent, 16, cy - 6, w - 32, 12, Color3.new(1, 1, 1), 6)
		Kit.make("UIGradient", { Color = ColorSequence.new(item.to, item.from), Transparency = NumberSequence.new(0.7, 0) }, line)
	else
		Kit.box(parent, 24, cy - 1, w - 48, 3, Kit.Line, 2)
	end
end

function Garage.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local x, y = Router.header(body, "Garage", nav.home)
	local setPurse = Router.purse(body)
	setPurse(State.profile.bolts)

	local right = if compact then 440 else 560
	local vw = size.X - x * 2 - right - (if compact then 20 else 36)
	local vh = size.Y - y - (if compact then 20 else 56)

	-- Preview
	local stage = Kit.box(body, x, y, vw, vh, Kit.Line, 14)
	Kit.make("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(165, 172, 182)) }, stage)
	local view = Kit.make("ViewportFrame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Ambient = Color3.fromRGB(150, 154, 162), LightColor = Color3.fromRGB(255, 250, 240), LightDirection = Vector3.new(-0.6, -1, -0.7), Active = true }, stage)
	local lens = Kit.make("Camera", { FieldOfView = 34 }, view)
	view.CurrentCamera = lens
	Kit.text(stage, if State.device == "touch" then "Drag to turn" else "Drag to turn it round", 0, vh - 34, vw, 16, { font = Kit.Body, color = Kit.Grit, align = Kit.C })
	local model: Model? = nil
	local yaw, pitch = 0.7, 0.32
	local dragging: Vector3? = nil

	local function preview(): { [string]: string }
		local wear = table.clone(State.profile.equipped)
		if chosen and Catalog.Items[chosen] then
			wear[Catalog.Items[chosen].slot] = chosen
		end
		return wear
	end
	local function rebuild()
		if model then
			model:Destroy()
		end
		local m = Board.build(preview())
		m:PivotTo(CFrame.Angles(math.rad(58), 0, 0) * CFrame.Angles(0, 0, math.rad(180)) * CFrame.new(0, -0.6, 0))
		m.Parent = view
		model = m
	end

	-- Shelf
	local rx = x + vw + (if compact then 20 else 36)
	local th = if compact then 44 else 52
	local shelf: ScrollingFrame? = nil
	local detail = Kit.box(body, rx, size.Y - (if compact then 122 else 206), right, if compact then 102 else 150, Kit.Tar, 14)
	local action: any = nil
	local drawShelf, drawDetail

	function drawDetail()
		detail:ClearAllChildren()
		Kit.make("UICorner", { CornerRadius = UDim.new(0, 14) }, detail)
		local item = Catalog.Items[chosen or State.profile.equipped[slot]]
		local owned = State.profile.owned[item.id] == true
		local worn = State.profile.equipped[item.slot] == item.id
		local level = Rules.level(State.profile.xp)
		local bw = if compact then 164 else 200
		local tw = right - bw - 56
		Kit.text(detail, item.name, 20, if compact then 10 else 18, tw, if compact then 24 else 30)
		Kit.text(detail, item.blurb, 20, if compact then 42 else 58, tw, if compact then 15 else 17, { font = Kit.Body, color = Kit.Grit, wrap = true, h = 46 })
		local text, kind, on, enabled = "", "primary", nil :: any, true
		local why = ""
		if worn then
			text, enabled = "On your board", false
		elseif owned then
			text = "Use this"
			on = function()
				local ok, err = State.ask("Equip", { id = item.id })
				if not ok then
					State.fire("Toast", err, "bad")
				end
			end
		elseif level < item.level then
			text, enabled = `Level {item.level}`, false
			why = `You are level {level}`
		elseif State.profile.bolts < item.price then
			text, enabled = "Buy", false
			why = `{Rules.commas(item.price - State.profile.bolts)} bolts short`
		else
			text = "Buy"
			why = `Leaves you {Rules.commas(State.profile.bolts - item.price)} bolts`
			on = function()
				action.enable(false)
				action.set("Buying")
				local ok, err = State.ask("Buy", { id = item.id })
				if ok then
					Audio.play("buy")
					State.fire("Toast", `{item.name} is on your board.`, "good")
				else
					State.fire("Toast", err, "bad")
					if detail.Parent then
						drawDetail()
					end
				end
			end
		end
		local bh = if compact then 50 else 62
		local by = if compact then 14 else 22
		action = Kit.button(detail, right - bw - 20, by, bw, bh, { kind = kind, text = text, size = if compact then 21 else 26, on = on, enabled = enabled })
		if not owned then
			local py = by + bh + (if compact then 8 else 12)
			Kit.nut(detail, right - bw - 8, py + 11, 18)
			Kit.text(detail, Rules.commas(item.price), right - bw + 8, py, 70, if compact then 19 else 22)
			Kit.text(detail, why, right - 172, py + 2, 152, if compact then 14 else 15, { font = Kit.Body, color = Kit.Grit, align = Kit.R })
		end
	end

	function drawShelf()
		if shelf then
			shelf:Destroy()
		end
		local items = Catalog.BySlot[slot]
		local cols = if compact then 4 else 3
		local gap = if compact then 9 else 14
		local top = y + th + (if compact then 12 else 20)
		local room = detail.Position.Y.Offset - top - (if compact then 10 else 20)
		local cw = (right - 14 - gap * (cols - 1)) / cols
		local ch = if compact then 82 else 122
		local rows = math.ceil(#items / cols)
		local list = Kit.scroll(body, rx - 4, top - 4, right + 8, room + 8, rows * (ch + gap) + 4)
		shelf = list
		for k, item in items do
			local owned = State.profile.owned[item.id] == true
			local worn = State.profile.equipped[slot] == item.id
			local on = item.id == (chosen or State.profile.equipped[slot])
			local cell = Kit.make("TextButton", { Name = item.id, Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(4 + ((k - 1) % cols) * (cw + gap), 4 + ((k - 1) // cols) * (ch + gap)), Size = UDim2.fromOffset(cw, ch), BackgroundColor3 = if on then Kit.Kerb else Kit.Tar }, list)
			Kit.make("UICorner", { CornerRadius = UDim.new(0, 10) }, cell)
			local ring = Kit.stroke(cell, if on then Kit.Hi else Kit.Line, if on then 3 else 1)
			swatch(cell, item, cw, ch - (if compact then 24 else 38))
			local ly = ch - (if compact then 26 else 36)
			if worn then
				Kit.text(cell, "In use", 0, ly, cw, if compact then 15 else 19, { align = Kit.C, color = Kit.Hi })
			elseif owned then
				Kit.text(cell, "Owned", 0, ly, cw, if compact then 15 else 19, { align = Kit.C, color = Kit.Grit })
			else
				local price = Rules.commas(item.price)
				Kit.nut(cell, cw / 2 - 26, ly + (if compact then 10 else 12), if compact then 14 else 17)
				Kit.text(cell, price, cw / 2 - 12, ly, 60, if compact then 16 else 20)
			end
			cell.MouseEnter:Connect(function()
				if not on then
					ring.Color = Kit.Grit
				end
			end)
			cell.MouseLeave:Connect(function()
				if not on then
					ring.Color = Kit.Line
				end
			end)
			cell.Activated:Connect(function()
				Audio.play("click")
				chosen = item.id
				rebuild()
				drawShelf()
				drawDetail()
			end)
			if on then
				Kit.focus(cell)
			end
		end
	end

	local tabs = Kit.segment(body, rx, y, right, th, SLOTS, slot, function(id)
		slot, chosen = id, nil
		rebuild()
		drawShelf()
		drawDetail()
	end, if compact then 18 else 22)
	rebuild()
	drawDetail()
	drawShelf()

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
			yaw -= d.X * 0.012
			pitch = math.clamp(pitch + d.Y * 0.008, -1.1, 1.1)
		end
	end)
	local spin = RunService.PreRender:Connect(function(dt)
		if not dragging and not State.setting("reducedMotion") then
			yaw += dt * 0.35
		end
		local out = CFrame.Angles(0, yaw, 0) * CFrame.Angles(-pitch, 0, 0)
		local far = if vw > vh * 1.4 then 9 else 10.5
		lens.CFrame = CFrame.lookAt(out * Vector3.new(0, 0, far), Vector3.new(0, 0, 0))
	end)
	return {
		focus = tabs.buttons[slot].hit,
		back = nav.home,
		update = function()
			setPurse(State.profile.bolts)
			rebuild()
			drawShelf()
			drawDetail()
		end,
		closed = function()
			spin:Disconnect()
			chosen = nil
			task.spawn(State.ask, "Refit")
		end,
	}
end

return Garage
