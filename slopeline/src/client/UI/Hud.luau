--!nonstrict
-- The race display, laid out like the graphics of a live broadcast: place top left, clock and
-- course top centre, speed bottom right, what you just did low in the middle.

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
local Tricks = require(Shared.Tricks)

local Hud = {}

local root: Frame? = nil
local parts: any = {}
local standings: { [string]: number } = {}
local score, bolts, landed, ended = 0, 0, 0, nil :: number?
local closing: number? = nil
local beat = -1
local gates = 0
local shown = false

local CELL = 372 -- the progress bar

-- A cluster grows from its own corner when the player changes HUD size, and slides in from the
-- nearest edge when the race display arrives.
local function cluster(anchor: Vector2, position: UDim2, w: number, h: number, from: Vector2): (Frame, UIScale)
	local f = Kit.make("Frame", { BackgroundTransparency = 1, AnchorPoint = anchor, Position = position, Size = UDim2.fromOffset(w, h) }, root)
	local grow = Kit.make("UIScale", { Scale = State.setting("hudScale") or 1 }, f)
	table.insert(parts.clusters, { f, position, from })
	return f, grow
end

local function reveal(quick: boolean?)
	shown = true
	if not root then
		return
	end
	parts.stage.Visible = true
	for _, c in parts.clusters do
		c[1].Visible = true
		if not quick and not State.setting("reducedMotion") then
			c[1].Position = c[2] + UDim2.fromOffset(c[3].X, c[3].Y)
			Kit.tween(c[1], 0.45, { Position = c[2] }, Enum.EasingStyle.Cubic)
		end
	end
end

local function suffix(n: number): string
	return (Rules.ordinal(n):gsub("%d", "")):upper()
end

local function fieldText(n: number): string
	return if n == 1 then "of 1 rider" else `of {n} riders`
end

local function setPlace(place: number)
	local old = parts.shownPlace
	parts.shownPlace = place
	local k = parts.k
	local text = tostring(place)
	Kit.roll(parts.place, text, old == nil or place < old)
	parts.suffix.Text = suffix(place)
	parts.suffix.Position = UDim2.fromOffset(20 * k + Kit.width(text, 84 * k, Kit.Display) + 4 * k, 15 * k)
	parts.place.TextColor3 = if place == 1 then Kit.Hi else Kit.Chalk
	parts.suffix.TextColor3 = parts.place.TextColor3
	if old and old ~= place then
		-- The edge of the plate says which way it went.
		local gained = place < old
		parts.edge.BackgroundColor3 = if gained then Kit.Hi else Kit.Coral
		parts.edge.Size = UDim2.new(0, 10 * k, 1, 0)
		Kit.tween(parts.edge, 0.9, { Size = UDim2.new(0, 0, 1, 0) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		Audio.play("gate", if gained then 1.25 else 0.75, 0.5)
	end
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
	local edge = if compact then 34 else 32
	local f = Kit.make("Frame", { Name = "Hud", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, Stage.layer("hud"))
	root = f
	local k = if compact then 0.68 else 1
	parts = { course = course, clusters = {}, k = k, stage = f }
	local race = run.mode == "Race" and #run.riders > 1

	-- Place, or the time to beat. Under the Roblox buttons.
	if race then
		local w, h = 200 * k, 122 * k
		local c = cluster(Vector2.zero, UDim2.fromOffset(edge, Stage.top + 10), w, h, Vector2.new(-w - 60, 0))
		local plate = Kit.panel(c, 0, 0, w, h, { ClipsDescendants = true })
		parts.edge = Kit.box(plate, 0, 0, 0, 0, Kit.Hi)
		parts.place = Kit.text(plate, "", 20 * k, 0, 110 * k, 84 * k, { font = Kit.Display, h = 90 * k })
		parts.suffix = Kit.text(plate, "", 80 * k, 15 * k, 80 * k, 36 * k, { font = Kit.Display })
		parts.field = Kit.text(plate, fieldText(#run.riders), 20 * k, 88 * k, 170 * k, if compact then 16 else 20, { font = Kit.Strong, color = Kit.Grit })
		setPlace(run.slot or 1)
	elseif run.mode ~= "Free" then
		local w, h = 200 * k, 66 * k
		local c = cluster(Vector2.zero, UDim2.fromOffset(edge, Stage.top + 10), w, h, Vector2.new(-w - 60, 0))
		local plate = Kit.panel(c, 0, 0, w, h)
		Kit.text(plate, "Time to beat", 16 * k, 7 * k, w, if compact then 14 else 17, { font = Kit.Strong, color = Kit.Grit })
		Kit.text(plate, if run.best then Rules.time(run.best) else "No time yet", 16 * k, 27 * k, w, 30 * k, {})
	end

	-- Clock and course, top centre
	local ck = if compact then 0.72 else 1
	local free = run.mode == "Free"
	local cw, ch = (CELL + 48) * ck, (if free then 40 else 100) * ck
	local c = cluster(Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, if compact then 8 else 16), cw, ch, Vector2.new(0, -ch - 40))
	Kit.panel(c, 0, 0, cw, ch)
	if not free then
		local size = 60 * ck
		local cell = Kit.width("0", size, Kit.Display)
		parts.clock = Kit.digits(c, cw / 2 - cell * 4, 2 * ck, 8, size, nil, "centre")
		parts.clock("0:00.00")
	end
	local bx, by, bw = 24 * ck, ch - 24 * ck, CELL * ck
	Kit.box(c, bx, by, bw, 6 * ck, Kit.Line)
	parts.fill = Kit.box(c, bx, by, 0, 6 * ck, Kit.Hi, 0, { ZIndex = 2 })
	Kit.chequer(c, bx + bw - 8 * ck, by - 5 * ck, 4 * ck, 2, 4, 3)
	parts.gates = {}
	for n, s in course.checkpoints do
		if s < course.finishS - 1 then
			local u = (s - course.startS) / (course.finishS - course.startS)
			parts.gates[n] = Kit.box(c, bx + bw * u - 1.5 * ck, by - 5 * ck, 3 * ck, 16 * ck, if n <= gates then Kit.Hi else Kit.Grit, 0, { ZIndex = 3 })
		end
	end
	parts.dots = {}
	parts.dotAt = function(id: number, me: boolean): Frame
		local d = parts.dots[id]
		if not d then
			local size = (if me then 18 else 12) * ck
			d = Kit.box(c, 0, 0, size, size, if me then Kit.Hi else Kit.Chalk, 20, { AnchorPoint = Vector2.new(0.5, 0.5), ZIndex = if me then 6 else 5 })
			Kit.stroke(d, Kit.Asphalt, 2.5 * ck)
			parts.dots[id] = d
		end
		return d
	end
	parts.bar = { x = bx, y = by + 3 * ck, w = bw }

	-- How the last gate compared, under the clock
	local sw, sh = if compact then 108 else 150, if compact then 28 else 38
	parts.split = Kit.box(f, 0, 0, sw, sh, Kit.Hi, Kit.Round, { Visible = false, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, (if compact then 14 else 24) + ch * (State.setting("hudScale") or 1)) })
	parts.splitText = Kit.text(parts.split, "", 0, 0, 0, if compact then 20 else 27, { align = Kit.C, color = Kit.Asphalt, props = { Size = UDim2.fromScale(1, 1) } })
	local closeW = if compact then 210 else 270
	parts.closing = Kit.box(f, 0, 0, closeW, sh, Kit.Coral, Kit.Round, { Visible = false, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, (if compact then 18 else 30) + sh + ch * (State.setting("hudScale") or 1)) })
	parts.closingText = Kit.text(parts.closing, "", 0, 0, 0, if compact then 17 else 21, { align = Kit.C, color = Kit.Asphalt, props = { Size = UDim2.fromScale(1, 1) } })

	-- Speed. Bottom right, or under the pause button when thumbs are down there.
	local pk = if compact then 0.62 else 1
	local vw, vh = 264 * pk, 140 * pk
	local speed, grow
	if touch then
		speed, grow = cluster(Vector2.new(1, 0), UDim2.new(1, -edge, 0, if compact then 62 else 86), vw, vh, Vector2.new(vw + 60, 0))
	else
		speed, grow = cluster(Vector2.new(1, 1), UDim2.new(1, -edge, 1, -28), vw, vh, Vector2.new(vw + 60, 0))
	end
	parts.grow = grow
	Kit.panel(speed, 0, 0, vw, vh)
	local digit = 104 * pk
	parts.speed, parts.speedCells = Kit.digits(speed, 14 * pk, -2 * pk, 3, digit, nil, "right")
	local ux = 14 * pk + Kit.width("0", digit, Kit.Display) * 3 + 10 * pk
	parts.unit = Kit.text(speed, if State.setting("mph") then "mph" else "km/h", ux, 70 * pk, 70 * pk, if compact then 16 else 25, { color = Kit.Grit })
	parts.top = Kit.text(speed, "", ux, 24 * pk, 70 * pk, if compact then 14 else 19, { font = Kit.Strong, color = Kit.Grit })
	local rail = Kit.box(speed, 16 * pk, 116 * pk, vw - 32 * pk, 9 * pk, Kit.Line)
	parts.gauge = Kit.box(rail, 0, 0, 0, 9 * pk, Kit.Hi)
	parts.mark = Kit.box(rail, 0, -4 * pk, 3 * pk, 17 * pk, Kit.Chalk, 0, { Visible = false, ZIndex = 2 })
	parts.gaugeWide = vw - 32 * pk

	-- Bolts, tricks and what they scored
	local tk = if compact then 0.72 else 1
	local tw, th = 288 * tk, 64 * tk
	local counts
	if touch then
		-- Beside the place, clear of both thumbs.
		counts = cluster(Vector2.zero, UDim2.fromOffset(edge, Stage.top + (if race then 122 * k else 66 * k) * (State.setting("hudScale") or 1) + 18), tw, th, Vector2.new(-tw - 60, 0))
	else
		counts = cluster(Vector2.new(0, 1), UDim2.new(0, edge, 1, -28), tw, th, Vector2.new(-tw - 60, 0))
	end
	Kit.panel(counts, 0, 0, tw, th)
	local cells = { { "Bolts", 78 }, { "Tricks", 78 }, { "Trick points", 116 } }
	local cx = 16 * tk
	local values = {}
	for n, cell in cells do
		values[n] = Kit.text(counts, "0", cx, 4 * tk, cell[2] * tk, 32 * tk, {})
		Kit.text(counts, cell[1], cx, 38 * tk, cell[2] * tk, if compact then 13 else 16, { font = Kit.Body, color = Kit.Grit })
		cx += cell[2] * tk
	end
	parts.bolts, parts.tricks, parts.score = values[1], values[2], values[3]
	parts.bolts.Text, parts.tricks.Text, parts.score.Text = tostring(bolts), tostring(landed), Rules.commas(score)

	-- Pause
	local ps = if compact then 44 else 52
	local pause = cluster(Vector2.new(1, 0), UDim2.new(1, -edge, 0, if compact then 10 else 18), ps, ps, Vector2.new(0, -90))
	Kit.button(pause, 0, 0, ps, ps, {
		name = "Pause",
		icon = "pause",
		iconSize = ps * 0.56,
		on = function()
			State.fire("Pause")
		end,
	})

	-- On a phone messages go between the two thumbs, where they hide neither the rider nor the road.
	local spot = if touch and compact then UDim2.new(0.5, -46, 1, 42) else UDim2.new(0.5, 0, if touch then 0.83 else 0.86, 0)
	parts.centre = Kit.make("Frame", { Name = "Messages", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 1), Position = spot, Size = UDim2.fromOffset(620, 120) }, f)
	beat = -1
	if shown then
		reveal(true)
	else
		for _, c1 in parts.clusters do
			c1[1].Visible = false
		end
	end
end

local message = 0
-- What just happened: a plate low in the middle. `value` is the number it earned and `tag` a
-- short word that deserves its own block. The newest one wins.
function Hud.say(big: string, small: string?, color: Color3?, seconds: number?, value: string?, tag: string?)
	if not root then
		return
	end
	message += 1
	local mine = message
	local c = parts.centre
	c:ClearAllChildren()
	local compact = Stage.compact
	local size = if compact then 28 else 42
	local pad = if compact then 14 else 22
	local h = if compact then 42 else 62
	local bw = Kit.width(big, size, Kit.Display) + 4
	local vw = if value then Kit.width(value, size, Kit.Display) + size * 0.4 else 0
	local w = bw + vw + pad * 2
	local tw = if tag then Kit.width(tag, size * 0.8, Kit.Display) + pad * 1.4 else 0
	local plate = Kit.panel(c, 310 - (w + tw) / 2, 0, w + tw, h, { ClipsDescendants = true, Name = "Message" })
	local tone = color or Kit.Chalk
	Kit.box(plate, 0, h - 4, w + tw, 4, tone, 0, { ZIndex = 3 })
	Kit.text(plate, big, pad, 0, bw + 4, size, { font = Kit.Display, h = h - 4 })
	if value then
		Kit.text(plate, value, pad + bw + size * 0.4 - 4, 0, vw, size, { font = Kit.Display, color = Kit.Hi, h = h - 4 })
	end
	if tag then
		local block = Kit.box(plate, w, 0, tw, h, Kit.Hi, 0, { ZIndex = 4 })
		Kit.text(block, tag, 0, 0, tw, size * 0.8, { font = Kit.Display, color = Kit.Asphalt, align = Kit.C, h = h })
	end
	if small then
		local ss = if compact then 15 else 19
		local lw = Kit.width(small, ss * 1.25) + 24
		local under = Kit.panel(c, 310 - lw / 2, h + 6, lw, ss * 1.55, { Name = "Note" })
		Kit.text(under, small, 0, 0, lw, ss, { font = Kit.Strong, align = Kit.C, h = ss * 1.5 })
	end
	if not State.setting("reducedMotion") then
		-- Opens from its middle, like a caption on air.
		plate.Size = UDim2.fromOffset(0, h)
		plate.Position = UDim2.fromOffset(310, 0)
		Kit.tween(plate, 0.18, { Size = UDim2.fromOffset(w + tw, h), Position = UDim2.fromOffset(310 - (w + tw) / 2, 0) }, Enum.EasingStyle.Cubic)
	end
	task.delay(seconds or 1.6, function()
		if message == mine and c.Parent then
			c:ClearAllChildren()
		end
	end)
end

-- Three, two, one: a square plate, with a line under the number that runs out with the second.
local function countdown(number: string)
	if not root then
		return
	end
	local old = root:FindFirstChild("Beat")
	if old then
		old:Destroy()
	end
	local calm = State.setting("reducedMotion")
	local go = number == "Go"
	local compact = Stage.compact
	Audio.play(if go then "go" else "count")
	local at = UDim2.new(0.5, 0, 0, if compact then 142 else 228) -- under the clock, over their heads
	if go then
		-- Off: one band right across the screen.
		local h = if compact then 80 else 128
		local band = Kit.make("Frame", { Name = "Beat", BackgroundColor3 = Kit.Hi, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 0, 0, at.Y.Offset), Size = UDim2.new(if calm then 1 else 0, 0, 0, h), ClipsDescendants = true }, root)
		Kit.text(band, "GO", 0, 0, Stage.size.X, h * 1.5, { font = Kit.Display, align = Kit.C, color = Kit.Asphalt, h = h })
		Kit.tween(band, 0.16, { Size = UDim2.new(1, 0, 0, h) }, Enum.EasingStyle.Cubic)
		task.delay(0.42, function()
			if band.Parent then
				Kit.tween(band, 0.22, { Size = UDim2.new(1, 0, 0, 0) }, Enum.EasingStyle.Cubic, Enum.EasingDirection.In)
			end
			task.wait(0.24)
			band:Destroy()
		end)
		return
	end
	local s = if compact then 116 else 184
	local holder = Kit.panel(root, 0, 0, s, s, { Name = "Beat", AnchorPoint = Vector2.new(0.5, 0.5), Position = at, ClipsDescendants = true })
	Kit.text(holder, number, 0, 0, s, s * 1.15, { font = Kit.Display, align = Kit.C, h = s * 0.95 })
	local line = Kit.box(holder, 0, 0, 0, 0, Kit.Hi, 0, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, if compact then 8 else 12), ZIndex = 2 })
	Kit.tween(line, 0.92, { Size = UDim2.new(0, 0, 0, if compact then 8 else 12) }, Enum.EasingStyle.Linear)
	local grow = Kit.make("UIScale", { Scale = if calm then 1 else 1.3 }, holder)
	Kit.tween(grow, 0.16, { Scale = 1 }, Enum.EasingStyle.Cubic)
	task.delay(0.95, function()
		holder:Destroy()
	end)
end

local splitToken = 0
local function gate(e: any)
	gates = e.index
	if not root then
		return
	end
	Audio.play("gate")
	local tick = parts.gates[e.index]
	if tick then
		tick.BackgroundColor3 = Kit.Hi
	end
	if State.run.mode == "Free" then
		return
	end
	local best = State.run.bestSplits and State.run.bestSplits[e.index]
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
	parts.split.Visible = true
	task.delay(2.6, function()
		if splitToken == mine and parts.split and parts.split.Parent then
			parts.split.Visible = false
		end
	end)
end

local function speedLine(st: any)
	local studs = st.vel.Magnitude
	local rate = Config.StudsToKmh * (if State.setting("mph") then Config.KmhToMph else 1)
	parts.speed(tostring(math.floor(studs * rate + 0.5)))
	local x = math.clamp(studs / Config.Ride.MaxSpeed, 0, 1)
	local wide = math.floor(parts.gaugeWide * x)
	local boosting = st.boost > 0
	local hot = x > 0.85
	if wide ~= parts.wide or boosting ~= parts.boosting then
		parts.wide = wide
		parts.gauge.Size = UDim2.new(0, wide, 1, 0)
		if hot ~= parts.hot or boosting ~= parts.boosting then
			parts.hot, parts.boosting = hot, boosting
			for _, cell in parts.speedCells do
				cell.TextColor3 = if boosting then Kit.Glacier elseif hot then Kit.Hi else Kit.Chalk
			end
			parts.gauge.BackgroundColor3 = if boosting then Kit.Glacier else Kit.Hi
			parts.unit.Text = if boosting then "Boost" elseif State.setting("mph") then "mph" else "km/h"
		end
		-- The faster it goes, the more room it takes.
		local scale = (State.setting("hudScale") or 1) * (if State.setting("reducedMotion") then 1 else 0.9 + 0.26 * x * x)
		if math.abs(scale - parts.grow.Scale) > 0.008 then
			parts.grow.Scale = scale
		end
	end
	local top = Ride.top
	if State.setting("topMark") and top > 20 and math.floor(top * rate + 0.5) ~= parts.topShown then
		parts.topShown = math.floor(top * rate + 0.5)
		parts.top.Text = `Top {parts.topShown}`
		parts.mark.Visible = true
		parts.mark.Position = UDim2.new(0, math.clamp(top / Config.Ride.MaxSpeed, 0, 1) * parts.gaugeWide - 1, 0, parts.mark.Position.Y.Offset)
	end
end

local function step()
	local run, st = State.run, Ride.st
	if not root or not run or not Ride.active or not st then
		return
	end
	local clock = workspace:GetServerTimeNow()
	if Ride.phase == "grid" then
		local exact = run.startAt - clock
		if not shown and exact < 3.5 then
			reveal()
		end
		local left = math.ceil(exact)
		if left ~= beat then
			beat = left
			if left >= 1 and left <= 3 then
				countdown(tostring(left))
			end
		end
	elseif not shown then
		reveal(true)
	end
	speedLine(st)
	local ms = ended or math.max((clock - run.startAt) * 1000, 0)
	if parts.clock then
		parts.clock(Rules.time(ms))
	end

	local course = parts.course
	local span = course.finishS - course.startS
	local mine = math.clamp((st.s - course.startS) / span, 0, 1)
	local bar = parts.bar
	parts.fill.Size = UDim2.fromOffset(bar.w * mine, parts.fill.Size.Y.Offset)
	local me = Players.LocalPlayer.UserId
	local place = 1
	for id, s in standings do
		local other = tonumber(id) :: number
		if other ~= me then
			local u = if s > 1e5 then 1 else math.clamp((s - course.startS) / span, 0, 1)
			parts.dotAt(other, false).Position = UDim2.fromOffset(bar.x + bar.w * u, bar.y)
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
	parts.dotAt(me, true).Position = UDim2.fromOffset(bar.x + bar.w * mine, bar.y)
	if parts.place and place ~= parts.shownPlace and not ended and Ride.phase == "live" then
		setPlace(place)
	end
	if closing then
		parts.closing.Visible = true
		parts.closingText.Text = `Race closes in {math.max(math.ceil(closing - clock), 0)} s`
	end
end

function Hud.open()
	score, bolts, landed, ended, closing, gates, shown = 0, 0, 0, nil, nil, 0, false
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
	closing = nil
	if parts.closing then
		parts.closing.Visible = false
	end
end

local function rebuild()
	if root then
		build()
	end
end

function Hud.init()
	RunService.PreRender:Connect(step)
	State.on("Resize", rebuild)
	State.on("Device", rebuild)
	State.on("Setting", function(name)
		if name == "hudScale" or name == "mph" or name == "topMark" then
			rebuild()
		end
	end)
	State.on("Screen", function(name)
		if root then
			root.Visible = name == nil
		end
	end)
	State.on("Field", function(n)
		if parts.field then
			parts.field.Text = fieldText(n)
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
	-- What the server says the jump was worth, never what this client thinks.
	State.on("TrickScore", function(ids, result)
		score, landed = result.total, result.count
		if parts.score then
			Kit.roll(parts.score, Rules.commas(score), true)
			parts.tricks.Text = tostring(landed)
		end
		local names = {}
		for _, id in if #ids == 0 then { "Ollie" } else ids do
			table.insert(names, Tricks.name(id))
		end
		Audio.play("score", 1 + 0.12 * (result.combo - 1))
		local text = table.concat(names, " + ")
		if #names > 2 then
			text = `{names[1]} + {#names - 1} more`
		end
		local combo = result.combo > 1
		Hud.say(text, if #ids == 0 then nil elseif result.clean then "Clean landing" else "Rough landing", if result.clean then Kit.Hi else Kit.Chalk, if combo then 2.2 else 1.5, `+{result.score}`, if combo then `Combo x{result.combo}` else nil)
	end)
	State.on("Shortcut", function(e)
		Hud.say(e.name, "Shortcut found", Kit.Glacier)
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
