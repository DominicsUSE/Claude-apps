--!nonstrict
-- The caption over the start: which course, in what weather, and who is on the grid. In a race
-- the camera walks the row and this lights up whoever it is passing.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

local Folder = script.Parent
local Shared = ReplicatedStorage.Shared
local State = require(Folder.Parent.State)
local CameraRig = require(Folder.Parent.CameraRig)
local Ride = require(Folder.Parent.Ride)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local Courses = require(Shared.Courses)
local Rules = require(Shared.Rules)
local Weather = require(Shared.Weather)

local Intro = {}

local root: Frame? = nil
local cells: { [number]: any } = {}
local lit: number? = nil
local LEAVE = 3.9 -- seconds before the start when the caption makes way for the race display

local MODE = { Race = "Race", Time = "Time trial", Free = "Free ride" }

local function hide(quick: boolean?)
	local f = root
	root = nil
	cells, lit = {}, nil
	if not f then
		return
	end
	if quick then
		f:Destroy()
		return
	end
	Kit.tween(f, 0.28, { Position = UDim2.fromOffset(-Stage.size.X * 0.4, 0) }, Enum.EasingStyle.Cubic, Enum.EasingDirection.In)
	task.delay(0.3, f.Destroy, f)
end

local function skyName(id: string?): string?
	for _, kind in Weather.Kinds or {} do
		if kind.id == id and id ~= "Live" then
			return kind.name
		end
	end
	return nil
end

local function build(quick: boolean?)
	hide(true)
	local run = State.run
	if not run or Ride.phase ~= "grid" or run.startAt - workspace:GetServerTimeNow() < LEAVE + 0.4 then
		return
	end
	local compact = Stage.compact
	local size = Stage.size
	local f = Kit.make("Frame", { Name = "Intro", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, Stage.layer("hud"))
	root = f
	local def, course = Courses.ById[run.course], Courses.get(run.course)
	local race = run.mode == "Race" and #run.riders > 1
	local x = if compact then 34 else 56
	local strip = if race then (if compact then 48 else 66) else 0
	local bottom = if compact then 16 else 44
	local h = if compact then 86 else 124
	local y = size.Y - bottom - h - (if race then strip + 8 else 0)
	local name = def.name
	local ns = if compact then 46 else 72
	local w = math.max(Kit.width(name, ns, Kit.Display) + 56, if compact then 380 else 560)
	local plate = Kit.panel(f, x, y, w, h, { ClipsDescendants = true })
	Kit.box(plate, 0, 0, 7, h, Kit.Hi)
	Kit.text(plate, name, 26, if compact then 2 else 4, w - 40, ns, { font = Kit.Display })
	local facts = { MODE[run.mode], if race then `{#run.riders} riders` else nil, string.format("%.1f km", (course.finishS - course.startS) / 1000), `{Rules.commas(course.top - course.bottom)} m down` }
	local line = {}
	for n = 1, 4 do
		if facts[n] then
			table.insert(line, facts[n])
		end
	end
	local sky = skyName(run.weather)
	if sky then
		table.insert(line, sky)
	end
	Kit.text(plate, table.concat(line, "   "), 28, if compact then 56 else 84, w - 40, if compact then 17 else 23, { font = Kit.Strong, color = Kit.Grit })
	if race then
		-- The row as it stands, left to right
		local row = table.clone(run.riders)
		table.sort(row, function(a, b)
			return (a.lat or 0) < (b.lat or 0)
		end)
		local gap = 6
		local cw = math.min(if compact then 150 else 196, (size.X - x * 2 - gap * (#row - 1)) / #row)
		for n, r in row do
			local cell = Kit.box(f, x + (n - 1) * (cw + gap), size.Y - bottom - strip, cw, strip, Kit.Asphalt, Kit.Round, { BackgroundTransparency = 0.08, ClipsDescendants = true })
			local a = strip - 12
			Kit.avatar(cell, 6, 6, a, r.id, r.name)
			local mine = r.id == Players.LocalPlayer.UserId
			local tw = cw - a - 18
			if tw > 40 then
				Kit.text(cell, if mine then "You" else r.name, a + 14, if compact then 5 else 8, tw, if compact then 18 else 23, { color = if mine then Kit.Hi else Kit.Chalk })
				Kit.text(cell, `Grid {n}`, a + 14, if compact then 25 else 36, tw, if compact then 13 else 16, { font = Kit.Body, color = Kit.Grit })
			end
			cells[r.id] = { cell = cell, bar = Kit.box(cell, 0, strip - 4, 0, 4, Kit.Hi, 0, { ZIndex = 3 }), w = cw }
			if not quick and not State.setting("reducedMotion") then
				local home = cell.Position
				cell.Position = home + UDim2.fromOffset(0, strip + 60)
				task.delay(0.12 + n * 0.05, function()
					if cell.Parent then
						Kit.tween(cell, 0.3, { Position = home }, Enum.EasingStyle.Cubic)
					end
				end)
			end
		end
	end
	if not quick then
		plate.Size = UDim2.fromOffset(0, h)
		Kit.tween(plate, 0.4, { Size = UDim2.fromOffset(w, h) }, Enum.EasingStyle.Cubic)
	end
end

function Intro.open()
	build()
end

function Intro.init()
	State.on("Resize", function()
		if root then
			build(true)
		end
	end)
	State.on("Scene", function(scene)
		if scene ~= "ride" then
			hide(true)
		end
	end)
	RunService.Heartbeat:Connect(function()
		local run = State.run
		if not root then
			return
		end
		if not run or Ride.phase ~= "grid" or run.startAt - workspace:GetServerTimeNow() < LEAVE then
			hide()
			return
		end
		local near = CameraRig.near
		if near ~= lit then
			lit = near
			for id, c in cells do
				Kit.tween(c.bar, 0.15, { Size = UDim2.fromOffset(if id == near then c.w else 0, 4) })
				c.cell.BackgroundColor3 = if id == near then Kit.Kerb else Kit.Asphalt
			end
		end
	end)
end

return Intro
