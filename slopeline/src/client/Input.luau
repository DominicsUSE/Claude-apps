--!strict
-- One input picture for the ride model, whatever the player is holding.

local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")

local State = require(script.Parent.State)

local Input = {}

local K = Enum.KeyCode

Input.touch = { steer = 0, brake = false, tuck = false, jump = false, trick = nil :: string?, grab = false }
Input.enabled = false

local jump = false
local trick: string? = nil
local stick = 0
local triggers = { push = 0, brake = 0 }
local pad = { tuck = false, grab = false }

local ACTIONS: { [Enum.KeyCode]: string } = {
	[K.Space] = "jump",
	[K.ButtonA] = "jump",
	[K.Q] = "Kickflip",
	[K.E] = "Shove",
	[K.F] = "Grab",
	[K.G] = "Spin",
	[K.ButtonX] = "Kickflip",
	[K.ButtonB] = "Shove",
	[K.ButtonR1] = "Grab",
	[K.ButtonY] = "Spin",
	[K.R] = "reset",
	[K.DPadDown] = "reset",
	[K.C] = "camera",
	[K.DPadUp] = "camera",
	[K.P] = "pause",
	[K.ButtonSelect] = "pause", -- Start belongs to Roblox's own menu
}

local function down(a: Enum.KeyCode, b: Enum.KeyCode): boolean
	return UserInputService:IsKeyDown(a) or UserInputService:IsKeyDown(b)
end

function Input.fireTrick(id: string)
	trick = id
end

function Input.fireJump()
	jump = true
end

-- Reads and clears the one-shot presses.
function Input.read(out: any)
	if not Input.enabled then
		out.steer, out.push, out.brake, out.tuck, out.jump, out.trick, out.grab = 0, false, false, false, false, nil, false
		jump, trick = false, nil
		return
	end
	local touch = Input.touch
	local steer = (if down(K.D, K.Right) then 1 else 0) - (if down(K.A, K.Left) then 1 else 0)
	if steer == 0 then
		steer = if math.abs(stick) > 0 then stick else touch.steer
	end
	steer *= State.setting("sensitivity") or 1
	if State.setting("invert") then
		steer = -steer
	end
	out.steer = math.clamp(steer, -1, 1)
	out.brake = down(K.S, K.Down) or triggers.brake > 0.2 or touch.brake
	-- Thumbs are busy enough on a phone, so touch pushes by itself.
	out.push = down(K.W, K.Up) or triggers.push > 0.2 or (State.device == "touch" and not out.brake)
	out.tuck = down(K.LeftShift, K.RightShift) or pad.tuck or touch.tuck
	out.grab = UserInputService:IsKeyDown(K.F) or pad.grab or touch.grab
	out.jump = jump
	out.trick = trick
	jump, trick = false, nil
end

local function setDevice(kind: Enum.UserInputType)
	local device = State.device
	if kind == Enum.UserInputType.Touch then
		device = "touch"
	elseif kind.Name:sub(1, 7) == "Gamepad" then
		device = "gamepad"
	elseif kind == Enum.UserInputType.Keyboard or kind.Name:sub(1, 5) == "Mouse" then
		device = "keyboard"
	end
	if device ~= State.device then
		State.device = device
		State.fire("Device", device)
	end
end

function Input.start()
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		State.device = "touch"
	elseif GuiService:IsTenFootInterface() then
		State.device = "gamepad"
	end
	UserInputService.LastInputTypeChanged:Connect(setDevice)

	UserInputService.InputBegan:Connect(function(input, taken)
		local code = input.KeyCode
		if code == K.ButtonL1 then
			pad.tuck = true
		elseif code == K.ButtonR1 then
			pad.grab = true
		end
		local action = ACTIONS[code]
		-- Gamepad A doubles as "press this button" while a menu has focus.
		if not action or UserInputService:GetFocusedTextBox() or (taken and GuiService.SelectedObject) then
			return
		end
		if State.lobby and (code == K.ButtonY or code == K.ButtonB) then
			State.fire("LobbyKey", code == K.ButtonY)
		elseif action == "pause" then
			State.fire("Pause")
		elseif action == "camera" then
			State.fire("Camera")
		elseif not Input.enabled then
			return
		elseif action == "jump" then
			jump = true
		elseif action == "reset" then
			State.fire("Reset")
		else
			trick = action
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local code = input.KeyCode
		if code == K.ButtonL1 then
			pad.tuck = false
		elseif code == K.ButtonR1 then
			pad.grab = false
		elseif code == K.Thumbstick1 then
			stick = 0
		elseif code == K.ButtonR2 then
			triggers.push = 0
		elseif code == K.ButtonL2 then
			triggers.brake = 0
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		local code = input.KeyCode
		if code == K.Thumbstick1 then
			local x = input.Position.X
			local size = math.abs(x)
			-- Dead zone, then a soft curve so small corrections stay small.
			stick = if size < 0.14 then 0 else math.sign(x) * ((size - 0.14) / 0.86) ^ 1.4
		elseif code == K.ButtonR2 then
			triggers.push = input.Position.Z
		elseif code == K.ButtonL2 then
			triggers.brake = input.Position.Z
		end
	end)
end

-- What to print on a key cap for the device in hand.
local LABELS: { [string]: { [string]: string } } = {
	steer = { keyboard = "A D", gamepad = "Left stick", touch = "Steering" },
	push = { keyboard = "W", gamepad = "RT", touch = "Automatic" },
	brake = { keyboard = "S", gamepad = "LT", touch = "Brake" },
	tuck = { keyboard = "Shift", gamepad = "LB", touch = "Tuck" },
	jump = { keyboard = "Space", gamepad = "A", touch = "Jump" },
	trick = { keyboard = "Q E F G", gamepad = "X B RB Y", touch = "Trick buttons" },
	reset = { keyboard = "R", gamepad = "D-pad down", touch = "Pause, then Reset" },
	camera = { keyboard = "C", gamepad = "D-pad up", touch = "Pause, then Camera" },
	pause = { keyboard = "P", gamepad = "Select", touch = "Pause" },
}
function Input.label(action: string): string
	return LABELS[action][State.device]
end

return Input
