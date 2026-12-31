--!nonstrict
-- Every run on a course: lobbies, countdowns, progress, finishes and payouts.
-- The server follows each rider with the same track maths the client rides on,
-- so gates, bolts, shortcuts and times are observed here and never reported in.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Config = require(Shared.Config)
local Courses = require(Shared.Courses)
local Net = require(Shared.Net)
local Rules = require(Shared.Rules)
local Track = require(Shared.Track)
local Tricks = require(Shared.Tricks)
local CourseWorld = require(script.Parent.CourseWorld)
local Profiles = require(script.Parent.Profiles)
local Riders = require(script.Parent.Riders)
local Times = require(script.Parent.Times)

local C = Config.Race
local LOAD_SECONDS = 2.2 -- time to stream the start in before the beats begin
local TOP = Config.Ride.MaxSpeed * C.SpeedTolerance

export type Rider = {
	player: Player,
	session: Session,
	ready: boolean,
	lat: number,
	path: any,
	i: number,
	s: number,
	budget: number, -- studs of progress this rider may still claim
	cp: number, -- next gate
	splits: { number },
	started: boolean,
	lag: number,
	ms: number?,
	place: number?,
	dnf: string?,
	picked: { [number]: boolean },
	pickups: number,
	score: number,
	landed: number,
	seen: { [string]: number },
	air: number,
	lastAir: number,
	lastAirAt: number,
	falls: number,
	shortcuts: number,
	cut: { [any]: boolean },
	off: number,
	grace: number,
	recoverAt: number,
	stand: number,
	paid: boolean,
}

export type Session = {
	id: number,
	course: any,
	mode: string,
	weather: string, -- what the first rider in asked for
	state: string, -- "lobby" | "countdown" | "live" | "over"
	riders: { [Player]: Rider },
	opened: number,
	startAt: number,
	closeAt: number?,
	finished: number,
	field: number,
	rows: { any }, -- riders who left early still show on the sheet
}

local Sessions = {}
Sessions.Ready = {} :: { [string]: boolean } -- courses that are built
Sessions.ToHub = nil :: ((Player) -> ())?

local active: { [number]: Session } = {}
local lobbies: { [string]: Session } = {}
local where: { [Player]: Rider } = {}
local nextId = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

local function tell(player: Player, name: string, payload: any?)
	Net.Event:FireClient(player, name, payload)
end

local function tellAll(session: Session, name: string, payload: any?)
	for player in session.riders do
		tell(player, name, payload)
	end
end

function Sessions.of(player: Player): Rider?
	return where[player]
end

local function count(session: Session): number
	local n = 0
	for _ in session.riders do
		n += 1
	end
	return n
end

-- Anyone at the summit can see which races are filling up: "riders|starts at", or nothing.
local function post(courseId: string)
	local session = lobbies[courseId]
	local n = if session and session.state == "lobby" then count(session) else 0
	ReplicatedStorage:SetAttribute("Lobby_" .. courseId, if n > 0 then `{n}|{math.floor((session.opened + C.LobbySeconds) * 10) / 10}|{session.weather}` else nil)
end

local function newRider(player: Player, session: Session): Rider
	return {
		player = player,
		session = session,
		ready = false,
		lat = 0,
		path = session.course.main,
		i = 1,
		s = 0,
		budget = 0,
		cp = 1,
		splits = {},
		started = false,
		lag = 0,
		picked = {},
		pickups = 0,
		score = 0,
		landed = 0,
		seen = {},
		air = 0,
		lastAir = 0,
		lastAirAt = 0,
		falls = 0,
		shortcuts = 0,
		cut = {},
		off = 0,
		grace = 0,
		recoverAt = 0,
		stand = 4,
		paid = false,
	}
end

---------------------------------------------------------------- lobby

local function sendLobby(session: Session)
	local riders = {}
	for player, rider in session.riders do
		table.insert(riders, { id = player.UserId, name = player.DisplayName, ready = rider.ready })
	end
	table.sort(riders, function(a, b)
		return a.name < b.name
	end)
	tellAll(session, "Lobby", { course = session.course.id, weather = session.weather, riders = riders, startsAt = session.opened + C.LobbySeconds, max = C.MaxRiders })
	post(session.course.id)
end

local function slot(session: Session, k: number): number
	-- Widest grid the start straight allows, centre first.
	local half = session.course.main.half[1] - 5
	local gap = math.min(5, half * 2 / C.MaxRiders)
	return (if k % 2 == 0 then 1 else -1) * (k // 2) * gap
end

local function begin(session: Session)
	session.state = "countdown"
	-- A field of riders is introduced before the beats. On your own you go straight to them.
	session.startAt = now() + LOAD_SECONDS + C.CountdownSeconds + (if session.mode == "Race" and count(session) > 1 then C.IntroSeconds else 0)
	if lobbies[session.course.id] == session then
		lobbies[session.course.id] = nil
		post(session.course.id)
	end
	local list = {}
	local k = 0
	for player, rider in session.riders do
		k += 1
		rider.lat = slot(session, k)
		table.insert(list, { id = player.UserId, name = player.DisplayName, lat = rider.lat, slot = k })
	end
	session.field = k
	for player, rider in session.riders do
		local profile = Profiles.get(player)
		local at = Track.point(session.course.main, session.course.startS, rider.lat)
		tell(player, "Start", {
			id = session.id,
			course = session.course.id,
			mode = session.mode,
			weather = session.weather,
			startAt = session.startAt,
			lat = rider.lat,
			riders = list,
			best = if profile then profile.data.best[session.course.id] else nil,
			bestSplits = if profile then profile.data.splits[session.course.id] else nil,
		})
		CourseWorld.visit(player, session.course.id)
		task.spawn(function()
			-- A dropped streaming request only means scenery arrives a moment late.
			pcall(function()
				player:RequestStreamAroundAsync(at.Position, 5)
			end)
		end)
		task.delay(0.45, function()
			-- Half a second lets the client's wipe cover the jump.
			if where[player] ~= rider or not player.Character then
				return
			end
			Riders.mount(player, if profile then profile.data.equipped else {})
			rider.stand = Riders.standing(player.Character)
			Riders.move(player, at * CFrame.new(0, rider.stand, 0) * CFrame.Angles(0, -math.pi / 2, 0), true)
			local wait = session.startAt - now() - 0.35
			task.delay(math.max(wait, 0), function()
				if where[player] == rider then
					Riders.letGo(player)
				end
			end)
		end)
	end
end

local function open(course: any, mode: string, weather: string): Session
	nextId += 1
	local session: Session = {
		id = nextId,
		course = course,
		mode = mode,
		weather = weather,
		state = "lobby",
		riders = {},
		opened = now(),
		startAt = math.huge,
		finished = 0,
		field = 0,
		rows = {},
	}
	active[session.id] = session
	return session
end

function Sessions.join(player: Player, courseId: string, mode: string, weather: string): (boolean, string?)
	if not Sessions.Ready[courseId] then
		return false, "That course is still being built. Try again in a few seconds."
	end
	if not Riders.root(player) then
		return false, "Your character is still loading. Try again in a second."
	end
	Sessions.leave(player, true)
	if mode == "Race" and player.Character and player.Character:GetAttribute("Riding") and Sessions.ToHub then
		Sessions.ToHub(player) -- wait for the grid at the summit, not in the finish area
	end
	local course = Courses.get(courseId)
	local session: Session
	if mode == "Race" then
		local lobby = lobbies[courseId]
		if not lobby or lobby.state ~= "lobby" or count(lobby) >= C.MaxRiders then
			lobby = open(course, mode, weather)
			lobbies[courseId] = lobby
		end
		session = lobby
	else
		session = open(course, mode, weather)
	end
	local rider = newRider(player, session)
	session.riders[player] = rider
	where[player] = rider
	if mode == "Race" then
		sendLobby(session)
	else
		begin(session)
	end
	return true, nil
end

function Sessions.ready(player: Player): boolean
	local rider = where[player]
	if not rider or rider.session.state ~= "lobby" then
		return false
	end
	rider.ready = not rider.ready
	sendLobby(rider.session)
	return true
end

---------------------------------------------------------------- results

local function rowFor(rider: Rider): any
	return {
		id = rider.player.UserId,
		name = rider.player.DisplayName,
		ms = rider.ms,
		place = rider.place,
		out = rider.dnf,
		score = rider.score,
		s = math.floor(rider.s),
	}
end

local function sheet(session: Session): { any }
	local rows = table.clone(session.rows)
	for _, rider in session.riders do
		table.insert(rows, rowFor(rider))
	end
	table.sort(rows, function(a, b)
		if a.place and b.place then
			return a.place < b.place
		elseif a.place or b.place then
			return a.place ~= nil
		end
		return a.s > b.s
	end)
	return rows
end

-- Pays the rider once, whatever way the run ended.
local function pay(rider: Rider): any
	if rider.paid then
		return nil
	end
	rider.paid = true
	local session = rider.session
	local profile = Profiles.get(rider.player)
	if not profile then
		return nil
	end
	local data = profile.data
	local courseId = session.course.id
	local previous = data.best[courseId]
	-- Faster than the speed cap all the way down is not a run anybody rode.
	local course = session.course
	local floorMs = (course.finishS - course.startS) / Config.Ride.MaxSpeed * 1000
	local finished = rider.ms ~= nil and rider.ms >= floorMs
	local payout = Rules.payout({
		finished = finished,
		place = rider.place or 99,
		riders = session.field,
		timeMs = rider.ms or 0,
		previousBest = previous,
		pickups = rider.pickups,
		trickScore = rider.score,
		mode = session.mode,
	})
	local levelBefore = Rules.level(data.xp)
	local xpBefore = data.xp
	data.bolts = math.min(data.bolts + payout.bolts, Config.Rewards.MaxBolts)
	data.xp += payout.xp
	Profiles.count(data, "pickups", rider.pickups)
	Profiles.count(data, "tricks", rider.landed)
	Profiles.count(data, "trickScore", rider.score)
	Profiles.count(data, "shortcuts", rider.shortcuts)
	if finished then
		Profiles.count(data, "finishes", 1)
		Profiles.countCourse(data, courseId)
		if rider.falls == 0 then
			Profiles.count(data, "cleanRuns", 1)
		end
		if session.mode == "Race" and rider.place == 1 and session.field >= 2 then
			Profiles.count(data, "wins", 1)
		end
		if session.mode ~= "Free" then
			if payout.best then
				data.best[courseId] = rider.ms :: number
				data.splits[courseId] = table.clone(rider.splits)
				if not payout.firstClear then
					Profiles.count(data, "bests", 1)
				end
			end
			Times.submit(rider.player, courseId, rider.ms :: number, profile.saving)
		end
	end
	Profiles.touch(profile)
	return {
		lines = payout.lines,
		bolts = payout.bolts,
		xp = payout.xp,
		xpBefore = xpBefore,
		levelBefore = levelBefore,
		level = Rules.level(data.xp),
		best = payout.best and session.mode ~= "Free",
		firstClear = payout.firstClear and session.mode ~= "Free",
		previousBest = previous,
	}
end

local function showResults(rider: Rider)
	local session = rider.session
	local reward = pay(rider)
	tell(rider.player, "Results", {
		id = session.id,
		course = session.course.id,
		mode = session.mode,
		ms = rider.ms,
		place = rider.place,
		field = session.field,
		out = rider.dnf,
		splits = rider.splits,
		falls = rider.falls,
		tricks = rider.landed,
		score = rider.score,
		pickups = rider.pickups,
		shortcuts = rider.shortcuts,
		reward = reward,
		rows = sheet(session),
		open = session.state == "live",
	})
end

local function refreshSheet(session: Session)
	tellAll(session, "Rows", { id = session.id, rows = sheet(session), open = session.state == "live" })
end

local function settle(session: Session)
	-- Over once nobody is still riding.
	if session.state ~= "live" then
		return
	end
	for _, rider in session.riders do
		if not rider.ms and not rider.dnf then
			return
		end
	end
	session.state = "over"
	refreshSheet(session)
end

local function dnf(rider: Rider, reason: string)
	if rider.ms or rider.dnf then
		return
	end
	rider.dnf = reason
	showResults(rider)
end

local function finish(rider: Rider, ms: number)
	local session = rider.session
	rider.ms = math.floor(ms + 0.5)
	session.finished += 1
	rider.place = session.finished
	tell(rider.player, "Finish", { ms = rider.ms, place = rider.place, field = session.field })
	if session.mode == "Race" and session.finished == 1 and session.field > 1 then
		session.closeAt = now() + C.GraceAfterFirstFinish
		tellAll(session, "Closing", { at = session.closeAt })
	end
	showResults(rider)
	refreshSheet(session)
	settle(session)
end

---------------------------------------------------------------- following riders

-- Somewhere clear of ramps, gaps and barriers, a little behind where they fell.
local function safeSpot(course: any, s: number): (number, number)
	s = math.clamp(s - 18, course.startS, course.finishS - 40)
	for _, ramp in course.ramps do
		if ramp.path == course.main and s > ramp.s0 - 40 and s < ramp.s0 + ramp.len + 4 then
			s = math.max(ramp.s0 - 70, course.startS)
		end
	end
	local best, bestRoom = 0, -1
	local half = Track.halfAt(course.main, s) - 6
	for _, lat in { 0, -0.5, 0.5, -0.85, 0.85 } do
		local x = lat * half
		local room = 40
		for _, o in course.obstacles do
			if o.path == course.main and o.s > s - 10 and o.s < s + 110 then
				local reach = o.hl + math.abs(o.sway)
				room = math.min(room, math.abs(x - o.lat) - reach)
			end
		end
		if room > bestRoom + 1 then
			best, bestRoom = x, room
		end
	end
	return s, best
end

function Sessions.recover(player: Player, fell: boolean): (boolean, any)
	local rider = where[player]
	if not rider or rider.session.state ~= "live" or rider.ms or rider.dnf then
		return false, "Nothing to reset right now."
	end
	local t = now()
	if t < rider.recoverAt then
		return false, "Reset is cooling down."
	end
	rider.recoverAt = t + (if fell then 0.8 else Config.Ride.ResetCooldown)
	local s, lat = safeSpot(rider.session.course, rider.s)
	rider.falls += 1
	rider.path = rider.session.course.main
	rider.i = Track.split(rider.path, s)
	rider.s = s
	rider.budget = TOP * 0.5
	rider.off, rider.air = 0, 0
	rider.grace = t + 1.6
	return true, { s = s, lat = lat }
end

local function force(rider: Rider)
	rider.recoverAt = 0
	local ok, spot = Sessions.recover(rider.player, true)
	if ok then
		tell(rider.player, "Recover", spot)
	end
end

function Sessions.trick(player: Player, arg: any): (boolean, any)
	local rider = where[player]
	if not rider or rider.session.state ~= "live" or rider.ms or type(arg) ~= "table" or type(arg.ids) ~= "table" then
		return false, nil
	end
	local ids = {}
	local needed, whole = 0, 0
	for k = 1, Tricks.MaxCombo do
		local id = arg.ids[k]
		local spec = if type(id) == "string" then Tricks.List[id] else nil
		if not spec then
			break
		end
		table.insert(ids, id)
		needed += spec.time * Config.Ride.TrickSaveFraction
		whole += spec.time
	end
	-- Only pays for hang time the server saw, and only once per jump.
	local t = now()
	local air = rider.air
	if rider.lastAir > air and t - rider.lastAirAt < 1.5 then
		air = rider.lastAir
	end
	if air < (if #ids == 0 then Tricks.OllieAir - 0.15 else 0.3) or needed > air + 0.35 then
		return false, nil
	end
	rider.lastAir, rider.lastAirAt = 0, 0
	rider.air = 0
	-- A landing is only clean if there was time to finish what they say they did.
	local clean = arg.clean == true and whole <= air + 0.25
	local score, combo = Tricks.score(ids, air, clean, rider.seen)
	rider.score += score
	rider.landed += #ids
	return true, { score = score, total = rider.score, combo = combo, clean = clean, count = rider.landed }
end

local function gates(rider: Rider, before: number, after: number, t0: number, t1: number)
	local session = rider.session
	local course = session.course
	while rider.cp <= #course.checkpoints and after >= course.checkpoints[rider.cp] do
		local gate = course.checkpoints[rider.cp]
		local x = math.clamp((gate - before) / math.max(after - before, 1e-3), 0, 1)
		local ms = math.max((t0 + (t1 - t0) * x - session.startAt - rider.lag) * 1000, 1)
		rider.splits[rider.cp] = math.floor(ms + 0.5)
		rider.cp += 1
		if rider.cp > #course.checkpoints then
			finish(rider, ms)
			return
		end
		local place = 1
		for _, other in session.riders do
			if other ~= rider and other.cp > rider.cp or (other ~= rider and other.cp == rider.cp and (other.splits[rider.cp - 1] or math.huge) < ms) then
				place += 1
			end
		end
		tell(rider.player, "Checkpoint", { index = rider.cp - 1, count = #course.checkpoints, ms = rider.splits[rider.cp - 1], place = place })
	end
end

local function pickups(rider: Rider, before: number, after: number, lat: number, h: number)
	local course = rider.session.course
	local got = 0
	for _, b in course.bolts do
		if b.path == rider.path and b.s > before - 5 and b.s < after + 4 and not rider.picked[b.id] then
			if math.abs(b.lat - lat) < 4.4 and math.abs(b.h + 1 - (h - rider.stand + 2.6)) < 6.5 then
				rider.picked[b.id] = true
				got += 1
			end
		end
	end
	if got > 0 then
		rider.pickups += got
		tell(rider.player, "Bolts", rider.pickups)
	end
end

local function follow(rider: Rider, t: number, dt: number)
	local session = rider.session
	local course = session.course
	local root = Riders.root(rider.player)
	if not root then
		return
	end
	if not rider.started then
		rider.started = true
		rider.path = course.main
		rider.i = Track.split(course.main, course.startS)
		rider.s = course.startS
		rider.budget = 30
		rider.off = 0
		-- Positions arrive late by one trip; do not charge that to the rider.
		local ok, ping = pcall(function()
			return rider.player:GetNetworkPing()
		end)
		rider.lag = if ok and type(ping) == "number" then math.clamp(ping / 2, 0, 0.1) else 0
	end
	rider.budget = math.min(rider.budget + TOP * dt * (if rider.path == course.main then 1 else 1.6), TOP * 1.2)

	local path, i, f, lat, h = Track.resolve(course, rider.path, root.Position, rider.i, 7)
	if not path or h < -30 or h > 90 then
		if t > rider.grace then
			rider.off += dt
			if rider.off > C.OffTrackSeconds then
				force(rider)
			end
		end
		return
	end
	local s = (i - 1 + f) * Track.DS
	local ds = s - rider.s
	if ds > rider.budget then
		-- Too far, too fast. Ignored; if it does not come back in line, put back.
		if t > rider.grace then
			rider.off += dt
			if rider.off > C.OffTrackSeconds * 0.5 then
				force(rider)
			end
		end
		return
	end
	rider.off = 0
	rider.budget -= math.max(ds, 0)
	local before = rider.s
	if path ~= rider.path and path ~= course.main and not rider.cut[path] then
		rider.cut[path] = true
	elseif path == course.main and rider.path ~= course.main and i > rider.path.i1 - 25 then
		rider.shortcuts += 1
		tell(rider.player, "Shortcut", { name = rider.path.name })
	end
	rider.path, rider.i, rider.s = path, i, s

	-- Hang time
	local above = h - Track.lift(course, path, s, lat) - rider.stand
	if above > 0.9 or Track.isGap(path, s) then
		rider.air += dt
	elseif rider.air > 0 then
		if rider.air > 0.2 then
			rider.lastAir, rider.lastAirAt = rider.air, t
		end
		rider.air = 0
	end

	if s > before then
		pickups(rider, before, s, lat, h)
		gates(rider, before, s, t - dt, t)
	end
end

local function tick(dt: number)
	local t = now()
	for id, session in active do
		if count(session) == 0 then
			active[id] = nil
			if lobbies[session.course.id] == session then
				lobbies[session.course.id] = nil
				post(session.course.id)
			end
			continue
		end
		if session.state == "lobby" then
			local all = true
			for _, rider in session.riders do
				all = all and rider.ready
			end
			if t >= session.opened + C.LobbySeconds or all or count(session) >= C.MaxRiders then
				begin(session)
			end
		elseif session.state == "countdown" then
			if t >= session.startAt then
				session.state = "live"
				-- Whoever left during the countdown never raced.
				local field = count(session)
				if field ~= session.field then
					session.field = field
					tellAll(session, "Field", field)
				end
			end
		elseif session.state == "live" then
			for _, rider in table.clone(session.riders) do
				if not rider.ms and not rider.dnf then
					follow(rider, t, dt)
				end
			end
			local late = session.closeAt and t > session.closeAt
			if session.mode ~= "Free" and (late or t > session.startAt + C.CourseTimeout) then
				for _, rider in table.clone(session.riders) do
					dnf(rider, "Out of time")
				end
				settle(session)
			end
		end
	end
end

local function standings()
	for _, session in active do
		if session.state == "live" and session.field > 1 then
			local at: { [string]: number } = {}
			for player, rider in session.riders do
				at[tostring(player.UserId)] = if rider.place then 1e6 - rider.place else math.floor(rider.s * 10) / 10
			end
			for player in session.riders do
				Net.Standings:FireClient(player, at)
			end
		end
	end
end

---------------------------------------------------------------- leaving

-- `moving` means straight into another run, so skip the trip to the hub.
function Sessions.leave(player: Player, moving: boolean?)
	local rider = where[player]
	if not rider then
		return
	end
	where[player] = nil
	local session = rider.session
	session.riders[player] = nil
	player.ReplicationFocus = nil
	if session.state == "live" or session.state == "over" then
		if not rider.ms and not rider.dnf then
			rider.dnf = "Left the run"
		end
		pay(rider)
		if session.field > 1 then
			table.insert(session.rows, rowFor(rider))
			refreshSheet(session)
		end
		settle(session)
	elseif session.state == "lobby" then
		sendLobby(session)
	end
	if not moving and Sessions.ToHub then
		Sessions.ToHub(player)
	end
end

function Sessions.watch(player: Player, id: any): boolean
	local rider = where[player]
	if not rider or not (rider.ms or rider.dnf) then
		return false
	end
	for other in rider.session.riders do
		if other.UserId == id and other ~= player then
			-- A rider touches nothing and is held up by their own client, which now looks elsewhere.
			local own = Riders.root(player)
			if own then
				own.Anchored = true
			end
			player.ReplicationFocus = Riders.root(other)
			return true
		end
	end
	player.ReplicationFocus = nil
	return false
end

-- A character that respawned mid-run goes straight back on its board.
function Sessions.respawned(player: Player): boolean
	local rider = where[player]
	if not rider or rider.session.state == "lobby" then
		return false
	end
	local profile = Profiles.get(player)
	Riders.mount(player, if profile then profile.data.equipped else {})
	if player.Character then
		rider.stand = Riders.standing(player.Character)
	end
	if rider.session.state == "live" and not rider.ms and not rider.dnf then
		force(rider)
		Riders.letGo(player)
	else
		local course = rider.session.course
		local at = Track.point(course.main, if rider.ms then course.finishS + 60 else course.startS, rider.lat)
		Riders.move(player, at * CFrame.new(0, rider.stand, 0) * CFrame.Angles(0, -math.pi / 2, 0), rider.session.state == "countdown")
		if rider.session.state == "countdown" then
			task.delay(math.max(rider.session.startAt - now() - 0.35, 0), Riders.letGo, player)
		end
	end
	return true
end

function Sessions.start()
	local acc, slow = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 1 / C.TrackHz then
			tick(acc)
			acc = 0
		end
		slow += dt
		if slow >= 1 / C.StandingsHz then
			slow = 0
			standings()
		end
	end)
end

return Sessions
