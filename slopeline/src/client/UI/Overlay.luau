--!nonstrict
-- Things that sit over whatever else is happening: the sheet between places, toasts, the race
-- lobby, the spectator bar and riding tips.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Input = require(Folder.Parent.Input)
local Ride = require(Folder.Parent.Ride)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local Shared = game:GetService("ReplicatedStorage").Shared
local Config = require(Shared.Config)
local Courses = require(Shared.Courses)
local Weather = require(Shared.Weather)

local Overlay = {}
Overlay.nav = {} :: any

---------------------------------------------------------------- curtain

local sheet: Frame? = nil
local shut = false

-- One charcoal sheet with a lime edge crosses the screen, waits while the place changes behind
-- it, and carries on out the far side.
function Overlay.curtain(on: boolean)
	if shut == on then
		return
	end
	shut = on
	local calm = State.setting("reducedMotion")
	if not sheet then
		local f = Kit.make("Frame", { Name = "Sheet", Size = UDim2.new(1, 40, 1, 0), Position = UDim2.new(-1, -80, 0, 0), BackgroundColor3 = Kit.Asphalt }, Stage.curtain())
		Kit.make("Frame", { Name = "Edge", Size = UDim2.new(0, 14, 1, 0), Position = UDim2.fromScale(1, 0), BackgroundColor3 = Kit.Hi }, f)
		Kit.make("Frame", { Name = "Tail", Size = UDim2.new(0, 14, 1, 0), Position = UDim2.new(0, -14, 0, 0), BackgroundColor3 = Kit.Hi }, f)
		sheet = f
	end
	local f = sheet :: Frame
	if on then
		f.Position = UDim2.new(-1, -80, 0, 0)
	end
	local info = TweenInfo.new(if calm then 0.05 else 0.27, Enum.EasingStyle.Cubic, if on then Enum.EasingDirection.Out else Enum.EasingDirection.In)
	TweenService:Create(f, info, { Position = if on then UDim2.fromOffset(-20, 0) else UDim2.new(1, 40, 0, 0) }):Play()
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
	local f = Kit.box(Stage.layer("over"), 0, 0, w, h, Kit.Asphalt, Kit.Round, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, -h - 10), ZIndex = 9, ClipsDescendants = true, Name = "Toast" })
	Kit.box(f, 0, 0, 6, h, color)
	Kit.text(f, text, 24, 0, w - 40, if compact then 16 else 19, { font = Kit.Body, wrap = true, h = h, props = { TextYAlignment = Enum.TextYAlignment.Center } })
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

local function skyName(id: string?): string
	for _, kind in Weather.Kinds or {} do
		if kind.id == id then
			return if id == "Live" then "Live weather" else kind.name
		end
	end
	return "Live weather"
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
	local w, h = if compact then 640 else 860, if compact then 118 else 156
	local f = Kit.box(Stage.layer("over"), 0, 0, w, h, Kit.Asphalt, Kit.Round, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -(if compact then 12 else 32)), Active = true, BackgroundTransparency = 0.05, ClipsDescendants = true, Name = "Lobby" })
	lobby = f
	local cw = if compact then 100 else 136
	local clock = Kit.box(f, 0, 0, cw, h, Kit.Hi)
	lobbyClock = Kit.text(clock, "", 0, if compact then 12 else 16, cw, if compact then 62 else 84, { font = Kit.Display, align = Kit.C, color = Kit.Asphalt })
	Kit.text(clock, "seconds", 0, if compact then 78 else 106, cw, if compact then 16 else 21, { font = Kit.Strong, align = Kit.C, color = Kit.Asphalt })
	local x = cw + (if compact then 16 else 24)
	local bw = if compact then 152 else 196
	local room = w - x - bw - (if compact then 28 else 44)
	Kit.text(f, `{Courses.ById[data.course].name} race`, x, if compact then 7 else 12, room, if compact then 25 else 34)
	Kit.text(f, `{#data.riders} of {data.max or Config.Race.MaxRiders} riders, {skyName(data.weather):lower()}`, x, if compact then 35 else 51, room, if compact then 15 else 18, { font = Kit.Body, color = Kit.Grit })
	local mine = false
	-- One tile per rider. Ready ones get a tick and a lime edge.
	local a, gap = if compact then 44 else 58, if compact then 6 else 8
	local fit = math.floor((room + gap) / (a + gap))
	for k, r in data.riders do
		if r.id == Players.LocalPlayer.UserId then
			mine = r.ready
		end
		if k < fit or #data.riders == fit then
			local tile = Kit.avatar(f, x + (k - 1) * (a + gap), h - a - (if compact then 12 else 16), a, r.id, r.name)
			if r.ready then
				Kit.box(tile, 0, a - 5, a, 5, Kit.Hi, 0, { ZIndex = 4 })
				local tick = Kit.box(tile, a - 20, 0, 20, 20, Kit.Hi, 0, { ZIndex = 4 })
				Kit.icon(tick, "check", 10, 10, 14, Kit.Asphalt)
			end
		elseif k == fit then
			Kit.text(f, `+{#data.riders - fit + 1}`, x + (k - 1) * (a + gap), h - a - (if compact then 12 else 16), a, if compact then 20 else 26, { align = Kit.C, h = a, color = Kit.Grit })
		end
	end
	local bh = if compact then 50 else 68
	Kit.button(f, w - bw - (if compact then 12 else 16), if compact then 12 else 16, bw, bh, {
		kind = if mine then "plain" else "primary",
		text = pad("Y", if mine then "Wait for all" else "Go now"),
		size = if compact then 24 else 32,
		on = function()
			State.ask("Ready")
		end,
	})
	Kit.button(f, w - bw - (if compact then 12 else 16), if compact then 68 else 94, bw, if compact then 38 else 46, { text = pad("B", "Leave"), size = if compact then 19 else 24, on = Overlay.nav.leave, sound = "back" })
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
	local w, h = if compact then 600 else 780, if compact then 60 else 78
	local f = Kit.panel(Stage.layer("over"), 0, 0, w, h, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -(if compact then 14 else 34)), Name = "Watch" })
	watchBar = f
	local s = h - 16
	Kit.button(f, 8, 8, s, s, { name = "Previous", icon = "left", on = function()
		nav.cycle(-1)
	end })
	local bw = if compact then 170 else 214
	local nextOne = Kit.button(f, w - bw - s - 24, 8, s, s, { name = "Next", icon = "right", on = function()
		nav.cycle(1)
	end })
	Kit.button(f, w - bw - 8, 8, bw, s, { kind = "primary", text = "Your results", size = if compact then 22 else 28, on = nav.results })
	local room = w - bw - s * 2 - 48
	Kit.text(f, "Watching", s + 20, if compact then 6 else 9, room, if compact then 14 else 17, { font = Kit.Body, color = Kit.Grit, align = Kit.C })
	Kit.text(f, name, s + 20, if compact then 22 else 28, room, if compact then 25 else 34, { align = Kit.C })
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
	local h = if compact then 46 else 60
	local ls, ts = if compact then 20 else 26, if compact then 17 else 21
	local kw = math.max(Kit.width(label, ls) + 26, h)
	local tw = Kit.width(tip.text, ts * 1.24) + 12
	local skip = if compact then 84 else 104
	local w = kw + tw + skip + 40
	local f = Kit.panel(Stage.layer("over"), 0, 0, w, h, { Name = "Tip", ClipsDescendants = true })
	if State.device == "touch" then
		-- Thumbs own the bottom of the screen, so tips sit under the clock.
		f.AnchorPoint, f.Position = Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, if compact then 124 else 190)
	else
		f.AnchorPoint, f.Position = Vector2.new(0.5, 1), UDim2.new(0.5, 0, 1, -26)
	end
	tipFrame = f
	local cap = Kit.box(f, 0, 0, kw, h, Kit.Hi)
	Kit.text(cap, label, 0, 0, kw, ls, { align = Kit.C, color = Kit.Asphalt, h = h })
	Kit.text(f, tip.text, kw + 16, 0, tw, ts, { font = Kit.Strong, h = h })
	Kit.button(f, w - skip - 8, 8, skip, h - 16, { text = "Skip tips", size = if compact then 16 else 20, on = endTips })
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
end

return Overlay
