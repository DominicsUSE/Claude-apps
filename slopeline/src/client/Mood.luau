--!strict
-- Light, air and weather for each place. Local, so riders on different
-- courses each get their own sky.

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Weather = require(Shared:WaitForChild("Weather"))
local Gfx = require(script.Parent.Gfx)
local State = require(script.Parent.State)
local Wind = require(script.Parent.Wind)

local Mood = {}
local rgb = Color3.fromRGB

type Paint = { [string]: any } -- every number and colour of a picture, by name

-- The two places worked out from one clear look. `classic` moves them through the day and through storms.
local LOOKS: { [string]: any } = {
	Coastal = {
		latitude = 18, brightness = 3, ambient = rgb(78, 74, 76), outdoor = rgb(132, 126, 126), exposure = 0.1,
		air = { density = 0.26, offset = 0.05, color = rgb(238, 222, 202), decay = rgb(222, 158, 120), glare = 0.45, haze = 1.7 },
		contrast = 0.08, saturation = 0.05, bloom = 0.42, rays = 0.13, water = rgb(22, 96, 116), cloud = rgb(255, 238, 220),
	},
	Neon = {
		latitude = 20, brightness = 2.4, ambient = rgb(150, 142, 196), outdoor = rgb(172, 164, 220), exposure = 0.9,
		air = { density = 0.31, offset = 0, color = rgb(108, 78, 170), decay = rgb(38, 24, 78), glare = 0, haze = 1.9 },
		contrast = 0.1, saturation = 0.08, bloom = 0.45, rays = 0, water = rgb(40, 40, 90), cloud = rgb(120, 96, 168),
	},
}
local STORM, GREY = rgb(150, 158, 168), rgb(120, 126, 136)
local WARM = rgb(255, 150, 72)
local DUSK = rgb(236, 142, 118)
local ROSE = rgb(244, 196, 172)

-- The mountains have a whole picture for each kind of sky, and the weather mixes them. The fill
-- comes from OutdoorAmbient, which is near grey, and only a little from the blue of the sky:
-- snow is white enough to show every tint in the shade. `ambient` is what is left where hardly any
-- sky is seen; snow throws light into every corner, so that is never far below. Contrast stays low
-- because it takes the dark tones to black first. Exposure hardly changes with the weather: it is
-- kept for eyes getting used to the dark.
-- `soft` and the lamps' own shadows and highlights only work in the Realistic lighting style (Future in
-- older places). Only the place file can choose it, a running game cannot. The Low preset has no
-- shadows and takes less light from the sky, so it gets a little more fill.
local SKIES: { [string]: Paint } = {
	clear = {
		bright = 3.35, shift = rgb(126, 88, 46), ambient = rgb(124, 126, 130), outdoor = rgb(178, 181, 186), diffuse = 0.32, specular = 0.6,
		exposure = 0, soft = 0.12, density = 0.17, offset = 0.12, haze = 0.8, glare = 0.2, air = rgb(214, 222, 232), decay = rgb(142, 170, 206),
		cover = 0.3, thick = 0.25, puff = rgb(255, 255, 255), contrast = 0.02, saturation = -0.04, bloom = 0.15, rays = 0.03, water = rgb(66, 108, 118),
	},
	broken = {
		bright = 3.2, shift = rgb(126, 88, 46), ambient = rgb(125, 126, 129), outdoor = rgb(180, 182, 186), diffuse = 0.32, specular = 0.6,
		exposure = 0, soft = 0.16, density = 0.2, offset = 0.12, haze = 1, glare = 0.2, air = rgb(220, 224, 228), decay = rgb(150, 172, 202),
		cover = 0.42, thick = 0.4, puff = rgb(255, 255, 255), contrast = 0.02, saturation = -0.05, bloom = 0.15, rays = 0.03, water = rgb(66, 108, 118),
	},
	-- The key is warm and the fill stays cool; only the air toward the sun turns gold.
	gold = {
		bright = 3, shift = rgb(255, 158, 84), ambient = rgb(126, 126, 129), outdoor = rgb(184, 183, 186), diffuse = 0.38, specular = 0.6,
		exposure = 0.03, soft = 0.2, density = 0.18, offset = 0.12, haze = 1.05, glare = 0.45, air = rgb(234, 212, 190), decay = rgb(146, 158, 188),
		cover = 0.46, thick = 0.35, puff = rgb(255, 230, 208), contrast = 0.02, saturation = -0.03, bloom = 0.2, rays = 0.06, water = rgb(72, 100, 112),
	},
	-- The last hour on the heights: a red sun on the peaks, and shade as blue as the sky it comes from.
	alight = {
		bright = 2.3, shift = rgb(255, 104, 20), ambient = rgb(96, 96, 108), outdoor = rgb(110, 111, 130), diffuse = 0.32, specular = 0.6,
		exposure = 0, soft = 0.2, density = 0.2, offset = 0.12, haze = 1.2, glare = 0.5, air = rgb(255, 190, 142), decay = rgb(212, 152, 128),
		cover = 0.42, thick = 0.35, puff = rgb(255, 208, 178), contrast = 0.03, saturation = 0.06, bloom = 0.2, rays = 0.06, water = rgb(82, 96, 112),
	},
	grey = {
		bright = 1.5, shift = rgb(14, 10, 4), ambient = rgb(126, 127, 129), outdoor = rgb(196, 196, 195), diffuse = 0.35, specular = 0.5,
		exposure = 0.06, soft = 0.8, density = 0.28, offset = 0.08, haze = 1.5, glare = 0, air = rgb(198, 202, 208), decay = rgb(172, 180, 192),
		cover = 0.9, thick = 0.8, puff = rgb(214, 218, 224), contrast = 0.03, saturation = -0.08, bloom = 0.1, rays = 0, water = rgb(74, 98, 106),
	},
	snowing = {
		bright = 1, shift = rgb(8, 6, 2), ambient = rgb(124, 125, 128), outdoor = rgb(188, 189, 190), diffuse = 0.35, specular = 0.4,
		exposure = 0.06, soft = 1, density = 0.42, offset = 0, haze = 2.2, glare = 0, air = rgb(206, 210, 217), decay = rgb(188, 194, 205),
		cover = 0.95, thick = 0.9, puff = rgb(204, 208, 214), contrast = 0.02, saturation = -0.1, bloom = 0.1, rays = 0, water = rgb(80, 98, 104),
	},
	-- Heavy weather below the snow line: darker than snowfall, and one sees further.
	raining = {
		bright = 1.1, shift = rgb(10, 8, 4), ambient = rgb(114, 117, 121), outdoor = rgb(176, 179, 182), diffuse = 0.35, specular = 0.7,
		exposure = 0.04, soft = 1, density = 0.35, offset = 0.04, haze = 1.9, glare = 0, air = rgb(186, 193, 201), decay = rgb(164, 173, 185),
		cover = 0.95, thick = 0.85, puff = rgb(196, 202, 210), contrast = 0.02, saturation = -0.08, bloom = 0.1, rays = 0, water = rgb(78, 98, 104),
	},
	fog = {
		bright = 1.1, shift = rgb(20, 16, 10), ambient = rgb(116, 118, 122), outdoor = rgb(166, 168, 172), diffuse = 0.35, specular = 0.4,
		exposure = 0.04, soft = 1, density = 0.52, offset = 0, haze = 2.5, glare = 0.1, air = rgb(208, 211, 215), decay = rgb(188, 194, 202),
		cover = 0.75, thick = 0.6, puff = rgb(222, 224, 228), contrast = 0.02, saturation = -0.1, bloom = 0.1, rays = 0, water = rgb(84, 100, 106),
	},
}

-- What the ride adds to it, by distance down the course, which on this road is also height: from
-- thin, cold, clear air at the pass to milder and hazier air in the valley, and on the way the dim
-- wood, the open cliff and the damp gorge. `low` is how much of the snow has turned to rain, `open`
-- how much daylight gets in under a roof, `alight` how red the evening is, `thin` how much of the
-- place's own `density` and `haze` still counts when it snows. `sun` and `late` are where the
-- morning and the evening sun stand (degrees from north to the east, degrees up), chosen so that it
-- rakes across the road and the hills leave most of it in light. The big moves are in the tunnel, unseen.
local HERE = { exposure = 0, density = 1, haze = 0, glare = 0, cool = 0, warm = 1, mild = 0, saturation = 0, low = 0, mist = 0, open = 0, alight = 0, thin = 0, sun = Vector2.new(68, 32), late = Vector2.new(-46, 14) }
local PASS_SUN, PASS_LATE = Vector2.new(50, 41), Vector2.new(-58, 15)
local WOOD_LATE = Vector2.new(-15, 17) -- further round, or the ridge on the left would hide it
local VALLEY_LATE = Vector2.new(-42, 15) -- in the gap north of the far range, which stands 15 degrees high at -46
local ALONG: { [string]: { any } } = {
	Alpine = {
		{ s = 0, exposure = 0.03, density = 0.78, haze = -0.3, cool = 1, warm = 0.95, sun = PASS_SUN, late = PASS_LATE },
		{ s = 420, exposure = 0.03, density = 0.82, haze = -0.25, cool = 1, warm = 0.95, sun = PASS_SUN, late = PASS_LATE },
		{ s = 760, density = 1, haze = -0.1, cool = 1, warm = 0.9, saturation = -0.03, sun = PASS_SUN, late = PASS_LATE },
		{ s = 1500, density = 1, haze = -0.1, cool = 0.95, warm = 0.92, saturation = -0.03, sun = PASS_SUN, late = PASS_LATE },
		{ s = 1740, density = 0.97, haze = -0.1, cool = 0.9, warm = 0.93, sun = PASS_SUN, late = PASS_LATE },
		{ s = 1930, density = 0.95, haze = -0.1, cool = 0.85, warm = 0.95, late = WOOD_LATE },
		{ s = 3150, density = 0.92, haze = -0.1, cool = 0.7, warm = 1, mild = 0.05, late = WOOD_LATE },
		{ s = 3340, exposure = 0.03, density = 0.82, haze = -0.15, cool = 0.65, warm = 1, mild = 0.05, late = WOOD_LATE },
		{ s = 4080, exposure = 0.03, density = 0.82, haze = -0.12, cool = 0.55, warm = 1, mild = 0.1, late = Vector2.new(-22, 16) },
		{ s = 4300, density = 0.9, haze = -0.1, cool = 0.5, warm = 1, mild = 0.15, open = 1, late = Vector2.new(-24, 16) },
		{ s = 5120, density = 0.92, haze = 0, cool = 0.4, warm = 1.05, mild = 0.2, open = 1, low = 0.15, late = Vector2.new(-34, 15) },
		{ s = 5450, density = 0.96, haze = 0.05, cool = 0.35, warm = 1.05, mild = 0.25, low = 0.25, late = Vector2.new(-38, 15) },
		{ s = 5700, density = 1.05, haze = 0.12, glare = 0.05, cool = 0.4, warm = 1.05, mild = 0.3, mist = 1, low = 0.35 },
		{ s = 6300, density = 1.05, haze = 0.12, glare = 0.05, cool = 0.3, warm = 1.1, mild = 0.45, mist = 1, low = 0.65 },
		{ s = 6700, density = 1, haze = 0.1, cool = 0.1, warm = 1.2, mild = 0.6, low = 0.85 },
		{ s = 7500, density = 1.05, haze = 0.15, warm = 1.25, mild = 0.8, low = 1 },
		{ s = 8450, density = 1.15, haze = 0.3, glare = 0.05, warm = 1.3, mild = 1, low = 1, late = VALLEY_LATE },
		{ s = 9720, density = 1.15, haze = 0.3, glare = 0.05, warm = 1.3, mild = 1, low = 1, late = VALLEY_LATE },
	},
	-- From the summit one looks ten thousand studs down the valley, through the thin air of the heights.
	-- By day the sun stands over the village, beside the view, and rakes along both ranges. In the evening it
	-- comes in low over the eastern range: on the plaza, on the menu's rider and on the peaks behind them.
	Hub = { { s = 0, exposure = 0.03, density = 0.55, haze = -0.35, cool = 0.6, alight = 1, thin = 1.15, sun = Vector2.new(150, 41), late = Vector2.new(88, 20.5) } },
}
-- Mountain flakes start in the middle of the air, so they fade in and out, and are never quite solid.
local SOFTLY = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.15, 0.25), NumberSequenceKeypoint.new(0.85, 0.25), NumberSequenceKeypoint.new(1, 1) })
local MILD, MILD_FAR = rgb(230, 226, 214), rgb(172, 180, 184)
local LAMPLIT = rgb(121, 109, 94) -- what the lamps throw back off the walls of a tunnel

local air: Atmosphere, grade: ColorCorrectionEffect, bloom: BloomEffect, blur: BlurEffect
local rays: SunRaysEffect, focus: DepthOfFieldEffect
local clouds: Clouds? = nil
local weather: Part
local flakes: ParticleEmitter, drops: ParticleEmitter, mist: ParticleEmitter
local streaks: ParticleEmitter

local place = "Hub"
local shone: Vector3? = nil -- where the sun was last put
Mood.sky = Weather.at("Hub", 0)

local here: Paint? = nil -- the place on the ride, on the mountain
local clear = math.huge -- how far ahead of the rider it can snow: as far as the next roof

-- The weather the player picked for this run, or for the village. Nil is the live one.
local function picked(): string?
	if place == "Hub" then
		return State.setting("weather")
	end
	return if State.run then State.run.weather else nil
end

Mood.s, Mood.speed = 0, 0 -- how far down the course the rider is, and how fast, told by Fx
Mood.share = 0 -- how much of its particles the preset, the roof and the player's settings leave
Mood.shine = 1 -- 0..1, how much of the sun comes through
Mood.high = false -- the place is on the mountain
Mood.gloom = 1 -- 0..1, how much the lamps are wanted
Mood.deep = 1 -- 0..1, how much a lamp under a roof has to do: all in the tunnel, little in the open gallery by day
Mood.covered = false -- the camera is under a roof: no rain, and eyes open wider
Mood.eye = 0 -- 0 in the open, 1 once used to the dark

local function ensure(class: string, name: string, parent: Instance?): any
	local home: Instance = parent or Lighting
	local found = home:FindFirstChild(name)
	if not found then
		found = Instance.new(class :: any) :: Instance
		found.Name = name
		found.Parent = home
	end
	return found
end

local function blend(a: Paint, b: Paint, k: number): Paint
	if k <= 0 then
		return a
	end
	local out: Paint = {}
	for name, x in a do
		local y = b[name]
		out[name] = if type(x) == "number" then x + (y - x) * k else x:Lerp(y, k)
	end
	return out
end

local function ramp(a: number, b: number, x: number): number
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

local function sunAt(hour: number, latitude: number): Vector3
	Lighting.ClockTime, Lighting.GeographicLatitude = hour, latitude
	return Lighting:GetSunDirection()
end

-- Roblox places the sun from the hour and the latitude. This finds the pair that puts it where
-- the picture wants it, by asking where it lands and stepping closer. True if it got there.
local function aim(at: Vector2, eastern: boolean): boolean
	local az, up = math.rad(at.X), math.rad(at.Y)
	local want = Vector3.new(math.sin(az) * math.cos(up), math.sin(up), -math.cos(az) * math.cos(up))
	if shone and shone:Dot(want) > 0.9999998 then
		return true
	end
	local hour, latitude = Lighting.ClockTime, Lighting.GeographicLatitude
	if not shone or shone:Dot(want) < 0.8 then
		hour, latitude = if eastern then 9.2 else 15.6, -30
	end
	for _ = 1, 14 do
		local now = sunAt(hour, latitude)
		local off = want - now
		if off.Magnitude < 0.0004 then
			shone = want
			return true
		end
		local a, b = (sunAt(hour + 0.05, latitude) - now) / 0.05, (sunAt(hour, latitude + 0.5) - now) / 0.5
		local aa, ab, bb = a:Dot(a), a:Dot(b), b:Dot(b)
		local det = aa * bb - ab * ab
		if det < 1e-12 then
			break
		end
		hour = math.clamp(hour + math.clamp((off:Dot(a) * bb - off:Dot(b) * ab) / det, -1.5, 1.5), 6.3, 17.7)
		latitude = math.clamp(latitude + math.clamp((off:Dot(b) * aa - off:Dot(a) * ab) / det, -20, 20), -85, 85)
	end
	shone = nil
	return false
end

-- The place on the ride, between the two marks of ALONG it lies between.
local function along(): Paint
	local list = ALONG[place]
	local out: Paint = {}
	local i = 1
	while i < #list and list[i + 1].s < Mood.s do
		i += 1
	end
	local a, b = list[i], list[i + 1] or list[i]
	local k = if a == b then 0 else math.clamp((Mood.s - a.s) / (b.s - a.s), 0, 1)
	for name, plain: any in HERE :: any do
		local x: any, y: any = if a[name] == nil then plain else a[name], if b[name] == nil then plain else b[name]
		out[name] = x + (y - x) * k
	end
	return out
end

-- Looks up where the rider is and what the sky does there. Lower down snow falls as rain.
local function look()
	local sky = Weather.at(place, workspace:GetServerTimeNow(), picked())
	here = if ALONG[place] then along() else nil
	Mood.sky = if here then Weather.below(sky, here.low) else sky
end

local function mountain(sky: any, here: Paint): Paint
	local late, fog = sky.clock > 14, sky.fog or 0
	-- What falls comes out of a cloud: with it the sun softens, whether it lands as snow or as rain.
	local lid, fall = ramp(0.5, 1, sky.cloud + 0.4 * (sky.falls or 0)), ramp(0.45, 1, sky.snow)
	local p = blend(SKIES.clear, SKIES.broken, math.clamp(sky.cloud / 0.4, 0, 1))
	p = blend(p, blend(SKIES.gold, SKIES.alight, here.alight), if late then 1 - lid else 0)
	p = blend(p, SKIES.grey, lid)
	p = blend(p, SKIES.snowing, fall)
	p = blend(p, SKIES.raining, ramp(0.1, 0.9, sky.rain))
	p = blend(p, SKIES.fog, fog * fog)
	-- The morning goes on slowly while the weather drifts through its hours.
	local later = math.clamp((sky.clock - 8.4) / 2.2, 0, 1)
	local at: Vector2 = if late then here.late else here.sun + Vector2.new(6, 5) * later
	if not aim(at, at.X > 0) then
		sunAt(sky.clock, 0)
	end
	local open = 1 - math.max(fall, fog) -- in thick weather every place looks alike
	p.exposure += here.exposure * open
	local own = math.max(open, here.thin * fall)
	p.density = math.min(p.density * (1 + (here.density - 1) * own), 0.6)
	p.haze += here.haze * own
	p.glare += here.glare * open
	p.saturation += here.saturation
	local c: Color3, w: Color3 = p.outdoor, p.shift
	-- The shade is blue from the snow at the top, and greener and browner from the meadows below.
	local r, b = 1.02 - 0.05 * here.cool, 0.98 + 0.05 * here.cool
	p.outdoor = Color3.new(c.R * r, c.G, math.min(c.B * b, 1))
	p.ambient = Color3.new(p.ambient.R * r, p.ambient.G, math.min(p.ambient.B * b, 1))
	p.shift = Color3.new(math.min(w.R * here.warm, 1), math.min(w.G * here.warm, 1), math.min(w.B * here.warm, 1))
	-- Spring air is milky and warm where winter air is blue.
	p.air, p.decay = p.air:Lerp(MILD, 0.4 * here.mild * open), p.decay:Lerp(MILD_FAR, 0.45 * here.mild * open)
	-- Under a roof only Ambient counts. In the tunnel it stands for lamplight off the walls, once the
	-- eyes are used to it; in the open gallery for the cool daylight that comes in at the side, which
	-- is there before the rider is.
	local side = 1 - 0.12 * lid
	local daylight = Color3.new(p.outdoor.R * side, p.outdoor.G * side * 1.01, math.min(p.outdoor.B * side * 1.03, 1))
	p.ambient = p.ambient:Lerp(LAMPLIT, Mood.eye * (1 - here.open)):Lerp(daylight, here.open)
	p.exposure += Mood.eye * (0.42 - 0.24 * here.open)
	Mood.shine = (1 - lid) * open
	Mood.gloom = math.max(ramp(0.7, 1, sky.cloud), fall, fog, if late then 1 else 0)
	Mood.deep = math.max(1 - 0.75 * here.open, Mood.gloom)
	return p
end

local function classic(look: any, sky: any): Paint
	local storm = math.max(sky.rain, sky.snow - 0.25)
	local fog = sky.fog or 0
	-- A full lid of cloud takes the sun with it. Fog lets a little more through.
	local lid = math.clamp((sky.cloud - 0.55) / 0.45, 0, 1)
	Lighting.ClockTime = sky.clock
	Lighting.GeographicLatitude = look.latitude
	shone = nil

	-- The lower the sun, the more air its light crosses: it turns warm and weak, while the
	-- shade stays lit by the blue of the sky. This colours the sunlight, not the picture.
	local height = Lighting:GetSunDirection().Y
	local low = math.clamp(1 - height / 0.5, 0, 1) * math.clamp(height * 12, 0, 1) * (1 - sky.cloud * 0.6)
	local dull = math.max(storm * 0.4, lid * 0.45, fog * 0.45)
	local a = look.air
	local grey = math.max(storm, lid * 0.8, fog)
	Mood.shine, Mood.gloom = 1 - lid, 1
	return {
		shift = Color3.new():Lerp(WARM, low * 0.7),
		bright = look.brightness * (1 - math.max(storm * 0.55, lid * 0.5, fog * 0.42)),
		soft = math.min(0.12 + sky.cloud * 0.5 + fog * 0.3, 1),
		ambient = look.ambient:Lerp(GREY, dull),
		outdoor = look.outdoor:Lerp(GREY, dull),
		diffuse = 1,
		specular = 1,
		exposure = look.exposure + Mood.eye * 0.45,
		density = math.min(a.density + storm * 0.34 + fog * 0.31 - (1 - sky.cloud) * 0.03, 0.56),
		offset = a.offset * (1 - fog),
		air = a.color:Lerp(STORM, grey * 0.6):Lerp(ROSE, low * 0.55),
		-- Toward a low sun the far air glows rose and gold; the near air and the snow stay clean.
		decay = a.decay:Lerp(GREY, grey * 0.7):Lerp(DUSK, low * 0.8),
		glare = a.glare * (1 - grey) + low * 0.35,
		haze = a.haze + storm * 1.6 + fog * 2.2 + low * 0.5,
		contrast = look.contrast,
		saturation = look.saturation - grey * 0.1 + low * 0.03,
		bloom = look.bloom,
		rays = look.rays * (1 - grey) * (1 + low * 0.8),
		cover = 0.45 + sky.cloud * 0.4,
		thick = 0.25 + sky.cloud * 0.55,
		puff = look.cloud:Lerp(GREY, math.max(storm * 0.7, lid * 0.45)):Lerp(DUSK, low * 0.35),
		water = look.water:Lerp(GREY, storm * 0.35),
	}
end

-- Everything that depends on the hour, the weather and the place on the ride.
local function paint()
	local q, sky = Gfx.q, Mood.sky
	local calm = State.setting("reducedMotion")
	local p = if here then mountain(sky, here) else classic(LOOKS[place], sky)

	Lighting.Brightness, Lighting.ColorShift_Top, Lighting.ColorShift_Bottom = p.bright, p.shift, Color3.new()
	Lighting.ShadowSoftness = p.soft
	-- Low takes less light from the sky, so more is given.
	local fill: number = if q.realistic then 1 elseif here then 1.12 else 1.4
	local function lit(c: Color3): Color3
		return Color3.new(math.min(c.R * fill, 1), math.min(c.G * fill, 1), math.min(c.B * fill, 1))
	end
	Lighting.Ambient, Lighting.OutdoorAmbient = lit(p.ambient), lit(p.outdoor)
	Lighting.EnvironmentDiffuseScale = p.diffuse * (if q.realistic then 1 else 0.4)
	Lighting.EnvironmentSpecularScale = p.specular * (if q.realistic then 1 else 0.3)
	Lighting.ExposureCompensation = p.exposure

	air.Density, air.Offset, air.Haze, air.Glare = p.density, p.offset, p.haze, p.glare
	air.Color, air.Decay = p.air, p.decay
	grade.Contrast, grade.Saturation = p.contrast, p.saturation
	bloom.Intensity, bloom.Size, bloom.Threshold = p.bloom * q.bloom, 22, 1.7
	rays.Enabled = q.rays > 0 and p.rays > 0
	rays.Intensity, rays.Spread = p.rays * q.rays, 0.7
	-- On the mountain the far view is the point of the ride, so nothing blurs it.
	focus.Enabled = q.focus > 0
	focus.FarIntensity, focus.NearIntensity = if here and State.scene == "ride" then 0 else q.focus, 0
	focus.FocusDistance, focus.InFocusRadius = 30, 160

	if clouds then
		clouds.Enabled = q.clouds
		clouds.Cover, clouds.Density, clouds.Color = p.cover, p.thick, p.puff
	end
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain then
		local storm = math.max(sky.rain, sky.snow - 0.25)
		local blow = math.min(sky.wind.Magnitude / 22, 1)
		terrain.WaterColor = p.water
		terrain.WaterTransparency = 0.55 - storm * 0.25
		terrain.WaterReflectance = if q.realistic then 0.85 else 0.4
		terrain.WaterWaveSize = 0.12 + blow * 0.45
		terrain.WaterWaveSpeed = 8 + blow * 16
	end
	workspace.GlobalWind = sky.wind
	Wind.vector = if calm then sky.wind * 0.35 else sky.wind

	local share = q.particles * (if calm then 0.3 else 1) * (if Mood.covered then 0 else 1)
	Mood.share = share
	if here then
		-- Mountain snow falls through a box that reaches as far ahead as the rider gets while it
		-- falls, so a fast rider is in as much of it as one who stands still. It ends at a tunnel's
		-- mouth: no flake is born under the roof.
		local reach = math.clamp(clear, 1, 60 + Mood.speed * 1.5)
		if math.abs(weather.Size.Z - reach) > 5 then
			weather.Size = Vector3.new(64, 28, reach)
		end
		flakes.Rate = sky.snow ^ 1.5 * share * reach * 13
		flakes.Size = NumberSequence.new(0.1 + sky.snow * 0.06)
	else
		flakes.Rate = sky.snow * (130 + sky.snow * 620) * share
		flakes.Size = NumberSequence.new(0.2 + sky.snow * 0.12)
		flakes.Acceleration = sky.wind * 0.8
	end
	drops.Rate = sky.rain * (if here then weather.Size.Z * 16 else 620) * share
	drops.Acceleration = sky.wind * 2
	-- Mist that takes the colour of the light around it, so lamps glow into it.
	-- In hard snow it is the powder the wind lifts off the road.
	local rising: number = if here then here.mist * 5 elseif place == "Neon" then 3 else 0
	mist.Rate = math.max(sky.rain * 7, (sky.snow - 0.5) * 16, (sky.fog or 0) * 6, rising) * share
	mist.Acceleration = sky.wind * 0.5
end

-- Sets a place at once, for behind a curtain. After that the weather carries it along.
function Mood.set(name: string)
	place = name
	Mood.eye, Mood.s, Mood.speed = 0, 0, 0
	look()
	Mood.high = ALONG[place] ~= nil
	weather.Size = if Mood.high then Vector3.new(64, 28, 60) else Vector3.new(110, 1, 110)
	flakes.Speed = if Mood.high then NumberRange.new(4, 8) else NumberRange.new(9, 16)
	flakes.Lifetime = if Mood.high then NumberRange.new(1.5, 2.3) else NumberRange.new(4, 6)
	flakes.SpreadAngle = Vector2.one * (if Mood.high then 40 else 24)
	flakes.Transparency = if Mood.high then SOFTLY else NumberSequence.new(0.15)
	-- Carried by the wind, and never falling faster than the drag allows.
	flakes.Drag, flakes.WindAffectsDrag = if Mood.high then 1.2 else 0, Mood.high
	flakes.Acceleration = if Mood.high then Vector3.new(0, -7, 0) else Vector3.zero
	-- Rain starts in the middle of the air there too, so it lives only until it meets the road.
	drops.Lifetime = if Mood.high then NumberRange.new(0.14, 0.24) else NumberRange.new(0.5, 0.7)
	streaks.LightEmission, streaks.Transparency = if Mood.high then 0 else 0.6, NumberSequence.new(if Mood.high then 0.8 else 0.55)
	paint()
end

-- Is this place under a gallery or in a tunnel?
local function roofed(from: Vector3): boolean
	local hit = workspace:Raycast(from, Vector3.yAxis * 40)
	return hit ~= nil and hit.Instance:HasTag("Wall")
end

-- Softens the world behind full-screen panels.
function Mood.blur(on: boolean)
	TweenService:Create(blur, TweenInfo.new(0.25), { Size = if on then 14 else 0 }):Play()
end

-- 0..1: how hard the air is rushing past.
function Mood.rush(x: number)
	streaks.Rate = if x > 0.6 and not State.setting("reducedMotion") then (x - 0.6) * 95 else 0
end

function Mood.init()
	air = ensure("Atmosphere", "SlopelineAir")
	grade = ensure("ColorCorrectionEffect", "SlopelineGrade")
	bloom = ensure("BloomEffect", "SlopelineBloom")
	blur = ensure("BlurEffect", "SlopelineBlur")
	blur.Size = 0
	rays = ensure("SunRaysEffect", "SlopelineRays")
	focus = ensure("DepthOfFieldEffect", "SlopelineFocus")
	ensure("ColorGradingEffect", "SlopelineTones").TonemapperPreset = Enum.TonemapperPreset.Default
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain then
		clouds = ensure("Clouds", "SlopelineClouds", terrain)
	end

	weather = Instance.new("Part")
	weather.Name = "Weather"
	weather.Transparency = 1
	weather.Anchored = true
	weather.CanCollide, weather.CanQuery, weather.CanTouch = false, false, false
	weather.Parent = workspace

	flakes = Instance.new("ParticleEmitter")
	flakes.Texture = "rbxasset://textures/particles/smoke_main.dds"
	flakes.Size = NumberSequence.new(0.22)
	flakes.Color = ColorSequence.new(rgb(255, 255, 255))
	flakes.LightInfluence = 1
	flakes.EmissionDirection = Enum.NormalId.Bottom
	flakes.Rate = 0
	flakes.Parent = weather

	drops = Instance.new("ParticleEmitter")
	drops.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	drops.Size = NumberSequence.new(0.55)
	drops.Squash = NumberSequence.new(2.8)
	drops.Orientation = Enum.ParticleOrientation.VelocityParallel
	drops.Color = ColorSequence.new(rgb(206, 218, 232))
	drops.Transparency = NumberSequence.new(0.6)
	drops.LightInfluence = 1
	drops.EmissionDirection = Enum.NormalId.Bottom
	drops.Speed = NumberRange.new(95, 125)
	drops.Lifetime = NumberRange.new(0.5, 0.7)
	drops.SpreadAngle = Vector2.new(3, 3)
	drops.Rate = 0
	drops.Parent = weather

	local low = Instance.new("Part")
	low.Name = "Mist"
	low.Size = Vector3.new(130, 1, 130)
	low.Transparency = 1
	low.Anchored = true
	low.CanCollide, low.CanQuery, low.CanTouch = false, false, false
	low.Parent = workspace
	mist = Instance.new("ParticleEmitter")
	mist.Texture = "rbxasset://textures/particles/smoke_main.dds"
	mist.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 26), NumberSequenceKeypoint.new(1, 40) })
	mist.Color = ColorSequence.new(rgb(214, 220, 230))
	mist.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.4, 0.93), NumberSequenceKeypoint.new(1, 1) })
	mist.LightInfluence = 1
	mist.Speed = NumberRange.new(1, 3)
	mist.Lifetime = NumberRange.new(5, 8)
	mist.Rotation = NumberRange.new(0, 360)
	mist.RotSpeed = NumberRange.new(-8, 8)
	mist.Rate = 0
	mist.Parent = low

	local front = Instance.new("Part")
	front.Name = "Rush"
	front.Size = Vector3.new(46, 26, 1)
	front.Transparency = 1
	front.Anchored = true
	front.CanCollide, front.CanQuery, front.CanTouch = false, false, false
	front.Parent = workspace
	streaks = Instance.new("ParticleEmitter")
	streaks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	streaks.Size = NumberSequence.new(0.5)
	streaks.Squash = NumberSequence.new(2.6)
	streaks.Orientation = Enum.ParticleOrientation.VelocityParallel
	streaks.Color = ColorSequence.new(rgb(236, 244, 250))
	streaks.Transparency = NumberSequence.new(0.55)
	streaks.LightEmission = 0.6
	streaks.EmissionDirection = Enum.NormalId.Back
	streaks.Speed = NumberRange.new(150, 210)
	streaks.Lifetime = NumberRange.new(0.3, 0.45)
	streaks.Rate = 0
	streaks.Parent = front

	local next = 0
	RunService.PreRender:Connect(function(dt)
		local cf = workspace.CurrentCamera.CFrame
		low.CFrame = CFrame.new(cf.Position + cf.LookVector * (if Mood.high then 60 + Mood.speed else 60) - Vector3.new(0, 6, 0))
		-- Eyes take a second or so to open under a roof, and less to close again.
		Mood.eye += ((if Mood.covered then 1 else 0) - Mood.eye) * math.min(dt * (if Mood.covered then 1.4 else 2.4), 1)
		local due = os.clock() > next
		if due then
			next = os.clock() + 0.1
			Mood.covered = roofed(cf.Position)
			clear = math.huge
			for _, far in if Mood.high then { 40, 90, 150 } else {} do
				if roofed(cf.Position + cf.LookVector * far) then
					clear = far - 37 -- the box begins 12 studs ahead, and the wind and the ride carry flakes on
					break
				end
			end
			look()
		end
		-- Ten times a second is enough for the weather, but eyes that open or close would do it in steps.
		if due or math.abs(Mood.eye - 0.5) < 0.49 then
			paint()
		end
		if Mood.high then
			-- Upwind of the rider, by as much as the flakes drift in the middle of their fall, and
			-- well ahead: a flake that is born next to the lens is a white blob.
			weather.CFrame = CFrame.lookAlong(cf.Position - Mood.sky.wind * 0.5, cf.LookVector) * CFrame.new(0, 5, -weather.Size.Z / 2 - 12)
		else
			weather.CFrame = CFrame.new(cf.Position + cf.LookVector * 34 + Vector3.new(0, 34, 0))
		end
		front.CFrame = cf * CFrame.new(0, 0, -62)
	end)
	State.on("Graphics", paint)
	Mood.set("Hub")
end

return Mood
