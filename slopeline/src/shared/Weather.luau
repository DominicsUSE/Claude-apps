--!strict
-- The weather everywhere, worked out from the clock. Every player and every server agrees
-- without a message being sent. It changes what you see and hear, never how you ride.

local Weather = {}

export type Sky = {
	clock: number, -- time of day, in hours
	cloud: number, -- 0..1
	rain: number, -- 0..1, how hard
	snow: number, -- 0..1, how hard
	wet: number, -- 0..1, how much water lies on the ground
	wind: Vector3, -- studs a second
}

local CYCLE = 480 -- seconds from one spell of weather to the next

-- clock: the hours it drifts between. storm: how likely each cycle brings one.
local PLACES: { [string]: any } = {
	Hub = { clock = { 9.2, 10.4 }, cloud = 0.35, storm = 0.4, falls = "snow", snow = 0.25, wet = 0, wind = Vector3.new(5, 0, 3) },
	Alpine = { clock = { 8.4, 10.6 }, cloud = 0.4, storm = 0.6, falls = "snow", snow = 0.2, wet = 0, wind = Vector3.new(11, 0, 5) },
	Coastal = { clock = { 16.75, 17.45 }, cloud = 0.35, storm = 0.45, falls = "rain", snow = 0, wet = 0, wind = Vector3.new(-9, 0, 6) },
	Neon = { clock = { 23.4, 24.4 }, cloud = 0.6, storm = 0.8, falls = "rain", snow = 0, wet = 0.45, wind = Vector3.new(4, 0, 4) },
}

local function smooth(a: number, b: number, x: number): number
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

function Weather.at(place: string, now: number): Sky
	local p = PLACES[place] or PLACES.Hub
	local cycle = now // CYCLE
	local t = now - cycle * CYCLE
	local rng = Random.new(cycle % 100000 * 31 + #place)
	local stormy = rng:NextNumber() < p.storm
	local strength = rng:NextNumber(0.55, 1)
	local hold = rng:NextNumber(90, 160)
	local fall, cloud, wet = 0, p.cloud, p.wet
	if stormy then
		local stop = 125 + hold
		fall = smooth(100, 125, t) * (1 - smooth(stop, stop + 40, t)) * strength
		cloud += (1 - p.cloud) * smooth(50, 110, t) * (1 - smooth(stop + 20, stop + 110, t))
		-- The ground soaks quickly and dries slowly, and is always back to normal by the next cycle.
		if p.falls == "rain" then
			wet += (1 - p.wet) * smooth(105, 150, t) * (1 - smooth(stop + 40, stop + 180, t)) * strength
		end
	end
	local drift = 0.5 - 0.5 * math.cos(now / (CYCLE * 2.7) * math.pi * 2)
	return {
		clock = (p.clock[1] + (p.clock[2] - p.clock[1]) * drift) % 24,
		cloud = cloud,
		rain = if p.falls == "rain" then fall else 0,
		snow = if p.falls == "snow" then math.max(p.snow, fall) else 0,
		wet = wet,
		wind = p.wind * (1 + fall * 1.2 + math.sin(now / 23) * 0.25),
	}
end

return Weather
