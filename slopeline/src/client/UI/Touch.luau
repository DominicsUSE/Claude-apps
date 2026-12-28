--!nonstrict
-- Thumb controls. The left half of the screen is one big steering surface;
-- the right side has buttons sized for a thumb at speed.

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Input = require(Folder.Parent.Input)
local Ride = require(Folder.Parent.Ride)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Touch = {}
local root: Frame? = nil
local tricks: Frame? = nil
local steering: InputObject? = nil
local origin = 0
local dot: Frame, rail: Frame
local reach = 70

local function pad(parent: Frame, right: number, bottom: number, size: number, text: string, color: Color3?, press: (boolean) -> ())
	local b = Kit.make("TextButton", {
		Name = text,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -right, 1, -bottom),
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = color or Kit.Asphalt,
		BackgroundTransparency = if color then 0.05 else 0.25,
		AutoButtonColor = false,
		Selectable = false,
		Font = Kit.Sign,
		Text = text,
		TextSize = math.floor(size * (if #text > 5 then 0.2 else 0.27)),
		TextColor3 = if color then Kit.Asphalt else Kit.Chalk,
	}, parent)
	Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }, b)
	local ring = Kit.stroke(b, if color then Kit.Asphalt else Kit.Chalk, 3, 0.2)
	local held: InputObject? = nil
	local function set(on: boolean)
		b.BackgroundTransparency = if on then 0 elseif color then 0.05 else 0.25
		ring.Transparency = if on then 0 else 0.2
		press(on)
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

local function build()
	if root then
		root:Destroy()
		root, tricks = nil, nil
	end
	Input.touch.steer, Input.touch.brake, Input.touch.tuck, Input.touch.grab = 0, false, false, false
	if State.device ~= "touch" or State.scene ~= "ride" then
		return
	end
	local f = Kit.make("Frame", { Name = "Touch", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, Stage.layer("touch"))
	root = f
	local k = if Stage.compact then 1 else 1.35
	reach = 74 * k

	local zone = Kit.make("TextButton", { Name = "Steer", Text = "", AutoButtonColor = false, Selectable = false, BackgroundTransparency = 1, Size = UDim2.fromScale(0.5, 0.78), Position = UDim2.fromScale(0, 0.22) }, f)
	rail = Kit.box(f, 0, 0, reach * 2 + 40 * k, 56 * k, Kit.Asphalt, 28 * k, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 40 + reach + 26 * k, 1, -74 * k), BackgroundTransparency = 0.4 })
	Kit.stroke(rail, Kit.Chalk, 2, 0.4)
	for _, s in { -1, 1 } do
		for _, t in { -1, 1 } do
			Kit.box(rail, 0, 0, 5 * k, 15 * k, Kit.Chalk, 1, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, s * reach * 0.92, 0.5, t * 5 * k), Rotation = s * t * 45 })
		end
	end
	dot = Kit.box(rail, 0, 0, 44 * k, 44 * k, Kit.Hi, 30 * k, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
	zone.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch and not steering then
			steering, origin = input, input.Position.X
		end
	end)

	pad(f, 34, 30, 104 * k, "Jump", Kit.Hi, function(on)
		if on then
			Input.fireJump()
		end
	end)
	pad(f, 34 + 116 * k, 22, 80 * k, "Tuck", nil, function(on)
		Input.touch.tuck = on
	end)
	pad(f, 34 + 206 * k, 22, 74 * k, "Brake", nil, function(on)
		Input.touch.brake = on
	end)

	-- Only there when they do something
	local t = Kit.make("Frame", { Name = "Tricks", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false }, f)
	tricks = t
	for n, trick in { { "Kickflip", "Flip" }, { "Shove", "Shove" }, { "Spin", "Spin" }, { "Grab", "Grab" } } do
		pad(t, 34 + (n - 1) * 78 * k, 30 + 116 * k, 70 * k, trick[2], Kit.Glacier, function(on)
			if on then
				Input.fireTrick(trick[1])
			end
			if trick[1] == "Grab" then
				Input.touch.grab = on
			end
		end)
	end
end

function Touch.init()
	State.on("Scene", build)
	State.on("Device", build)
	State.on("Resize", build)
	State.on("Screen", function(name)
		if root then
			root.Visible = name == nil
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input == steering and root then
			local x = math.clamp((input.Position.X - origin) / (reach * Stage.scale), -1, 1)
			Input.touch.steer = math.sign(x) * math.abs(x) ^ 1.25
			dot.Position = UDim2.new(0.5, x * reach * 0.8, 0.5, 0)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input == steering then
			steering = nil
			Input.touch.steer = 0
			if root then
				Kit.tween(dot, 0.12, { Position = UDim2.fromScale(0.5, 0.5) })
			end
		end
	end)
	RunService.Heartbeat:Connect(function()
		if tricks then
			local st = Ride.st
			tricks.Visible = st ~= nil and st.mode == "air" and st.airTime > 0.05
		end
	end)
end

return Touch
