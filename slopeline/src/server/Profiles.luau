--!nonstrict
-- Player saves. One in-memory profile per player, claimed with a session lock.
-- A profile that could not be claimed is never written back, so a bad load
-- can never overwrite somebody's real progress.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage").Shared
local Config = require(Shared.Config)
local Catalog = require(Shared.Catalog)
local Weather = require(Shared.Weather)

local D = Config.Data
local VERSION = 2 -- 2: the wardrobe was remade; see Catalog.Renamed

export type Data = {
	v: number,
	bolts: number,
	xp: number,
	owned: { [string]: boolean },
	equipped: { [string]: string },
	dyes: { [string]: { number } }, -- item id to its two colours, for items somebody has recoloured
	best: { [string]: number },
	splits: { [string]: { number } }, -- gate times of each best run
	daily: { day: number, progress: { [string]: number }, claimed: { [string]: boolean }, courses: { [string]: boolean } },
	stats: { [string]: number },
	settings: { [string]: any },
	tutorialDone: boolean,
}

export type Profile = { player: Player, data: Data, saving: boolean, notice: string?, dirty: boolean, busy: boolean, released: boolean, token: string }

local Profiles = {}
Profiles.Changed = nil :: ((Player) -> ())?

local loaded: { [Player]: Profile } = {}
local server = if game.JobId ~= "" then game.JobId else HttpService:GenerateGUID(false)
-- Final saves still on their way out, by UserId. A profile leaves `loaded` before its last write lands.
local leaving: { [number]: number } = {}
local store: DataStore? = nil

local skies = {}
for _, kind in Weather.Kinds do
	skies[kind.id] = true
end

-- Bounds for everything a client may put in its settings: the default, then the lowest and
-- highest number, or for a word the set of words allowed.
Profiles.Settings = {
	ambience = { 0.7, 0, 1 },
	effects = { 0.8, 0, 1 },
	hudScale = { 1, 0.8, 1.3 },
	sensitivity = { 1, 0.5, 1.6 },
	speedFov = { true },
	shake = { true },
	reducedMotion = { false },
	mph = { false },
	invert = { false },
	ghost = { true },
	scenery = { true },
	graphics = { 0, 0, 5 }, -- 0 is automatic; see the client's Gfx
	hints = { true },
	camera = { 0, 0, 2 }, -- chase, close, wide
	topMark = { true }, -- the fastest you have been this run, on the speedometer
	weather = { "Live", skies },
	steering = { "Slide", { Slide = true, Buttons = true } }, -- touch screens
	touchScale = { 1, 0.75, 1.35 },
} :: { [string]: { any } }
-- Where somebody has moved their touch controls to, in design pixels from where they start.
for _, name in { "Steer", "Jump", "Tuck", "Brake", "Tricks" } do
	Profiles.Settings["at" .. name .. "X"] = { 0, -500, 500 }
	Profiles.Settings["at" .. name .. "Y"] = { 0, -340, 340 }
end

-- A new save. Whatever costs nothing is owned from the start, and `seed` picks a first look.
local function fresh(seed: number): Data
	local owned = {}
	for id, item in Catalog.Items do
		if item.price == 0 then
			owned[id] = true
		end
	end
	return {
		v = VERSION,
		bolts = 0,
		xp = 0,
		owned = owned,
		equipped = Catalog.starter(seed),
		dyes = {},
		best = {},
		splits = {},
		daily = { day = 0, progress = {}, claimed = {}, courses = {} },
		stats = {},
		settings = {},
		tutorialDone = false,
	}
end

local function whole(value: any, low: number, high: number): number
	if type(value) ~= "number" or value ~= value then
		return low
	end
	return math.clamp(math.floor(value), low, high)
end

-- Rebuilds a stored table field by field; anything odd falls back to a default.
local function clean(raw: any, seed: number): Data
	local data = fresh(seed)
	if type(raw) ~= "table" then
		return data
	end
	data.bolts = whole(raw.bolts, 0, Config.Rewards.MaxBolts)
	data.xp = whole(raw.xp, 0, 1e9)
	data.tutorialDone = raw.tutorialDone == true
	for id in if type(raw.owned) == "table" then raw.owned else {} do
		id = Catalog.current(id)
		if id then
			data.owned[id] = true
		end
	end
	for _, id in if type(raw.equipped) == "table" then raw.equipped else {} do
		id = Catalog.current(id)
		if id and data.owned[id] then
			data.equipped[Catalog.Items[id].slot] = id
		end
	end
	-- Colours are places in a list, and the list changed along with the wardrobe
	if raw.v == VERSION then
		for id, dye in if type(raw.dyes) == "table" then raw.dyes else {} do
			if type(dye) == "table" then
				Profiles.applyDye(data, id, dye[1], dye[2])
			end
		end
	end
	for id, ms in if type(raw.best) == "table" then raw.best else {} do
		if type(ms) == "number" and ms > 0 then
			data.best[id] = math.floor(ms)
		end
	end
	for id, list in if type(raw.splits) == "table" then raw.splits else {} do
		if type(list) == "table" and data.best[id] then
			data.splits[id] = list
		end
	end
	for name, n in if type(raw.stats) == "table" then raw.stats else {} do
		data.stats[name] = whole(n, 0, 1e12)
	end
	local daily = raw.daily
	if type(daily) == "table" then
		data.daily.day = whole(daily.day, 0, 1e6)
		for key, target in { progress = data.daily.progress, claimed = data.daily.claimed, courses = data.daily.courses } :: { [string]: any } do
			for k, v in if type(daily[key]) == "table" then daily[key] else {} do
				target[k] = v
			end
		end
	end
	for name, value in if type(raw.settings) == "table" then raw.settings else {} do
		Profiles.applySetting(data, name, value)
	end
	return data
end

-- Recolours one item. Both colours must be places in that item's own list.
function Profiles.applyDye(data: Data, id: any, main: any, second: any): boolean
	local item = if type(id) == "string" then Catalog.Items[id] else nil
	local spec = item and Catalog.Dyes[item.slot]
	if not spec or not item.dye or not data.owned[id] then
		return false
	end
	for _, n in { main, second } do
		if type(n) ~= "number" or n % 1 ~= 0 or not spec.colors[n] then
			return false
		end
	end
	data.dyes[id] = { main, second }
	return true
end

function Profiles.applySetting(data: Data, name: any, value: any): boolean
	local spec = Profiles.Settings[name]
	if not spec or type(value) ~= type(spec[1]) then
		return false
	end
	if type(value) == "number" then
		if value ~= value then
			return false
		end
		data.settings[name] = math.clamp(math.round(value * 100) / 100, spec[2], spec[3])
	elseif type(value) == "string" then
		if not spec[2][value] then
			return false
		end
		data.settings[name] = value
	else
		data.settings[name] = value
	end
	return true
end

local function retry(attempts: number, action: () -> any): (boolean, any)
	local pause = 1
	local result: any = nil
	for attempt = 1, attempts do
		local ok
		ok, result = pcall(action)
		if ok then
			return true, result
		end
		if attempt < attempts then
			task.wait(pause)
			pause *= 2
		end
	end
	return false, result
end

local function key(player: Player): string
	return "u_" .. player.UserId
end

local function openStore(): DataStore?
	if store then
		return store
	end
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(D.StoreName)
	end)
	if ok then
		store = result
	end
	return store
end

local function claim(player: Player, token: string): (string, any)
	local ds = openStore()
	if not ds then
		return "down", nil
	end
	for attempt = 1, 7 do
		local taken = false
		local ok, result = retry(if attempt == 1 then 3 else 2, function()
			taken = false
			return ds:UpdateAsync(key(player), function(old: any)
				local value = old or { v = VERSION }
				local lock = value.lock
				if lock and lock.server ~= server and os.time() - (lock.at or 0) < D.LockStaleSeconds then
					taken = true
					return nil
				end
				value.lock = { id = token, server = server, at = os.time() }
				return value
			end)
		end)
		if not ok then
			warn("Slopeline: could not load a save:", result)
			return "down", nil
		end
		if not taken then
			return "ok", result
		end
		if player.Parent ~= Players then
			return "gone", nil
		end
		task.wait(5)
	end
	return "locked", nil
end

local function write(profile: Profile, release: boolean): boolean
	local ds = store
	if not profile.saving or not ds then
		return false
	end
	while profile.busy do
		task.wait(0.1)
	end
	if profile.released then
		return true
	end
	profile.busy = true
	profile.dirty = false
	local lost = false
	local ok, err = retry(if release then 5 else 3, function()
		lost = false
		return ds:UpdateAsync(key(profile.player), function(old: any)
			local lock = old and old.lock
			-- No lock means someone else loaded, saved and let go since: just as lost.
			if not lock or lock.id ~= profile.token then
				lost = true
				return nil
			end
			local value: any = table.clone(profile.data)
			if not release then
				value.lock = { id = profile.token, server = server, at = os.time() }
			end
			return value
		end)
	end)
	profile.busy = false
	if release then
		profile.released = true
	end
	if lost then
		-- Another server owns this save now. Stop writing rather than fight over it.
		profile.saving = false
		profile.notice = "Your save is open on another server, so progress here will not be kept."
	elseif not ok then
		profile.dirty = true
		warn("Slopeline: save failed:", err)
	end
	return ok and not lost
end

local function finalWrite(profile: Profile)
	local id = profile.player.UserId
	leaving[id] = (leaving[id] or 0) + 1
	write(profile, true)
	leaving[id] = if leaving[id] > 1 then leaving[id] - 1 else nil
end

function Profiles.load(player: Player): Profile?
	-- Rejoining the same server: let the last visit finish saving first.
	while leaving[player.UserId] do
		task.wait(0.1)
	end
	local token = HttpService:GenerateGUID(false)
	local status, raw = claim(player, token)
	if status == "gone" then
		return nil
	end
	local profile: Profile = { player = player, data = clean(raw, player.UserId), saving = status == "ok", dirty = false, busy = false, released = false, token = token }
	if status == "down" then
		profile.notice = "Saving is unavailable right now. You can ride, but progress from this visit will not be kept."
	elseif status == "locked" then
		profile.notice = "Your save is still open on another server. You can ride, but progress from this visit will not be kept."
	end
	if player.Parent ~= Players then
		finalWrite(profile)
		return nil
	end
	loaded[player] = profile
	task.spawn(function()
		-- Staggered so a full server does not save on one tick.
		task.wait(D.AutosaveSeconds * (0.5 + (player.UserId % 10) / 20))
		while loaded[player] == profile do
			-- Written even when nothing changed: it keeps the session lock fresh.
			local before = profile.notice
			write(profile, false)
			if profile.notice ~= before and Profiles.Changed then
				Profiles.Changed(player)
			end
			task.wait(D.AutosaveSeconds)
		end
	end)
	return profile
end

function Profiles.get(player: Player): Profile?
	return loaded[player]
end

function Profiles.touch(profile: Profile)
	profile.dirty = true
	if Profiles.Changed then
		Profiles.Changed(profile.player)
	end
end

function Profiles.release(player: Player)
	local profile = loaded[player]
	loaded[player] = nil
	if profile then
		finalWrite(profile)
	end
end

function Profiles.releaseAll()
	for player in table.clone(loaded) do
		task.spawn(Profiles.release, player)
	end
	local deadline = os.clock() + 25
	while next(leaving) and os.clock() < deadline do
		task.wait(0.1)
	end
end

---------------------------------------------------------------- daily goals

function Profiles.today(): number
	return os.time() // 86400
end

local function daily(data: Data)
	local day = Profiles.today()
	if data.daily.day ~= day then
		data.daily = { day = day, progress = {}, claimed = {}, courses = {} }
	end
	return data.daily
end
Profiles.daily = daily

function Profiles.count(data: Data, stat: string, amount: number)
	if amount <= 0 then
		return
	end
	data.stats[stat] = (data.stats[stat] or 0) + amount
	local progress = daily(data).progress
	progress[stat] = (progress[stat] or 0) + amount
end

function Profiles.countCourse(data: Data, courseId: string)
	local today = daily(data)
	if not today.courses[courseId] then
		today.courses[courseId] = true
		today.progress.coursesToday = (today.progress.coursesToday or 0) + 1
	end
end

-- What the owner's client is allowed to see.
function Profiles.view(profile: Profile): any
	local data = profile.data
	local today = daily(data)
	local goals = {}
	for _, goal in Catalog.goalsForDay(today.day) do
		table.insert(goals, {
			id = goal.id,
			text = goal.text,
			target = goal.target,
			reward = goal.reward,
			progress = math.min(today.progress[goal.stat] or 0, goal.target),
			claimed = today.claimed[goal.id] == true,
		})
	end
	local settings = {}
	for name, spec in Profiles.Settings do
		local value = data.settings[name]
		settings[name] = if value == nil then spec[1] else value
	end
	return {
		bolts = data.bolts,
		xp = data.xp,
		owned = data.owned,
		equipped = data.equipped,
		dyes = data.dyes,
		best = data.best,
		stats = data.stats,
		goals = goals,
		settings = settings,
		tutorialDone = data.tutorialDone,
		saving = profile.saving,
		notice = profile.notice,
	}
end

return Profiles
