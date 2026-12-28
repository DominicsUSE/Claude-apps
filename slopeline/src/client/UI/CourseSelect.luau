--!nonstrict
-- Pick a descent and how to ride it.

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

local CourseSelect = {}
CourseSelect.shade = 0.72

local MODES = {
	{ id = "Race", text = "Race", blurb = "Up to 12 riders, one countdown. Starts in 15 seconds, or sooner if everyone is ready." },
	{ id = "Time", text = "Time trial", blurb = "You against the clock, with a ghost of your best run from this visit." },
	{ id = "Free", text = "Free ride", blurb = "No clock and no places. Learn the road, collect bolts, practise tricks." },
}

local picked = "Alpine"
local mode = "Race"

function CourseSelect.build(body: Frame, args: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	if args.course then
		picked = args.course
		args.course = nil -- a redraw keeps the player's own choice
	end
	local x, y = Router.header(body, "Pick a descent", function()
		nav.home()
	end)
	local gap = if compact then 14 else 24
	local w = (size.X - x * 2 - gap * 2) / 3
	local h = size.Y - y - (if compact then 132 else 186)
	local poster = h * (if compact then 0.5 else 0.52)

	local go: any
	local blurb: TextLabel
	local cards: { [string]: any } = {}
	local level = Rules.level(State.profile.xp)

	local function usable(id: string): boolean
		return ReplicatedStorage:GetAttribute("Ready_" .. id) == true
	end
	local function refresh()
		for id, card in cards do
			local on = id == picked
			card.ring.Transparency = if on then 0 else 1
			card.shade.BackgroundColor3 = if on then Kit.HiDark else Kit.Asphalt
			Kit.tween(card.plate, 0.12, { Position = UDim2.fromOffset(0, if on then -6 else 0) })
			card.wait.Visible = not usable(id)
			card.wait.Text = if ReplicatedStorage:GetAttribute("Failed_" .. id) then "Closed on this server" else "Being built"
		end
		for _, m in MODES do
			if m.id == mode then
				blurb.Text = m.blurb
			end
		end
		go.enable(usable(picked))
		go.set(if usable(picked) then "Drop in" else "Not ready yet")
	end

	for k, id in Courses.Order do
		local def = Courses.ById[id]
		local course = Courses.get(id)
		local color = Kit.Course[id]
		local hit = Kit.make("TextButton", { Name = "Card" .. id, Position = UDim2.fromOffset(x + (k - 1) * (w + gap), y + 6), Size = UDim2.fromOffset(w, h), BackgroundTransparency = 1, Text = "", AutoButtonColor = false }, body)
		local shade = Kit.box(hit, 0, 8, w, h, Kit.Asphalt, 14)
		local plate = Kit.box(hit, 0, 0, w, h, Kit.Tar, 14)
		local ring = Kit.stroke(plate, Kit.Hi, 5, 1)

		-- Poster: the real drop, start to finish, over the course's own light
		local sky = Kit.box(plate, 0, 0, w, poster, color:Lerp(Kit.Asphalt, 0.62), 14)
		Kit.box(plate, 0, poster - 16, w, 16, color:Lerp(Kit.Asphalt, 0.62))
		Kit.make("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(205, 205, 215)) }, sky)
		local bars = Kit.profile(plate, 0, poster * 0.24, w, poster * 0.76, Track.profile(course, if compact then 26 else 34), color, 0.1)
		for _, s in course.checkpoints do
			local n = math.clamp(math.floor((s - course.startS) / (course.finishS - course.startS) * #bars) + 1, 1, #bars)
			bars[n].BackgroundColor3 = Kit.Chalk
		end
		Kit.route(plate, w * 0.44, poster * 0.09, w * 0.52, poster * 0.42, course, Kit.Chalk, if compact then 2.5 else 4)
		local tag = Kit.box(plate, 14, 14, if compact then 70 else 84, if compact then 25 else 30, Kit.Asphalt, 7)
		Kit.text(tag, def.difficulty, 0, 0, 0, if compact then 16 else 19, { align = Kit.C, props = { Size = UDim2.fromScale(1, 1) } })

		local ty = poster + (if compact then 7 else 16)
		Kit.text(plate, def.name, 18, ty, w - 36, if compact then 26 else 34)
		if not compact then
			Kit.text(plate, def.blurb, 18, ty + 46, w - 36, 18, { font = Kit.Body, color = Kit.Grit, wrap = true, h = 48 })
		end
		local facts = {
			{ string.format("%.1f km", (course.finishS - course.startS) / 1000), "Length" },
			{ `{Rules.commas(course.top - course.bottom)} m`, "Drop" },
			{ Rules.time(State.profile.best[id]), "Your best" },
		}
		local fy = h - (if compact then 46 else 66)
		local fx = 18
		for f, fact in facts do
			local fw = (w - 36) * ({ 0.29, 0.29, 0.42 })[f]
			Kit.text(plate, fact[1], fx, fy, fw, if compact then 19 else 25, { color = if f == 3 and State.profile.best[id] then Kit.Hi else Kit.Chalk })
			Kit.text(plate, fact[2], fx, fy + (if compact then 21 else 29), fw, if compact then 14 else 16, { font = Kit.Body, color = Kit.Grit })
			fx += fw
		end
		if level < def.level and not compact then
			Kit.text(plate, `Suits level {def.level} and up`, w - 192, h - 98, 174, 16, { font = Kit.Strong, align = Kit.R, color = Kit.Grit })
		end
		local wait = Kit.text(plate, "Being built", 0, poster * 0.68, w, if compact then 22 else 28, { align = Kit.C })
		cards[id] = { plate = plate, ring = ring, shade = shade, wait = wait, hit = hit }
		hit.MouseEnter:Connect(function()
			if picked ~= id then
				ring.Color, ring.Transparency = Kit.Line, 0
			end
		end)
		hit.MouseLeave:Connect(function()
			ring.Color = Kit.Hi
			ring.Transparency = if picked == id then 0 else 1
		end)
		hit.Activated:Connect(function()
			ring.Color = Kit.Hi
			picked = id
			require(Folder.Parent.Audio).play("click")
			refresh()
		end)
	end

	local by = size.Y - (if compact then 108 else 142)
	local gw = if compact then 220 else 300
	local mw = math.min(size.X - x * 2 - gw - 30, 620)
	Kit.segment(body, x, by, mw, if compact then 50 else 58, MODES, mode, function(id)
		mode = id
		refresh()
	end)
	blurb = Kit.text(body, "", x + 4, by + (if compact then 58 else 70), mw, if compact then 15 else 18, { font = Kit.Body, wrap = true, h = 46 })
	go = Kit.button(body, size.X - x - gw, by, gw, if compact then 74 else 84, {
		kind = "primary",
		text = "Drop in",
		size = if compact then 34 else 42,
		on = function()
			nav.play(picked, mode)
		end,
	})
	refresh()
	local off = ReplicatedStorage.AttributeChanged:Connect(refresh)
	return {
		focus = go.hit,
		back = nav.home,
		closed = function()
			off:Disconnect()
		end,
	}
end

return CourseSelect
