--!nonstrict
-- Shows one full screen at a time. Screens are rebuilt from state when the
-- window changes shape, so each one only has to know how to draw itself.

local UserInputService = game:GetService("UserInputService")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Mood = require(Folder.Parent.Mood)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local Rules = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Rules"))

local Router = {}
Router.name = nil :: string?
Router.nav = {} :: any
Router.beside = false -- whether the rider stands next to the page being drawn

type Built = { focus: GuiObject?, back: (() -> ())?, update: (() -> ())?, closed: (() -> ())? }

-- The module, how deep in the menus it sits (deeper pages come in from the right), and a
-- word for modules that draw more than one page.
local SCREENS: { [string]: any } = {
	Home = { Folder.Home, 0 },
	Play = { Folder.Play, 1 },
	Courses = { Folder.CourseSelect, 2 },
	Chart = { Folder.Chart, 3 },
	Character = { Folder.Locker, 1, "Rider" },
	Skateboard = { Folder.Locker, 1, "Board" },
	Shop = { Folder.Locker, 1, "Shop" },
	Times = { Folder.TimesBoard, 1 },
	Goals = { Folder.Goals, 1 },
	Settings = { Folder.Settings, 1 },
	Controls = { Folder.Controls, 2 },
	Results = { Folder.Results, 0 },
	Pause = { Folder.Pause, 0 },
}

local root: Frame? = nil
local built: Built? = nil
local args: any = nil
local depth = 0

local function drop()
	if built and built.closed then
		built.closed()
	end
	if root then
		root:Destroy()
	end
	root, built = nil, nil
end

local function draw(enter: number)
	local spec = SCREENS[Router.name :: string]
	local module = require(spec[1]) :: any
	local f = Kit.make("Frame", { Name = Router.name, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })
	local shade = module.shade or 0
	if type(shade) == "function" then
		shade = shade(args or {})
	end
	-- Narrow pages leave the rider in view beside them in the menu.
	Router.beside = module.beside ~= nil and State.scene == "menu" and Stage.size.X >= 1220
	if Router.beside then
		shade = 0
	end
	if State.scene == "results" then
		shade = math.max(shade, if Router.name == "Results" then 0 else 0.86) -- no rider behind these here
	end
	if shade > 0 then
		local scrim = Kit.make("Frame", { Name = "Scrim", Size = UDim2.fromScale(1.2, 1.2), Position = UDim2.fromScale(-0.1, -0.1), BackgroundColor3 = Kit.Asphalt, BackgroundTransparency = 1 - shade, ZIndex = -1, Active = true }, f)
		if enter ~= 0 then
			scrim.BackgroundTransparency = 1 - shade * 0.5
			Kit.tween(scrim, 0.2, { BackgroundTransparency = 1 - shade })
		end
	end
	local body = Kit.make("Frame", { Name = "Body", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, f)
	f.Parent = Stage.layer("screen")
	root = f
	built = module.build(body, args or {}, Router.nav, spec[3])
	if enter ~= 0 then
		body.Position = UDim2.fromOffset(enter * 44, 0)
		Kit.tween(body, 0.26, { Position = UDim2.fromOffset(0, 0) }, Enum.EasingStyle.Cubic)
	end
	Mood.blur(shade > 0)
	Kit.focus((built :: Built).focus)
end

function Router.show(name: string, with: any?)
	local from = if Router.name then depth else -1
	drop()
	Router.name = name
	args = with
	depth = SCREENS[name][2]
	draw(if depth >= from then 1 else -1)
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
		draw(0)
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

-- Shared page furniture: a way back and a title. Returns where the page itself starts.
function Router.header(body: Frame, title: string, back: () -> (), smaller: number?): (number, number)
	local compact = Stage.compact
	local x = if compact then 34 else 56
	local y = if compact then 10 else 60
	local h = if compact then 44 else 52
	local left = if compact then math.max(x, 180) else x -- clear of the Roblox buttons
	Kit.button(body, left, y, h, h, { name = "Back", icon = "back", iconSize = h * 0.46, on = back, sound = "back" })
	local size = if compact then 38 else smaller or 54
	Kit.text(body, title, left + h + (if compact then 14 else 18), y, 620, size, { font = Kit.Display, h = h })
	return x, y + h + (if compact then 12 else 24)
end

-- Bolts balance, top right unless told otherwise.
function Router.purse(body: Frame, right: number?): (number) -> ()
	local compact = Stage.compact
	local h = if compact then 44 else 52
	local w = if compact then 128 else 156
	local edge = right or (if compact then 34 else 56)
	local plate = Kit.panel(body, 0, 0, w, h, { Position = UDim2.new(1, -(w + edge), 0, if compact then 10 else 60), Name = "Purse" })
	Kit.nut(plate, h * 0.5, h / 2, h * 0.48)
	local label = Kit.text(plate, "", 0, 0, 0, if compact then 26 else 32, { align = Kit.R, props = { Size = UDim2.new(1, -14, 1, 0) } })
	local last: number? = nil
	return function(n: number)
		if last and n ~= last then
			Kit.countUp(label, last, n, 0.5, Rules.commas)
		else
			label.Text = Rules.commas(n)
		end
		last = n
	end
end

return Router
