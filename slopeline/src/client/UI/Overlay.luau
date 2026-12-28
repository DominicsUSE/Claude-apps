--!nonstrict
-- Things that sit over whatever else is happening: the curtain between
-- places, toasts, the race lobby, the spectator bar and riding tips.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local CameraRig = require(Folder.Parent.CameraRig)
local Input = require(Folder.Parent.Input)
local Ride = require(Folder.Parent.Ride)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local Courses = require(game:GetService("ReplicatedStorage").Shared.Courses)

local Overlay = {}
Overlay.nav = {} :: any

---------------------------------------------------------------- curtain

local bars: { Frame } = {}
local shut = false

-- Seven road stripes fall like shutters, then lift.
function Overlay.curtain(on: boolean)
	if shut == on then
		return
	end
	shut = on
	local calm = State.setting("reducedMotion")
	if #bars == 0 then
		for k = 1, 7 do
			bars[k] = Kit.make("Frame", { Size = UDim2.new(1 / 7, 2, 1, 0), Position = UDim2.fromScale((k - 1) / 7, -1.02), BackgroundColor3 = if k == 4 then Kit.Tar else Kit.Asphalt }, Stage.curtain())
		end
	end
	for k, bar in bars do
		local x = (k - 1) / 7
		local info = TweenInfo.new(if calm then 0.05 else 0.26, Enum.EasingStyle.Cubic, if on then Enum.EasingDirection.Out else Enum.EasingDirection.In, 0, false, if calm then 0 else (k - 1) * 0.02)
		if on then
			bar.Position = UDim2.fromScale(x, -1.02)
		end
		game:GetService("TweenService"):Create(bar, info, { Position = UDim2.fromScale(x, if on then 0 else 1.02) }):Play()
	end
end

-- Quick dip to dark that hides a respawn.
function Overlay.blink()
	local f = Kit.make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Kit.Asphalt, BackgroundTransparency = 1 }, Stage.curtain())
	Kit.tween(f, 0.12, { BackgroundTransparency = 0 })
	task.delay(0.24, function()
		Kit.tween(f, 0.25, { BackgroundTransparency = 1 })
		task.wait(0.3)
		f:Destroy()
	end)
end

---------------------------------------------------------------- toasts

local toasts: { Frame } = {}
function Overlay.toast(text: string, kind: string?)
	if not text or text == "" then
		return
	end
	local compact = Stage.compact
	local w, h = if compact then 400 else 480, if compact then 48 else 58
	local color = if kind == "bad" then Kit.Coral elseif kind == "good" then Kit.Hi else Kit.Glacier
	local f = Kit.box(Stage.layer("over"), 0, 0, w, h, Kit.Asphalt, 10, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, -h - 10), ZIndex = 9 })
	Kit.stroke(f, Kit.Line, 1)
	Kit.box(f, 10, 10, 6, h - 20, color, 3)
	Kit.text(f, text, 28, 0, w - 44, if compact then 16 else 19, { font = Kit.Body, wrap = true, h = h, props = { TextYAlignment = Enum.TextYAlignment.Center } })
	if kind == "bad" then
		Audio.play("deny")
	end
	table.insert(toasts, 1, f)
	if #toasts > 3 then
		table.remove(toasts):Destroy()
	end
	local function stack()
		for k, t in toasts do
			Kit.tween(t, 0.2, { Position = UDim2.new(0.5, 0, 0, (if compact then 12 else 22) + (k - 1) * (h + 8)) }, Enum.EasingStyle.Cubic)
		end
	end
	stack()
	task.delay(math.clamp(1.6 + #text * 0.045, 2.6, 7), function()
		local k = table.find(toasts, f)
		if k then
			table.remove(toasts, k)
			Kit.tween(f, 0.2, { Position = UDim2.new(0.5, 0, 0, -h - 12) })
			task.wait(0.25)
			f:Destroy()
			stack()
		end
	end)
end

---------------------------------------------------------------- lobby

local lobby: Frame? = nil
local lobbyData: any = nil
local lobbyClock: TextLabel? = nil

local function pad(button: string, text: string): string
	return if State.device == "gamepad" then `{button}  {text}` else text
end

local function drawLobby()
	if lobby then
		lobby:Destroy()
		lobby, lobbyClock = nil, nil
	end
	local data = lobbyData
	if not data then
		return
	end
	local compact = Stage.compact
	local w, h = if compact then 620 else 760, if compact then 116 else 148
	local f = Kit.box(Stage.layer("over"), 0, 0, w, h, Kit.Asphalt, 14, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -(if compact then 14 else 34)), Active = true })
	lobby = f
	Kit.stroke(f, Kit.Course[data.course], 3)
	local cw = if compact then 96 else 124
	local clock = Kit.box(f, 0, 0, cw, h, Kit.Course[data.course], 14)
	lobbyClock = Kit.text(clock, "", 0, if compact then 14 else 20, cw, if compact then 48 else 64, { align = Kit.C, color = Kit.Asphalt })
	Kit.text(clock, "seconds", 0, if compact then 74 else 98, cw, if compact then 16 else 20, { align = Kit.C, color = Kit.Asphalt })
	Kit.text(f, `{Courses.ById[data.course].name} race`, cw + 22, if compact then 10 else 16, 380, if compact then 24 else 31)
	local mine = false
	local x, y = cw + 22, if compact then 46 else 64
	local limit = w - (if compact then 190 else 226)
	local shown = 0
	for _, r in data.riders do
		if r.id == Players.LocalPlayer.UserId then
			mine = r.ready
		end
		local tw = math.clamp(#r.name * (if compact then 8.5 else 10) + 24, 60, 170)
		if x + tw > limit then
			x, y = cw + 22, y + (if compact then 32 else 38)
		end
		if y > h - 24 or shown >= 8 then
			break
		end
		local chip = Kit.box(f, x, y, tw, if compact then 27 else 32, if r.ready then Kit.Hi else Kit.Kerb, 7)
		Kit.text(chip, r.name, 0, 0, 0, if compact then 15 else 18, { align = Kit.C, color = if r.ready then Kit.Asphalt else Kit.Chalk, props = { Size = UDim2.fromScale(1, 1) } })
		x += tw + 8
		shown += 1
	end
	local bw = if compact then 150 else 182
	Kit.button(f, w - bw - 16, 14, bw, if compact then 46 else 60, {
		kind = if mine then "plain" else "primary",
		text = pad("Y", if mine then "Wait for all" else "Go now"),
		size = if compact then 21 else 27,
		on = function()
			State.ask("Ready")
		end,
	})
	Kit.button(f, w - bw - 16, if compact then 68 else 86, bw, if compact then 36 else 46, { text = pad("B", "Leave"), size = if compact then 18 else 21, on = Overlay.nav.leave, sound = "back" })
end

function Overlay.lobby(data: any?)
	lobbyData = data
	State.lobby = data ~= nil
	drawLobby()
end

---------------------------------------------------------------- watching

local watchBar: Frame? = nil
function Overlay.watch(name: string?, nav: any?)
	if watchBar then
		watchBar:Destroy()
		watchBar = nil
	end
	if not name then
		return
	end
	local compact = Stage.compact
	local w, h = if compact then 560 else 700, if compact then 60 else 76
	local f = Kit.box(Stage.layer("over"), 0, 0, w, h, Kit.Asphalt, 14, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -(if compact then 14 else 34)) })
	watchBar = f
	local bh = h - 24
	Kit.button(f, 12, 12, if compact then 96 else 120, bh, { text = "Previous", size = if compact then 18 else 22, on = function()
		nav.cycle(-1)
	end })
	local nx = w - (if compact then 270 else 334)
	local nextOne = Kit.button(f, nx, 12, if compact then 80 else 100, bh, { text = "Next", size = if compact then 18 else 22, on = function()
		nav.cycle(1)
	end })
	Kit.button(f, w - (if compact then 178 else 222), 12, if compact then 166 else 210, bh, { kind = "primary", text = "Your results", size = if compact then 20 else 25, on = nav.results })
	local lx = if compact then 118 else 146
	Kit.text(f, name, lx, 0, nx - lx - 10, if compact then 22 else 28, { h = h, align = Kit.C })
	Kit.focus(nextOne.hit)
end

---------------------------------------------------------------- riding tips

type Tip = { key: string, text: string, when: (any) -> boolean, done: (any, any) -> boolean }
local jumped, tricked = false, false
local TIPS: { Tip } = {
	{
		key = "steer",
		text = "Steer into the corners",
		when = function()
			return true
		end,
		done = function(_, input)
			return math.abs(input.steer) > 0.4
		end,
	},
	{
		key = "push",
		text = "Push off until the hill takes over",
		when = function(st)
			return st.vel.Magnitude < 40
		end,
		done = function(st, input)
			return input.push or st.vel.Magnitude > 48
		end,
	},
	{
		key = "tuck",
		text = "Hold to tuck: faster, but it turns wide",
		when = function(st)
			return st.vel.Magnitude > 55 and st.mode == "ride"
		end,
		done = function(_, input)
			return input.tuck
		end,
	},
	{
		key = "brake",
		text = "Brake to tighten your line through a bend",
		when = function(st)
			return st.vel.Magnitude > 70 and math.abs(st.course.curvature[math.min(st.i + 30, st.course.n)]) > 0.001
		end,
		done = function(_, input)
			return input.brake
		end,
	},
	{
		key = "jump",
		text = "Jump. Off a ramp it goes much further",
		when = function(st)
			return st.vel.Magnitude > 50
		end,
		done = function()
			return jumped
		end,
	},
	{
		key = "trick",
		text = "In the air, do a trick and land it",
		when = function()
			return true
		end,
		done = function()
			return tricked
		end,
	},
}

local tipIndex = 0
local tipFrame: Frame? = nil
local tipFor = 0
local paused = false

local function hideTip()
	if tipFrame then
		tipFrame:Destroy()
		tipFrame = nil
	end
end

local function endTips()
	hideTip()
	tipIndex = #TIPS + 1
	if State.profile and not State.profile.tutorialDone then
		State.profile.tutorialDone = true
		task.spawn(State.ask, "Tutorial", { done = true })
	end
end

local function showTip(tip: Tip)
	hideTip()
	local compact = Stage.compact
	local label = Input.label(tip.key)
	local kw = math.max(#label * (if compact then 10 else 13) + 26, if compact then 44 else 56)
	local tw = #tip.text * (if compact then 8 else 10.4) + 20
	local skip = if compact then 88 else 104
	local h = if compact then 48 else 62
	local w = kw + tw + skip + 34
	local f = Kit.box(Stage.layer("over"), 0, 0, w, h, Kit.Asphalt, 12, { BackgroundTransparency = 0.06 })
	if State.device == "touch" then
		-- Thumbs own the bottom of the screen, so tips sit under the race display.
		f.AnchorPoint, f.Position = Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, if compact then 152 else 250)
	else
		f.AnchorPoint, f.Position = Vector2.new(0.5, 1), UDim2.new(0.5, 0, 1, -36)
	end
	tipFrame = f
	local cap = Kit.box(f, 11, 9, kw, h - 18, Kit.Hi, 8)
	Kit.text(cap, label, 0, 0, kw, if compact then 20 else 25, { align = Kit.C, color = Kit.Asphalt, h = h - 18 })
	Kit.text(f, tip.text, kw + 24, 0, tw, if compact then 18 else 22, { h = h })
	Kit.button(f, w - skip - 10, 9, skip, h - 22, { text = "Skip tips", size = if compact then 15 else 18, on = endTips })
end

local function stepTips(dt: number)
	if not Ride.active or not Ride.st or Ride.phase ~= "live" or State.scene ~= "ride" or paused then
		hideTip()
		return
	end
	if tipIndex < 1 or tipIndex > #TIPS or not State.setting("hints") then
		hideTip()
		return
	end
	local tip = TIPS[tipIndex]
	if tipFrame then
		tipFor += dt
		if tip.done(Ride.st, Ride.input) and tipFor > 0.8 then
			hideTip()
			tipIndex += 1
			tipFor = -1.2 -- a breath between tips
			if tipIndex > #TIPS then
				endTips()
			end
		end
	else
		tipFor += dt
		if tipFor > 0 and tip.when(Ride.st) then
			tipFor = 0
			showTip(tip)
		end
	end
end

function Overlay.startTips()
	jumped, tricked = false, false
	tipFor = -0.8
	tipIndex = if State.profile and not State.profile.tutorialDone and State.setting("hints") then 1 else 0
end

function Overlay.init()
	State.on("Toast", Overlay.toast)
	State.on("Blink", Overlay.blink)
	State.on("Resize", drawLobby)
	State.on("Device", drawLobby)
	State.on("LobbyKey", function(ready)
		if State.scene ~= "walk" then
			return
		end
		if ready then
			State.ask("Ready")
		else
			Overlay.nav.leave()
		end
	end)
	State.on("Screen", function(name)
		paused = name ~= nil
	end)
	State.on("Ride", function(kind)
		if kind == "jump" then
			jumped = true
		elseif kind == "trick" then
			tricked = true
		end
	end)
	RunService.Heartbeat:Connect(function(dt)
		stepTips(dt)
		if lobbyClock and lobbyData then
			lobbyClock.Text = tostring(math.max(math.ceil(lobbyData.startsAt - workspace:GetServerTimeNow()), 0))
		end
	end)
	-- Kept so the camera can be reached from the spectator bar without a cycle.
	Overlay.rig = CameraRig
end

return Overlay
