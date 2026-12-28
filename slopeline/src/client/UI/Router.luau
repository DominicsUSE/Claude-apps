--!strict
-- Shows one full screen at a time. Screens are rebuilt from state when the
-- window changes shape, so each one only has to know how to draw itself.

local UserInputService = game:GetService("UserInputService")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Mood = require(Folder.Parent.Mood)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)

local Router = {}
Router.name = nil :: string?
Router.nav = {} :: any

type Built = { focus: GuiObject?, back: (() -> ())?, update: (() -> ())?, closed: (() -> ())? }

local SCREENS: { [string]: ModuleScript } = {
	Home = Folder.Home,
	Courses = Folder.CourseSelect,
	Garage = Folder.Garage,
	Times = Folder.TimesBoard,
	Goals = Folder.Goals,
	Settings = Folder.Settings,
	Results = Folder.Results,
	Pause = Folder.Pause,
}

local root: Frame? = nil
local built: Built? = nil
local args: any = nil

local function drop()
	if built and built.closed then
		built.closed()
	end
	if root then
		root:Destroy()
	end
	root, built = nil, nil
end

local function draw(enter: boolean)
	local module = require(SCREENS[Router.name :: string]) :: any
	local f = Kit.make("Frame", { Name = Router.name, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })
	local shade = module.shade or 0
	if shade > 0 then
		Kit.make("Frame", { Name = "Scrim", Size = UDim2.fromScale(1.2, 1.2), Position = UDim2.fromScale(-0.1, -0.1), BackgroundColor3 = Kit.Asphalt, BackgroundTransparency = 1 - shade, ZIndex = -1, Active = true }, f)
	end
	local body = Kit.make("Frame", { Name = "Body", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, f)
	f.Parent = Stage.layer("screen")
	root = f
	built = module.build(body, args or {}, Router.nav)
	if enter then
		body.Position = UDim2.fromOffset(-26, 0)
		Kit.tween(body, 0.24, { Position = UDim2.fromOffset(0, 0) }, Enum.EasingStyle.Cubic)
	end
	Mood.blur(shade > 0)
	Kit.focus((built :: Built).focus)
end

function Router.show(name: string, with: any?)
	drop()
	Router.name = name
	args = with
	draw(true)
	State.fire("Screen", name)
end

function Router.close()
	if Router.name then
		drop()
		Router.name = nil
		Mood.blur(false)
		Kit.focus(nil)
		State.fire("Screen", nil)
	end
end

function Router.redraw()
	if Router.name then
		drop()
		draw(false)
	end
end

function Router.back()
	if built and built.back then
		Audio.play("back")
		built.back()
	end
end

function Router.init()
	State.on("Resize", Router.redraw)
	State.on("Device", function()
		if built then
			Kit.focus(built.focus)
		end
	end)
	State.on("Profile", function()
		if built and built.update then
			built.update()
		end
	end)
	UserInputService.InputBegan:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Backspace then
			if not UserInputService:GetFocusedTextBox() then
				Router.back()
			end
		end
	end)
end

-- Shared page furniture: a back button and a title.
function Router.header(body: Frame, title: string, back: () -> ()): (number, number)
	local compact = Stage.compact
	local x = if compact then 34 else 56
	local y = if compact then 10 else 64
	local h = if compact then 42 else 50
	local left = if compact then math.max(x, 190) else x -- clear of the Roblox buttons
	Kit.button(body, left, y, if compact then 92 else 110, h, { text = "Back", on = back, sound = "back", size = if compact then 20 else 23 })
	Kit.text(body, title, left + (if compact then 110 else 134), y, 560, if compact then 32 else 46, { props = { Size = UDim2.fromOffset(560, h + 2) } })
	return x, y + h + (if compact then 14 else 28)
end

-- Bolts balance, top right.
function Router.purse(body: Frame): (number) -> ()
	local compact = Stage.compact
	local h = if compact then 40 else 48
	local w = if compact then 132 else 158
	local plate = Kit.box(body, 0, 0, w, h, Kit.Asphalt, 10, { Position = UDim2.new(1, -(w + (if compact then 34 else 56)), 0, if compact then 11 else 65) })
	Kit.nut(plate, h * 0.52, h / 2, h * 0.56)
	local label = Kit.text(plate, "", 0, 0, 0, if compact then 24 else 28, { align = Kit.R, props = { Size = UDim2.new(1, -14, 1, 0) } })
	return function(n: number)
		label.Text = require(game:GetService("ReplicatedStorage").Shared.Rules).commas(n)
	end
end

return Router
