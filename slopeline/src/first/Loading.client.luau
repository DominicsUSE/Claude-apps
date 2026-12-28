--!nonstrict
-- First thing on screen: the name, and the line of a descent that fills as each phase of
-- loading is really done. There is no percentage, because Roblox does not give an honest one.

local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local me = Players.LocalPlayer
local home = me:WaitForChild("PlayerGui")

local ASPHALT, CHALK = Color3.fromRGB(20, 22, 24), Color3.fromRGB(243, 244, 240)
local HI, GRIT, LINE = Color3.fromRGB(200, 245, 40), Color3.fromRGB(168, 175, 182), Color3.fromRGB(47, 51, 56)

local gui = Instance.new("ScreenGui")
gui.Name = "Loading"
gui.IgnoreGuiInset = true
gui.ScreenInsets = Enum.ScreenInsets.None
gui.DisplayOrder = 100
gui.ResetOnSpawn = false

local back = Instance.new("Frame")
back.Size = UDim2.fromScale(1, 1)
back.BackgroundColor3 = ASPHALT
back.BorderSizePixel = 0
back.Parent = gui

-- Everything is laid out for 1280 by 720 and scaled to fit.
local page = Instance.new("Frame")
page.AnchorPoint = Vector2.new(0.5, 0.5)
page.Position = UDim2.fromScale(0.5, 0.5)
page.Size = UDim2.fromOffset(1280, 720)
page.BackgroundTransparency = 1
page.Parent = back
local fit = Instance.new("UIScale")
fit.Parent = page
local function measure()
	local view = gui.AbsoluteSize
	fit.Scale = math.max(math.min(view.X / 1280, view.Y / 720), 0.3)
end

local function label(text: string, y: number, size: number, color: Color3): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Position = UDim2.fromOffset(110, y)
	t.Size = UDim2.fromOffset(1060, size * 1.2)
	t.Text = text
	t.TextSize = size
	t.TextXAlignment = Enum.TextXAlignment.Left
	t.TextColor3 = color
	t.Parent = page
	return t
end
label("SLOPELINE", 176, 100, CHALK).FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Heavy)
local status = label("Connecting", 566, 26, GRIT)
status.Font = Enum.Font.BuilderSansMedium

-- A hillside, start on the left. Each leg is one phase.
local POINTS = { { 0, 0 }, { 90, 8 }, { 178, 44 }, { 250, 52 }, { 330, 98 }, { 420, 104 }, { 520, 150 }, { 610, 156 }, { 690, 196 }, { 800, 208 }, { 900, 226 }, { 1060, 230 } }
local legs: { { rail: Frame, fill: Frame, long: number } } = {}
for k = 2, #POINTS do
	local a = Vector2.new(110 + POINTS[k - 1][1], 316 + POINTS[k - 1][2])
	local b = Vector2.new(110 + POINTS[k][1], 316 + POINTS[k][2])
	local d = b - a
	local function bar(color: Color3, z: number): Frame
		local f = Instance.new("Frame")
		f.BackgroundColor3 = color
		f.BorderSizePixel = 0
		f.ZIndex = z
		local round = Instance.new("UICorner")
		round.CornerRadius = UDim.new(1, 0)
		round.Parent = f
		return f
	end
	local rail = bar(LINE, 1)
	rail.AnchorPoint = Vector2.new(0.5, 0.5)
	rail.Position = UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2)
	rail.Size = UDim2.fromOffset(d.Magnitude + 8, 8)
	rail.Rotation = math.deg(math.atan2(d.Y, d.X))
	rail.Parent = page
	local fill = bar(HI, 2)
	fill.Size = UDim2.fromScale(0, 1)
	fill.Parent = rail
	legs[k - 1] = { rail = rail, fill = fill, long = d.Magnitude }
end
gui.Parent = home
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(measure)
measure()
ReplicatedFirst:RemoveDefaultLoadingScreen()

local PHASES = 4
local filled = 0
local function reach(phase: number, text: string)
	status.Text = text
	local upTo = math.floor(#legs * phase / PHASES + 0.5)
	local wait = 0
	for k = filled + 1, upTo do
		local seconds = legs[k].long / 1500
		TweenService:Create(legs[k].fill, TweenInfo.new(seconds, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, wait), { Size = UDim2.fromScale(1, 1) }):Play()
		wait += seconds
	end
	filled = upTo
end

reach(1, "Loading the game")
if not game:IsLoaded() then
	game.Loaded:Wait()
end
reach(2, "Building the summit")
while ReplicatedStorage:GetAttribute("Boot") ~= "Ready" do
	task.wait(0.1)
end
reach(3, "Fetching your save")
local slow = os.clock() + 25
while not me:GetAttribute("SlopelineLoaded") do
	local problem = ReplicatedStorage:GetAttribute("BootError")
	if problem then
		status.Text = problem
		status.TextColor3 = Color3.fromRGB(255, 98, 72)
		return
	end
	if os.clock() > slow then
		status.Text = "Still fetching your save. Roblox is answering slowly."
	end
	task.wait(0.1)
end
reach(4, "Ready")
task.wait(0.5)
-- Leaves the way every place change in the game does: sideways.
TweenService:Create(back, TweenInfo.new(0.4, Enum.EasingStyle.Cubic, Enum.EasingDirection.In), { Position = UDim2.fromScale(1.02, 0) }):Play()
task.wait(0.45)
gui:Destroy()
