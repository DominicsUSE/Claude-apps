--!nonstrict
-- The way in: what you can do on the left, your own rider on the right.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Showroom = require(Folder.Parent.Showroom)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
local Catalog = require(ReplicatedStorage.Shared.Catalog)
local Courses = require(ReplicatedStorage.Shared.Courses)
local Rules = require(ReplicatedStorage.Shared.Rules)

local Home = {}

local function ready(): number
	local n = 0
	for _, goal in State.profile.goals do
		if goal.progress >= goal.target and not goal.claimed then
			n += 1
		end
	end
	return n
end

-- Who you are: picture, name, level and what is in your pocket.
local function identity(body: Frame): () -> ()
	local compact = Stage.compact
	local edge = if compact then 34 else 56
	local w, h = if compact then 264 else 330, if compact then 66 else 84
	local plate = Kit.panel(body, 0, 0, w, h, { Position = UDim2.new(1, -(w + edge), 0, if compact then 10 else 60) })
	local side = h - 16
	local me = Players.LocalPlayer
	Kit.avatar(plate, 8, 8, side, me.UserId, me.DisplayName)
	local left = side + 22
	local room = w - left - 14
	Kit.text(plate, me.DisplayName, left, if compact then 5 else 7, room, if compact then 24 else 30)
	local level = Kit.text(plate, "", left, if compact then 30 else 38, room, if compact then 15 else 17, { font = Kit.Strong })
	local rest = Kit.text(plate, "", left, if compact then 30 else 38, room, if compact then 14 else 15, { font = Kit.Body, color = Kit.Grit, align = Kit.R })
	local fill = Kit.meter(plate, left, h - (if compact then 14 else 18), room, 5, 0)

	local pw, ph = if compact then 118 else 150, if compact then 40 else 48
	local purse = Kit.panel(body, 0, 0, pw, ph, { Position = UDim2.new(1, -(pw + edge), 0, (if compact then 10 else 60) + h + 8) })
	Kit.nut(purse, ph * 0.5, ph / 2, ph * 0.48)
	local bolts = Kit.text(purse, "", 0, 0, 0, if compact then 24 else 30, { align = Kit.R, props = { Size = UDim2.new(1, -14, 1, 0) } })
	return function()
		local p = State.profile
		local n = Rules.level(p.xp)
		local low, high = Rules.xpFor(n), Rules.xpFor(n + 1)
		level.Text = `Level {n}`
		rest.Text = `{Rules.commas(high - p.xp)} xp to go`
		fill.Size = UDim2.fromScale(math.clamp((p.xp - low) / (high - low), 0, 1), 1)
		bolts.Text = Rules.commas(p.bolts)
	end
end

function Home.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local p = State.profile
	local x = if compact then 34 else 56
	local w = if compact then 292 else 320
	local slab = w + x * 2 - (if compact then 24 else 40)
	Kit.slab(body, "left", slab, size)
	Showroom.preview(nil, nil)
	-- Between the menu and the plates on the right
	Showroom.view("Home", (slab + size.X - (if compact then 296 else 400)) / size.X - 1)

	local top: number
	if compact then
		Kit.wordmark(body, 178, 4, 46)
		top = 72
	else
		Kit.wordmark(body, x, 58, 98)
		top = 204
	end

	local play = Kit.button(body, x, top, w, if compact then 60 else 84, {
		kind = "primary",
		text = "PLAY",
		size = if compact then 46 else 64,
		align = Kit.L,
		on = function()
			nav.open("Play")
		end,
	})
	Kit.icon(play.plate, "play", w - (if compact then 34 else 44), (if compact then 60 else 84) / 2, if compact then 24 else 32, Kit.Asphalt)

	local best = 0
	for _ in p.best do
		best += 1
	end
	local rows = {
		{ "CHARACTER", "person", "Character", Catalog.worn(p.equipped, "Top").name },
		{ "SKATEBOARD", "board", "Skateboard", Catalog.worn(p.equipped, "Board").name },
		{ "COURSES", "hill", "Courses", `{best} of {#Courses.Order} timed` },
		{ "SHOP", "shop", "Shop", "" },
		{ "SETTINGS", "gear", "Settings", "" },
	}
	local y = top + (if compact then 66 else 96)
	local step = if compact then 45 else 54
	for k, row in rows do
		Kit.button(body, x, y + (k - 1) * step, w, step - 4, {
			kind = "ghost",
			text = row[1],
			icon = row[2],
			iconSize = if compact then 20 else 23,
			size = if compact then 28 else 34,
			font = Kit.Display,
			sub = row[4],
			subSize = if compact then 13 else 15,
			on = function()
				nav.open(row[3])
			end,
		})
	end

	local claim = ready()
	local by = size.Y - (if compact then 52 else 84)
	local each = (w - 16) / 3
	local small = {
		{ if claim > 0 then `Goals ({claim})` else "Goals", "goal", function()
			nav.open("Goals")
		end },
		{ "Times", "clock", function()
			nav.open("Times")
		end },
		{ "Walk", "walk", nav.walk },
	}
	for k, s in small do
		local b = Kit.button(body, x + (k - 1) * (each + 8), by, each, if compact then 38 else 46, { text = s[1], icon = s[2], size = if compact then 18 else 20, iconSize = if compact then 15 else 18, on = s[3] })
		if k == 1 and claim > 0 then
			b.label.TextColor3 = Kit.Hi
			Kit.box(b.plate, 0, 0, 4, if compact then 38 else 46, Kit.Hi)
		end
	end

	local refresh = identity(body)
	refresh()

	-- What they are riding, under the rider
	local board = Catalog.worn(p.equipped, "Board")
	local cw, ch = if compact then 262 else 360, if compact then 50 else 68
	local card = Kit.panel(body, 0, 0, cw, ch, { Position = UDim2.new(1, -(cw + x), 1, -(ch + (if compact then 14 else 38))) })
	Kit.icon(card, "board", ch * 0.52, ch / 2, ch * 0.46, Kit.Hi)
	Kit.text(card, board.name, ch + 4, if compact then 3 else 6, cw - ch - 16, if compact then 22 else 28)
	Kit.text(card, `{Catalog.worn(p.equipped, "Deck").name} graphic, {Catalog.worn(p.equipped, "Wheels").name:lower()} wheels`, ch + 4, if compact then 27 else 37, cw - ch - 16, if compact then 14 else 17, { font = Kit.Body, color = Kit.Grit })

	if p.notice then
		local nw = if compact then 300 else 400
		local n = Kit.panel(body, 0, 0, nw, 74, { Position = UDim2.new(1, -(nw + x), 1, -(74 + ch + (if compact then 24 else 52))) })
		Kit.box(n, 0, 0, 5, 74, Kit.Coral)
		Kit.text(n, p.notice, 20, 11, nw - 34, 16, { font = Kit.Body, wrap = true, h = 54 })
	end
	return { focus = play.hit, update = refresh }
end

return Home
