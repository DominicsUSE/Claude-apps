--!nonstrict
-- The rider in the menu: your own, dressed and holding your own board, standing in the village
-- with the mountains behind. Every screen asks for a view of them; the camera eases from one to
-- the next, and you can turn them round with a finger, the mouse or the right stick.

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Body = require(Shared.Body)
local Catalog = require(Shared.Catalog)
local Places = require(Shared.Places)
local Dummy = require(script.Parent.Dummy)
local State = require(script.Parent.State)

local Showroom = {}

local V = Vector3.new
local rad = math.rad

-- far: studs from the rider. y: the height looked at. up: how far above that the camera sits.
-- turn: which way the rider faces, 0 being straight at you. hero: 1 brings the board forward.
-- x: where the rider stands across the screen, -1 to 1.
local VIEWS: { [string]: any } = {
	Home = { far = 13.6, y = 3.15, up = 0.7, fov = 34, turn = 16, x = 0.3 },
	Side = { far = 18.6, y = 3.3, up = 0.6, fov = 34, turn = 14, x = 0 },
	Full = { far = 14.6, y = 3.1, up = 0.6, fov = 34, turn = 12, x = 0 },
	Head = { far = 5.6, y = 5.35, up = 0.3, fov = 32, turn = 24, x = 0 },
	Face = { far = 4.6, y = 5.42, up = 0.05, fov = 32, turn = 10, x = 0 },
	Upper = { far = 7.8, y = 4.3, up = 0.4, fov = 33, turn = 14, x = 0 },
	Hands = { far = 7.4, y = 3.2, up = 0.5, fov = 33, turn = 34, x = 0 },
	Lower = { far = 8.2, y = 1.75, up = 0.9, fov = 33, turn = -18, x = 0 },
	Feet = { far = 5.4, y = 0.55, up = 1.7, fov = 32, turn = -34, x = 0 },
	Back = { far = 8.6, y = 4.1, up = 0.7, fov = 33, turn = 158, x = 0 },
	Board = { far = 10.2, y = 2.9, up = 0.5, fov = 33, turn = 0, x = 0, hero = 1 },
}
-- The view that shows off each slot.
Showroom.For = {
	Build = "Full", Stance = "Full", Skin = "Face", Hair = "Head", Beard = "Face", Face = "Face", Eyewear = "Face", Headwear = "Head", Top = "Upper",
	Hands = "Hands", Pads = "Full", Back = "Back", Bottom = "Lower", Shoes = "Feet",
	Board = "Board", Deck = "Board", Sticker = "Board", Trucks = "Board", Wheels = "Board", Trail = "Board",
} :: { [string]: string }

local base = Places.Showroom
local folder: Folder? = nil
local dummy: any = nil
local want: any = table.clone(VIEWS.Home)
local now: any = nil
local spin, tilt, zoom = 0, 0, 1 -- how the player has turned it
local glide = 0
local dragging: Vector3? = nil
local stick = Vector2.zero
local wear: any, dyes: any = nil, nil -- something being tried on
local t = 0

Showroom.active = false

local function redress()
	if dummy and State.profile then
		dummy:dress(wear or State.profile.equipped, dyes or State.profile.dyes)
	end
end

-- Moves to a view. `x` puts the rider somewhere else across the screen.
function Showroom.view(name: string, x: number?)
	local v = VIEWS[name] or VIEWS.Full
	if Showroom.name ~= name then
		-- Whole turns the player made are forgotten, the rest eases out.
		spin = (spin + math.pi) % (2 * math.pi) - math.pi
		Showroom.settle = true
		zoom = 1
	end
	Showroom.name = name
	want = table.clone(v)
	want.x = x or v.x
	want.hero = v.hero or 0
end

-- Tries a look on without buying or saving it. Nothing puts your own back.
function Showroom.preview(equipped: any, colours: any)
	wear, dyes = equipped, colours
	redress()
end

local function enter()
	if folder then
		return
	end
	local f = Instance.new("Folder")
	f.Name = "SlopelineShowroom"
	f.Parent = workspace
	folder = f
	dummy = Dummy.new(State.profile.equipped, State.profile.dyes, { parent = f, first = true, fixed = 0 })
	-- A soft lamp beside the camera, so a face is never lost against bright snow.
	local lamp = Instance.new("Part")
	lamp.Name = "Fill"
	lamp.Anchored, lamp.Transparency = true, 1
	lamp.CanCollide, lamp.CanTouch, lamp.CanQuery = false, false, false
	lamp.Size = V(0.2, 0.2, 0.2)
	lamp.CFrame = base * CFrame.new(5, 6.5, -8)
	local light = Instance.new("PointLight")
	light.Brightness, light.Range, light.Shadows = 0.7, 20, false
	light.Color = Color3.fromRGB(255, 240, 222)
	light.Parent = lamp
	lamp.Parent = f
	now, spin, tilt, zoom = nil, 0, 0, 1
	Showroom.active = true
end

local function leave()
	if folder then
		dummy:destroy()
		folder:Destroy()
		folder, dummy = nil, nil
		wear, dyes, dragging = nil, nil, nil
		Showroom.active = false
	end
end

local KEYS = { "far", "y", "up", "fov", "turn", "x", "hero" }

local function pose(dt: number)
	local long = Catalog.worn(wear or State.profile.equipped, "Board").length
	-- With the board out front the rider steps out of the picture.
	local h = now.hero
	local yaw = rad(now.turn) + spin * (1 - h)
	dummy.root.CFrame = base * CFrame.new(-7 * h, Body.RootY, 3.4 * h) * CFrame.Angles(0, yaw + rad(24) * h, 0)
	local rig = dummy.rig
	if not rig then
		return
	end
	local lean = CFrame.Angles(0, 0, rad(-5))
	rig.hold = V(-1.02, math.min(long, 4.15) - Body.RootY - 0.05, -0.22)
	dummy:pose("show", 0, 0, dt)
	if rig.mount then
		-- Stood on its tail with the graphic towards you.
		local held = CFrame.new(-1.32, long / 2 - Body.RootY + 0.06, -0.2) * lean * CFrame.fromMatrix(Vector3.zero, V(1, 0, 0), V(0, 0, 1), V(0, -1, 0))
		if h > 0.001 then
			local float = base
				* CFrame.new(0, 2.9 + math.sin(t * 0.9) * 0.06, -1.6)
				* CFrame.Angles(0, spin + (if State.setting("reducedMotion") then 0.5 else math.sin(t * 0.35) * 0.55), 0)
				* CFrame.Angles(0, 0, rad(38))
				* CFrame.fromMatrix(Vector3.zero, V(1, 0, 0), V(0, 0, 1), V(0, -1, 0))
			held = held:Lerp(dummy.root.CFrame:Inverse() * float, h * h * (3 - 2 * h))
		end
		rig.mount.C0 = held
	end
end

-- Where the menu camera is this frame.
function Showroom.camera(dt: number): (CFrame, number)
	t += dt
	local calm = State.setting("reducedMotion")
	if not now then
		now = table.clone(want)
		now.hero = want.hero or 0
		if not calm then
			now.far *= 1.35 -- drifts in the first time
			now.up += 1.6
		end
	end
	local k = if calm then 1 else 1 - math.exp(-4.2 * dt)
	for _, key in KEYS do
		now[key] += ((want[key] or 0) - now[key]) * k
	end
	if not dragging then
		spin += glide * dt
		glide *= math.exp(-3.5 * dt)
		if Showroom.settle then
			spin -= spin * k
			tilt -= tilt * k
			if math.abs(spin) < 0.01 then
				Showroom.settle = false
			end
		end
	end
	if stick.Magnitude > 0.15 then
		Showroom.settle = false
		spin += stick.X * dt * 2.6
		tilt = math.clamp(tilt - stick.Y * dt * 1.4, -0.12, 0.6)
	end
	if dummy then
		pose(dt)
	end
	local far = now.far * zoom
	local sway = if calm then 0 else math.sin(t * 0.21) * 0.028
	local lift = if calm then 0 else math.sin(t * 0.27 + 1) * 0.07
	local aim = V(0, now.y, 0)
	local angle = math.atan2(now.up, far) + tilt
	local eye = aim + CFrame.Angles(0, sway, 0):VectorToWorldSpace(V(0, math.sin(angle) * far + lift, -math.cos(angle) * far))
	eye = V(eye.X, math.max(eye.Y, 0.5), eye.Z)
	local view = CFrame.lookAt(eye, aim)
	-- Sliding the lens sideways keeps the rider upright where turning it would skew them.
	local size = workspace.CurrentCamera.ViewportSize
	local half = math.tan(rad(now.fov) / 2) * far * size.X / math.max(size.Y, 1)
	view *= CFrame.new(-now.x * half, 0, 0)
	return base * view, now.fov
end

function Showroom.init()
	State.on("Scene", function(scene)
		if scene == "menu" then
			enter()
		else
			leave()
		end
	end)
	State.on("Profile", function()
		if not wear then
			redress()
		end
	end)
	UserInputService.InputBegan:Connect(function(input, taken)
		if not folder or taken then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging, glide = input.Position, 0
			Showroom.settle = false
		end
	end)
	UserInputService.InputChanged:Connect(function(input, taken)
		if not folder then
			return
		end
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d = input.Position - dragging
			dragging = input.Position
			spin += d.X * 0.011
			glide = math.clamp(d.X * 0.35, -5, 5)
			tilt = math.clamp(tilt + d.Y * 0.004, -0.12, 0.6)
		elseif input.UserInputType == Enum.UserInputType.MouseWheel and not taken then
			zoom = math.clamp(zoom - input.Position.Z * 0.08, 0.72, 1.25)
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			stick = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = nil
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			stick = Vector2.zero
		end
	end)
	RunService.Heartbeat:Connect(function()
		if folder and State.scene ~= "menu" then
			leave()
		end
	end)
end

return Showroom
