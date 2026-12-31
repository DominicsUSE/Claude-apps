--!nonstrict
-- The three descents, one of them up close as a model you can turn.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Folder = script.Parent
local Shared = ReplicatedStorage.Shared
local State = require(Folder.Parent.State)
local Kit = require(Folder.Kit)
local Play = require(Folder.Play)
local Relief = require(Folder.Relief)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Courses = require(Shared.Courses)
local Rules = require(Shared.Rules)
local Track = require(Shared.Track)

local CourseSelect = {}
CourseSelect.shade = 0.94

local LEVELS = { Easy = 1, Medium = 2, Hard = 3 }

function CourseSelect.build(body: Frame, args: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	if args.course then
		Play.course = args.course
		args.course = nil
	end
	local function back()
		if args.back then
			nav.open(args.back)
		else
			nav.home()
		end
	end
	local x, y = Router.header(body, "Courses", back)
	local bottom = if compact then 18 else 44
	local h = size.Y - y - bottom
	local lw = if compact then 262 else 372
	local gap = if compact then 9 else 14
	local ch = (h - gap * 2) / 3
	local cards: { [string]: any } = {}
	local px, pw = x + lw + gap * 1.6, size.X - x * 2 - lw - gap * 1.6
	local side = Kit.panel(body, px, y, pw, h, { BackgroundColor3 = Kit.Tar, ClipsDescendants = true })
	local close: (() -> ())? = nil
	local go: any = nil

	local function usable(id: string): boolean
		return ReplicatedStorage:GetAttribute("Ready_" .. id) == true
	end

	local function detail()
		if close then
			close()
		end
		side:ClearAllChildren()
		Kit.make("UICorner", { CornerRadius = UDim.new(0, Kit.Round) }, side)
		local id = Play.course
		local def, course = Courses.ById[id], Courses.get(id)
		local foot = if compact then 92 else 172
		close = Relief.show(side, 0, 0, pw, h - foot, id, if compact then 34 else 76)
		Kit.text(side, def.name, if compact then 16 else 26, if compact then 8 else 16, pw - 200, if compact then 30 else 44, { font = Kit.Display, props = { ZIndex = 3 } })
		if not compact then
			Kit.text(side, def.blurb, 26, 64, 420, 18, { font = Kit.Body, color = Kit.Grit, props = { ZIndex = 3 } })
		end
		local hint = if State.device == "touch" then "Drag to turn" elseif State.device == "gamepad" then "" else "Drag to turn, scroll to zoom"
		Kit.text(side, hint, pw - 236, if compact then 12 else 24, 210, if compact then 14 else 16, { font = Kit.Body, color = Kit.Grit, align = Kit.R, props = { ZIndex = 3 } })

		local fy = h - foot
		Kit.box(side, 0, fy, pw, foot, Kit.Asphalt, 0, { ZIndex = 2 })
		local base = Kit.box(side, 0, fy, pw, foot, nil, 0, { ZIndex = 3 })
		-- The drop, with every gate on it
		local gw = if compact then 206 else 268
		local tw = pw - gw - (if compact then 48 else 84)
		if not compact then
			local _, at = Kit.trace(base, 26, 20, tw, 74, Track.profile(course, 60), Kit.Course[id], 3, Kit.Kerb)
			for _, s in course.checkpoints do
				local u = (s - course.startS) / (course.finishS - course.startS)
				local q = at(u)
				Kit.box(base, 26 + q.X - 1, 20 + q.Y, 2, 74 - q.Y, Kit.Grit, 0, { ZIndex = 2 })
			end
			Kit.chequer(base, 26 + tw - 5, 20, 5, 2, 4, 4)
		end
		local best = State.profile.best[id]
		local facts = {
			{ string.format("%.1f km", (course.finishS - course.startS) / 1000), "Length" },
			{ `{Rules.commas(course.top - course.bottom)} m`, "Drop" },
			{ tostring(#course.checkpoints), "Gates" },
			{ if best then Rules.time(best) else "Not set", "Your best" },
		}
		local ty = if compact then 18 else 106
		local fx = if compact then 16 else 26
		for k, fact in facts do
			local fw = tw * ({ 0.25, 0.25, 0.17, 0.33 })[k]
			Kit.text(base, fact[1], fx, ty, fw, if compact then 23 else 29, { color = if k == 4 and best then Kit.Hi else Kit.Chalk })
			Kit.text(base, fact[2], fx, ty + (if compact then 27 else 32), fw, if compact then 14 else 16, { font = Kit.Body, color = Kit.Grit })
			fx += fw
		end
		go = Kit.button(base, pw - gw - (if compact then 16 else 26), if compact then 16 else 46, gw, if compact then 58 else 80, {
			kind = "primary",
			text = "Ride here",
			size = if compact then 28 else 38,
			enabled = usable(id),
			on = function()
				nav.open("Play", { course = id })
			end,
		})
		if id == "Alpine" then
			local bw = if compact then 88 else 128
			local chart = Kit.button(side, pw - bw - (if compact then 16 else 26), h - foot - (if compact then 44 else 66), bw, if compact then 36 else 48, {
				text = "Map",
				size = if compact then 20 else 26,
				on = function()
					nav.open("Chart")
				end,
			})
			chart.hit.ZIndex = 4
		end
		if not usable(id) then
			go.set(if ReplicatedStorage:GetAttribute("Failed_" .. id) then "Closed" else "Being built")
		end
	end

	local function pick(id: string)
		Play.course = id
		for other, card in cards do
			card.set(other == id)
		end
		detail()
	end

	for k, id in Courses.Order do
		local def, course = Courses.ById[id], Courses.get(id)
		local c = Kit.choice(body, x, y + (k - 1) * (ch + gap), lw, ch, "Card" .. id, function()
			if Play.course ~= id then
				pick(id)
			end
		end)
		cards[id] = c
		local th = ch * (if compact then 0.4 else 0.44)
		Kit.trace(c.plate, 0, ch - th, lw, th, Track.profile(course, 34), Kit.Course[id], if compact then 2.5 else 3.5, Kit.Kerb:Lerp(Kit.Line, 0.4))
		Kit.text(c.plate, def.name, if compact then 14 else 20, if compact then 6 else 12, lw - 30, if compact then 24 else 32)
		-- Three marks for how hard it is, filled as far as it goes
		local dy = if compact then 40 else 58
		local dx = if compact then 14 else 20
		for n = 1, 3 do
			Kit.box(c.plate, dx + (n - 1) * 15, dy, 11, 5, if n <= (LEVELS[def.difficulty] or n) then Kit.Hi else Kit.Line, 0)
		end
		Kit.text(c.plate, def.difficulty, dx + 52, dy - 8, 90, if compact then 15 else 18, { font = Kit.Strong, h = 21 })
		Kit.text(c.plate, if State.profile.best[id] then Rules.time(State.profile.best[id]) else "", lw - 120 - dx, dy - 9, 120, if compact then 19 else 23, { align = Kit.R, h = 23 })
		c.set(id == Play.course, true)
	end
	detail()
	local off = ReplicatedStorage.AttributeChanged:Connect(function(name)
		if name == "Ready_" .. Play.course and go then
			go.enable(true)
			go.set("Ride here")
		end
	end)
	return {
		focus = cards[Play.course].hit,
		back = back,
		closed = function()
			off:Disconnect()
			if close then
				close()
			end
		end,
	}
end

return CourseSelect
