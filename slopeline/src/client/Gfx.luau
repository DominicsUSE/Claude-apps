--!strict
-- The graphics presets. Every number here is read by the part of the game that draws it, and
-- `Gfx.q` is always the set in force. On Auto the game measures its own frame rate and steps
-- up or down. Roblox's own quality slider still has the last word on engine detail.

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local State = require(script.Parent.State)

local Gfx = {}

export type Preset = {
	name: string,
	realistic: boolean, -- Roblox's Realistic lighting: every light casts true shadows and highlights
	shadows: boolean, -- sun shadows
	occlusion: number, -- ambient occlusion strength
	texture: number, -- pixels across the road's surface maps; 0 leaves Roblox's own materials
	road: number, -- studs of road ahead given the detailed surface
	wear: boolean, -- stains, cracks and tar repairs
	flow: number, -- stretches of road with moving water in the rain; each keeps two editable meshes of the few there may be
	walls: number, -- walls and rails carrying dirt and rust
	meshes: boolean, -- real plant and rock meshes instead of simple parts
	near: number, -- studs at which a tree is at full detail
	far: number, -- studs at which it falls back to the simple one
	sway: number, -- plants moving in the wind at once
	plants: number, -- spots tried a side in each stretch of roadside
	ahead: number, -- stretches planted ahead
	lights: number, -- lamps lit at once
	lightShadows: number, -- of those, how many cast shadows
	particles: number, -- share of rain, snow and mist
	bloom: number,
	rays: number,
	clouds: boolean,
	focus: number, -- how far the distance softens
}

Gfx.Names = { "Low", "Medium", "High", "Ultra", "Cinematic" }
Gfx.Presets = {
	{ name = "Low", realistic = false, shadows = false, occlusion = 0, texture = 0, road = 0, wear = false, flow = 0, walls = 0, meshes = false, near = 0, far = 0, sway = 0, plants = 5, ahead = 12, lights = 0, lightShadows = 0, particles = 0.25, bloom = 0.5, rays = 0, clouds = false, focus = 0 },
	{ name = "Medium", realistic = true, shadows = true, occlusion = 0.35, texture = 256, road = 180, wear = false, flow = 0, walls = 10, meshes = true, near = 60, far = 220, sway = 24, plants = 9, ahead = 14, lights = 4, lightShadows = 0, particles = 0.5, bloom = 0.8, rays = 0.5, clouds = true, focus = 0 },
	{ name = "High", realistic = true, shadows = true, occlusion = 0.5, texture = 512, road = 340, wear = true, flow = 2, walls = 28, meshes = true, near = 110, far = 420, sway = 70, plants = 16, ahead = 20, lights = 8, lightShadows = 2, particles = 0.8, bloom = 1, rays = 1, clouds = true, focus = 0 },
	{ name = "Ultra", realistic = true, shadows = true, occlusion = 0.6, texture = 1024, road = 520, wear = true, flow = 2, walls = 48, meshes = true, near = 170, far = 640, sway = 110, plants = 20, ahead = 24, lights = 14, lightShadows = 5, particles = 1, bloom = 1, rays = 1, clouds = true, focus = 0 },
	{ name = "Cinematic", realistic = true, shadows = true, occlusion = 0.7, texture = 1024, road = 760, wear = true, flow = 2, walls = 72, meshes = true, near = 260, far = 900, sway = 180, plants = 26, ahead = 30, lights = 22, lightShadows = 10, particles = 1.3, bloom = 1, rays = 1, clouds = true, focus = 0.12 },
} :: { Preset }

Gfx.level = 2
Gfx.q = Gfx.Presets[2]

---------------------------------------------------------------- choosing for the player

export type Governor = { level: number, top: number, slow: number, fast: number }

-- Where Auto starts, and the most it will try.
function Gfx.governor(touch: boolean): Governor
	return { level = if touch then 1 else 3, top = if touch then 3 else 4, slow = 0, fast = 0 }
end

-- Told the frame rate every few seconds, answers with the preset to use. Dropping takes two
-- bad readings, climbing takes six good ones, and a level that proved too heavy is not retried.
-- Climbing waits for the end of the run, because changing over costs a few frames.
function Gfx.govern(g: Governor, fps: number): number
	-- Low has none of the made trees, road or rocks, so only a really slow machine goes there.
	if fps < (if g.level <= 2 then 28 else 40) then
		g.slow, g.fast = g.slow + 1, 0
		if g.slow >= 2 and g.level > 1 then
			g.level -= 1
			g.top, g.slow = g.level, 0
		end
	elseif fps > 56 then
		g.fast, g.slow = g.fast + 1, 0
		if g.fast >= 6 and g.level < g.top then
			g.level += 1
			g.fast = 0
		end
	else
		g.slow, g.fast = 0, 0
	end
	return g.level
end

local function apply(level: number)
	Gfx.level, Gfx.q = level, Gfx.Presets[level]
	local q = Gfx.q
	-- LightingStyle, PrioritizeLightingQuality and Terrain.Decoration can only be set in Studio,
	-- never by a running game. build.luau writes the first two into the place file; Roblox's own
	-- grass stays off, because it could not be turned off again for a slow machine.
	Lighting.GlobalShadows = q.shadows
	Lighting.AmbientOcclusionIntensity = q.occlusion
	State.fire("Graphics", q)
end

function Gfx.init()
	local governor: Governor? = nil
	local time, frames = 0, 0
	-- The first seconds of a ride, and those after a change, go on fetching and making things.
	-- They are always slow and say nothing about the rest.
	local SETTLE = 14
	local rest = SETTLE
	local function choose()
		local pick = State.setting("graphics") or 0
		if pick == 0 then
			governor = governor or Gfx.governor(UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled)
			pick = (governor :: Governor).level
			if Gfx.ready and State.scene == "ride" then
				pick = math.min(pick, Gfx.level)
			end
		else
			governor = nil
		end
		if pick ~= Gfx.level or not Gfx.ready then
			Gfx.ready = true
			apply(pick)
		end
	end
	State.on("Setting", function(name)
		if name == "graphics" then
			choose()
		end
	end)
	State.on("Scene", choose)
	RunService.Heartbeat:Connect(function(dt)
		-- Menus and loading say little about how a race will run, so only riding counts.
		if not governor or State.scene ~= "ride" then
			time, frames, rest = 0, 0, SETTLE
			return
		end
		if rest > 0 then
			rest -= dt
			return
		end
		time += dt
		frames += 1
		if time >= 4 then
			local was = governor.level
			if Gfx.govern(governor, frames / time) ~= was then
				rest = SETTLE
			end
			time, frames = 0, 0
			choose()
		end
	end)
	choose()
end
Gfx.ready = false

return Gfx
