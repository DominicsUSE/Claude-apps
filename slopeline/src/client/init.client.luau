--!strict
-- Client entry point: starts every part, then moves the game between the
-- menu, the summit, a run, its results and the spectator view.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

if not game:IsLoaded() then
	game.Loaded:Wait()
end
local me = Players.LocalPlayer
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared:WaitForChild("Net"))
local Courses = require(Shared:WaitForChild("Courses"))
local Rules = require(Shared:WaitForChild("Rules"))

local State = require(script.State)
local Input = require(script.Input)
local Gfx = require(script.Gfx)
local Wind = require(script.Wind)
local Surfaces = require(script.Surfaces)
local Foliage = require(script.Foliage)
local Lamps = require(script.Lamps)
local Ride = require(script.Ride)
local CameraRig = require(script.CameraRig)
local Showroom = require(script.Showroom)
local Poser = require(script.Poser)
local Wardrobe = require(script.Wardrobe)
local Country = require(script.Country)
local Dynamics = require(script.Dynamics)
local Scatter = require(script.Scatter)
local Mood = require(script.Mood)
local Fx = require(script.Fx)
local Audio = require(script.Audio)
local UI = script.UI
local Stage = require(UI.Stage)
local Router = require(UI.Router)
local Hud = require(UI.Hud)
local Intro = require(UI.Intro)
local Overlay = require(UI.Overlay)
local Touch = require(UI.Touch)
local Kit = require(UI.Kit)

---------------------------------------------------------------- helpers

local controls: any = nil
local function walking(on: boolean)
	GuiService.TouchControlsEnabled = on
	-- Roblox's own walk controls, only while you are on foot.
	task.spawn(function()
		if not controls then
			local ok, result = pcall(function()
				return (require(me:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule", 10) :: any) :: any):GetControls()
			end)
			if ok then
				controls = result
			end
		end
		if controls then
			if State.scene == "walk" then
				controls:Enable()
			else
				controls:Disable()
			end
		end
	end)
	ProximityPromptService.Enabled = on
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, on)
	end)
end

local results: any = nil
local nav: any = {}
Router.nav = nav
Overlay.nav = nav

local summit: any = nil
local function summitButton(on: boolean)
	if summit then
		summit.hit:Destroy()
		summit = nil
	end
	if on then
		local compact = Stage.compact
		local w, h = if compact then 128 else 160, if compact then 48 else 58
		summit = Kit.button(Stage.layer("hud"), 0, 0, w, h, { text = "Menu", size = if compact then 24 else 30, on = function()
			nav.home()
		end })
		summit.hit.Position = UDim2.new(1, -(w + (if compact then 34 else 40)), 0, if compact then 12 else 26)
	end
end

local function scene(name: string)
	State.go(name)
	walking(name == "walk")
	summitButton(name == "walk")
end

local function endRide()
	if Ride.active then
		Ride.stop()
	end
	Hud.close()
	Dynamics.unload()
	Scatter.unload()
	Surfaces.unload()
	Overlay.watch(nil)
	CameraRig.watching = nil
	results = nil
	State.run = nil
end

---------------------------------------------------------------- navigation

function nav.open(name: string, args: any?)
	Router.show(name, args)
end

function nav.home()
	if State.run and State.scene == "ride" then
		nav.resume()
		return
	elseif State.run and results then
		-- Leaving results through "Change course" and then backing out.
		Router.show("Results", results)
		return
	end
	scene("menu")
	Router.show("Home")
end

function nav.walk()
	Router.close()
	scene("walk")
end

function nav.play(course: string, mode: string)
	-- Whoever is out on the hill lines up at the summit. "Hub" lifts the curtain again once that is there
	local up = mode == "Race" and me.Character ~= nil and me.Character:GetAttribute("Riding") == true
	if up then
		Overlay.curtain(true)
		task.wait(0.32)
	end
	local ok, err = State.ask("Join", { course = course, mode = mode, weather = State.setting("weather") })
	if not ok then
		if up then
			Overlay.curtain(false)
		end
		Overlay.toast(err or "Could not join. Try again.", "bad")
	end
end

-- From the pause menu. A race goes on without you, so this one lines up for the next.
function nav.restart()
	local run = State.run
	if run then
		Router.close()
		nav.play(run.course, run.mode)
	end
end

function nav.leave()
	Overlay.curtain(true)
	Router.close()
	task.wait(0.32)
	for _ = 1, 3 do
		if State.ask("Leave") then
			return -- "Hub" follows and lifts the curtain
		end
		task.wait(1.2)
	end
	Overlay.curtain(false)
	Overlay.toast("Could not leave. Try again.", "bad")
	if State.scene == "ride" then
		nav.resume()
	elseif State.scene ~= "walk" then
		nav.home()
	end
end

function nav.resume()
	Router.close()
	Input.enabled = Ride.phase == "live"
end

function nav.results()
	Overlay.watch(nil)
	CameraRig.watching = nil
	task.spawn(State.ask, "Watch", {})
	State.go("results")
	Router.show("Results", results)
end

local watchIndex = 0
function nav.cycle(by: number)
	local riding = {}
	for _, row in if results then results.rows else {} do
		if row.id ~= me.UserId and not row.ms and not row.out then
			local player = Players:GetPlayerByUserId(row.id)
			if player then
				table.insert(riding, player)
			end
		end
	end
	if #riding == 0 then
		if State.scene == "watch" then
			nav.results()
		end
		Overlay.toast("Everyone is down the hill.")
		return
	end
	watchIndex = (watchIndex + by - 1) % #riding + 1
	local target = riding[watchIndex]
	CameraRig.watching = target
	CameraRig.snap()
	task.spawn(State.ask, "Watch", { id = target.UserId })
	Router.close()
	State.go("watch")
	Overlay.watch(target.DisplayName, nav)
end
function nav.watch()
	watchIndex = 0
	nav.cycle(1)
end

---------------------------------------------------------------- server events

local on: { [string]: (any) -> () } = {}
-- Counts trips up and down the hill. A handler that waited checks it is still the latest.
local trip = 0
local streamed = 0 -- the last trip to the summit that found it there
local lobbyKey: string? = nil

function on.Profile(view)
	local before = State.profile
	-- Settings live here first; the server's copy can be a beat behind.
	if before then
		view.settings = before.settings
	end
	State.profile = view
	State.fire("Profile")
end

function on.Lobby(data)
	Overlay.lobby(data)
	-- Sent again whenever anyone joins or readies up; only the first one moves you.
	local key = `{data.course} {data.startsAt}`
	if key == lobbyKey then
		return
	end
	lobbyKey = key
	if State.scene ~= "menu" and State.scene ~= "walk" then
		scene("menu")
	end
	if Router.name then
		Router.close()
	end
	if State.scene == "menu" then
		-- Free to wander the summit while the grid fills.
		scene("walk")
	end
end

function on.Start(run)
	trip += 1
	local mine = trip
	lobbyKey = nil
	Overlay.lobby(nil)
	Overlay.curtain(true)
	task.wait(0.3)
	if trip ~= mine then
		return
	end
	Router.close()
	endRide()
	State.run = run
	Mood.set(run.course)
	Country.show(run.course)
	Dynamics.load(run.course)
	Scatter.load(run.course)
	Surfaces.load(run.course)
	Foliage.load(run.course)
	Ride.start(run)
	Hud.open()
	Overlay.startTips()
	scene("ride")
	-- Lift once the start area is standing on the road, or shortly before the beats.
	local deadline = run.startAt - 3.6
	while workspace:GetServerTimeNow() < deadline do
		local character = me.Character
		if character and character:GetAttribute("Riding") and character:FindFirstChild("Board") then
			break
		end
		task.wait()
	end
	task.wait(0.15)
	if trip == mine then
		Overlay.curtain(false)
		Intro.open()
	end
end

function on.Field(n)
	State.fire("Field", n)
end
function on.Checkpoint(e)
	State.fire("Checkpoint", e)
end
function on.Bolts(n)
	State.fire("Bolts", n)
end
function on.Shortcut(e)
	State.fire("Shortcut", e)
end
function on.Closing(e)
	State.fire("Closing", e)
end

function on.Recover(spot)
	Overlay.blink()
	Ride.moveTo(spot)
end

function on.Finish(e)
	Ride.finish(e.ms, e.place == 1)
	Hud.freeze(e.ms)
	Input.enabled = false
	Audio.fanfare(if e.field > 1 then e.place else 1)
	if Router.name == "Pause" or Router.name == "Settings" or Router.name == "Controls" then
		Router.close()
	end
	Hud.say(if e.field > 1 then `{Rules.ordinal(e.place):upper()} PLACE` else "FINISH", nil, Kit.Hi, 1.8, Rules.time(e.ms))
end

function on.Results(r)
	results = r
	local run = State.run
	if r.out then
		Ride.finish(nil)
		Input.enabled = false
		Hud.freeze(0)
	end
	task.wait(if r.out then 0.4 else 1.9)
	-- They may have left, or gone again, in the meantime.
	if State.run ~= run or results ~= r or not run then
		return
	end
	Hud.close()
	State.go("results")
	Router.show("Results", r)
end

function on.Rows(update)
	State.fire("Rows", update)
	if results and results.id == update.id then
		results.rows, results.open = update.rows, update.open
		if State.scene == "watch" then
			local target = CameraRig.watching
			for _, row in update.rows do
				if target and row.id == target.UserId and (row.ms or row.out) then
					task.delay(1.2, function()
						if State.scene == "watch" and CameraRig.watching == target then
							nav.cycle(1)
						end
					end)
				end
			end
		end
	end
end

function on.Hub()
	trip += 1
	local mine = trip
	lobbyKey = nil
	Overlay.lobby(nil)
	endRide()
	Mood.set("Hub")
	Country.show("Hub")
	if State.scene ~= "walk" and State.scene ~= "loading" then
		nav.home()
	end
	task.wait(0.15)
	local deadline = os.clock() + 4
	while trip == mine and streamed ~= mine and os.clock() < deadline do
		task.wait() -- the village left this device during the run
	end
	if trip == mine then
		Overlay.curtain(false)
	end
end
-- The ground of the summit is here.
function on.Streamed()
	streamed = trip
end

---------------------------------------------------------------- start

UserInputService.MouseIconEnabled = true
Input.start()
Stage.init()
Router.init()
Mood.init()
Audio.init()
Ride.init()
Showroom.init()
CameraRig.init()
Wardrobe.init()
Poser.init()
Dynamics.init()
Scatter.init()
Wind.init()
Surfaces.init()
Foliage.init()
Country.init()
Lamps.init()
Gfx.init()
Fx.init()
Hud.init()
Intro.init()
Overlay.init()
Touch.init()

Net.Event.OnClientEvent:Connect(function(name: string, payload: any)
	local handler = on[name]
	if handler then
		handler(payload)
	end
end)

State.on("Pause", function()
	if State.scene == "ride" and Ride.phase == "live" then
		if Router.name then
			nav.resume()
		else
			Input.enabled = false
			Router.show("Pause")
		end
	elseif State.scene == "walk" then
		nav.home()
	end
end)

State.on("Camera", function()
	if State.scene == "ride" or State.scene == "watch" then
		Overlay.toast(`Camera: {CameraRig.cycle():lower()}`)
	end
end)

State.on("Resize", function()
	if State.scene == "walk" then
		summitButton(true)
	end
end)

ProximityPromptService.PromptTriggered:Connect(function(prompt, player)
	if player ~= me or State.scene ~= "walk" then
		return
	end
	local course = prompt.Name:match("^Course_(%w+)$")
	if course and Courses.ById[course] then
		scene("menu")
		Router.show("Play", { course = course })
	elseif prompt.Name == "Garage" then
		scene("menu")
		Router.show("Skateboard")
	end
end)

for _, core in { Enum.CoreGuiType.PlayerList, Enum.CoreGuiType.Backpack, Enum.CoreGuiType.Health, Enum.CoreGuiType.EmotesMenu } do
	pcall(function()
		StarterGui:SetCoreGuiEnabled(core, false)
	end)
end
task.spawn(function()
	-- Respawning mid-run would only cost you time; R does the job properly.
	for _ = 1, 20 do
		if pcall(function()
			StarterGui:SetCore("ResetButtonCallback", false)
		end) then
			break
		end
		task.wait(0.5)
	end
end)
GuiService.TouchControlsEnabled = false

local function hello()
	for _ = 1, 5 do
		local ok, view = State.ask("Hello")
		if ok then
			return view
		end
		task.wait(1.5)
	end
	return nil
end

State.profile = hello()
if not State.profile then
	ReplicatedStorage:SetAttribute("BootError", "The server did not answer. Leave and join again.")
	return
end
State.fire("Profile")
if not me.Character then
	me.CharacterAdded:Wait()
end
scene("menu")
Router.show("Home")
State.fire("Loaded")
me:SetAttribute("SlopelineLoaded", true)
