--!strict
-- What just happened, what it earned, and one obvious way back up the hill.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local Shared = ReplicatedStorage.Shared
local State = require(Folder.Parent.State)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Courses = require(Shared.Courses)
local Rules = require(Shared.Rules)
local Track = require(Shared.Track)

local Results = {}
Results.shade = 0.62

local function headline(r: any): (string, string, Color3)
	if r.out then
		return r.out, "No time this run", Kit.Coral
	elseif r.mode == "Free" then
		return "Run complete", Courses.ById[r.course].name, Kit.Chalk
	elseif r.mode == "Race" and r.field > 1 then
		return Rules.ordinal(r.place), `of {r.field} on {Courses.ById[r.course].name}`, if r.place == 1 then Kit.Hi else Kit.Chalk
	end
	return Rules.time(r.ms), Courses.ById[r.course].name, Kit.Chalk
end

local function sheet(parent: Frame, r: any, w: number, h: number)
	parent:ClearAllChildren()
	Kit.make("UICorner", { CornerRadius = UDim.new(0, 14) }, parent)
	local compact = Stage.compact
	local row = if compact then 32 else 42
	Kit.text(parent, if r.open then "Riders still coming down" else "Final order", 20, if compact then 8 else 14, w - 40, if compact then 19 else 24)
	local head = if compact then 38 else 54
	local list = Kit.scroll(parent, 0, head, w, h - head - 8, #r.rows * row)
	for k, entry in r.rows do
		local me = entry.id == Players.LocalPlayer.UserId
		local line = Kit.box(list, 10, (k - 1) * row, w - 20, row - 4, if me then Kit.Hi else Kit.Kerb, 8, { BackgroundTransparency = if me then 0 else 0.5 })
		local ink = if me then Kit.Asphalt else Kit.Chalk
		local ts = if compact then 18 else 23
		local ty = (row - 4 - ts * 1.22) / 2
		Kit.text(line, if entry.place then tostring(entry.place) else "", 12, ty, 34, ts, { color = ink })
		Kit.text(line, entry.name, 46, ty, w - 200, ts, { color = ink })
		local right = if entry.ms then Rules.time(entry.ms) elseif entry.out then entry.out else "Riding"
		Kit.text(line, right, w - 170, ty, 138, if entry.ms then ts else ts - 4, { color = if me then ink elseif entry.ms then Kit.Chalk else Kit.Grit, align = Kit.R })
	end
end

-- The descent again, now with your time at every gate.
local function descent(parent: Frame, r: any, w: number, h: number)
	local compact = Stage.compact
	local course = Courses.get(r.course)
	local color = Kit.Course[r.course]
	Kit.text(parent, "Your descent", 20, if compact then 8 else 14, w - 40, if compact then 19 else 24)
	local bh = h * 0.5
	local by = h - bh - (if compact then 34 else 50)
	local bars = Kit.profile(parent, 20, by, w - 40, bh, Track.profile(course, 36), color:Lerp(Kit.Tar, 0.35), 0.1)
	-- From the finish back, so when two gates sit close the later one keeps its time.
	local nextX = math.huge
	for k = #course.checkpoints, 1, -1 do
		local u = (course.checkpoints[k] - course.startS) / (course.finishS - course.startS)
		local n = math.clamp(math.floor(u * #bars) + 1, 1, #bars)
		local split = r.splits[k]
		bars[n].BackgroundColor3 = if split then Kit.Hi else Kit.Line
		local size = if compact then 15 else 19
		local tw = Kit.width("0:00", size) + 6
		local tx = math.min(20 + (w - 40) * u - tw / 2, w - 20 - tw)
		if split and tx + tw <= nextX then
			nextX = tx
			local barTop = by + bars[n].Position.Y.Offset
			Kit.text(parent, Rules.time(split):sub(1, -4), tx, barTop - (if compact then 20 else 26), tw + 6, size, { align = Kit.C })
		end
	end
	local notes = {}
	table.insert(notes, if r.falls == 0 then "No falls" elseif r.falls == 1 then "1 fall" else `{r.falls} falls`)
	if r.tricks > 0 then
		table.insert(notes, `{r.tricks} {if r.tricks == 1 then "trick" else "tricks"} for {Rules.commas(r.score)}`)
	end
	if r.shortcuts > 0 then
		table.insert(notes, `{r.shortcuts} {if r.shortcuts == 1 then "shortcut" else "shortcuts"}`)
	end
	Kit.text(parent, table.concat(notes, ", "), 20, h - (if compact then 28 else 40), w - 40, if compact then 15 else 18, { font = Kit.Body, color = Kit.Grit })
end

local function earnings(parent: Frame, r: any, w: number, h: number, fresh: boolean)
	local compact = Stage.compact
	local reward = r.reward
	local ts = if compact then 16 else 20
	Kit.text(parent, "Earned", 20, if compact then 8 else 14, 200, if compact then 19 else 24)
	if not reward then
		Kit.text(parent, "Nothing this time. Your save did not load, so this run could not be paid out.", 20, 56, w - 40, ts, { font = Kit.Body, color = Kit.Grit, wrap = true, h = 90 })
		return
	end
	local y = if compact then 38 else 56
	-- A good run has a lot of lines; they close up rather than run into the total.
	local room = h - (if compact then 104 else 140) - y
	local step = math.min(if compact then 23 else 32, room / math.max(#reward.lines, 1))
	for _, line in reward.lines do
		Kit.text(parent, line.text, 20, y, w - 120, ts, { font = Kit.Body, color = Kit.Grit })
		Kit.text(parent, "+" .. line.bolts, w - 100, y, 80, ts + 2, { align = Kit.R })
		y += step
	end
	if #reward.lines == 0 then
		Kit.text(parent, "Finish a run to earn bolts.", 20, y, w - 40, ts, { font = Kit.Body, color = Kit.Grit })
	end
	local base = h - (if compact then 92 else 128)
	Kit.box(parent, 20, base - 8, w - 40, 2, Kit.Line)
	Kit.nut(parent, 34, base + (if compact then 17 else 24), if compact then 24 else 32)
	local total = Kit.text(parent, "", 58, base, w - 80, if compact then 30 else 40, {})
	local side = if compact then 34 else 44
	local sy = h - side - (if compact then 10 else 16)
	local shield = Kit.shield(parent, 20, sy, side, reward.levelBefore)
	local low, high = Rules.xpFor(reward.level), Rules.xpFor(reward.level + 1)
	local final = (reward.xpBefore + reward.xp - low) / (high - low)
	local mx = 20 + side + 14
	local caption = Kit.text(parent, if reward.level > reward.levelBefore then `Level {reward.level}` else `+{reward.xp} xp`, mx, sy - (if compact then 4 else 2), w - mx - 20, if compact then 16 else 19, { font = Kit.Strong, color = if reward.level > reward.levelBefore then Kit.Hi else Kit.Chalk })
	local start = if reward.level > reward.levelBefore then 0 else (reward.xpBefore - low) / (high - low)
	local fill = Kit.meter(parent, mx, sy + side - (if compact then 9 else 13), w - mx - 20, if compact then 7 else 9, if fresh then start else final)
	if fresh then
		Kit.countUp(total, 0, reward.bolts, 0.9, Rules.commas)
		task.delay(0.35, function()
			if fill.Parent then
				Kit.tween(fill, 0.8, { Size = UDim2.fromScale(math.clamp(final, 0, 1), 1) }, Enum.EasingStyle.Cubic)
				shield.Text = tostring(reward.level)
			end
		end)
	else
		total.Text = Rules.commas(reward.bolts)
		shield.Text = tostring(reward.level)
	end
	caption.Name = "Xp"
end

function Results.build(body: Frame, r: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local x = if compact then 34 else 64
	local fresh = not r.seen
	r.seen = true
	local big, small, color = headline(r)
	local y = if compact then 6 else 52
	local bigSize = if compact then 56 else (if #big > 9 then 84 else 116)
	local bx = if compact then 190 else x
	local label = Kit.text(body, big, bx, y, 640, bigSize, { color = color })
	Kit.text(body, small, bx + 4, y + bigSize * 1.12, 560, if compact then 19 else 28, {})

	-- Time and how it compares, right of the headline
	local rx = size.X - x - 420
	if r.ms and r.mode ~= "Free" then
		local isTime = big == Rules.time(r.ms)
		if not isTime then
			Kit.text(body, Rules.time(r.ms), rx, y + (if compact then 2 else 16), 420, if compact then 40 else 64, { align = Kit.R })
		end
		local reward = r.reward
		local note, good = nil :: string?, false
		if reward and reward.firstClear then
			note, good = "First time down this course", true
		elseif reward and reward.best and reward.previousBest then
			note, good = `New best, {Rules.delta(reward.previousBest - r.ms):sub(2)} faster`, true
		elseif reward and reward.previousBest then
			note = `{Rules.delta(r.ms - reward.previousBest):sub(2)} off your best`
		end
		if note then
			local nw = if compact then 230 else 330
			local nh = if compact then 32 else 44
			local plate = Kit.box(body, size.X - x - nw, y + (if isTime then (if compact then 14 else 40) else (if compact then 52 else 100)), nw, nh, if good then Kit.Hi else Kit.Tar, 8)
			Kit.text(plate, note, 0, 0, nw, if compact then 17 else 23, { align = Kit.C, color = if good then Kit.Asphalt else Kit.Chalk, h = nh })
		end
	end

	local top = if compact then 104 else 250
	local bottom = if compact then 78 else 128
	local h = size.Y - top - bottom
	local gap = if compact then 14 else 24
	local rw = if compact then 270 else 350
	local lw = size.X - x * 2 - rw - gap
	local race = r.mode == "Race" and r.field > 1
	local main = Kit.box(body, x, top, lw, h, Kit.Tar, 14, { BackgroundTransparency = 0.06 })
	local orderPanel: Frame? = nil
	if race then
		local sw = math.floor(lw * 0.5)
		main.Size = UDim2.fromOffset(sw, h)
		orderPanel = main
		sheet(main, r, sw, h)
		local side = Kit.box(body, x + sw + gap, top, lw - sw - gap, h, Kit.Tar, 14, { BackgroundTransparency = 0.06 })
		descent(side, r, lw - sw - gap, h)
	else
		descent(main, r, lw, h)
	end
	local pay = Kit.box(body, size.X - x - rw, top, rw, h, Kit.Tar, 14, { BackgroundTransparency = 0.06 })
	earnings(pay, r, rw, h, fresh)

	local bh = if compact then 54 else 74
	local by = size.Y - bh - (if compact then 14 else 34)
	local again = Kit.button(body, x, by, if compact then 210 else 300, bh, {
		kind = "primary",
		text = if r.mode == "Race" then "Race again" else "Ride again",
		size = if compact then 27 else 36,
		on = function()
			nav.play(r.course, r.mode)
		end,
	})
	local bx2 = x + (if compact then 222 else 322)
	local rest = { { "Change course", function()
		nav.open("Courses")
	end } }
	if race and r.open then
		table.insert(rest, { "Watch riders", nav.watch })
	end
	table.insert(rest, { "Back to summit", nav.leave })
	for _, b in rest do
		local bw = if compact then 166 else 214
		Kit.button(body, bx2, by + (if compact then 4 else 8), bw, bh - (if compact then 8 else 16), { text = b[1], size = if compact then 20 else 25, on = b[2] })
		bx2 += bw + (if compact then 10 else 18)
	end
	if fresh then
		label.TextTransparency = 1
		Kit.tween(label, 0.3, { TextTransparency = 0 })
	end
	local off = State.on("Rows", function(update)
		if r.id == update.id then
			local opened = r.open
			r.rows, r.open = update.rows, update.open
			if opened ~= r.open then
				Router.redraw() -- the last rider is in, so "Watch riders" goes
				return
			end
			if orderPanel then
				sheet(orderPanel, r, orderPanel.Size.X.Offset, h)
			end
		end
	end)
	return { focus = again.hit, back = nil, closed = off }
end

return Results
