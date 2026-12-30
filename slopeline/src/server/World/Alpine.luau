--!nonstrict
-- The alpine course's surroundings. Each kind of thing has its own module; this hands them one
-- shared context and runs them in the order that decides who gets a piece of land first.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local V = Vector3.new

local ORDER = { "AlpineSights", "AlpineVillage", "AlpineRoad", "AlpineWater", "AlpineRock", "AlpineWoods" }
local CELL = 24
local STRETCH = 270 -- studs of road whose things share a model, so they stream in together

local Alpine = {}

function Alpine.build(course: any, look: any, folder: Instance, ground: any)
	local cells: { [number]: { { number } } } = {}
	local buckets: { [string]: Model } = {}
	local function each(p: Vector3, r: number, visit: ({ number }) -> boolean?): boolean
		for a = math.floor((p.X - r - 60) / CELL), math.floor((p.X + r + 60) / CELL) do
			for b = math.floor((p.Z - r - 60) / CELL), math.floor((p.Z + r + 60) / CELL) do
				for _, c in cells[a * 65536 + b] or {} do
					if visit(c) then
						return true
					end
				end
			end
		end
		return false
	end

	local ctx = { course = course, look = look, folder = folder, ground = ground }

	-- Marks a round patch of land as taken. Radius 60 at most; use several for something longer.
	function ctx.claim(p: Vector3, r: number)
		assert(r <= 60, "claim several smaller patches")
		local key = math.floor(p.X / CELL) * 65536 + math.floor(p.Z / CELL)
		cells[key] = cells[key] or {}
		table.insert(cells[key], { p.X, p.Z, r })
	end

	-- Whether a round patch touches nothing already claimed.
	function ctx.free(p: Vector3, r: number): boolean
		return not each(p, r, function(c)
			return (c[1] - p.X) ^ 2 + (c[2] - p.Z) ^ 2 < (c[3] + r) ^ 2
		end)
	end

	-- Its own random numbers for each module, so a change in one leaves the others as they were.
	function ctx.random(name: string): Random
		local seed = 7
		for k = 1, #name do
			seed = (seed * 31 + string.byte(name, k)) % 100003
		end
		return Random.new(seed)
	end

	-- The model for things of one kind near a place on the road.
	function ctx.bucket(name: string, s: number): Model
		local key = name .. math.floor(s / STRETCH)
		if not buckets[key] then
			buckets[key] = Kit.model(folder, name)
		end
		return buckets[key]
	end

	-- A place beside the road: how far past its edge (side -1 left, 1 right), and the land there.
	-- Returns the point on the land and how far that is from the edge of any road.
	function ctx.beside(s: number, side: number, out: number): (Vector3, number)
		local p = Track.point(course.main, math.clamp(s, 1, course.length - 1), side * (Track.halfAt(course.main, s) + out), 0).Position
		local h, edge = ground(p.X, p.Z)
		return V(p.X, h, p.Z), edge
	end

	-- Upward direction of the land.
	function ctx.normal(p: Vector3): Vector3
		local e = 3
		return V(ground(p.X - e, p.Z) - ground(p.X + e, p.Z), 2 * e, ground(p.X, p.Z - e) - ground(p.X, p.Z + e)).Unit
	end

	-- How much snow lies at a height, 0 to 1. Deep winter at the top, spring at the finish.
	function ctx.snowAt(y: number): number
		return math.clamp(((y - course.bottom) / (course.top - course.bottom) - 0.12) * 1.7, 0.08, 0.95)
	end

	function ctx.inside(s: number, kind: string, slack: number?): boolean
		return Common.inside(course, s, kind, slack)
	end

	for _, name in ORDER do
		require(script.Parent:WaitForChild(name))(ctx)
		task.wait()
	end
end

return Alpine
