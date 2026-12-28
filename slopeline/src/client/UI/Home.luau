--!strict
-- The signpost at the summit.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local State = require(Folder.Parent.State)
local Kit = require(Folder.Kit)
local Stage = require(Folder.Stage)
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

local function riderPlate(body: Frame)
	local p = State.profile
	local compact = Stage.compact
	local w, h = if compact then 250 else 300, if compact then 62 else 78
	local plate = Kit.box(body, 0, 0, w, h, Kit.Asphalt, 12, { Position = UDim2.new(1, -(w + (if compact then 34 else 56)), 0, if compact then 14 else 60), BackgroundTransparency = 0.08 })
	local level = Rules.level(p.xp)
	local side = h - 20
	Kit.shield(plate, 10, 10, side, level)
	local left = side + 24
	Kit.text(plate, game:GetService("Players").LocalPlayer.DisplayName, left, if compact then 6 else 10, w - left - 12, if compact then 21 else 25)
	local low, high = Rules.xpFor(level), Rules.xpFor(level + 1)
	Kit.meter(plate, left, h - (if compact then 27 else 34), w - left - 14, 6, (p.xp - low) / (high - low))
	Kit.text(plate, `{Rules.commas(high - p.xp)} xp to level {level + 1}`, left, h - (if compact then 21 else 27), w - left - 12, if compact then 13 else 15, { font = Kit.Body, color = Kit.Grit })
end

function Home.build(body: Frame, _: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	local p = State.profile

	-- Enough shade behind the signs to read them over bright snow
	local wash = Kit.make("Frame", { Size = UDim2.new(0, size.X * 0.62, 1.2, 0), Position = UDim2.fromScale(-0.04, -0.1), BackgroundColor3 = Kit.Asphalt, ZIndex = -1 }, body)
	Kit.make("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.18), NumberSequenceKeypoint.new(0.5, 0.5), NumberSequenceKeypoint.new(1, 1) }) }, wash)

	local x = if compact then 40 else 84
	local w = if compact then 372 else 408
	-- The post the signs hang from
	local post = Kit.box(body, x + (if compact then 40 else 54), if compact then 60 else 96, 14, size.Y + 60, Kit.Line, 0, { ZIndex = 0 })
	Kit.box(post, 3, 0, 3, size.Y + 60, Kit.Grit, 0)

	local top: number
	if compact then
		Kit.mark(body, x + 180, 40, 66)
		Kit.text(body, "Slopeline", x + 222, 12, 260, 50)
		top = 86
	else
		Kit.mark(body, x + 61, 130, 144)
		Kit.text(body, "Slopeline", x + 148, 84, 420, 88)
		top = 224
	end

	local first = Kit.button(body, x, top, w, if compact then 76 else 88, {
		kind = "primary",
		text = "Drop in",
		size = if compact then 40 else 48,
		align = Kit.L,
		on = function()
			nav.open("Courses")
		end,
	})
	-- Chevrons, like the ones on a sharp bend
	for k = 0, 2 do
		for _, s in { -1, 1 } do
			Kit.box(first.plate, 0, 0, 7, if compact then 21 else 25, Kit.Asphalt, 0, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(1, -(if compact then 86 else 98) + k * 22, 0.5, s * (if compact then 7.4 else 8.8)),
				Rotation = s * 45,
			})
		end
	end

	local claim = ready()
	local best = 0
	for _ in p.best do
		best += 1
	end
	local signs = {
		{ "Garage", `{Rules.commas(p.bolts)} bolts`, "Garage" },
		{ "Goals", if claim > 0 then `{claim} to collect` else "3 today", "Goals" },
		{ "Times", if best > 0 then `{best} of 3 set` else "None set", "Times" },
		{ "Settings", "", "Settings" },
	}
	local y = top + (if compact then 90 else 104)
	local buttons = {}
	for k, s in signs do
		local bx, by, bw, bh = x, y, w - 44, 56
		if compact then
			bw, bh = (w - 10) / 2, 50
			bx, by = x + ((k - 1) % 2) * (bw + 10), y + ((k - 1) // 2) * (bh + 11)
		else
			by = y + (k - 1) * 69
		end
		buttons[k] = Kit.button(body, bx, by, bw, bh, {
			text = s[1],
			sub = s[2],
			size = if compact then 23 else 28,
			subSize = if compact then 14 else 17,
			on = function()
				nav.open(s[3])
			end,
		})
	end
	if claim > 0 then
		(buttons[2].sub :: TextLabel).TextColor3 = Kit.Hi
	end
	Kit.button(body, x, y + (if compact then 122 else 276), if compact then w else w - 44, if compact then 46 else 50, {
		text = "Walk around the summit",
		size = if compact then 20 else 22,
		align = Kit.L,
		on = nav.walk,
	})

	riderPlate(body)
	if p.notice then
		local nw = if compact then 330 else 400
		local n = Kit.box(body, 0, 0, nw, 74, Kit.Asphalt, 10, { Position = UDim2.new(1, -(nw + (if compact then 34 else 56)), 1, -(if compact then 92 else 118)) })
		Kit.box(n, 0, 12, 5, 50, Kit.Coral, 2)
		Kit.text(n, p.notice, 20, 11, nw - 34, 16, { font = Kit.Body, wrap = true, h = 54 })
	end
	return {
		focus = first.hit,
		update = function()
			for k, s in { `{Rules.commas(State.profile.bolts)} bolts` } do
				buttons[k].note(s)
			end
		end,
	}
end

return Home
