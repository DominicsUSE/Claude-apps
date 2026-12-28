--!nonstrict
-- First thing on screen. Shows the phase the game is really in; there is no
-- percentage, because Roblox does not give an honest one.

local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local me = Players.LocalPlayer
local home = me:WaitForChild("PlayerGui")

local ASPHALT, CHALK = Color3.fromRGB(23, 25, 28), Color3.fromRGB(243, 241, 234)
local HI, GRIT, LINE = Color3.fromRGB(214, 242, 30), Color3.fromRGB(166, 175, 186), Color3.fromRGB(49, 55, 63)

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

local title = Instance.new("TextLabel")
title.BackgroundTransparency = 1
title.AnchorPoint = Vector2.new(0, 1)
title.Position = UDim2.fromScale(0.08, 0.3)
title.Size = UDim2.fromScale(0.6, 0.16)
title.Font = Enum.Font.Highway
title.Text = "Slopeline"
title.TextScaled = true
title.TextXAlignment = Enum.TextXAlignment.Left
title.TextColor3 = CHALK
title.Parent = back

local status = Instance.new("TextLabel")
status.BackgroundTransparency = 1
status.Position = UDim2.fromScale(0.082, 0.31)
status.Size = UDim2.fromScale(0.7, 0.045)
status.Font = Enum.Font.BuilderSansMedium
status.Text = "Connecting"
status.TextScaled = true
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextColor3 = GRIT
status.Parent = back

-- A hillside of bars, lit from the top as each phase completes.
local bars: { Frame } = {}
local COUNT = 44
for k = 1, COUNT do
	local x = (k - 1) / (COUNT - 1)
	local h = 0.56 * (1 - x) ^ 1.25 + 0.05 + 0.02 * math.sin(k * 0.9) * (1 - x)
	local b = Instance.new("Frame")
	b.AnchorPoint = Vector2.new(0, 1)
	b.Position = UDim2.fromScale((k - 1) / COUNT, 1)
	b.Size = UDim2.fromScale(0.78 / COUNT, h)
	b.BackgroundColor3 = LINE
	b.BorderSizePixel = 0
	b.ZIndex = 0
	b.Parent = back
	bars[k] = b
end
gui.Parent = home
ReplicatedFirst:RemoveDefaultLoadingScreen()

local PHASES = 4
local function reach(phase: number, text: string)
	status.Text = text
	for k = 1, math.floor(COUNT * phase / PHASES) do
		TweenService:Create(bars[k], TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, (k % 12) * 0.02), { BackgroundColor3 = HI }):Play()
	end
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
		status.TextColor3 = Color3.fromRGB(255, 107, 74)
		return
	end
	if os.clock() > slow then
		status.Text = "Still fetching your save. Roblox is answering slowly."
	end
	task.wait(0.1)
end
reach(4, "Ready")
task.wait(0.35)
for _, item in back:GetDescendants() do
	if item:IsA("TextLabel") then
		TweenService:Create(item, TweenInfo.new(0.25), { TextTransparency = 1 }):Play()
	else
		TweenService:Create(item, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
	end
end
TweenService:Create(back, TweenInfo.new(0.45), { BackgroundTransparency = 1 }):Play()
task.wait(0.5)
gui:Destroy()
