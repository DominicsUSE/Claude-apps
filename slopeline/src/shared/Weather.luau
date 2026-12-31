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
	fog: number, -- 0..1
	falls: number?, -- 0..1, on the mountain: how hard it comes down, whether as snow or as rain
}

-- What a player may pick. `Live` is the weather everybody shares.
Weather.Kinds = {
	{ id = "Live", name = "Live", blurb = "The mountain decides. Changes as you ride." },
	{ id = "Clear", name = "Clear", blurb = "Sharp light and the longest views." },
	{ id = "LightSnow", name = "Light snowfall", blurb = "A few flakes, a soft sky." },
	{ id = "HeavySnow", name = "Heavy snowfall", blurb = "Thick flakes, hard wind, short views." },
	{ id = "Fog", name = "Foggy", blurb = "Watch for the lit boards. They come late." },
	{ id = "Overcast", name = "Overcast", blurb = "Flat grey light, no shadows to read." },
	{ id = "Sunset", name = "Sunset", blurb = "Low sun, long shadows, peaks alight." },
}

local CYCLE = 480 -- seconds from one spell of weather to the next

-- clock: the hours it drifts between. storm: how likely each cycle brings one.
local PLACES: { [string]: any } = {
	Hub = { clock = { 9.2, 10.4 }, cloud = 0.35, storm = 0.4, falls = "snow", snow = 0.14, wet = 0, wind = Vector3.new(5, 0, 3) },
	Alpine = { clock = { 8.4, 10.6 }, cloud = 0.4, storm = 0.6, falls = "snow", snow = 0.14, wet = 0, wind = Vector3.new(11, 0, 5) },
	Coastal = { clock = { 16.75, 17.45 }, cloud = 0.35, storm = 0.45, falls = "rain", snow = 0, wet = 0, wind = Vector3.new(-9, 0, 6) },
	Neon = { clock = { 23.4, 24.4 }, cloud = 0.6, storm = 0.8, falls = "rain", snow = 0, wet = 0.45, wind = Vector3.new(4, 0, 4) },
}

local function smooth(a: number, b: number, x: number): number
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

-- The picked kinds. `wet` and `clock` fall back to the place's own.
local PICKED: { [string]: any } = {
	Clear = { cloud = 0.08, snow = 0, fog = 0, blow = 0.7, calm = 10.6 },
	LightSnow = { cloud = 0.62, snow = 0.4, fog = 0.1, blow = 0.9 },
	HeavySnow = { cloud = 1, snow = 1, fog = 0.4, blow = 2.1 },
	Fog = { cloud = 0.7, snow = 0, fog = 1, blow = 0.35 },
	Overcast = { cloud = 1, snow = 0, fog = 0.03, blow = 1.1 },
	Sunset = { cloud = 0.3, snow = 0, fog = 0, blow = 0.6, clock = 17.35 },
}

function Weather.at(place: string, now: number, kind: string?): Sky
	local own = PLACES[place] or PLACES.Hub
	local pick = kind and PICKED[kind]
	if pick then
		local clock = own.clock[1] % 24
		local night = clock > 20 or clock < 5
		return {
			clock = if pick.clock then pick.clock + (if place == "Coastal" then 0.15 elseif night then 0.25 else 0) elseif pick.calm and not night then pick.calm else clock,
			cloud = pick.cloud,
			rain = 0,
			snow = pick.snow,
			wet = if kind == "Fog" or kind == "Overcast" then math.max(own.wet, if own.falls == "rain" then 0.3 else 0) elseif kind == "Clear" then own.wet * 0.3 else own.wet,
			wind = own.wind * pick.blow * (1 + math.sin(now / 23) * 0.25),
			fog = pick.fog,
		}
	end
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
		fog = 0,
	}
end

-- The same sky lower down the mountain. `low` is 0 where winter lies on the ground and 1 in the
-- valley: on the way the snow turns to rain, and the few stray flakes of a fair day do not get there.
function Weather.below(sky: Sky, low: number): Sky
	local rain = smooth(0.18, 1, sky.snow) * low
	local out = table.clone(sky)
	out.falls = sky.snow
	out.snow = sky.snow * (1 - low)
	out.rain = math.max(sky.rain, rain)
	out.wet = math.max(sky.wet, smooth(0.05, 0.5, rain) * 0.85)
	return out
end

return Weather
