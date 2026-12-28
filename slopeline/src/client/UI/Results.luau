--!nonstrict
-- How it went. A win gets its own moment first: just you, the camera and the time. Then the
-- order, what the run was made of, and what it paid.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Folder = script.Parent
local Shared = ReplicatedStorage.Shared
local State = require(Folder.Parent.State)
local Audio = require(Folder.Parent.Audio)
local Mood = require(Folder.Parent.Mood)
local Ride = require(Folder.Parent.Ride)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Config = require(Shared.Config)
local Courses = require(Shared.Courses)
local Rules = require(Shared.Rules)
local Track = require(Shared.Track)

local Results = {}

local function pace(studs: number): string
	local mph = State.setting("mph")
	return `{math.floor(studs * Config.StudsToKmh * (if mph then Config.KmhToMph else 1) + 0.5)} {if mph then "mph" else "km/h"}`
end

local function average(values: { number }): number
	local sum = 0
	for _, v in values do
		sum += 1 / math.max(v, 1) -- equal steps of road, so time per step is what averages
	end
	return if #values > 0 then #values / sum else 0
end

-- Paper, thrown once. A handful of flat pieces that fall and are gone.
local function confetti(parent: Frame): () -> ()
	if State.setting("reducedMotion") then
		return function() end
	end
	local rng = Random.new()
	local size = Stage.size
	local tones = { Kit.Hi, Kit.Chalk, Kit.Hi, Kit.Line }
	local bits = {}
	for n = 1, 46 do
		local w = rng:NextNumber(6, 13) * (if Stage.compact then 0.7 else 1)
		local f = Kit.box(parent, 0, 0, w, w * rng:NextNumber(0.5, 1.9), tones[n % #tones + 1], 0, { AnchorPoint = Vector2.new(0.5, 0.5), ZIndex = 0 })
		bits[n] = { f = f, x = rng:NextNumber(0.3, 1.02) * size.X, y = -rng:NextNumber(20, size.Y * 0.9), v = rng:NextNumber(150, 300), spin = rng:NextNumber(-260, 260), sway = rng:NextNumber(12, 40), at = rng:NextNumber(0, 6) }
	end
	local t = 0
	local run
	run = RunService.Heartbeat:Connect(function(dt)
		t += dt
		local left = false
		for _, b in bits do
			b.y += b.v * dt
			if b.y < size.Y + 30 then
				left = true
				b.f.Position = UDim2.fromOffset(b.x + math.sin(t * 2.2 + b.at) * b.sway, b.y)
				b.f.Rotation = b.spin * t
			end
		end
		if not left then
			run:Disconnect()
		end
	end)
	return function()
		run:Disconnect()
	end
end

---------------------------------------------------------------- first place

local function winner(body: Frame, r: any, on: () -> ()): GuiObject
	local compact = Stage.compact
	local size = Stage.size
	local me = Players.LocalPlayer
	local x = if compact then 34 else 64
	local w = if compact then 400 else 590
	local h = if compact then 236 else 340
	local y = (size.Y - h) / 2 + (if compact then 14 else 10)
	local plate = Kit.panel(body, x, y, w, h, { ClipsDescendants = true })
	local a = if compact then 54 else 78
	local pad = if compact then 20 else 30
	Kit.avatar(plate, pad, pad, a, me.UserId, me.DisplayName)
	Kit.text(plate, me.DisplayName, pad + a + 16, pad, w - a - pad * 2 - 16, if compact then 32 else 46, { h = a })
	local band = Kit.box(plate, 0, pad + a + (if compact then 12 else 20), w, if compact then 66 else 100, Kit.Hi, 0, { ClipsDescendants = true })
	Kit.text(band, "1ST PLACE", pad, 0, w, if compact then 62 else 94, { font = Kit.Display, color = Kit.Asphalt, h = if compact then 64 else 98 })
	local ty = pad + a + (if compact then 92 else 142)
	Kit.text(plate, "Final time", pad, ty, 200, if compact then 16 else 21, { font = Kit.Strong, color = Kit.Grit })
	Kit.text(plate, Rules.time(r.ms), pad, ty + (if compact then 15 else 21), w - pad * 2, if compact then 42 else 62, { font = Kit.Display })
	if not State.setting("reducedMotion") then
		plate.Size = UDim2.fromOffset(w, 0)
		Kit.tween(plate, 0.35, { Size = UDim2.fromOffset(w, h) }, Enum.EasingStyle.Cubic)
		band.Size = UDim2.fromOffset(0, band.Size.Y.Offset)
		task.delay(0.25, function()
			if band.Parent then
				Kit.tween(band, 0.35, { Size = UDim2.fromOffset(w, band.Size.Y.Offset) }, Enum.EasingStyle.Cubic)
			end
		end)
	end
	local bw, bh = if compact then 150 else 200, if compact then 44 else 56
	return Kit.button(plate, w - bw - pad + 6, h - bh - (if compact then 16 else 24), bw, bh, { text = "See results", size = if compact then 21 else 27, on = on }).hit
end

---------------------------------------------------------------- the panels

local function order(parent: Frame, r: any, w: number, h: number, fresh: boolean)
	parent:ClearAllChildren()
	Kit.make("UICorner", { CornerRadius = UDim.new(0, Kit.Round) }, parent)
	local compact = Stage.compact
	local row = if compact then 34 else 46
	local pad = if compact then 10 else 14
	Kit.text(parent, if r.open then "Riders still coming down" else "Final order", pad + 2, if compact then 5 else 9, w - 40, if compact then 19 else 25)
	local head = if compact then 32 else 46
	local list = Kit.scroll(parent, 0, head, w, h - head - 6, #r.rows * row)
	local first = r.rows[1] and r.rows[1].ms
	local placed = {}
	for k, entry in r.rows do
		local me = entry.id == Players.LocalPlayer.UserId
		local line = Kit.box(list, pad, (k - 1) * row, w - pad * 2, row - 4, if me then Kit.Kerb else Kit.Tar, Kit.Round, { ClipsDescendants = true, BackgroundTransparency = if me then 0 else 0.25 })
		local lh = row - 4
		local medal = entry.place and Kit.Medal[entry.place]
		local tile = Kit.box(line, 0, 0, lh + 4, lh, medal or Kit.Line)
		Kit.text(tile, if entry.place then tostring(entry.place) else "", 0, 0, lh + 4, if compact then 21 else 28, { font = Kit.Display, align = Kit.C, color = if medal then Kit.Asphalt else Kit.Chalk, h = lh })
		local a = lh - 8
		Kit.avatar(line, lh + 10, 4, a, entry.id, entry.name)
		local ts = if compact then 17 else 22
		local nx = lh + a + 20
		local tw = if compact then 74 else 98
		local gw = if compact then 52 else 70
		local rx = w - pad * 2 - 8
		Kit.text(line, entry.name, nx, 0, rx - tw - gw - nx - 4, ts, { color = if me then Kit.Hi else Kit.Chalk, h = lh })
		if entry.ms then
			Kit.text(line, Rules.time(entry.ms), rx - tw - gw, 0, tw, ts, { align = Kit.R, h = lh })
			if k > 1 and first then
				Kit.text(line, Rules.delta(entry.ms - first), rx - gw, 0, gw, ts - 4, { font = Kit.Strong, color = Kit.Grit, align = Kit.R, h = lh })
			end
		else
			Kit.text(line, entry.out or "Riding", rx - tw - gw, 0, tw + gw, ts - 3, { font = Kit.Strong, color = Kit.Grit, align = Kit.R, h = lh })
		end
		placed[k] = line
	end
	if fresh and not State.setting("reducedMotion") then
		for k, line in placed do
			local home = line.Position
			line.Position = home + UDim2.fromOffset(-w, 0)
			task.delay(0.1 + k * 0.06, function()
				if line.Parent then
					Kit.tween(line, 0.28, { Position = home }, Enum.EasingStyle.Cubic)
				end
			end)
		end
	end
end

-- Six numbers, then the hill with your speed drawn over it and your time at every gate.
local function story(parent: Frame, r: any, w: number, h: number)
	local compact = Stage.compact
	local course = Courses.get(r.course)
	local reward = r.reward
	local pad = if compact then 12 else 18
	local best = reward and (if reward.best or not reward.previousBest then r.ms else reward.previousBest)
	local cells = {
		{ if r.top > 0 then pace(r.top) else "0", "Top speed" },
		{ if #r.trace > 0 then pace(average(r.trace)) else "0", "Average speed" },
		{ tostring(r.falls), if r.falls == 1 then "Fall" else "Falls" },
		{ tostring(r.tricks), if r.tricks == 1 then "Trick landed" else "Tricks landed" },
		{ Rules.commas(r.score), "Trick points" },
		if r.mode ~= "Free" and best then { Rules.time(best), "Personal best" } else { tostring(r.shortcuts), if r.shortcuts == 1 then "Shortcut" else "Shortcuts" },
	}
	local cols = if w > 560 then 6 else 3
	local cw, ch = (w - pad * 2) / cols, if compact then 41 else 60
	for k, c in cells do
		local cx, cy = pad + (k - 1) % cols * cw, (if compact then 5 else 10) + (k - 1) // cols * ch
		Kit.text(parent, c[1], cx, cy, cw - 4, if compact then 21 else 29)
		Kit.text(parent, c[2], cx, cy + (if compact then 21 else 31), cw - 4, if compact then 13 else 16, { font = Kit.Body, color = Kit.Grit })
	end
	local top = (if compact then 5 else 10) + math.ceil(6 / cols) * ch + (if compact then 2 else 8)
	Kit.box(parent, pad, top, w - pad * 2, 1, Kit.Line)
	local label = if compact then 13 else 16
	Kit.text(parent, "Speed down the hill", pad, top + (if compact then 3 else 8), w * 0.6, if compact then 15 else 19, { font = Kit.Strong })
	local gy = top + (if compact then 34 else 60)
	local gh = h - gy - (if compact then 21 else 32)
	local gw = w - pad * 2
	if gh < 24 then
		return
	end
	-- The hill fills the lower two thirds; speed is drawn against the whole height.
	Kit.trace(parent, pad, gy + gh * 0.34, gw, gh * 0.66, Track.profile(course, 40), Kit.Line, 0, Kit.Kerb)
	local count = Ride.Steps
	if #r.trace > 3 then
		local values = {}
		local reach = #r.trace / count
		for k = 1, 48 do
			local at = (k - 1) / 47 * (#r.trace - 1) + 1
			local a = math.floor(at)
			local b = math.min(a + 1, #r.trace)
			values[k] = (r.trace[a] + (r.trace[b] - r.trace[a]) * (at - a)) / math.max(r.top, 1) * 0.96
		end
		Kit.trace(parent, pad, gy, gw * reach, gh, values, Kit.Hi, if compact then 2.5 else 3.5)
		-- Where it peaked
		local peak = 1
		for k, v in values do
			if v > values[peak] then
				peak = k
			end
		end
		local px = pad + gw * reach * (peak - 1) / 47
		local text = pace(r.top)
		local tw = Kit.width(text, label + 3) + 4
		Kit.text(parent, text, math.clamp(px - tw / 2, pad, pad + gw - tw), gy - label - 7, tw + 4, label + 3, { color = Kit.Hi })
	end
	-- Gates from the finish back, so when two sit close the later one keeps its time.
	local nextX = math.huge
	for k = #course.checkpoints, 1, -1 do
		local u = (course.checkpoints[k] - course.startS) / (course.finishS - course.startS)
		local split = r.splits[k]
		Kit.box(parent, pad + gw * u - 1, gy + gh * 0.4, 2, gh * 0.6, if split then Kit.Grit else Kit.Line)
		local text = if split then Rules.time(split):sub(1, -4) else ""
		local tw = Kit.width("0:00", label) + 6
		local tx = math.clamp(pad + gw * u - tw / 2, pad, pad + gw - tw)
		if split and tx + tw <= nextX then
			nextX = tx
			Kit.text(parent, text, tx, gy + gh + 2, tw + 4, label, { font = Kit.Strong, color = Kit.Grit, align = if k == #course.checkpoints then Kit.R else Kit.C })
		end
	end
end

local function earnings(parent: Frame, r: any, w: number, h: number, fresh: boolean)
	local compact = Stage.compact
	local reward = r.reward
	local pad = if compact then 12 else 18
	local ts = if compact then 15 else 19
	Kit.text(parent, "Earned", pad, if compact then 5 else 9, 200, if compact then 19 else 25)
	if not reward then
		Kit.text(parent, "Nothing this time. Your save did not load, so this run could not be paid out.", pad, 50, w - pad * 2, ts, { font = Kit.Body, color = Kit.Grit, wrap = true, h = 90 })
		return
	end
	local y = if compact then 32 else 50
	-- A good run has a lot of lines; they close up rather than run into the total.
	local foot = if compact then 86 else 132
	local step = math.min(if compact then 22 else 31, (h - foot - y) / math.max(#reward.lines, 1))
	for k, line in reward.lines do
		local a = Kit.text(parent, line.text, pad, y, w - pad * 2 - 56, ts, { font = Kit.Body, color = Kit.Grit })
		local b = Kit.text(parent, "+" .. line.bolts, w - pad - 60, y, 60, ts + 1, { align = Kit.R })
		if fresh and not State.setting("reducedMotion") then
			a.TextTransparency, b.TextTransparency = 1, 1
			task.delay(0.3 + k * 0.14, function()
				if a.Parent then
					Kit.tween(a, 0.2, { TextTransparency = 0 })
					Kit.tween(b, 0.2, { TextTransparency = 0 })
					Audio.play("hover")
				end
			end)
		end
		y += step
	end
	if #reward.lines == 0 then
		Kit.text(parent, "Finish a run to earn bolts.", pad, y, w - pad * 2, ts, { font = Kit.Body, color = Kit.Grit })
	end
	local base = h - (if compact then 82 else 122)
	Kit.box(parent, pad, base, w - pad * 2, 1, Kit.Line)
	local big = if compact then 32 else 46
	Kit.nut(parent, pad + big * 0.36, base + 6 + big * 0.55, big * 0.72)
	local total = Kit.text(parent, "", pad + big * 0.95, base + 5, w - pad * 2 - big, big, { font = Kit.Display })
	local ly = h - (if compact then 37 else 54)
	local up = reward.level > reward.levelBefore
	Kit.text(parent, if up then `Level {reward.level} reached` else `Level {reward.level}`, pad, ly, w * 0.6, if compact then 16 else 20, { color = if up then Kit.Hi else Kit.Chalk })
	Kit.text(parent, `+{Rules.commas(reward.xp)} xp`, w - pad - 100, ly, 100, if compact then 15 else 18, { font = Kit.Strong, color = Kit.Grit, align = Kit.R })
	local low, high = Rules.xpFor(reward.level), Rules.xpFor(reward.level + 1)
	local final = math.clamp((reward.xpBefore + reward.xp - low) / (high - low), 0, 1)
	local start = if up then 0 else math.clamp((reward.xpBefore - low) / (high - low), 0, 1)
	local fill = Kit.meter(parent, pad, h - (if compact then 14 else 22), w - pad * 2, if compact then 5 else 7, if fresh then start else final)
	if fresh then
		total.Text = "0"
		task.delay(0.35 + #reward.lines * 0.14, function()
			if total.Parent then
				Kit.countUp(total, 0, reward.bolts, 0.8, Rules.commas)
				Kit.tween(fill, 0.9, { Size = UDim2.fromScale(final, 1) }, Enum.EasingStyle.Cubic)
				if up then
					Audio.play("buy")
				end
			end
		end)
	else
		total.Text = Rules.commas(reward.bolts)
	end
end

---------------------------------------------------------------- the page

local function note(r: any): (string?, boolean)
	local reward = r.reward
	if not r.ms or r.mode == "Free" or not reward then
		return nil, false
	elseif reward.firstClear then
		return "First time down this course", true
	elseif reward.best and reward.previousBest then
		return `Personal best by {Rules.delta(reward.previousBest - r.ms):sub(2)} s`, true
	elseif reward.previousBest then
		return `{Rules.delta(r.ms - reward.previousBest):sub(2)} s off your best`, false
	end
	return nil, false
end

local function page(body: Frame, r: any, nav: any, fresh: boolean): (GuiObject, () -> ())
	local compact = Stage.compact
	local size = Stage.size
	local x = if compact then 34 else 56
	local race = r.mode == "Race" and r.field > 1
	Mood.blur(true)
	local scrim = Kit.box(body, -200, -200, size.X + 400, size.Y + 400, Kit.Asphalt, 0, { BackgroundTransparency = 1, ZIndex = -1, Name = "Scrim", Active = true })
	Kit.tween(scrim, if fresh then 0.3 else 0, { BackgroundTransparency = 0.32 })

	-- Who, where and how long
	local big = if r.out then r.out elseif race then `{Rules.ordinal(r.place):upper()} PLACE` elseif r.mode == "Free" then "RUN COMPLETE" else "FINISHED"
	local hx = if compact then 180 else x
	local hy = if compact then 6 else 40
	local bs = if compact then 40 else 76
	Kit.text(body, Players.LocalPlayer.DisplayName, hx, hy, 440, if compact then 18 else 26, { color = Kit.Chalk })
	Kit.text(body, big, hx, hy + (if compact then 16 else 24), 620, bs, { font = Kit.Display, color = if r.out then Kit.Coral elseif race and r.place == 1 then Kit.Hi else Kit.Chalk })
	local wide = Kit.width(big, bs, Kit.Display)
	Kit.text(body, if race then `of {r.field} on {Courses.ById[r.course].name}` else Courses.ById[r.course].name, hx + wide + 16, hy + (if compact then 35 else 68), 320, if compact then 17 else 24, { font = Kit.Strong, color = Kit.Grit })
	if r.ms and r.mode ~= "Free" then
		local ts = if compact then 48 else 80
		local cell = Kit.width("0", ts, Kit.Display)
		local set = Kit.digits(body, size.X - x - cell * 8, if compact then 2 else 28, 8, ts, nil, "right")
		set(Rules.time(r.ms))
		local text, good = note(r)
		if text then
			local s = if compact then 15 else 20
			local tw = Kit.width(text, s) + (if compact then 18 else 28)
			local plate = Kit.box(body, size.X - x - tw, if compact then 52 else 116, tw, if compact then 23 else 32, if good then Kit.Hi else Kit.Kerb, Kit.Round)
			Kit.text(plate, text, 0, 0, tw, s, { align = Kit.C, color = if good then Kit.Asphalt else Kit.Chalk, h = if compact then 22 else 31 })
		else
			Kit.text(body, "Final time", size.X - x - 200, if compact then 54 else 116, 200, if compact then 15 else 20, { font = Kit.Strong, color = Kit.Grit, align = Kit.R })
		end
	end

	local bh = if compact then 50 else 72
	local by = size.Y - bh - (if compact then 12 else 34)
	local top = if compact then 82 else 164
	local h = by - top - (if compact then 10 else 20)
	local gap = if compact then 10 else 14
	local room = size.X - x * 2
	local pay = math.floor(room * 0.255)
	local table_ = if race then math.floor(room * 0.375) else 0
	local mid = room - pay - gap - (if race then table_ + gap else 0)
	local function plate(px: number, w: number, k: number): Frame
		local f = Kit.box(body, px, top, w, h, Kit.Asphalt, Kit.Round, { BackgroundTransparency = 0.08, ClipsDescendants = true })
		if fresh and not State.setting("reducedMotion") then
			f.Position = UDim2.fromOffset(px, top + 34)
			f.Visible = false
			task.delay(k * 0.07, function()
				if f.Parent then
					f.Visible = true
					Kit.tween(f, 0.28, { Position = UDim2.fromOffset(px, top) }, Enum.EasingStyle.Cubic)
				end
			end)
		end
		return f
	end
	local sheet: Frame? = nil
	local px = x
	if race then
		sheet = plate(px, table_, 0)
		order(sheet :: Frame, r, table_, h, fresh)
		px += table_ + gap
	end
	story(plate(px, mid, 1), r, mid, h)
	earnings(plate(px + mid + gap, pay, 2), r, pay, h, fresh)

	local again = Kit.button(body, x, by, if compact then 210 else 310, bh, {
		kind = "primary",
		text = if r.mode == "Race" then "Race again" else "Ride again",
		size = if compact then 28 else 40,
		on = function()
			nav.play(r.course, r.mode)
		end,
	})
	local rest = { { "Change course", function()
		nav.open("Play")
	end } }
	if race and r.open then
		table.insert(rest, { "Watch riders", nav.watch })
	end
	table.insert(rest, { "Back to lobby", nav.leave })
	local bx = x + (if compact then 220 else 326)
	for _, b in rest do
		local bw = if compact then 172 else 222
		Kit.button(body, bx, by, bw, bh, { text = b[1], size = if compact then 21 else 28, on = b[2] })
		bx += bw + (if compact then 10 else 14)
	end
	return again.hit, function()
		if sheet and sheet.Parent then
			order(sheet, r, table_, h, false)
		end
	end
end

function Results.build(body: Frame, r: any, nav: any): any
	r.trace, r.top = r.trace or table.clone(Ride.trace), r.top or Ride.top
	local won = r.mode == "Race" and r.field > 1 and r.place == 1 and r.ms ~= nil
	local built: any = { back = nil }
	local fall: (() -> ())? = nil
	local refresh: (() -> ())? = nil
	local gone = false
	local function second()
		if not gone and not r.seen then
			r.seen = true
			body:ClearAllChildren()
			local focus
			focus, refresh = page(body, r, nav, true)
			built.focus = focus
			Kit.focus(focus)
		end
	end
	if r.seen then
		built.focus, refresh = page(body, r, nav, false)
	elseif won then
		fall = confetti(body)
		built.focus = winner(body, r, second)
		task.delay(4.2, second)
	else
		second()
	end
	local off = State.on("Rows", function(update)
		if r.id == update.id then
			local opened = r.open
			r.rows, r.open = update.rows, update.open
			if refresh then
				if opened ~= r.open then
					Router.redraw() -- the last rider is in, so "Watch riders" goes
				else
					refresh()
				end
			end
		end
	end)
	built.closed = function()
		gone = true
		off()
		if fall then
			fall()
		end
	end
	return built
end

return Results
