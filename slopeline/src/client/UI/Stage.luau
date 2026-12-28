--!strict
-- The surface everything is drawn on. Layouts are written once in design
-- pixels; the stage picks a scale (and a compact layout for phones) to fit.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")

local State = require(script.Parent.Parent.State)

local Stage = {}
Stage.scale = 1
Stage.size = Vector2.new(1280, 720)
Stage.compact = false
Stage.top = 60 -- design pixels kept clear for Roblox's own top bar

local gui: ScreenGui
local curtainGui: ScreenGui
local layers: { [string]: Frame } = {}
local scales: { UIScale } = {}

local function measure()
	local view = gui.AbsoluteSize
	if view.X < 10 or view.Y < 10 then
		return
	end
	local fit = math.min(view.X / 1280, view.Y / 720)
	local compact = fit < 0.72
	if compact then
		fit = math.min(view.X / 860, view.Y / 430)
	end
	fit = math.clamp(fit, 0.5, 2.6)
	local changed = compact ~= Stage.compact or math.abs(fit - Stage.scale) > 0.002 or math.abs(view.X / fit - Stage.size.X) > 1
	Stage.scale, Stage.compact = fit, compact
	Stage.size = Vector2.new(view.X / fit, view.Y / fit)
	Stage.top = 58 / fit
	for _, s in scales do
		s.Scale = fit
	end
	for _, layer in layers do
		layer.Size = UDim2.fromScale(1 / fit, 1 / fit)
	end
	if changed then
		State.fire("Resize")
	end
end

function Stage.layer(name: string): Frame
	return layers[name]
end

function Stage.curtain(): ScreenGui
	return curtainGui
end

function Stage.init()
	local home = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui = Instance.new("ScreenGui")
	gui.Name = "Slopeline"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 10
	gui.Parent = home

	curtainGui = Instance.new("ScreenGui")
	curtainGui.Name = "Curtain"
	curtainGui.ResetOnSpawn = false
	curtainGui.IgnoreGuiInset = true
	curtainGui.ScreenInsets = Enum.ScreenInsets.None
	curtainGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	curtainGui.DisplayOrder = 50
	curtainGui.Parent = home

	for k, name in { "touch", "hud", "screen", "over" } do
		local f = Instance.new("Frame")
		f.Name = name
		f.BackgroundTransparency = 1
		f.Size = UDim2.fromScale(1, 1)
		f.ZIndex = k
		f.Parent = gui
		local s = Instance.new("UIScale")
		s.Parent = f
		table.insert(scales, s)
		layers[name] = f
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(measure)
	measure()
	GuiService.AutoSelectGuiEnabled = false
end

return Stage
