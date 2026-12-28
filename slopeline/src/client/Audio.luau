--!nonstrict
-- Sound. Everything here plays from files that ship inside the Roblox client,
-- so no upload or permission is needed. To use your own, put an asset id in
-- `Audio.Files`; nothing else has to change.

local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared.Config)
local Ride = require(script.Parent.Ride)
local State = require(script.Parent.State)

local Audio = {}

local S = "rbxasset://sounds/"
Audio.Files = {
	air = S .. "action_falling.ogg",
	roll = S .. "action_falling.ogg",
	click = S .. "clickfast.wav",
	hover = S .. "switch.wav",
	jump = S .. "action_jump.mp3",
	land = S .. "action_jump_land.mp3",
	crash = S .. "collide.wav",
	bolt = S .. "electronicpingshort.wav",
	beat = S .. "electronicpingshort.wav",
	boost = S .. "Rocket whoosh 01.wav",
	whoosh = S .. "swoosh.wav",
	snap = S .. "snap.wav",
}

-- { file, volume, base pitch, pitch spread, group }
local CUES: { [string]: { any } } = {
	hover = { "hover", 0.12, 1.7, 0.05, "Effects" },
	click = { "click", 0.4, 1, 0.04, "Effects" },
	back = { "click", 0.35, 0.78, 0.04, "Effects" },
	deny = { "snap", 0.4, 0.6, 0, "Effects" },
	buy = { "bolt", 0.45, 1.5, 0, "Effects" },
	jump = { "snap", 0.4, 0.85, 0.08, "Effects" },
	land = { "land", 0.6, 1, 0.08, "Effects" },
	thud = { "land", 0.9, 0.72, 0.05, "Effects" },
	crash = { "crash", 0.8, 0.8, 0.1, "Effects" },
	scrape = { "crash", 0.3, 1.5, 0.15, "Effects" },
	knock = { "crash", 0.5, 1.2, 0.12, "Effects" },
	bolt = { "bolt", 0.3, 2, 0, "Effects" },
	trick = { "whoosh", 0.35, 1.25, 0.1, "Effects" },
	score = { "bolt", 0.4, 1.33, 0, "Effects" },
	boost = { "boost", 0.4, 1.35, 0.05, "Effects" },
	gate = { "bolt", 0.5, 1.12, 0, "Effects" },
	count = { "beat", 0.5, 0.8, 0, "Effects" },
	go = { "beat", 0.7, 1.6, 0, "Effects" },
	finish = { "bolt", 0.6, 1, 0, "Effects" },
}

local groups: { [string]: SoundGroup } = {}
local voices: { [string]: { Sound } } = {}
local turn: { [string]: number } = {}
local rolling: Sound, air: Sound
local chain, chainAt = 0, 0

local function sound(file: string, group: string, looped: boolean?): Sound
	local s = Instance.new("Sound")
	s.SoundId = Audio.Files[file]
	s.SoundGroup = groups[group]
	s.Looped = looped == true
	s.Parent = SoundService
	return s
end

function Audio.play(name: string, pitch: number?, volume: number?)
	local cue = CUES[name]
	local list = voices[name]
	-- Three voices per cue, taken in turn, so quick repeats overlap instead of cutting.
	turn[name] = (turn[name] or 0) % #list + 1
	local s = list[turn[name]]
	s.PlaybackSpeed = cue[3] * (pitch or 1) + (math.random() * 2 - 1) * cue[4]
	s.Volume = cue[2] * (volume or 1)
	s:Play()
end

local function phrase(name: string, steps: { number }, gap: number)
	task.spawn(function()
		for _, semitone in steps do
			Audio.play(name, 2 ^ (semitone / 12))
			task.wait(gap)
		end
	end)
end

function Audio.fanfare(place: number?)
	phrase("finish", if place == 1 then { 0, 4, 7, 12, 16, 12, 16, 19 } else { 0, 4, 7, 12 }, 0.11)
end

function Audio.bolt()
	-- Rows of bolts climb a scale.
	local t = os.clock()
	chain = if t - chainAt < 0.9 then math.min(chain + 1, 9) else 0
	chainAt = t
	Audio.play("bolt", 2 ^ (({ 0, 2, 4, 7, 9, 12, 14, 16, 19, 21 })[chain + 1] / 12))
end

local function volumes()
	groups.Effects.Volume = State.setting("effects") or 0.8
	groups.Ambience.Volume = State.setting("ambience") or 0.7
end

local function step(dt: number)
	local st = Ride.st
	local speed, contact, surface = 0, 0, 1
	if Ride.active and st then
		speed = st.vel.Magnitude / Config.Ride.MaxSpeed
		contact = if st.mode == "ride" then 1 else 0
		surface = (Config.Surfaces[st.surface] or Config.Surfaces.Asphalt).sound
	end
	local k = 1 - math.exp(-10 * dt)
	rolling.Volume += (contact * math.clamp(speed * 1.5, 0, 0.55) - rolling.Volume) * k
	rolling.PlaybackSpeed = (0.32 + speed * 0.6) * surface
	air.Volume += (math.clamp((speed - 0.25) * 1.1, 0, 0.75) * (if contact == 0 then 1.25 else 1) - air.Volume) * k
	air.PlaybackSpeed = 0.75 + speed * 0.5
end

function Audio.init()
	for _, name in { "Effects", "Ambience" } do
		local g = Instance.new("SoundGroup")
		g.Name = name
		g.Parent = SoundService
		groups[name] = g
	end
	for name, cue in CUES do
		voices[name] = { sound(cue[1], cue[5]), sound(cue[1], cue[5]), sound(cue[1], cue[5]) }
	end
	rolling, air = sound("roll", "Ambience", true), sound("air", "Ambience", true)
	rolling.Volume, air.Volume = 0, 0
	-- The same recording, filtered: rumble under the board, rush past the ears.
	local low = Instance.new("EqualizerSoundEffect")
	low.LowGain, low.MidGain, low.HighGain = 6, -2, -24
	low.Parent = rolling
	local high = Instance.new("EqualizerSoundEffect")
	high.LowGain, high.MidGain, high.HighGain = -14, 0, 3
	high.Parent = air
	rolling:Play()
	air:Play()
	RunService.Heartbeat:Connect(step)
	State.on("Setting", volumes)
	State.on("Profile", volumes)
	volumes()

	State.on("Ride", function(kind, e)
		if kind == "jump" then
			Audio.play("jump")
		elseif kind == "land" then
			Audio.play(if e.quality == "clean" then "land" else "thud", 1, math.clamp(0.5 + e.air * 0.6, 0.5, 1.2))
		elseif kind == "bail" then
			Audio.play("crash")
		elseif kind == "scrape" then
			Audio.play("scrape", 1, math.clamp(e.force / 40, 0.3, 1))
		elseif kind == "knock" then
			Audio.play("knock")
		elseif kind == "boost" then
			Audio.play("boost")
		elseif kind == "trick" then
			Audio.play("trick")
		end
	end)
	State.on("Pickup", Audio.bolt)
end

return Audio
