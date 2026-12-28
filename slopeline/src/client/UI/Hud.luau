--!nonstrict
-- The race display. Speed, clock, place, and how much mountain is left.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Folder = script.Parent
local Shared = ReplicatedStorage.Shared
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Ride = require(Folder.Parent.Ride)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local Config = require(Shared.Config)
local Courses = require(Shared.Courses)
local Net = require(Shared.Net)
local Rules = require(Shared.Rules)
local Track = require(Shared.Track)
local Tricks = require(Shared.Tricks)

local Hud = {}

local root: Frame? = nil
local parts: any = {}
local standings: { [string]: number } = {}
local score, bolts, ended = 0, 0, nil :: number?
local closing: number? = nil
local beat = -1

local GLASS = 0.14

local function scaled(parent: Instance, anchor: Vector2, position: UDim2, w: number, h: number): Frame
	-- Each cluster grows from its own corner when the player changes HUD size.
	local f = Kit.make("Frame", { BackgroundTransparency = 1, AnchorPoint = anchor, Position = position, Size = UDim2.fromOffset(w, h) }, parent)
	Kit.make("UIScale", { Scale = State.setting("hudScale") or 1 }, f)
	return f
end

local function build()
	if root then
		root:Destroy()
	end
	local run = State.run
	if not run then
		return
	end
	local compact = Stage.compact
	local touch = State.device == "touch"
	local course = Courses.get(run.course)
	local color = Kit.Course[run.course]
	local f = Kit.make("Frame", { Name = "Hud", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, Stage.layer("hud"))
	root = f
	parts = { course = course }

	-- Descent, top centre
	local dw, dh = if compact then 300 else 460, if compact then 30 else 44
	local descent = scaled(f, Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, if compact then 8 else 18), dw + 28, dh + (if compact then 26 else 34))
	Kit.box(descent, 0, 0, dw + 28, dh + (if compact then 26 else 34), Kit.Asphalt, 12, { BackgroundTransparency = GLASS })
	local bx, by = 14, if compact then 16 else 22
	local columns = if compact then 40 else 58
	parts.bars = Kit.profile(descent, bx, by, dw, dh, Track.profile(course, columns), Kit.Line, 0.14)
	parts.gates = {}
	for k, s in course.checkpoints do
		local u = (s - course.startS) / (course.finishS - course.startS)
		local n = math.clamp(math.floor(u * columns) + 1, 1, columns)
		parts.gates[n] = k
		parts.bars[n].BackgroundColor3 = Kit.Grit
	end
	parts.barTop = function(u: number): number
		local n = math.clamp(math.floor(u * columns) + 1, 1, columns)
		return by + parts.bars[n].Position.Y.Offset
	end
	parts.dots = {}
	parts.dotAt = function(id: number, me: boolean): Frame
		local d = parts.dots[id]
		if not d then
			local size = if me then 13 else 9
			d = Kit.box(descent, 0, 0, size, size, if me then Kit.Hi else Kit.Chalk, 20, { AnchorPoint = Vector2.new(0.5, 1), ZIndex = if me then 5 else 4 })
			if me then
				Kit.stroke(d, Kit.Asphalt, 2)
			end
			parts.dots[id] = d
		end
		return d
	end
	parts.dw, parts.bx, parts.lit = dw, bx, 0
	parts.color = color

	-- Place and clock, top left under the Roblox buttons
	local race = run.mode == "Race" and #run.riders > 1
	local ls = if compact then 0.68 else 1
	local lw, lh = 236 * ls, (if race then 158 else 92) * ls
	local left = scaled(f, Vector2.new(0, 0), UDim2.fromOffset(if compact then 34 else 32, Stage.top + 10), lw, lh)
	if run.mode ~= "Free" then
		Kit.box(left, 0, 0, lw, lh, Kit.Asphalt, 12, { BackgroundTransparency = GLASS })
		local cy = 8 * ls
		if race then
			parts.place = Kit.text(left, "1", 18 * ls, 4 * ls, 70 * ls, 84 * ls, {})
			parts.suffix = Kit.text(left, "st", (26 + Kit.width("1", 84)) * ls, 14 * ls, 60 * ls, 32 * ls, {})
			parts.field = Kit.text(left, `of {#run.riders}`, (26 + Kit.width("1", 84)) * ls, 50 * ls, 100 * ls, 25 * ls, { color = Kit.Grit })
			cy = 90 * ls
		end
		parts.clock = Kit.digits(left, 18 * ls, cy, 8, 48 * ls)
		parts.clock("0:00.00")
		if not race then
			Kit.text(left, if run.best then `Best {Rules.time(run.best)}` else "No best time yet", 19 * ls, 60 * ls, 200 * ls, if compact then 14 else 19, { font = Kit.Strong, color = Kit.Grit })
		end
	end
	parts.split = Kit.box(f, if compact then 34 else 32, Stage.top + 18 + lh * (State.setting("hudScale") or 1), 190 * (if compact then 0.8 else 1), if compact then 32 else 42, Kit.Hi, 8, { Visible = false })
	parts.splitText = Kit.text(parts.split, "", 0, 0, 0, if compact then 21 else 28, { align = Kit.C, color = Kit.Asphalt, props = { Size = UDim2.fromScale(1, 1) } })

	-- Speed. Bottom right, or tucked under the pause button when thumbs are there.
	local ss = if compact then 0.62 else 1
	local sw, sh = 286 * ss, 156 * ss
	local speed = if touch
		then scaled(f, Vector2.new(1, 0), UDim2.new(1, if compact then -34 else -32, 0, if compact then 62 else 82), sw, sh)
		else scaled(f, Vector2.new(1, 1), UDim2.new(1, -32, 1, -28), sw, sh)
	Kit.box(speed, 0, 0, sw, sh, Kit.Asphalt, 14, { BackgroundTransparency = GLASS })
	parts.speed = Kit.digits(speed, 16 * ss, 42 * ss, 3, 100 * ss, nil, "right")
	parts.unit = Kit.text(speed, if State.setting("mph") then "mph" else "km/h", 200 * ss, 104 * ss, 76 * ss, if compact then 17 else 26, { color = Kit.Grit })
	parts.pips = {}
	for k = 1, 22 do
		local h = (8 + k * 1.15) * ss
		parts.pips[k] = Kit.box(speed, (16 + (k - 1) * 11.6) * ss, (44 * ss) - h, 8.4 * ss, h, Kit.Kerb, 1)
	end
	parts.boost = Kit.text(speed, "", 200 * ss, 66 * ss, 80 * ss, if compact then 15 else 22, { color = Kit.Glacier })

	-- Bolts and style, bottom left
	local cs = if compact then 0.72 else 1
	local counts = if touch
		then scaled(f, Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, if compact then 72 else 104), 250 * cs, 46 * cs)
		else scaled(f, Vector2.new(0, 1), UDim2.new(0, 32, 1, -28), 250 * cs, 46 * cs)
	Kit.box(counts, 0, 0, 250 * cs, 46 * cs, Kit.Asphalt, 10, { BackgroundTransparency = GLASS })
	Kit.nut(counts, 24 * cs, 23 * cs, 24 * cs)
	parts.bolts = Kit.text(counts, tostring(bolts), 44 * cs, 0, 60 * cs, 26 * cs, { h = 46 * cs })
	parts.score = Kit.text(counts, `{Rules.commas(score)} style`, 100 * cs, 0, 136 * cs, 24 * cs, { h = 46 * cs, align = Kit.R, color = Kit.Grit })

	-- Pause
	local ps = if compact then 44 else 50
	local pause = Kit.button(f, 0, 0, ps, ps, {
		name = "Pause",
		text = "",
		on = function()
			State.fire("Pause")
		end,
	})
	pause.hit.Position = UDim2.new(1, -(ps + (if compact then 34 else 32)), 0, if compact then 10 else 18)
	for _, s in { -1, 1 } do
		Kit.box(pause.plate, 0, 0, 6, ps * 0.4, Kit.Chalk, 1, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, s * 6, 0.5, 0) })
	end

	-- Centre messages
	parts.centre = Kit.make("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, if touch then 0.7 else 0.84), Size = UDim2.fromOffset(620, 110) }, f)
	parts.closing = Kit.text(f, "", 0, 0, 0, if compact then 18 else 24, { align = Kit.C, color = Kit.Coral, props = { Size = UDim2.new(1, 0, 0, 30), Position = UDim2.fromOffset(0, if compact then 104 else 158) } })
	parts.numberSize = if compact then 170 else 250
	beat = -1
end

local message = 0
-- Big line with an optional smaller one under it. Newest wins.
function Hud.say(big: string, small: string?, color: Color3?, seconds: number?)
	if not root then
		return
	end
	message += 1
	local mine = message
	local c = parts.centre
	c:ClearAllChildren()
	local size = if Stage.compact then 38 else 56
	local shadow = Kit.text(c, big, 3, 3, 620, size, { align = Kit.C, color = Kit.Asphalt })
	local t = Kit.text(c, big, 0, 0, 620, size, { align = Kit.C, color = color or Kit.Chalk })
	for _, l in { t, shadow } do
		Kit.make("UIStroke", { Color = Kit.Asphalt, Thickness = 3 }, l)
	end
	if small then
		local s = Kit.text(c, small, 0, size * 1.15, 620, if Stage.compact then 20 else 28, { align = Kit.C })
		Kit.make("UIStroke", { Color = Kit.Asphalt, Thickness = 2.5 }, s)
	end
	if not State.setting("reducedMotion") then
		local grow = Kit.make("UIScale", { Scale = 0.72 }, c)
		Kit.tween(grow, 0.22, { Scale = 1 }, Enum.EasingStyle.Back)
	end
	task.delay(seconds or 1.5, function()
		if message == mine and c.Parent then
			c:ClearAllChildren()
		end
	end)
end

local function countdown(number: string)
	if not root then
		return
	end
	local old = root:FindFirstChild("Beat")
	if old then
		old:Destroy()
	end
	local size = parts.numberSize
	local go = number == "Go"
	local holder = Kit.make("Frame", { Name = "Beat", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.42), Size = UDim2.fromOffset(size, size) }, root)
	Kit.diamond(holder, size / 2, size / 2, size, if go then Kit.Hi else Kit.Chalk)
	Kit.text(holder, number, 0, 0, size, size * (if go then 0.36 else 0.5), { align = Kit.C, color = Kit.Asphalt, h = size })
	local grow = Kit.make("UIScale", { Scale = if State.setting("reducedMotion") then 1 else 1.35 }, holder)
	Kit.tween(grow, 0.2, { Scale = 1 }, Enum.EasingStyle.Quad)
	Audio.play(if go then "go" else "count")
	task.delay(if go then 0.7 else 0.95, function()
		holder:Destroy()
	end)
end

local splitToken = 0
local function gate(e: any)
	if not root then
		return
	end
	Audio.play("gate")
	local best = State.run and State.run.bestSplits and State.run.bestSplits[e.index]
	splitToken += 1
	local mine = splitToken
	local good = true
	local text = Rules.time(e.ms)
	if best then
		good = e.ms <= best
		text = Rules.delta(e.ms - best)
	end
	parts.split.BackgroundColor3 = if good then Kit.Hi else Kit.Coral
	parts.splitText.Text = text
	parts.split.Visible = State.run.mode ~= "Free"
	task.delay(2.6, function()
		if splitToken == mine and parts.split and parts.split.Parent then
			parts.split.Visible = false
		end
	end)
end

local function speedLine(st: any)
	local v = st.vel.Magnitude * Config.StudsToKmh
	local shown = if State.setting("mph") then v * Config.KmhToMph else v
	parts.speed(tostring(math.floor(shown + 0.5)))
	local on = math.floor(st.vel.Magnitude / Config.Ride.MaxSpeed * 22 + 0.5)
	if on ~= parts.on or (st.boost > 0) ~= parts.boosting then
		parts.on, parts.boosting = on, st.boost > 0
		for k, pip in parts.pips do
			pip.BackgroundColor3 = if k > on then Kit.Kerb elseif parts.boosting then Kit.Glacier elseif k > 19 then Kit.Coral else Kit.Hi
		end
		parts.boost.Text = if parts.boosting then "Boost" else ""
	end
end

local function step()
	local run, st = State.run, Ride.st
	if not root or not run or not Ride.active or not st then
		return
	end
	local clock = workspace:GetServerTimeNow()
	if Ride.phase == "grid" then
		local left = math.ceil(run.startAt - clock)
		if left ~= beat then
			beat = left
			if left >= 1 and left <= 3 then
				countdown(tostring(left))
			end
		end
	end
	speedLine(st)
	local ms = ended or math.max((clock - run.startAt) * 1000, 0)
	if parts.clock then
		parts.clock(Rules.time(ms))
	end

	local course = parts.course
	local span = course.finishS - course.startS
	local mine = math.clamp((st.s - course.startS) / span, 0, 1)
	local lit = math.floor(mine * #parts.bars)
	if lit ~= parts.lit then
		for k = math.min(lit, parts.lit) + 1, math.max(lit, parts.lit) do
			parts.bars[k].BackgroundColor3 = if k <= lit then parts.color elseif parts.gates[k] then Kit.Grit else Kit.Line
		end
		parts.lit = lit
	end
	local me = Players.LocalPlayer.UserId
	local place = 1
	for id, s in standings do
		local other = tonumber(id) :: number
		if other ~= me then
			local u = if s > 1e5 then 1 else math.clamp((s - course.startS) / span, 0, 1)
			parts.dotAt(other, false).Position = UDim2.fromOffset(parts.bx + parts.dw * u, parts.barTop(u) - 1)
			if s > (standings[tostring(me)] or st.s) then
				place += 1
			end
		end
	end
	for id, dot in parts.dots do
		if id ~= me and not standings[tostring(id)] then
			dot:Destroy()
			parts.dots[id] = nil
		end
	end
	parts.dotAt(me, true).Position = UDim2.fromOffset(parts.bx + parts.dw * mine, parts.barTop(mine) - 1)
	if parts.place and place ~= parts.shownPlace and not ended then
		parts.shownPlace = place
		parts.place.Text = tostring(place)
		parts.suffix.Text = Rules.ordinal(place):gsub("%d", "")
		local ls = if Stage.compact then 0.68 else 1
		local wide = 26 + Kit.width(tostring(place), 84)
		parts.suffix.Position = UDim2.fromOffset(wide * ls, 14 * ls)
		parts.field.Position = UDim2.fromOffset(wide * ls, 50 * ls)
	end
	if closing then
		local left = math.max(math.ceil(closing - clock), 0)
		parts.closing.Text = `Race closes in {left} s`
	end
end

function Hud.open()
	score, bolts, ended, closing = 0, 0, nil, nil
	table.clear(standings)
	build()
end

function Hud.close()
	if root then
		root:Destroy()
		root = nil
	end
	parts = {}
end

function Hud.freeze(ms: number)
	ended = ms
	if parts.closing then
		closing = nil
		parts.closing.Text = ""
	end
end

function Hud.init()
	RunService.PreRender:Connect(step)
	State.on("Resize", function()
		if root then
			build()
		end
	end)
	State.on("Device", function()
		if root then
			build()
		end
	end)
	State.on("Setting", function(name)
		if root and (name == "hudScale" or name == "mph") then
			build()
		end
	end)
	State.on("Screen", function(name)
		if root then
			root.Visible = name == nil
		end
	end)
	State.on("Field", function(n)
		if parts.field then
			parts.field.Text = `of {n}`
		end
	end)
	State.on("Go", function()
		countdown("Go")
	end)
	State.on("Checkpoint", gate)
	State.on("Closing", function(e)
		if not ended then
			closing = e.at
		end
	end)
	State.on("Bolts", function(n)
		bolts = n
		if parts.bolts then
			parts.bolts.Text = tostring(n)
		end
	end)
	State.on("TrickScore", function(ids, points, total, clean)
		score = total
		if parts.score then
			parts.score.Text = `{Rules.commas(total)} style`
		end
		local names = {}
		for _, id in ids do
			table.insert(names, Tricks.List[id].name)
		end
		Audio.play("score")
		Hud.say(table.concat(names, " + "), if clean then `{points} points, clean landing` else `{points} points, sketchy landing`, if clean then Kit.Hi else Kit.Chalk)
	end)
	State.on("Shortcut", function(e)
		Hud.say(e.name, "Shortcut taken", Kit.Glacier)
	end)
	State.on("Ride", function(kind, e)
		if kind == "bail" then
			Hud.say(e.reason, "Back on the board in a moment", Kit.Coral, 1.4)
		end
	end)
	Net.Standings.OnClientEvent:Connect(function(at)
		standings = at
	end)
end

return Hud
