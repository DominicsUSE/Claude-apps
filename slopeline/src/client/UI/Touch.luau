--!nonstrict
-- Thumb controls: steering on the left, a big jump on the right with tuck and brake around it,
-- and the tricks only while there is air under the board. Every group can be dragged somewhere
-- else and made bigger or smaller (see Controls).

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Input = require(Folder.Parent.Input)
local Ride = require(Folder.Parent.Ride)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Touch = {}
Touch.Groups = { "Steer", "Jump", "Tuck", "Brake", "Tricks" }

local root: Frame? = nil
local tricks: Frame? = nil
local steering: InputObject? = nil
local origin = 0
local knob: Frame? = nil
local reach = 70

type Pad = { icon: string, kind: string?, press: (boolean) -> () }

-- A round button. While it is held it fills with lime, so a thumb covering half of it can
-- still see that it took.
local function pad(parent: Frame, x: number, y: number, size: number, name: string, spec: Pad, caption: string?)
	local primary = spec.kind == "primary"
	local b = Kit.make("TextButton", {
		Name = name,
		Text = "",
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = if primary then Kit.Hi else Kit.Asphalt,
		BackgroundTransparency = if primary then 0.04 else 0.22,
		AutoButtonColor = false,
		Selectable = false,
	}, parent)
	Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }, b)
	local ring = Kit.stroke(b, if primary then Kit.Asphalt else Kit.Chalk, 2.5, if primary then 0.4 else 0.35)
	local mark = Kit.icon(b, spec.icon, size / 2, if caption then size * 0.41 else size / 2, size * (if caption then 0.4 else 0.5), if primary then Kit.Asphalt else Kit.Chalk)
	local label = if caption then Kit.text(b, caption, 0, size * 0.63, size, math.max(size * 0.17, 12), { font = Kit.Strong, align = Kit.C, color = if primary then Kit.Asphalt else Kit.Chalk }) else nil
	local grow = Kit.make("UIScale", { Scale = 1 }, b)
	local held: InputObject? = nil
	local function set(on: boolean)
		if not primary then
			b.BackgroundColor3 = if on then Kit.Hi else Kit.Asphalt
			Kit.tint(mark, if on then Kit.Asphalt else Kit.Chalk)
			if label then
				label.TextColor3 = if on then Kit.Asphalt else Kit.Chalk
			end
		end
		b.BackgroundTransparency = if on or primary then 0.04 else 0.22
		ring.Transparency = if on then 0 else 0.35
		Kit.tween(grow, 0.06, { Scale = if on then 0.93 else 1 })
		spec.press(on)
	end
	b.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			held = input
			set(true)
		end
	end)
	-- Released anywhere counts, so a thumb that slides off never sticks.
	local off
	off = UserInputService.InputEnded:Connect(function(input)
		if not b.Parent then
			off:Disconnect()
		elseif held and input == held then
			held = nil
			set(false)
		end
	end)
	return b
end

local TRICKS = { { "Kickflip", "flip", "Flip" }, { "Shove", "shove", "Shove" }, { "Spin", "spin", "Spin" }, { "Grab", "grab", "Grab" } }

-- Draws every group into `f` and returns their frames. Positions are for the corner of each
-- group, moved by whatever the player set, and never let off the screen.
function Touch.layout(f: Frame, size: Vector2): { [string]: Frame }
	local k = (if Stage.compact then 1 else 1.3) * (State.setting("touchScale") or 1)
	local edge = if Stage.compact then 34 else 40
	local groups = {}
	local function group(name: string, x: number, y: number, w: number, h: number): Frame
		x += State.setting("at" .. name .. "X") or 0
		y += State.setting("at" .. name .. "Y") or 0
		x, y = math.clamp(x, 4, math.max(size.X - w - 4, 4)), math.clamp(y, 4, math.max(size.Y - h - 4, 4))
		local g = Kit.make("Frame", { Name = name, BackgroundTransparency = 1, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h) }, f)
		groups[name] = g
		return g
	end

	reach = 70 * k
	if State.setting("steering") == "Buttons" then
		local s = 92 * k
		local g = group("Steer", edge, size.Y - s - 26, s * 2 + 14 * k, s)
		local held = { false, false }
		for n, name in { "left", "right" } do
			pad(g, (n - 1) * (s + 14 * k), 0, s, if n == 1 then "SteerLeft" else "SteerRight", {
				icon = name,
				press = function(on)
					held[n] = on
					Input.touch.steer = (if held[2] then 1 else 0) - (if held[1] then 1 else 0)
				end,
			})
		end
	else
		local w, h = reach * 2 + 58 * k, 60 * k
		local g = group("Steer", edge, size.Y - h - 34, w, h)
		local rail = Kit.box(g, 0, 0, w, h, Kit.Asphalt, h, { BackgroundTransparency = 0.3, Name = "Rail" })
		Kit.stroke(rail, Kit.Chalk, 2, 0.45)
		Kit.icon(rail, "left", 24 * k, h / 2, 22 * k)
		Kit.icon(rail, "right", w - 24 * k, h / 2, 22 * k)
		Kit.box(rail, w / 2 - 1, h * 0.3, 2, h * 0.4, Kit.Grit)
		knob = Kit.box(rail, 0, 0, 48 * k, 48 * k, Kit.Hi, 60, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Name = "Knob", ZIndex = 3 })
	end

	local jump = 112 * k
	pad(group("Jump", size.X - edge - jump, size.Y - jump - 24, jump, jump), 0, 0, jump, "Jump", {
		icon = "jump",
		kind = "primary",
		press = function(on)
			if on then
				Input.fireJump()
			end
		end,
	}, "Jump")
	local small = 80 * k
	pad(group("Tuck", size.X - edge - jump - small - 14 * k, size.Y - small - 20, small, small), 0, 0, small, "Tuck", {
		icon = "tuck",
		press = function(on)
			Input.touch.tuck = on
		end,
	}, "Tuck")
	pad(group("Brake", size.X - edge - jump - small * 2 - 26 * k, size.Y - small - 20, small, small), 0, 0, small, "Brake", {
		icon = "brake",
		press = function(on)
			Input.touch.brake = on
		end,
	}, "Brake")

	local ts, gap = 68 * k, 10 * k
	local tw = ts * 4 + gap * 3
	local t = group("Tricks", size.X - edge - tw, size.Y - jump - 24 - ts - 14 * k, tw, ts)
	for n, trick in TRICKS do
		pad(t, (n - 1) * (ts + gap), 0, ts, trick[1], {
			icon = trick[2],
			press = function(on)
				if on then
					Input.fireTrick(trick[1])
				end
				if trick[1] == "Grab" then
					Input.touch.grab = on
				end
			end,
		}, trick[3])
	end
	return groups
end

local function build()
	if root then
		root:Destroy()
		root, tricks, knob = nil, nil, nil
	end
	steering = nil
	Input.touch.steer, Input.touch.brake, Input.touch.tuck, Input.touch.grab = 0, false, false, false
	if State.device ~= "touch" or State.scene ~= "ride" then
		return
	end
	local f = Kit.make("Frame", { Name = "Touch", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, Stage.layer("touch"))
	root = f
	if State.setting("steering") ~= "Buttons" then
		-- The whole left side steers, wherever the thumb comes down. The rail only shows it.
		local zone = Kit.make("TextButton", { Name = "Steer", Text = "", AutoButtonColor = false, Selectable = false, BackgroundTransparency = 1, Size = UDim2.fromScale(0.46, 0.7), Position = UDim2.fromScale(0, 0.3) }, f)
		zone.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch and not steering then
				steering, origin = input, input.Position.X
			end
		end)
	end
	tricks = Touch.layout(f, Stage.size).Tricks
	tricks.Visible = false
	f.Visible = Ride.phase ~= "grid" or State.run.startAt - workspace:GetServerTimeNow() < 3.5
end

function Touch.init()
	State.on("Scene", build)
	State.on("Device", build)
	State.on("Resize", build)
	State.on("Setting", function(name)
		if name == "steering" or name == "touchScale" or name:sub(1, 2) == "at" then
			build()
		end
	end)
	local covered = false
	State.on("Screen", function(name)
		covered = name ~= nil
		if covered then
			-- A thumb that was down when the menu opened is not holding anything any more.
			steering = nil
			Input.touch.steer, Input.touch.brake, Input.touch.tuck, Input.touch.grab = 0, false, false, false
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input == steering and root then
			local x = math.clamp((input.Position.X - origin) / (reach * Stage.scale), -1, 1)
			Input.touch.steer = math.sign(x) * math.abs(x) ^ 1.25
			if knob then
				knob.Position = UDim2.new(0.5, x * reach * 0.9, 0.5, 0)
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input == steering then
			steering = nil
			Input.touch.steer = 0
			if knob then
				Kit.tween(knob, 0.12, { Position = UDim2.fromScale(0.5, 0.5) })
			end
		end
	end)
	RunService.Heartbeat:Connect(function()
		if root then
			local grid = Ride.phase == "grid" and State.run and State.run.startAt - workspace:GetServerTimeNow() > 3.5
			root.Visible = not covered and not grid and Ride.phase ~= "done"
			if tricks then
				local st = Ride.st
				tricks.Visible = st ~= nil and st.mode == "air" and st.airTime > 0.05
			end
		end
	end)
end

return Touch
