--!strict
-- Server entry point: builds the world, loads players, answers requests.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

ReplicatedStorage:SetAttribute("Boot", "Building the summit")
Players.CharacterAutoLoads = false
local note = workspace:FindFirstChild("PressPlay")
if note then
	note:Destroy()
end

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Catalog)
local Config = require(Shared.Config)
local Courses = require(Shared.Courses)
local Net = require(Shared.Net)
local Rules = require(Shared.Rules)
local CourseWorld = require(script.CourseWorld)
local Highlands = require(script.Highlands)
local Hub = require(script.Hub)
local Profiles = require(script.Profiles)
local Riders = require(script.Riders)
local Sessions = require(script.Sessions)
local Times = require(script.Times)
local Weather = require(Shared.Weather)

Riders.setup()

local hubReady = false
local MODES = { Race = true, Time = true, Free = true }
local SKIES = {}
for _, kind in Weather.Kinds do
	SKIES[kind.id] = true
end

---------------------------------------------------------------- hub

local function toHub(player: Player)
	local profile = Profiles.get(player)
	Riders.carry(player, if profile then profile.data.equipped else Catalog.Default)
	Riders.dress(player, if profile then profile.data.equipped else Catalog.Default, if profile then profile.data.dyes else {})
	local jitter = CFrame.new((player.UserId % 5 - 2) * 3, 0, (player.UserId // 5 % 3 - 1) * 3)
	local character = player.Character
	-- Held until the ground has streamed in, or they would fall through it.
	Riders.move(player, Hub.Spawn * jitter, true)
	Net.Event:FireClient(player, "Hub")
	CourseWorld.visit(player)
	task.spawn(function()
		pcall(function()
			player:RequestStreamAroundAsync(Hub.Spawn.Position, 5)
		end)
		Net.Event:FireClient(player, "Streamed") -- or as much of it as there was time for
		local rider = Sessions.of(player)
		if player.Character == character and (not rider or rider.session.state == "lobby") then
			Riders.letGo(player)
		end
	end)
end
Sessions.ToHub = toHub

local function onCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	if not humanoid or not character:WaitForChild("HumanoidRootPart", 10) then
		return
	end
	humanoid.BreakJointsOnDeath = false
	local profile = Profiles.get(player)
	Riders.dress(player, if profile then profile.data.equipped else Catalog.Default, if profile then profile.data.dyes else {})
	humanoid.Died:Once(function()
		task.wait(1.5)
		if player.Parent and player.Character == character then
			player:LoadCharacterAsync()
		end
	end)
	if not Sessions.respawned(player) then
		toHub(player)
	end
end

---------------------------------------------------------------- requests

type Bucket = { tokens: number, at: number }
local buckets: { [Player]: { [string]: Bucket } } = {}

local function allow(player: Player, action: string, rate: number, burst: number): boolean
	local mine = buckets[player]
	if not mine then
		return false
	end
	local t = os.clock()
	local b = mine[action] or { tokens = burst, at = t }
	mine[action] = b
	b.tokens = math.min(burst, b.tokens + (t - b.at) * rate)
	b.at = t
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

type Handler = { rate: number, burst: number, run: (Player, any, Profiles.Profile) -> (boolean, any) }

local handlers: { [string]: Handler } = {
	Join = {
		rate = 1,
		burst = 4,
		run = function(player, arg)
			if type(arg) ~= "table" or type(arg.course) ~= "string" or not Courses.ById[arg.course] or not MODES[arg.mode] then
				return false, "That course is not available."
			end
			if not hubReady then
				return false, "The mountain is still being built."
			end
			return Sessions.join(player, arg.course, arg.mode, if SKIES[arg.weather] then arg.weather else "Live")
		end,
	},
	Ready = {
		rate = 3,
		burst = 6,
		run = function(player)
			return Sessions.ready(player), nil
		end,
	},
	Leave = {
		rate = 1,
		burst = 4,
		run = function(player)
			if Sessions.of(player) then
				Sessions.leave(player)
			else
				toHub(player) -- the screen is dark and waiting for this
			end
			return true, nil
		end,
	},
	Recover = {
		rate = 2,
		burst = 4,
		run = function(player, arg)
			return Sessions.recover(player, type(arg) == "table" and arg.fell == true)
		end,
	},
	Trick = {
		rate = 2,
		burst = 6,
		run = function(player, arg)
			return Sessions.trick(player, arg)
		end,
	},
	Watch = {
		rate = 3,
		burst = 8,
		run = function(player, arg)
			return Sessions.watch(player, if type(arg) == "table" then arg.id else nil), nil
		end,
	},
	Buy = {
		rate = 2,
		burst = 5,
		run = function(player, arg, profile)
			local item = if type(arg) == "table" and type(arg.id) == "string" then Catalog.Items[arg.id] else nil
			if not item then
				return false, "That item is not in the shop."
			end
			local data = profile.data
			if data.owned[item.id] then
				return false, "You already own that."
			end
			if Rules.level(data.xp) < item.level then
				return false, `{item.name} unlocks at level {item.level}.`
			end
			if data.bolts < item.price then
				return false, `You need {Rules.commas(item.price - data.bolts)} more bolts.`
			end
			data.bolts -= item.price
			data.owned[item.id] = true
			data.equipped[item.slot] = item.id
			Profiles.touch(profile)
			return true, item.id
		end,
	},
	Equip = {
		rate = 5,
		burst = 12,
		run = function(player, arg, profile)
			local item = if type(arg) == "table" and type(arg.id) == "string" then Catalog.Items[arg.id] else nil
			if not item or not profile.data.owned[item.id] then
				return false, "You do not own that yet."
			end
			profile.data.equipped[item.slot] = item.id
			Profiles.touch(profile)
			return true, item.id
		end,
	},
	Dye = {
		rate = 5,
		burst = 14,
		run = function(player, arg, profile)
			if type(arg) ~= "table" or not Profiles.applyDye(profile.data, arg.id, arg.main, arg.second) then
				return false, "That colour is not available."
			end
			Profiles.touch(profile)
			return true, arg.id
		end,
	},
	-- A ready-made rider, put on in one go. Pieces they do not own yet are left out.
	Wear = {
		rate = 2,
		burst = 6,
		run = function(_, arg, profile)
			local look = nil
			for _, rider in (Catalog :: any).Riders or {} do
				if type(arg) == "table" and rider.id == arg.id then
					look = rider
				end
			end
			if not look then
				return false, "That rider is not available."
			end
			local equipped, dyes = Catalog.unpack(look.wear)
			local missing = 0
			for slot, id in equipped do
				if profile.data.owned[id] then
					profile.data.equipped[slot] = id
					local dye = dyes[id]
					if dye then
						Profiles.applyDye(profile.data, id, dye[1], dye[2])
					end
				else
					missing += 1
				end
			end
			Profiles.touch(profile)
			return true, missing
		end,
	},
	-- What you are wearing and carrying catches up once you close the screen.
	Refit = {
		rate = 1,
		burst = 4,
		run = function(player, _, profile)
			local rider = Sessions.of(player)
			if not rider or rider.session.state == "lobby" then
				Riders.carry(player, profile.data.equipped)
				Riders.dress(player, profile.data.equipped, profile.data.dyes)
			end
			return true, nil
		end,
	},
	Settings = {
		rate = 3,
		burst = 12,
		run = function(_, arg, profile)
			if type(arg) ~= "table" then
				return false, nil
			end
			local seen = 0
			for name, value in arg do
				seen += 1
				if seen > 60 then
					break
				end
				Profiles.applySetting(profile.data, name, value)
			end
			profile.dirty = true
			return true, nil
		end,
	},
	Claim = {
		rate = 2,
		burst = 5,
		run = function(_, arg, profile)
			local data = profile.data
			local today = Profiles.daily(data)
			for _, goal in Catalog.goalsForDay(today.day) do
				if type(arg) == "table" and goal.id == arg.id then
					if today.claimed[goal.id] then
						return false, "Already collected."
					elseif (today.progress[goal.stat] or 0) < goal.target then
						return false, "Not finished yet."
					end
					today.claimed[goal.id] = true
					data.bolts = math.min(data.bolts + goal.reward, Config.Rewards.MaxBolts)
					Profiles.touch(profile)
					return true, goal.reward
				end
			end
			return false, "That goal has rolled over. New ones are up."
		end,
	},
	Tutorial = {
		rate = 1,
		burst = 3,
		run = function(_, arg, profile)
			profile.data.tutorialDone = type(arg) == "table" and arg.done == true
			profile.dirty = true
			return true, nil
		end,
	},
	Times = {
		rate = 2,
		burst = 8,
		run = function(_, arg)
			if type(arg) ~= "table" or type(arg.course) ~= "string" or not Courses.ById[arg.course] then
				return false, "No such course."
			end
			return true, Times.view(arg.course)
		end,
	},
}

Net.Request.OnServerInvoke = function(player: Player, action: any, arg: any): (boolean, any)
	if action == "Hello" then
		-- Waits for the save, so the first thing the client draws is right.
		if not allow(player, "Hello", 0.5, 3) then
			return false, nil
		end
		local deadline = os.clock() + 60
		while not Profiles.get(player) and player.Parent == Players and os.clock() < deadline do
			task.wait(0.1)
		end
		local profile = Profiles.get(player)
		return profile ~= nil, if profile then Profiles.view(profile) else nil
	end
	local handler = if type(action) == "string" then handlers[action] else nil
	if not handler then
		return false, nil
	end
	if not allow(player, action, handler.rate, handler.burst) then
		return false, "Too fast. Give it a second."
	end
	local profile = Profiles.get(player)
	if not profile then
		return false, "Your save is still loading."
	end
	return handler.run(player, arg, profile)
end

Net.Pose.OnServerEvent:Connect(function(player: Player, pose: any)
	if type(pose) ~= "number" or pose ~= pose or pose < 0 or pose > 1023 or pose % 1 ~= 0 then
		return
	end
	if not allow(player, "Pose", 12, 16) then
		return
	end
	local character = player.Character
	if character and character:GetAttribute("Riding") and character:GetAttribute("Pose") ~= pose then
		character:SetAttribute("Pose", pose)
	end
end)

---------------------------------------------------------------- players

Profiles.Changed = function(player: Player)
	local profile = Profiles.get(player)
	if profile then
		Net.Event:FireClient(player, "Profile", Profiles.view(profile))
	end
end

local function onPlayer(player: Player)
	if buckets[player] then
		return
	end
	buckets[player] = {}
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	local profile = Profiles.load(player)
	while not hubReady do
		task.wait(0.1)
	end
	if profile and player.Parent == Players then
		player:LoadCharacterAsync()
	end
end

Players.PlayerAdded:Connect(onPlayer)
Players.PlayerRemoving:Connect(function(player)
	Sessions.leave(player, true)
	buckets[player] = nil
	Profiles.release(player)
end)
game:BindToClose(function()
	-- Pay out runs in progress first, so nothing earned is lost to a shutdown.
	for _, player in Players:GetPlayers() do
		Sessions.leave(player, true)
	end
	Profiles.releaseAll()
end)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayer, player)
end

---------------------------------------------------------------- world

local world = Instance.new("Folder")
world.Name = "World"
world.Parent = workspace

local hub = Hub.build(world)
Times.wall(hub.times)
hubReady = true
ReplicatedStorage:SetAttribute("Boot", "Ready")
Sessions.start()
Times.start()

local far: any = nil
for _, id in Courses.Order do
	local ok, err, ground = pcall(CourseWorld.build, Courses.get(id), world)
	if ok then
		if id == "Alpine" then
			far = ground
		end
		Sessions.Ready[id] = true
		ReplicatedStorage:SetAttribute("Ready_" .. id, true)
	else
		warn(`Slopeline: {id} could not be built:`, err)
		ReplicatedStorage:SetAttribute("Failed_" .. id, true)
	end
end

-- Last of all, the country beyond the Alpine roadside; nobody has to wait for it.
if far then
	local ok, err = pcall(Highlands.build, Courses.get("Alpine"), far)
	if not ok then
		warn("Slopeline: the high country could not be laid:", err)
	end
end
