--!nonstrict
-- How to ride, where, and in what weather. Races that are already filling up say so here.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Folder = script.Parent
local Shared = ReplicatedStorage.Shared
local State = require(Folder.Parent.State)
local Showroom = require(Folder.Parent.Showroom)
local Kit = require(Folder.Kit)
local Router = require(Folder.Router)
local Stage = require(Folder.Stage)
local Config = require(Shared.Config)
local Courses = require(Shared.Courses)
local Track = require(Shared.Track)
local Weather = require(Shared.Weather)

local Play = {}

local MODES = {
	{ id = "Race", icon = "goal", text = "Race", go = "Find a race", blurb = "Everyone drops together.", note = `Up to {Config.Race.MaxRiders} riders. Starts {Config.Race.LobbySeconds} seconds after the first one joins, or as soon as everyone is ready.` },
	{ id = "Time", icon = "clock", text = "Time trial", go = "Start time trial", blurb = "You against the clock.", note = "Straight to the start, with a ghost of your best run from this visit." },
	{ id = "Free", icon = "hill", text = "Free ride", go = "Start free ride", blurb = "No clock, no places.", note = "Learn the road, collect bolts and practise tricks. Nothing is timed." },
}

Play.course = "Alpine"
local mode = "Race"

-- A race filling up on this course: riders in it, seconds left, its weather.
function Play.lobby(id: string): (number, number, string?)
	local text = ReplicatedStorage:GetAttribute("Lobby_" .. id)
	if type(text) ~= "string" then
		return 0, 0, nil
	end
	local n, at, sky = text:match("^(%d+)|([%d%.]+)|(%w+)$")
	if not n then
		return 0, 0, nil
	end
	return tonumber(n) or 0, math.max((tonumber(at) or 0) - workspace:GetServerTimeNow(), 0), sky
end

local function usable(id: string): boolean
	return ReplicatedStorage:GetAttribute("Ready_" .. id) == true
end

local function skyName(id: string?): string
	for _, kind in Weather.Kinds or {} do
		if kind.id == id then
			return kind.name
		end
	end
	return "Live"
end

-- Everyone on the server and what they are up to.
local function crowd(body: Frame, x: number, y: number, w: number, h: number): () -> ()
	local plate = Kit.panel(body, x, y, w, h)
	local head = Kit.text(plate, "", 16, 10, w - 32, 20)
	local list = Kit.scroll(plate, 0, 40, w, h - 48, 0)
	local shown = ""
	return function()
		local players = Players:GetPlayers()
		table.sort(players, function(a, b)
			return a.DisplayName < b.DisplayName
		end)
		local key = {}
		for _, player in players do
			table.insert(key, player.UserId .. tostring(player.Character and player.Character:GetAttribute("Riding")))
		end
		local now = table.concat(key, " ")
		if now == shown then
			return
		end
		shown = now
		head.Text = if #players == 1 then "Only you here" else `{#players} riders here`
		plate.Size = UDim2.fromOffset(w, math.min(#players * 46 + 48, h))
		list:ClearAllChildren()
		list.CanvasSize = UDim2.fromOffset(0, #players * 46)
		list.ScrollBarThickness = if #players * 46 > h - 48 then 5 else 0
		for k, player in players do
			local ly = (k - 1) * 46
			Kit.avatar(list, 16, ly, 36, player.UserId, player.DisplayName)
			Kit.text(list, player.DisplayName, 62, ly - 1, w - 78, 19, { color = if player == Players.LocalPlayer then Kit.Hi else Kit.Chalk })
			local out = player.Character and player.Character:GetAttribute("Riding")
			Kit.text(list, if out then "On a course" else "In the village", 62, ly + 18, w - 78, 14, { font = Kit.Body, color = Kit.Grit })
		end
	end
end

function Play.build(body: Frame, args: any, nav: any): any
	local compact = Stage.compact
	local size = Stage.size
	if args.course then
		Play.course = args.course
		args.course = nil -- a redraw keeps the player's own choice
	end
	if args.mode then
		mode, args.mode = args.mode, nil
	end
	local x = if compact then 34 else 56
	local w = if compact then 540 else 700
	Kit.slab(body, "left", x + w + (if compact then 18 else 34), size)
	local _, top = Router.header(body, "Play", nav.home)
	Showroom.preview(nil, nil)
	Showroom.view(if compact then "Full" else "Side", (if compact then (x + w + size.X) / 2 + 8 else x + w + 34 + (size.X - x - w - 34) * 0.27) / size.X * 2 - 1)

	local gap = if compact then 8 else 12
	local third = (w - gap * 2) / 3
	local modes, courses, skies = {}, {}, {}
	local go: any, note: TextLabel, sky: TextLabel

	local function refresh(quick: boolean?)
		local pick = MODES[1]
		for _, m in MODES do
			modes[m.id].set(m.id == mode, quick)
			if m.id == mode then
				pick = m
			end
		end
		for id, c in courses do
			c.set(id == Play.course, quick)
			local n, left = Play.lobby(id)
			local text, color = Courses.ById[id].difficulty, Kit.Grit
			if ReplicatedStorage:GetAttribute("Failed_" .. id) then
				text, color = "Closed on this server", Kit.Coral
			elseif not usable(id) then
				text = "Being built"
			elseif n > 0 and mode == "Race" then
				text, color = `{n} waiting, {math.ceil(left)} s`, Kit.Hi
			end
			if c.status.Text ~= text then
				c.status.Text = text
			end
			c.status.TextColor3 = color
		end
		local chosen = State.setting("weather") or "Live"
		for id, c in skies do
			c.set(id == chosen, quick)
		end
		local waiting, _, theirs = Play.lobby(Play.course)
		local open = usable(Play.course)
		go.enable(open)
		go.set(if not open then "Not ready yet" elseif mode == "Race" and waiting > 0 then "Join the race" else pick.go)
		note.Text = pick.note
		if mode == "Race" and waiting > 0 and theirs then
			sky.Text = `The race that is filling up has its weather set: {skyName(theirs):lower()}.`
		else
			for _, kind in Weather.Kinds or {} do
				if kind.id == chosen then
					sky.Text = kind.blurb
				end
			end
		end
	end

	-- How
	local mh = if compact then 58 else 92
	for k, m in MODES do
		local c = Kit.choice(body, x + (k - 1) * (third + gap), top, third, mh, "Mode" .. m.id, function()
			mode = m.id
			refresh()
		end)
		modes[m.id] = c
		local s = if compact then 20 else 24
		Kit.icon(c.plate, m.icon, 14 + s / 2, if compact then 19 else 28, s)
		Kit.text(c.plate, m.text, 24 + s, if compact then 5 else 10, third - s - 30, if compact then 25 else 32)
		Kit.text(c.plate, m.blurb, 14, if compact then 32 else 52, third - 24, if compact then 14 else 17, { font = Kit.Body, color = Kit.Grit })
	end

	-- Where
	local cy = top + mh + gap
	local ch = if compact then 88 else math.clamp(size.Y - 506, 120, 280) -- the row that gives when there is room
	for k, id in Courses.Order do
		local def, course = Courses.ById[id], Courses.get(id)
		local c = Kit.choice(body, x + (k - 1) * (third + gap), cy, third, ch, "Course" .. id, function()
			Play.course = id
			refresh()
		end)
		courses[id] = c
		Kit.text(c.plate, def.name, 14, if compact then 5 else 9, third - 24, if compact then 21 else 26)
		c.status = Kit.text(c.plate, "", 14, if compact then 27 else 38, third - 24, if compact then 14 else 16, { font = Kit.Strong, color = Kit.Grit })
		local th = if compact then 30 else ch - 74
		Kit.trace(c.plate, 0, ch - th, third, th, Track.profile(course, 26), Kit.Course[id], if compact then 2.5 else 3, Kit.Line)
	end

	-- In what
	local wy = cy + ch + gap
	local kinds = Weather.Kinds or {}
	local wh = if compact then 56 else 78
	local ww = (w - gap * (#kinds - 1)) / math.max(#kinds, 1)
	for k, kind in kinds do
		local c = Kit.choice(body, x + (k - 1) * (ww + gap), wy, ww, wh, "Weather" .. kind.id, function()
			State.set("weather", kind.id)
			refresh()
		end)
		skies[kind.id] = c
		Kit.icon(c.plate, kind.id, ww / 2, if compact then 20 else 28, if compact then 22 else 30)
		Kit.text(c.plate, (kind.name:gsub(" snowfall", " snow")), 0, if compact then 34 else 48, ww, if compact then 13 else 16, { font = Kit.Strong, align = Kit.C })
	end
	sky = Kit.text(body, "", x + 2, wy + wh + (if compact then 3 else 6), w, if compact then 14 else 17, { font = Kit.Body, color = Kit.Grit })

	-- Go
	local gh = if compact then 60 else 80
	local gw = if compact then 236 else 330
	local gy = size.Y - gh - (if compact then 16 else 40)
	go = Kit.button(body, x, gy, gw, gh, {
		kind = "primary",
		text = "Find a race",
		size = if compact then 30 else 40,
		on = function()
			nav.play(Play.course, mode)
		end,
	})
	note = Kit.text(body, "", x + gw + 18, gy, w - gw - 18, if compact then 15 else 17, { font = Kit.Body, color = Kit.Grit, wrap = true, h = gh, props = { TextYAlignment = Enum.TextYAlignment.Center } })
	local people: (() -> ())? = nil
	if not compact then
		people = crowd(body, size.X - 296, 60, 240, 320)
	end
	local lw = if compact then 166 else 224
	Kit.button(body, x + w - lw, if compact then 12 else 62, lw, if compact then 40 else 48, { text = "Look at the courses", size = if compact then 16 else 20, icon = "hill", iconSize = 18, on = function()
		nav.open("Courses", { back = "Play" })
	end })

	refresh(true)
	if people then
		people()
	end
	local due = 0
	local tick = RunService.Heartbeat:Connect(function(dt)
		due -= dt
		if due <= 0 then
			due = 0.5
			refresh()
			if people then
				people()
			end
		end
	end)
	return {
		focus = go.hit,
		back = nav.home,
		closed = function()
			tick:Disconnect()
		end,
	}
end

return Play
